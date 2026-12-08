open Cil_types
open GenericNFRChecker
open Parser_lib.Ispec

module StringMap = Map.Make(String)
module VarSet = Cil_datatype.Varinfo.Set

let call_order_emitter =
  Emitter.create
    "vernfr_call_order"
    [Emitter.Code_annot; Emitter.Funspec]
    ~correctness:[]
    ~tuning:[]

type entry_schedule =
  (* One schedule per entry function: the entry functions that entry_order
     requires before it, in a compatible order, followed by the entry itself. *)
  | EntrySchedules of ispec_decl list list
  (* If entry_order is cyclic, there is no meaningful harness order. *)
  | EntryOrderCycle of ispec_decl list

let decl_name decl = decl.ispec_fname

(* Ghost flag naming convention for a constraint lhs < rhs:
   "__nfr_<lhs>_called" records whether lhs has been called already. *)
let ghost_var_name lhs_name = "__nfr_" ^ lhs_name ^ "_called"

(* -------------------------------------------------------------------------- *)
(* Entry-point schedules                                                      *)
(* -------------------------------------------------------------------------- *)

(* Build the partial-order graph from entry_order assumptions. If the graph is
   cyclic, report the cyclic entries; otherwise return one schedule per entry.

   A single schedule per entry is enough. The harness forgets the values of
   ordinary globals before every entry call, so the behavior of an entry does
   not depend on which entries ran before it, or how often. Earlier calls can
   only set more ghost flags, never clear them. The weakest situation in which
   an entry can be called is therefore the one where only its required
   predecessors have run, once each, and their relative order is irrelevant. *)
let entry_schedule_of_ispec spec =
  let entries = spec.entry_fns in
  let module EntryGraph = Graph.Persistent.Digraph.ConcreteBidirectional(String)
  in
  let module EntryComponents = Graph.Components.Make(EntryGraph) in
  let graph =
    List.fold_left
      (fun graph decl -> EntryGraph.add_vertex graph (decl_name decl))
      EntryGraph.empty
      entries
  in
  let graph =
    List.fold_left
      (fun graph (CalledBefore (lhs, rhs)) ->
        EntryGraph.add_edge graph (decl_name lhs) (decl_name rhs))
      graph
      spec.entry_order
  in
  (* In a directed graph, cycles are exactly strongly connected components with
     at least two vertices, plus singleton components that have a self-loop. *)
  let is_cyclic_component = function
    | [] -> false
    | [v] -> EntryGraph.mem_edge graph v v
    | _ :: _ :: _ -> true
  in
  let cyclic_names =
    EntryComponents.scc_list graph
    |> List.filter is_cyclic_component
    |> List.concat
  in
  if cyclic_names <> [] then
    EntryOrderCycle
      (List.filter (fun decl -> List.mem (decl_name decl) cyclic_names) entries)
  else
    (* Depth-first postorder over predecessors, keeping the order in which the
       user wrote the entries whenever entry_order leaves a choice. The result
       is accumulated in reverse. *)
    let rec visit scheduled decl =
      if List.exists (fun d -> decl_name d = decl_name decl) scheduled then
        scheduled
      else
        let predecessors =
          List.filter
            (fun pred ->
              EntryGraph.mem_edge graph (decl_name pred) (decl_name decl))
            entries
        in
        decl :: List.fold_left visit scheduled predecessors
    in
    EntrySchedules (List.map (fun entry -> List.rev (visit [] entry)) entries)

(* -------------------------------------------------------------------------- *)
(* AST helpers                                                                *)
(* -------------------------------------------------------------------------- *)

let global_name_exists file name =
  List.exists
    (function
      | GVar (vi, _, _) | GVarDecl (vi, _) | GFun ({ svar = vi; _ }, _)
      | GFunDecl (_, vi, _) -> vi.vname = name
      | _ -> false)
    file.globals

let rec fresh_global_name ?(idx=0) file base =
  let candidate =
    if idx = 0 then base else Format.sprintf "%s_%d" base idx
  in
  if global_name_exists file candidate then
    fresh_global_name ~idx:(idx + 1) file base
  else candidate

(* Place a generated global right before the first function, i.e., after the
   variables it may refer to. *)
let insert_global_before_functions file global =
  let rec insert acc = function
    | [] -> List.rev_append acc [global]
    | ((GFun _ | GFunDecl _) :: _) as tl ->
      List.rev_append acc (global :: tl)
    | hd :: tl -> insert (hd :: acc) tl
  in
  file.globals <- insert [] file.globals

let make_ghost_call_var file lhs_name =
  let loc = Fileloc.unknown in
  let name = fresh_global_name file (ghost_var_name lhs_name) in
  let init = { init = Some (CInit (Cil.makeZeroInit ~loc Cil_const.intType)) } in
  let vi = Cil.makeGlobalVar ~ghost:true ~loc name Cil_const.intType in
  vi.vdefined <- true;
  (* Update both the visible AST and Frama-C's global variable table; plugins
     that query Globals.Vars should see the generated ghost as a normal global. *)
  Globals.Vars.add vi init;
  insert_global_before_functions file (GVar (vi, init, loc));
  Ast.mark_as_grown ();
  vi

let is_defined_function vi =
  match Globals.Functions.get vi with
  | kf -> Kernel_function.is_definition kf
  | exception Not_found -> false

let find_definition name =
  match Globals.Functions.find_by_name name with
  | kf when Kernel_function.is_definition kf ->
    Some (Kernel_function.get_definition kf)
  | _ -> None
  | exception Not_found -> None

(* CIL uses Local_init for declarations initialized by a function call, e.g.
   "int value = sample();", so handle that form alongside plain Call. *)
let direct_call_varinfo = function
  | Instr (Call (_, Var vi, _, loc))
  | Instr (Local_init (_, ConsInit (vi, _, _), loc)) -> Some (vi, loc)
  | _ -> None

let call_stmt ~loc ?(args=[]) vi =
  Cil.mkStmtOneInstr ~valid_sid:true (Call (None, Var vi, args, loc))

(* Globals whose address is taken somewhere. Other modules may hold a pointer to
   them, even if they are static. Plain array accesses such as a[i] do not
   count, but passing an array to a function does. *)
let address_taken_globals file =
  let vars = ref VarSet.empty in
  let visitor = object
    inherit Visitor.frama_c_inplace
    method! vexpr e =
      (match e.enode with
      | AddrOf (Var vi, _) | StartOf (Var vi, _) when vi.vglob ->
        vars := VarSet.add vi !vars
      | _ -> ());
      Cil.DoChildren
  end in
  Visitor.visitFramacFileSameGlobals visitor file;
  !vars

(* User annotations must not influence the proof. WP uses assertions, contracts,
   axioms, etc. as hypotheses, and since only call-order goals are reported, an
   unproved or admitted user annotation could hide a call-order violation. *)
let remove_user_annotations () =
  Annotations.fold_all_code_annot
    (fun stmt emitter annot acc -> (stmt, emitter, annot) :: acc) []
  |> List.iter
    (fun (stmt, emitter, annot) ->
      Annotations.remove_code_annot emitter stmt annot);
  Globals.Functions.iter
    (fun kf ->
      let collect fold = fold (fun emitter x acc -> (emitter, x) :: acc) kf [] in
      collect Annotations.fold_complete
      |> List.iter (fun (e, x) -> Annotations.remove_complete e kf x);
      collect Annotations.fold_disjoint
      |> List.iter (fun (e, x) -> Annotations.remove_disjoint e kf x);
      collect Annotations.fold_decreases
      |> List.iter (fun (e, _) -> Annotations.remove_decreases e kf);
      collect Annotations.fold_terminates
      |> List.iter (fun (e, _) -> Annotations.remove_terminates e kf);
      collect Annotations.fold_behaviors_by_emitter
      |> List.iter (fun (e, x) -> Annotations.remove_behavior ~force:true e kf x));
  Annotations.fold_global (fun emitter annot acc -> (emitter, annot) :: acc) []
  |> List.iter (fun (emitter, annot) -> Annotations.remove_global emitter annot)

(* -------------------------------------------------------------------------- *)
(* Generated annotations                                                      *)
(* -------------------------------------------------------------------------- *)

let assertion_name (CalledBefore (lhs, rhs)) =
  "nfr_call_order_" ^ decl_name lhs ^ "_before_" ^ decl_name rhs

let loop_invariant_name = "nfr_call_order_loop"

let preservation_behavior_name = "nfr_call_order_preserves_ghosts"

(* Called before each entry point in a harness. *)
let havoc_state_name = "__nfr_havoc_state"

(* Called before each call to an external function. *)
let external_effects_name = "__nfr_external_effects"

let harness_name entry = "__nfr_call_order_harness_" ^ decl_name entry

let flag_is_set ~loc flag_term =
  Logic_const.prel ~loc (Req, flag_term, Logic_const.tinteger ~loc 1)

(* Use "check" rather than "assert": WP would take a failed assertion as a
   hypothesis afterwards, which hides later violations. *)
let call_order_check ~loc constraint_ ghost_vi =
  let pred =
    { (flag_is_set ~loc (Cil.cvar_to_term ~loc ghost_vi)) with
      pred_name = [assertion_name constraint_] }
  in
  Logic_const.new_code_annotation
    (AAssert ([], Logic_const.toplevel_predicate ~kind:Check pred))

(* Flags are never cleared. WP forgets everything at a loop head, so state this
   explicitly: a flag that was set on loop entry remains set. *)
let loop_invariant ~loc ghost_vi =
  let current = Cil.cvar_to_term ~loc ghost_vi in
  let at_entry = Logic_const.tat ~loc (current, BuiltinLabel LoopEntry) in
  let pred =
    { (Logic_const.pimplies ~loc
         (flag_is_set ~loc at_entry, flag_is_set ~loc current)) with
      pred_name = [loop_invariant_name] }
  in
  Logic_const.new_code_annotation
    (AInvariant ([], true, Logic_const.toplevel_predicate pred))

let ghost_var_preserved_predicate ~loc ghost_vi =
  let current = Cil.cvar_to_term ~loc ghost_vi in
  let old = Logic_const.told ~loc current in
  Logic_const.prel
    ~loc
    ~names:["nfr_preserve_" ^ ghost_vi.vname]
    (Req, current, old)

(* Names and location of the predicate in a generated check or invariant. *)
let rec generated_predicate = function
  | Property.IPCodeAnnot
      { ica_ca =
          { annot_content =
              ( AAssert (_, { tp_statement = p; _ })
              | AInvariant (_, _, { tp_statement = p; _ }) );
            _ };
        _ } ->
    Some (p.pred_name, p.pred_loc)
  | Property.IPPropertyInstance { ii_ip; _ } -> generated_predicate ii_ip
  | _ -> None

(* -------------------------------------------------------------------------- *)
(* Checker                                                                    *)
(* -------------------------------------------------------------------------- *)

class externalCallOrderChecker ispec = object (self)
  inherit genericNFRChecker ispec

  method name = "externalCallOrderChecker"

  val mutable constraints: order_constraint list = []
  (* Ghost flag for each function on the left-hand side of a constraint. *)
  val mutable ghost_vars: varinfo StringMap.t = StringMap.empty
  val mutable external_effects: varinfo option = None
  val mutable generated_harnesses: fundec list = []

  method private ghost_vis = List.map snd (StringMap.bindings ghost_vars)

  method private create_ghost_vars file =
    List.fold_left
      (fun vars (CalledBefore (lhs, _)) ->
        let name = decl_name lhs in
        if StringMap.mem name vars then vars
        else StringMap.add name (make_ghost_call_var file name) vars)
      StringMap.empty
      constraints

  (* External callees are specified only by declarations in the module under
     verification. To reason across such calls, WP needs a frame condition for
     the generated ghost flags. Even lhs functions preserve the flags during the
     call itself; the instrumentation marks the lhs as called in a separate
     ghost assignment immediately after the call site. *)
  method private add_preservation_contracts () =
    let add_contract name =
      match Globals.Functions.find_by_name name with
      | exception Not_found -> ()
      | kf when Kernel_function.is_definition kf -> ()
      | kf ->
        let loc = Kernel_function.get_location kf in
        let post_cond =
          List.map
            (fun ghost_vi ->
              Normal,
              Logic_const.new_predicate
                (ghost_var_preserved_predicate ~loc ghost_vi))
            self#ghost_vis
        in
        (* Register through Annotations rather than mutating the funspec only:
           this keeps Frama-C's annotation/property tables consistent, and also
           makes the generated contract show up in the proof-project printer. *)
        Annotations.add_behaviors call_order_emitter kf
          [Cil.mk_behavior ~name:preservation_behavior_name ~post_cond ()]
    in
    constraints
    |> List.concat_map
      (fun (CalledBefore (lhs, rhs)) -> [decl_name lhs; decl_name rhs])
    |> List.sort_uniq String.compare
    |> List.iter add_contract

  (* Non-const, non-ghost globals. Generated ghost flags are thus never part of
     a havoc: they remain controlled by the call-order instrumentation. *)
  method private mutable_globals file =
    List.filter_map
      (function
        | (GVar (vi, _, _) | GVarDecl (vi, _))
          when not (vi.vghost || Ast_types.is_const vi.vtype) -> Some vi
        | _ -> None)
      file.globals
    |> List.sort_uniq Cil_datatype.Varinfo.compare

  (* Declare a function that may change exactly the given globals. It has no
     body on purpose: WP uses its assigns clause as a precise frame and forgets
     the listed globals at each call. *)
  method private make_havoc_function file base_name vars =
    let loc = Fileloc.unknown in
    let name = fresh_global_name file base_name in
    let typ = Cil_const.(mk_tfun voidType (Some []) false) in
    let vi = Cil.makeGlobalVar ~loc name typ in
    vi.vdefined <- false;
    let assigns =
      List.map
        (fun vi ->
          Logic_const.new_identified_term (Cil.cvar_to_term ~loc vi), FromAny)
        vars
    in
    let spec =
      { (Cil.empty_funspec ()) with
        spec_behavior = [Cil.mk_behavior ~assigns:(Writes assigns) ()] }
    in
    Globals.Functions.add (Declaration (spec, vi, Some [], loc));
    insert_global_before_functions file
      (GFunDecl (Cil.empty_funspec (), vi, loc));
    Ast.mark_as_grown ();
    vi

  (* ---- Instrumentation of function bodies ---- *)

  method private add_code_annot stmt annot =
    Annotations.add_code_annot call_order_emitter ?kf:self#current_kf stmt annot

  method private add_call_order_checks stmt callee_vi loc =
    List.iter
      (fun (CalledBefore (lhs, rhs) as constraint_) ->
        if decl_name rhs = callee_vi.vname then
          self#add_code_annot stmt
            (call_order_check ~loc constraint_
              (StringMap.find (decl_name lhs) ghost_vars)))
      constraints

  method private instrument_stmt stmt =
    match direct_call_varinfo stmt.skind with
    | Some (callee_vi, loc) when not stmt.ghost ->
      self#add_call_order_checks stmt callee_vi loc;
      let call =
        match external_effects with
        | Some havoc_vi when not (is_defined_function callee_vi) ->
          (* The havoc goes before the call, so that it does not forget the
             value the call returns. Reuse the original statement for it: labels
             and gotos that target the call must not skip the havoc. *)
          let call = Cil.mkStmt ~valid_sid:true stmt.skind in
          stmt.skind <- Instr (Call (None, Var havoc_vi, [], loc));
          [stmt; call]
        | _ -> [stmt]
      in
      (match StringMap.find_opt callee_vi.vname ghost_vars with
      | None -> call
      | Some ghost_vi ->
        call @
        [Cil.mkStmtOneInstr ~ghost:true ~valid_sid:true
          (Set (Cil.var ghost_vi, Cil.one ~loc, loc))])
    | _ -> [stmt]

  method! vblock _ =
    Cil.DoChildrenPost
      (fun block ->
        block.bstmts <- List.concat_map self#instrument_stmt block.bstmts;
        block)

  method! vstmt_aux stmt =
    (match stmt.skind with
    | UnspecifiedSequence seq ->
      (* E.g., "x = f() + g();". Calls in such a sequence are not part of any
         block, so make it one. This fixes the evaluation order to the one
         chosen by Frama-C. *)
      stmt.skind <- Block (Cil.block_from_unspecified_sequence seq)
    | Loop (_, _, loc, _, _) ->
      List.iter
        (fun ghost_vi -> self#add_code_annot stmt (loop_invariant ~loc ghost_vi))
        self#ghost_vis
    | _ -> ());
    Cil.DoChildren

  (* ---- Harnesses ---- *)

  method private make_harness_function file havoc_vi schedule entry =
    let loc = Fileloc.unknown in
    let harness = Cil.emptyFunction (fresh_global_name file (harness_name entry)) in
    harness.svar.vdefined <- true;
    harness.sbody <- Cil.mkBlock [];
    (* Arguments are uninitialized locals, i.e., arbitrary values for WP. *)
    let make_argument decl formal =
      let typ = Ast_types.remove_attributes ["const"] formal.vtype in
      let name = decl_name decl ^ "_" ^ formal.vorig_name in
      Cil.evar ~loc (Cil.makeLocalVar harness ~scope:harness.sbody name typ)
    in
    let call_entry decl =
      match find_definition (decl_name decl) with
      | None -> []
      | Some fundec ->
        let args =
          List.map (make_argument decl)
            (List.filter (fun vi -> not vi.vghost) fundec.sformals)
        in
        [call_stmt ~loc havoc_vi; call_stmt ~loc ~args fundec.svar]
    in
    harness.sbody.bstmts <-
      List.concat_map call_entry schedule
      @ [Cil.mkStmt ~valid_sid:true (Return (None, loc))];
    Globals.Functions.add (Definition (harness, loc));
    file.globals <- file.globals @ [GFun (harness, loc)];
    Ast.mark_as_grown ();
    harness

  method private generate_harnesses file havoc_vi = function
    | EntryOrderCycle cyclic ->
      self#print_error
        (Format.asprintf
          "The entry_order specification contains a cycle involving: %s"
          (String.concat ", " (List.map decl_name cyclic)));
      []
    | EntrySchedules schedules ->
      List.filter_map
        (fun schedule ->
          let entry = List.hd (List.rev schedule) in
          if find_definition (decl_name entry) = None then begin
            self#print_error
              (Format.asprintf
                "Entry point %s is not defined, so its external call order \
                 cannot be verified"
                (decl_name entry));
            None
          end else
            Some (self#make_harness_function file havoc_vi schedule entry))
        schedules

  (* ---- Proof ---- *)

  (* Inline every defined function, so that checks in helper functions are
     verified in the context of the harnesses. *)
  method private inline_functions_for_wp () =
    let is_harness kf =
      List.exists
        (fun harness ->
          Cil_datatype.Varinfo.equal harness.svar (Kernel_function.get_vi kf))
        generated_harnesses
    in
    let functions =
      Globals.Functions.fold
        (fun kf acc ->
          if Kernel_function.is_definition kf && not (is_harness kf) then
            Cil_datatype.Kf.Set.add kf acc
          else acc)
        Cil_datatype.Kf.Set.empty
    in
    (* Frama-C performs the inlining as soon as the parameter is set. *)
    Inline.InlineCalls.set functions

  (* Calls that remain after inlining and may hide calls to external functions:
     recursive calls, variadic functions, and function pointers. *)
  method private report_unsupported_calls () =
    let reported = ref [] in
    let report loc msg =
      if not (List.mem (loc, msg) !reported) then begin
        reported := (loc, msg) :: !reported;
        self#print_error ~loc msg
      end
    in
    let visitor = object
      inherit Visitor.frama_c_inplace
      method! vinst instr =
        (match instr with
        | Call (_, Mem _, _, loc) ->
          report loc
            "Call-order checking does not support calls through function pointers"
        | _ ->
          match direct_call_varinfo (Instr instr) with
          | Some (vi, loc) when is_defined_function vi ->
            report loc
              (Format.asprintf
                "Call-order checking does not support recursive or variadic \
                 function %s"
                vi.vname)
          | _ -> ());
        Cil.SkipChildren
    end in
    List.iter
      (fun harness ->
        ignore
          (Visitor.visitFramacFunction
            (visitor :> Visitor.frama_c_visitor) harness))
      generated_harnesses

  (* WP skips functions that it cannot handle, e.g., loops built from goto. Every
     harness has at least a termination goal, so a harness without any goal was
     skipped. *)
  method private report_skipped_harnesses all_goals =
    let analyzed harness =
      let found = ref false in
      Bag.iter
        (fun goal ->
          match Property.get_kf (Wp.Wpo.get_property goal) with
          | Some kf when
              Cil_datatype.Varinfo.equal
                (Kernel_function.get_vi kf) harness.svar ->
            found := true
          | _ -> ())
        all_goals;
      !found
    in
    List.iter
      (fun harness ->
        if not (analyzed harness) then
          self#print_error
            (Format.asprintf
              "WP could not analyze %s, so its external call order was not \
               verified"
              harness.svar.vname))
      generated_harnesses

  (* Call sites are checked once per harness that reaches them. Report each
     constraint and source location once: it is proved if all its goals are. *)
  method private report_wp_results goals =
    let results = Hashtbl.create 17 in
    Bag.iter
      (fun goal ->
        match generated_predicate (Wp.Wpo.get_property goal) with
        | None -> ()
        | Some key ->
          let proved = fst (Wp.Wpo.get_proof goal) = `Passed in
          let previous =
            Option.value ~default:true (Hashtbl.find_opt results key)
          in
          Hashtbl.replace results key (proved && previous))
      goals;
    let results =
      Hashtbl.fold (fun key proved acc -> (key, proved) :: acc) results []
      |> List.sort
        (fun ((names1, loc1), _) ((names2, loc2), _) ->
          match Fileloc.compare loc1 loc2 with
          | 0 -> compare names1 names2
          | c -> c)
    in
    let is_invariant ((names, _), _) = List.mem loop_invariant_name names in
    let invariants, checks = List.partition is_invariant results in
    List.iter
      (fun ((_, loc), proved) ->
        if not proved then
          self#print_error ~loc
            "Could not prove that the loop preserves the call-order state")
      invariants;
    List.iter
      (fun ((names, loc), proved) ->
        if not proved then
          List.iter
            (fun (CalledBefore (lhs, rhs) as constraint_) ->
              if List.mem (assertion_name constraint_) names then
                self#print_error ~loc
                  (Format.asprintf
                    "Call-order constraint %s < %s was not proved"
                    (decl_name lhs)
                    (decl_name rhs)))
            constraints)
      checks;
    let proved = List.length (List.filter snd checks) in
    let total = List.length checks in
    let summary =
      Format.asprintf "Call-order WP proved %d/%d call-order check(s)" proved total
    in
    if List.for_all snd results then Options.Self.result "%s" summary
    else self#print_error summary

  method private run_wp_on_harnesses log_file =
    if generated_harnesses = [] then
      Options.Self.warning
        "No call-order harness was generated; skipping internal WP run"
    else begin
      Options.Self.feedback
        "Running WP internally on %d generated call-order harness(es); WP output is logged to %s"
        (List.length generated_harnesses)
        log_file;
      let run_wp () =
        self#inline_functions_for_wp ();
        let fct =
          Wp.Wp_parameters.Fct_list
            (Cil_datatype.Kf.Set.of_list
              (List.map
                (fun harness -> Globals.Functions.get harness.svar)
                generated_harnesses))
        in
        let generator = Wp.Generator.create () in
        Wp.WpTarget.compute generator#model ~fct ~bhv:[] ~prop:[] ();
        let all_goals = generator#compute_main ~fct ~bhv:[] ~prop:[] () in
        (* Other goals, e.g., termination, are irrelevant to call order. *)
        let goals =
          Bag.filter
            (fun goal ->
              generated_predicate (Wp.Wpo.get_property goal) <> None)
            all_goals
        in
        Wp.Register.do_wp_proofs goals;
        all_goals, goals
      in
      (* WP and the kernel may emit quite a bit of progress/spec-generation
         output while building and proving the harness VCs. Keep that noise in
         VerNFR's log file; after the run, report only the structured call-order
         result through VerNFR diagnostics. *)
      match
        Utils.exec_with_redirected_stdout ~announce:false log_file run_wp
      with
      | all_goals, goals ->
        self#report_skipped_harnesses all_goals;
        self#report_unsupported_calls ();
        self#report_wp_results goals
      | exception (Log.AbortError _ as exn) ->
        self#print_error
          (Format.asprintf
            "WP failed, so the external call order was not verified; see %s"
            log_file);
        raise exn
    end

  (* This method assumes Project.current () is already the private call-order
     proof project. Inside that sandbox the checker can use the same in-place
     visitor style as the rest of VerNFR without polluting the user's main
     Frama-C project. *)
  method private build_proof_program () =
    let file = Ast.get () in
    let spec = self#get_ispec () in
    cil_file <- Some file;
    constraints <- spec.extern_calls.call_order;
    remove_user_annotations ();
    let globals = self#mutable_globals file in
    let escaping = address_taken_globals file in
    let externally_visible vi =
      not (Utils.vi_is_static vi) || VarSet.mem vi escaping
    in
    ghost_vars <- self#create_ghost_vars file;
    self#add_preservation_contracts ();
    let havoc_vi = self#make_havoc_function file havoc_state_name globals in
    external_effects <-
      (match List.filter externally_visible globals with
      | [] -> None
      | vars ->
        Some (self#make_havoc_function file external_effects_name vars));
    Visitor.visitFramacFileSameGlobals (self :> Visitor.frama_c_inplace) file;
    generated_harnesses <-
      self#generate_harnesses file havoc_vi (entry_schedule_of_ispec spec);
    Ast.mark_as_changed ();
    Cfg.clearFileCFG ~clear_id:false file;
    Cfg.computeFileCFG file

  method! run () =
    Options.Self.feedback "Running %s" self#name;
    (* Frama-C resets parameters to their defaults in copied projects. Capture
       our own options while still in the user's project, and the WP options
       that limit prover resources. Other WP options, e.g., -wp-prop, could
       deselect call-order goals. WP clears -wp-prover before VerNFR runs. *)
    let print_generated_code = Options.PrintCallOrder.get () in
    let prove_call_order = Options.ProveCallOrder.get () in
    let log_file = Options.NfrLogFile.get () in
    let timeout = Wp.Wp_parameters.Timeout.get () in
    let steps = Wp.Wp_parameters.Steps.get () in
    let procs = Wp.Wp_parameters.Procs.get () in
    (* The call-order checker generates proof scaffolding: ghost globals,
       checks, and harnesses. Keep that scaffolding in a copied project so the
       user's main project remains available for the rest of the VerNFR checks
       and any later Frama-C analyses. *)
    let proof_prj =
      File.create_project_from_visitor
        ~last:false
        "vernfr_call_order_proof"
        (fun prj -> new Visitor.frama_c_copy prj)
    in
    Project.on proof_prj
      (fun () ->
        Wp.Wp_parameters.Timeout.set timeout;
        Wp.Wp_parameters.Steps.set steps;
        Wp.Wp_parameters.Procs.set procs;
        self#build_proof_program ();
        if print_generated_code then begin
          Printer.pp_file Format.std_formatter (Ast.get ());
          Format.pp_print_flush Format.std_formatter ()
        end;
        if prove_call_order then self#run_wp_on_harnesses log_file)
      ()
end
