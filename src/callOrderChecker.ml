open Cil_types
open GenericNFRChecker
open Parser_lib.Ispec

module StringMap = Map.Make(String)
module VarSet = Cil_datatype.Varinfo.Set
module FunctionComponents = Graph.Components.Make(Callgraph.Cg.G)

let call_order_emitter =
  Emitter.create
    "vernfr_call_order"
    [Emitter.Code_annot; Emitter.Funspec]
    ~correctness:[]
    ~tuning:[]

type resolved_order_constraint = {
  lhs_decl: ispec_decl;
  rhs_decl: ispec_decl;
  (* CIL varinfos are what later instrumentation will match against at call
     sites. Keep the original declarations too, for diagnostics. *)
  lhs_vi: varinfo;
  rhs_vi: varinfo;
}

type entry_schedule =
  (* One schedule per entry function: its required predecessors followed by
     that entry. Each schedule gets its own generated harness. *)
  | EntrySchedules of ispec_decl list list
  (* If entry_order is cyclic, there is no meaningful harness order. *)
  | EntryOrderCycle of ispec_decl list

type ghost_call_var = {
  watched_decl: ispec_decl;
  ghost_vi: varinfo;
}

let decl_name decl = decl.ispec_fname

(* Ghost flag naming convention for a constraint lhs < rhs:
   "__nfr_<lhs>_called" records whether lhs has been called already. *)
let ghost_var_name decl =
  "__nfr_" ^ decl_name decl ^ "_called"

(* Map each entry function name to its position in entry_fns, so predecessor
   traversal uses the user-written order whenever entry_order leaves a choice. *)
let make_entry_positions entries =
  entries
  |> List.mapi (fun idx decl -> decl_name decl, idx)
  |> List.fold_left
    (fun acc (name, idx) -> StringMap.add name idx acc)
    StringMap.empty

(* Build the partial-order graph from entry_order assumptions. If the graph is
   cyclic, report the cyclic entries; otherwise return one schedule per entry,
   containing its transitive predecessors followed by the entry itself. *)
let entry_schedule_of_ispec spec =
  let entries = spec.entry_fns in
  let entry_positions = make_entry_positions entries in
  let entry_position decl =
    StringMap.find (decl_name decl) entry_positions
  in
  (* Vertices are the entry declarations themselves. Equality/hash use the
     entry function name, while comparison follows the user's entry_fns order
     for deterministic graph operations. *)
  let module EntryVertex = struct
    type t = ispec_decl

    let compare d1 d2 =
      if String.equal (decl_name d1) (decl_name d2) then 0
      else Int.compare (entry_position d1) (entry_position d2)

    let equal d1 d2 =
      String.equal (decl_name d1) (decl_name d2)

    let hash decl =
      Hashtbl.hash (decl_name decl)
  end in
  let module EntryGraph =
    Graph.Persistent.Digraph.ConcreteBidirectional(EntryVertex)
  in
  let module EntryComponents = Graph.Components.Make(EntryGraph) in
  let graph =
    List.fold_left
      EntryGraph.add_vertex
      EntryGraph.empty
      entries
  in
  let graph =
    List.fold_left
      (fun graph -> function
        | CalledBefore (lhs, rhs) ->
          EntryGraph.add_edge graph lhs rhs)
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
  let cyclic_vertices =
    EntryComponents.scc_list graph
    |> List.filter is_cyclic_component
    |> List.concat
    |> List.sort_uniq EntryVertex.compare
  in
  if cyclic_vertices <> [] then
    let cyclic =
      List.filter
        (fun decl -> List.exists (EntryVertex.equal decl) cyclic_vertices)
        entries
    in
    EntryOrderCycle cyclic
  else
    let rec visit scheduled decl =
      if List.exists (EntryVertex.equal decl) scheduled then
        scheduled
      else
        let predecessors =
          List.filter
            (fun pred -> EntryGraph.mem_edge graph pred decl)
            entries
        in
        decl :: List.fold_left visit scheduled predecessors
    in
    EntrySchedules
      (List.map (fun entry -> List.rev (visit [] entry)) entries)

let global_name_exists file name =
  List.exists
    (function
      | GVar (vi, _, _) | GVarDecl (vi, _) | GFun ({ svar = vi; _ }, _)
      | GFunDecl (_, vi, _) -> vi.vname = name
      | _ -> false)
    file.globals

let string_starts_with ~prefix s =
  let prefix_len = String.length prefix in
  String.length s >= prefix_len && String.sub s 0 prefix_len = prefix

let string_ends_with ~suffix s =
  let suffix_len = String.length suffix in
  let len = String.length s in
  len >= suffix_len && String.sub s (len - suffix_len) suffix_len = suffix

let predicate_has_name expected names =
  List.exists
    (fun name -> name = expected || string_ends_with ~suffix:expected name)
    names

let string_for_all pred s =
  let rec loop i =
    i = String.length s || (pred s.[i] && loop (i + 1))
  in
  loop 0

let is_generated_ghost_name base name =
  name = base ||
  let prefix = base ^ "_" in
  if not (string_starts_with ~prefix name) then false
  else
    let suffix =
      String.sub name (String.length prefix) (String.length name - String.length prefix)
    in
    suffix <> "" && string_for_all (fun c -> '0' <= c && c <= '9') suffix

(* Frama-C can run the plugin again after a -then. Reuse an already-generated
   ghost global so repeated runs do not produce __nfr_foo_called_1, _2, ... *)
let find_existing_ghost_var file decl =
  let base = ghost_var_name decl in
  List.find_map
    (function
      | GVar (vi, _, _) when vi.vghost && is_generated_ghost_name base vi.vname ->
        Some { watched_decl = decl; ghost_vi = vi }
      | _ -> None)
    file.globals

let rec fresh_global_name file base idx =
  let candidate =
    if idx = 0 then base else Format.sprintf "%s_%d" base idx
  in
  if global_name_exists file candidate then fresh_global_name file base (idx + 1)
  else candidate

(* Keep generated globals near the beginning of the file, before function
   declarations/definitions, so later annotations can refer to them normally. *)
let insert_global_before_code file global =
  let rec insert acc = function
    | [] -> List.rev_append acc [global]
    | ((GVar _ | GVarDecl _ | GFun _ | GFunDecl _) :: _) as tl ->
      List.rev_append acc (global :: tl)
    | hd :: tl -> insert (hd :: acc) tl
  in
  file.globals <- insert [] file.globals

let make_ghost_call_var file decl =
  match find_existing_ghost_var file decl with
  | Some var -> var
  | None ->
    let loc = Fileloc.unknown in
    let name = fresh_global_name file (ghost_var_name decl) 0 in
    let init = { init = Some (CInit (Cil.makeZeroInit ~loc Cil_const.intType)) } in
    let vi = Cil.makeGlobalVar ~ghost:true ~loc name Cil_const.intType in
    vi.vdefined <- true;
    (* Update both the visible AST and Frama-C's global variable table; plugins
       that query Globals.Vars should see the generated ghost as a normal global. *)
    Globals.Vars.add vi init;
    insert_global_before_code file (GVar (vi, init, loc));
    Ast.mark_as_grown ();
    { watched_decl = decl; ghost_vi = vi }

(* Keep call-site matching deliberately simple: only direct calls to named
   functions are relevant for these first-order call-order constraints. CIL
   uses Local_init for declarations initialized by a function call, e.g.
   "int value = sample();", so handle that form alongside plain Call. *)
let direct_call_varinfo = function
  | { skind = Instr (Call (_, Var vi, _, loc)); _ } -> Some (vi, loc)
  | { skind = Instr (Local_init (_, ConsInit (vi, _, _), loc)); _ } ->
    Some (vi, loc)
  | _ -> None

let is_defined_function vi =
  try Kernel_function.is_definition (Globals.Functions.get vi)
  with Not_found -> false

(* Find direct and mutual recursion from Frama-C's call graph, without
   inlining any function bodies. Disable its function-pointer approximation:
   call-order checking reports indirect calls separately. *)
let recursive_function_names () =
  Dynamic.Parameter.Bool.set "-cg-function-pointers" false;
  let graph = Callgraph.Cg.get () in
  FunctionComponents.scc_list graph
  |> List.filter (function
       | [] -> false
       | [kf] -> Callgraph.Cg.G.mem_edge graph kf kf
       | _ :: _ :: _ -> true)
  |> List.concat
  |> List.map Kernel_function.get_name
  |> List.sort_uniq String.compare

(* Static globals are visible to another module only when their address escapes.
   Include both AddrOf and StartOf, since arrays decay to pointers. *)
let address_taken_globals file =
  let vars = ref VarSet.empty in
  let visitor = object
    inherit Visitor.frama_c_inplace
    method! vexpr expr =
      (match expr.enode with
      | AddrOf (Var vi, _) | StartOf (Var vi, _) when vi.vglob ->
        vars := VarSet.add vi !vars
      | _ -> ());
      Cil.DoChildren
  end in
  Visitor.visitFramacFileSameGlobals visitor file;
  !vars

(* WP may use user assertions, contracts, loop invariants, and axioms as
   hypotheses. Remove them from the private call-order proof project by default
   so they cannot hide a call-order violation. *)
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
      |> List.iter (fun (emitter, x) ->
           Annotations.remove_complete emitter kf x);
      collect Annotations.fold_disjoint
      |> List.iter (fun (emitter, x) ->
           Annotations.remove_disjoint emitter kf x);
      collect Annotations.fold_decreases
      |> List.iter (fun (emitter, _) ->
           Annotations.remove_decreases emitter kf);
      collect Annotations.fold_terminates
      |> List.iter (fun (emitter, _) ->
           Annotations.remove_terminates emitter kf);
      collect Annotations.fold_behaviors_by_emitter
      |> List.iter (fun (emitter, behavior) ->
           Annotations.remove_behavior ~force:true emitter kf behavior));
  Annotations.fold_global
    (fun emitter annot acc -> (emitter, annot) :: acc)
    []
  |> List.iter (fun (emitter, annot) ->
       Annotations.remove_global emitter annot)

let ghost_assignment_stmt ~loc ghost_vi =
  Cil.mkStmtOneInstr
    ~ghost:true
    (Set ((Var ghost_vi, NoOffset), Cil.one ~loc, loc))

let assertion_name lhs rhs =
  "nfr_call_order_" ^ lhs.ispec_fname ^ "_before_" ^ rhs.ispec_fname

let loop_invariant_name = "nfr_call_order_loop"

let preservation_behavior_name =
  "nfr_call_order_preserves_ghosts"

let havoc_state_name =
  "__nfr_havoc_state"

let external_effects_name =
  "__nfr_external_effects"

let rec generated_predicate = function
  | Property.IPCodeAnnot
      { ica_ca =
          { annot_content =
              ( AAssert (_, { tp_statement = pred; _ })
              | AInvariant (_, _, { tp_statement = pred; _ }) );
            _ };
        _ } ->
    if
      List.exists
        (string_starts_with ~prefix:"nfr_call_order_")
        pred.pred_name
    then Some (pred.pred_name, pred.pred_loc)
    else None
  | Property.IPPropertyInstance { ii_ip; _ } ->
    generated_predicate ii_ip
  | _ -> None

let ghost_var_called_predicate ~loc lhs rhs ghost_vi =
  let ghost_term = Cil.cvar_to_term ~loc ghost_vi in
  let one = Logic_const.tinteger ~loc 1 in
  Logic_const.prel
    ~loc
    ~names:[assertion_name lhs rhs]
    (Req, ghost_term, one)

let flag_is_set ~loc flag_term =
  Logic_const.prel ~loc (Req, flag_term, Logic_const.tinteger ~loc 1)

(* Called flags are monotone. Make that fact explicit at loop heads, where WP
   otherwise forgets the relationship between the flag on entry and later
   iterations. *)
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

(* External callees are specified only by declarations in the module under
   verification. To reason across such calls, WP needs a frame condition for
   the generated ghost flags: unless VernFR itself sets a flag after an lhs
   call, ordinary calls must preserve the whole generated call-order state. *)
let ghost_var_preserved_predicate ~loc ghost_vi =
  let current = Cil.cvar_to_term ~loc ghost_vi in
  let old = Logic_const.told ~loc current in
  Logic_const.prel
    ~loc
    ~names:["nfr_preserve_" ^ ghost_vi.vname]
    (Req, current, old)

let harness_name entry_name =
  Format.sprintf "__nfr_call_order_harness_%s" entry_name

class externalCallOrderChecker ispec = object (self)
  inherit genericNFRChecker ispec

  method name = "externalCallOrderChecker"

  val mutable resolved_constraints: resolved_order_constraint list = []
  val mutable entry_schedule: entry_schedule option = None
  val mutable ghost_vars: ghost_call_var StringMap.t = StringMap.empty
  val mutable external_effects: varinfo option = None
  val mutable generated_havoc_functions: VarSet.t = VarSet.empty
  val mutable generated_harnesses: fundec list = []
  val mutable recursive_functions_found = false

  method resolved_constraints = resolved_constraints
  method entry_schedule = entry_schedule
  method ghost_vars = ghost_vars
  method generated_harnesses = generated_harnesses

  method private resolve_order_constraint = function
    | CalledBefore (lhs, rhs) ->
      {
        lhs_decl = lhs;
        rhs_decl = rhs;
        lhs_vi = self#vi_from_ispec_decl lhs;
        rhs_vi = self#vi_from_ispec_decl rhs;
      }

  method private log_resolved_constraints constraints =
    List.iter
      (fun c ->
        Options.Self.debug ~level:3
          "Resolved external call-order constraint %a < %a"
          Printer.pp_varinfo c.lhs_vi
          Printer.pp_varinfo c.rhs_vi)
      constraints

  method private create_ghost_vars file constraints =
    let lhs_decls =
      List.fold_left
        (fun acc constraint_ ->
          StringMap.add constraint_.lhs_decl.ispec_fname constraint_.lhs_decl acc)
        StringMap.empty
        constraints
    in
    StringMap.map (make_ghost_call_var file) lhs_decls

  method private ghost_vis =
    StringMap.bindings ghost_vars
    |> List.map (fun (_, ghost_var) -> ghost_var.ghost_vi)

  method private log_ghost_vars vars =
    StringMap.iter
      (fun lhs_name var ->
        Options.Self.debug ~level:3
          "Generated ghost call variable %a for %s"
          Printer.pp_varinfo var.ghost_vi
          lhs_name)
      vars

  method private add_preservation_contracts constraints vars =
    (* Add one generated behavior to every function that appears on either side
       of a call-order constraint. The behavior says that all generated ghost
       flags are unchanged by the call. This is intentionally conservative:
       even lhs functions preserve the flags during the call itself; the
       instrumentation marks the lhs as seen in a separate ghost assignment
       immediately after the call site. *)
    let ghost_vis =
      StringMap.bindings vars |> List.map (fun (_, var) -> var.ghost_vi)
    in
    (* De-duplicate callees by current C name, since a function may appear in
       several constraints. *)
    let add_callee acc constraint_ =
      acc
      |> StringMap.add constraint_.lhs_vi.vname constraint_.lhs_vi
      |> StringMap.add constraint_.rhs_vi.vname constraint_.rhs_vi
    in
    let callees = List.fold_left add_callee StringMap.empty constraints in
    let add_contract _callee_name callee_vi =
      try
        let kf = Globals.Functions.get callee_vi in
        (* Defined functions are inlined into the harnesses, so their bodies
           prove ghost-state preservation directly. Only opaque declarations
           need a contract for WP to reason across the call. *)
        if not (Kernel_function.is_definition kf) then begin
          let loc = callee_vi.vdecl in
          let post_cond =
            List.map
              (fun ghost_vi ->
                Normal,
                Logic_const.new_predicate
                  (ghost_var_preserved_predicate ~loc ghost_vi))
              ghost_vis
          in
          let behavior =
            Cil.mk_behavior
              ~name:preservation_behavior_name
              ~post_cond
              ()
          in
          (* Register through Annotations rather than mutating the funspec only:
             this keeps Frama-C's annotation/property tables consistent, and also
             makes the generated contract show up in the proof-project printer. *)
          Annotations.add_behaviors call_order_emitter kf [behavior]
        end
      with Not_found ->
        Options.Self.debug ~level:3
          "Skipping ghost-preservation contract for unregistered callee %a"
          Printer.pp_varinfo callee_vi
    in
    if ghost_vis <> [] then
      StringMap.iter add_contract callees

  method private mutable_globals file =
    (* Reset static globals too: different entry points in this module may
       otherwise communicate through their shared private state. *)
    List.filter_map
      (function
        | (GVar (vi, _, _) | GVarDecl (vi, _))
          when not (vi.vghost || Ast_types.is_const vi.vtype) -> Some vi
        | _ -> None)
      file.globals
    |> List.sort_uniq Cil_datatype.Varinfo.compare

  method private havoc_assigns loc vars =
    List.map
      (fun vi ->
        let term = Cil.cvar_to_term ~loc vi in
        Logic_const.new_identified_term term, FromAny)
      vars

  method private make_havoc_function file base_name vars =
    let loc = Fileloc.unknown in
    let name = fresh_global_name file base_name 0 in
    let typ = Cil_const.(mk_tfun voidType (Some []) false) in
    let vi = Cil.makeGlobalVar ~loc name typ in
    vi.vdefined <- false;
    let behavior =
      Cil.mk_behavior
        ~assigns:(Writes (self#havoc_assigns loc vars))
        ()
    in
    let spec =
      { (Cil.empty_funspec ()) with spec_behavior = [behavior] }
    in
    (* This declaration has no body on purpose: WP uses its assigns clause as a
       precise frame and forgets the listed globals at each call. *)
    Globals.Functions.add (Declaration (spec, vi, Some [], loc));
    insert_global_before_code file (GFunDecl (Cil.empty_funspec (), vi, loc));
    Ast.mark_as_grown ();
    generated_havoc_functions <- VarSet.add vi generated_havoc_functions;
    vi

  method private harness_call_stmt harness loc decl =
    let callee_vi = self#vi_from_ispec_decl decl in
    let callee_kf = Globals.Functions.get callee_vi in
    let callee = Kernel_function.get_definition callee_kf in
    (* Use uninitialized locals as arbitrary values for the entry parameters.
       Strip top-level const so they can be represented as ordinary locals. *)
    let args =
      callee.sformals
      |> List.filter (fun formal -> not formal.vghost)
      |> List.mapi (fun index formal ->
           let name =
             Format.sprintf "__nfr_%s_arg_%d" decl.ispec_fname index
           in
           let typ = Ast_types.remove_attributes ["const"] formal.vtype in
           Cil.evar
             ~loc
             (Cil.makeLocalVar harness ~scope:harness.sbody name typ))
    in
    Cil.mkStmtOneInstr (Call (None, Var callee_vi, args, loc))

  method private havoc_call_stmt loc havoc_vi =
    Cil.mkStmtOneInstr (Call (None, Var havoc_vi, [], loc))

  method private harness_body_stmts harness loc havoc_vi schedule =
    (* Forget ordinary global state before the first entry as well as between
       entries. The module may have been called before the sequence represented
       by this harness; there is no need to havoc after the final entry. *)
    let rec aux = function
      | [] -> []
      | [decl] -> [self#harness_call_stmt harness loc decl]
      | decl :: rest ->
        self#harness_call_stmt harness loc decl ::
        self#havoc_call_stmt loc havoc_vi ::
        aux rest
    in
    match schedule with
    | [] -> []
    | _ -> self#havoc_call_stmt loc havoc_vi :: aux schedule

  method private make_harness_function file havoc_vi schedule =
    let loc = Fileloc.unknown in
    let entry = List.hd (List.rev schedule) in
    let name = fresh_global_name file (harness_name entry.ispec_fname) 0 in
    let fundec = Cil.emptyFunction name in
    fundec.svar.vdefined <- true;
    let return_stmt = Cil.mkStmt (Return (None, loc)) in
    fundec.sbody <- Cil.mkBlock [];
    fundec.sbody.bstmts <-
      self#harness_body_stmts fundec loc havoc_vi schedule @ [return_stmt];
    Cfg.clearCFGinfo ~clear_id:false fundec;
    Cfg.prepareCFG fundec;
    Globals.Functions.add (Definition (fundec, loc));
    file.globals <- file.globals @ [GFun (fundec, loc)];
    Ast.mark_as_grown ();
    fundec

  method private generate_harnesses file = function
    | EntryOrderCycle _ -> []
    | EntrySchedules schedules ->
      let entries =
        schedules
        |> List.concat
        |> List.sort_uniq
          (fun d1 d2 -> String.compare d1.ispec_fname d2.ispec_fname)
      in
      let has_definition decl =
        is_defined_function (self#vi_from_ispec_decl decl)
      in
      let missing = List.filter (fun decl -> not (has_definition decl)) entries in
      List.iter
        (fun decl ->
          self#print_error
            (Format.asprintf
              "Entry point %s is not defined, so its external call order cannot be verified"
              decl.ispec_fname))
        missing;
      (* Keep checking the defined entries, but make the missing entry points
         explicit above: omitting them means these harnesses are only partial. *)
      let schedules =
        List.filter_map
          (fun schedule ->
            let entry = List.hd (List.rev schedule) in
            if not (has_definition entry) then None
            else Some (List.filter has_definition schedule))
          schedules
      in
      match schedules with
      | [] -> []
      | _ ->
        let havoc_vi =
          self#make_havoc_function
            file
            havoc_state_name
            (self#mutable_globals file)
        in
        let harnesses =
          List.map (self#make_harness_function file havoc_vi) schedules
        in
        (match harnesses with
        | [] -> ()
        | first_harness :: _ ->
          (* MainFunction is projectified. Since call-order checking runs inside
             the copied proof project, this changes the proof project entry
             point without changing the user's main project. *)
          Globals.set_entry_point first_harness.svar.vname false);
        harnesses

  method private inline_defined_functions_for_wp () =
    (* A call-order check inside a helper must be proved in the context of the
       harness that reaches it. WP otherwise reasons about the helper through
       its contract, which loses the call-order ghost state established by its
       caller. Inline every defined function so those checks stay on the
       harness execution path. *)
    let is_harness vi =
      List.exists
        (fun harness -> Cil_datatype.Varinfo.equal harness.svar vi)
        generated_harnesses
    in
    (* Updating InlineCalls triggers Frama-C's inlining transformation.
       Collect the set first and update it once so recursive calls are not
       expanded again by a separate inlining pass for each function. *)
    Globals.Functions.fold
      (fun kf functions ->
        if Kernel_function.is_definition kf
          && not (is_harness (Kernel_function.get_vi kf))
        then Cil_datatype.Kf.Set.add kf functions
        else functions)
      Cil_datatype.Kf.Set.empty
    |> Inline.InlineCalls.set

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
        | Call (_, Var vi, _, loc)
        | Local_init (_, ConsInit (vi, _, _), loc)
          when is_defined_function vi ->
          report loc
            (Format.asprintf
              "Call-order checking does not support recursive or variadic function %s"
              vi.vname)
        | _ -> ());
        Cil.SkipChildren
    end in
    List.iter
      (fun harness ->
        ignore
          (Visitor.visitFramacFunction
            (visitor :> Visitor.frama_c_visitor)
            harness))
      generated_harnesses

  method private report_skipped_harnesses goals =
    let analyzed harness =
      let found = ref false in
      Bag.iter
        (fun goal ->
          match Property.get_kf (Wp.Wpo.get_property goal) with
          | Some kf when
              Cil_datatype.Varinfo.equal
                (Kernel_function.get_vi kf)
                harness.svar ->
            found := true
          | _ -> ())
        goals;
      !found
    in
    List.iter
      (fun harness ->
        if not (analyzed harness) then
          self#print_error
            (Format.asprintf
              "WP could not analyze %s, so its external call order was not verified"
              harness.svar.vname))
      generated_harnesses

  method private report_wp_results goals =
    (* A check can have one WP goal per generated harness. Aggregate those
       goals by predicate and source location, and report the call site once. *)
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
    let is_invariant ((names, _), _) =
      predicate_has_name loop_invariant_name names
    in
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
            (fun constraint_ ->
              let expected =
                assertion_name constraint_.lhs_decl constraint_.rhs_decl
              in
              if predicate_has_name expected names then
                self#print_error ~loc
                  (Format.asprintf
                    "Call-order constraint %s < %s was not proved"
                    constraint_.lhs_decl.ispec_fname
                    constraint_.rhs_decl.ispec_fname))
            resolved_constraints)
      checks;
    let proved = List.length (List.filter snd checks) in
    let total = List.length checks in
    let summary =
      Format.asprintf "Call-order WP proved %d/%d call-order check(s)" proved total
    in
    if List.for_all snd results then Options.Self.result "%s" summary
    else self#print_error summary

  method private run_wp_on_harnesses log_file =
    match generated_harnesses with
    | [] ->
      Options.Self.warning
        "No call-order harness was generated; skipping internal WP run"
    | harnesses ->
      self#inline_defined_functions_for_wp ();
      self#report_unsupported_calls ();
      let harness_kfs =
        List.fold_left
          (fun acc harness ->
            try
              Cil_datatype.Kf.Set.add (Globals.Functions.get harness.svar) acc
            with Not_found ->
              Options.Self.warning
                "Cannot select unknown call-order harness %a for WP"
                Printer.pp_varinfo harness.svar;
              acc)
          Cil_datatype.Kf.Set.empty
          harnesses
      in
      if not (Cil_datatype.Kf.Set.is_empty harness_kfs) then begin
        let fct = Wp.Wp_parameters.Fct_list harness_kfs in
        let generator = Wp.Generator.create () in
        let model = generator#model in
        let bhv = [] in
        let prop = [] in
        Options.Self.feedback
          "Running WP internally on %d generated call-order harness(es); WP output is logged to %s"
          (Cil_datatype.Kf.Set.cardinal harness_kfs)
          log_file;
        let all_goals, goals =
          (* WP and the kernel may emit quite a bit of progress/spec-generation
             output while building and proving the harness VCs. Keep that noise
             in VernFR's log file; after the run, report only the structured
             call-order result through VernFR diagnostics. *)
          Utils.exec_with_redirected_stdout
            ~announce:false
            log_file
            (fun () ->
              Ast.compute ();
              Wp.WpTarget.compute model ~fct ~bhv ~prop ();
              let all_goals = generator#compute_main ~fct ~bhv ~prop () in
              let goals =
                Bag.filter
                  (fun goal ->
                    generated_predicate (Wp.Wpo.get_property goal) <> None)
                  all_goals
              in
              Wp.Register.do_wp_proofs goals;
              all_goals, goals)
        in
        self#report_skipped_harnesses all_goals;
        self#report_wp_results goals
      end

  method private ghost_var_for_lhs lhs_decl =
    Option.map
      (fun var -> var.ghost_vi)
      (StringMap.find_opt lhs_decl.ispec_fname ghost_vars)

  method private constraints_with_rhs callee_vi =
    List.filter
      (fun constraint_ -> Utils.viEq callee_vi constraint_.rhs_vi)
      resolved_constraints

  method private add_code_annot stmt annot =
    Annotations.add_code_annot
      call_order_emitter
      ?kf:self#current_kf
      stmt
      annot

  method private ghost_var_for_lhs_call callee_vi =
    List.find_map
      (fun constraint_ ->
        if Utils.viEq callee_vi constraint_.lhs_vi then
          self#ghost_var_for_lhs constraint_.lhs_decl
        else None)
      resolved_constraints

  method private add_call_order_checks stmt callee_vi loc =
    if not (Annotations.has_code_annot ~emitter:call_order_emitter stmt) then
      List.iter
        (fun constraint_ ->
          match self#ghost_var_for_lhs constraint_.lhs_decl with
          | None -> ()
          | Some ghost_vi ->
            let pred =
              ghost_var_called_predicate
                ~loc
                constraint_.lhs_decl
                constraint_.rhs_decl
                ghost_vi
            in
            let annot =
              (* A failed check must not become an assumption after this call,
                 or later call-order violations could be hidden. *)
              Logic_const.new_code_annotation
                (AAssert
                  ([], Logic_const.toplevel_predicate ~kind:Check pred))
            in
            self#add_code_annot stmt annot)
        (self#constraints_with_rhs callee_vi)

  method private is_generated_ghost_assignment_to ghost_vi stmt =
    match stmt.skind with
    | Instr (Set ((Var vi, NoOffset), _, _)) ->
      stmt.ghost && Cil_datatype.Varinfo.equal vi ghost_vi
    | _ -> false

  method private instrument_stmt stmt =
    match direct_call_varinfo stmt with
    | None -> None
    | Some (callee_vi, loc) ->
      self#add_call_order_checks stmt callee_vi loc;
      let call_stmts =
        match external_effects with
        | Some havoc_vi
          when not stmt.ghost
            && not (VarSet.mem callee_vi generated_havoc_functions)
            && not (is_defined_function callee_vi) ->
          (* Keep labels and gotos on the havoc call, so control flow cannot
             jump directly to the external call and skip its environment
             effects. The copied statement retains the original call result. *)
          let original_call = Cil.mkStmt ~valid_sid:true stmt.skind in
          stmt.skind <- Instr (Call (None, Var havoc_vi, [], loc));
          [stmt; original_call]
        | _ -> [stmt]
      in
      let marker =
        Option.map
          (fun ghost_vi -> ghost_vi, ghost_assignment_stmt ~loc ghost_vi)
          (self#ghost_var_for_lhs_call callee_vi)
      in
      Some (call_stmts, marker)

  method private instrument_block_stmts stmts =
    (* Assertions are attached to the call statement itself, which Frama-C
       prints immediately before the statement. The lhs marker is a ghost
       statement inserted after the call, with a small idempotence check for
       repeated runs through -then. *)
    let rec aux acc = function
      | [] -> List.rev acc
      | stmt :: rest ->
        match self#instrument_stmt stmt, rest with
        | Some (call_stmts, Some (ghost_vi, _)), next :: rest'
          when self#is_generated_ghost_assignment_to ghost_vi next ->
          aux (List.rev_append call_stmts acc) (next :: rest')
        | Some (call_stmts, Some (_, ghost_stmt)), _ ->
          aux (ghost_stmt :: List.rev_append call_stmts acc) rest
        | Some (call_stmts, None), _ ->
          aux (List.rev_append call_stmts acc) rest
        | None, _ ->
          aux (stmt :: acc) rest
    in
    aux [] stmts

  method private log_entry_schedule = function
    | EntrySchedules [schedule] ->
      Options.Self.debug ~level:3
        "Computed call-order harness schedule: %s"
        (String.concat " < " (List.map (fun d -> d.ispec_fname) schedule))
    | EntrySchedules schedules ->
      Options.Self.debug ~level:3
        "Computed %d call-order harness schedules, one per entry point"
        (List.length schedules)
    | EntryOrderCycle cyclic ->
      self#print_error
        (Format.asprintf
          "The entry_order specification contains a cycle involving: %s"
          (String.concat ", " (List.map (fun d -> d.ispec_fname) cyclic)))

  method private run_in_current_project keep_user_annotations =
    (* This method assumes Project.current () is already the private call-order
       proof project. Inside that sandbox the checker can use the same in-place
       visitor style as the rest of VernFR without polluting the user's main
       Frama-C project. *)
    Options.Self.feedback "Running %s" self#name;
    resolved_constraints <- [];
    entry_schedule <- None;
    ghost_vars <- StringMap.empty;
    external_effects <- None;
    generated_havoc_functions <- VarSet.empty;
    generated_harnesses <- [];
    recursive_functions_found <- false;
    cil_file <- Some (Ast.get ());
    let recursive_functions = recursive_function_names () in
    if recursive_functions <> [] then begin
      recursive_functions_found <- true;
      Options.Self.error
        "Call-order checking does not support recursive functions: %s"
        (String.concat ", " recursive_functions)
    end else begin
      if keep_user_annotations then
        Options.Self.feedback
          "WARNING: Keeping user ACSL annotations in call-order proofs may be unsound; WP may use them as hypotheses";
      if not keep_user_annotations then remove_user_annotations ();
      if Option.is_some ispec then begin
        self#make_entry_vis ();
        self#make_callable_vis ()
      end;
      Visitor.visitFramacFileSameGlobals
        (self :> Visitor.frama_c_inplace)
        (self#get_cil_file ())
    end

  method private print_generated_code () =
    Printer.pp_file Format.std_formatter (Ast.get ());
    Format.pp_print_flush Format.std_formatter ()

  method private refresh_cfg () =
    let file = Ast.get () in
    Cfg.clearFileCFG ~clear_id:false file;
    Cfg.computeFileCFG file

  method! run () =
    (* The call-order checker generates proof scaffolding: ghost globals,
       assertions, and eventually a harness. Keep that scaffolding in a copied
       project so the user's main project remains available for the rest of the
       VernFR checks and any later Frama-C analyses. *)
    (* Frama-C project copies reset projectified parameters to their defaults.
       Capture VernFR's and WP's relevant options while still in the user's
       project, then restore the WP limits in the proof project. *)
    let print_generated_code = Options.PrintCallOrder.get () in
    let prove_call_order = Options.ProveCallOrder.get () in
    let keep_user_annotations = Options.KeepCallOrderAnnotations.get () in
    let log_file = Options.NfrLogFile.get () in
    let timeout = Wp.Wp_parameters.Timeout.get () in
    let steps = Wp.Wp_parameters.Steps.get () in
    let procs = Wp.Wp_parameters.Procs.get () in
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
        self#run_in_current_project keep_user_annotations;
        if not recursive_functions_found then begin
          self#refresh_cfg ();
          if print_generated_code then
            self#print_generated_code ();
          if prove_call_order then self#run_wp_on_harnesses log_file
        end)
      ()

  method !vfile file =
    let spec = self#get_ispec () in
    (* Build the resolved model once, then continue visiting function bodies so
       block-level instrumentation can insert assertions and ghost assignments. *)
    let constraints =
      List.map self#resolve_order_constraint spec.extern_calls.call_order
    in
    let schedule = entry_schedule_of_ispec spec in
    let vars = self#create_ghost_vars file constraints in
    resolved_constraints <- constraints;
    entry_schedule <- Some schedule;
    ghost_vars <- vars;
    self#log_resolved_constraints constraints;
    self#log_ghost_vars vars;
    self#add_preservation_contracts constraints vars;
    let mutable_globals = self#mutable_globals file in
    let escaping_globals = address_taken_globals file in
    let externally_visible vi =
      not (Utils.vi_is_static vi) || VarSet.mem vi escaping_globals
    in
    (match List.filter externally_visible mutable_globals with
    | [] -> external_effects <- None
    | globals ->
      external_effects <-
        Some
          (self#make_havoc_function file external_effects_name globals));
    generated_harnesses <- self#generate_harnesses file schedule;
    self#log_entry_schedule schedule;
    Cil.DoChildren

  method !vblock _block =
    Cil.DoChildrenPost
      (fun block ->
        let original_stmts = block.bstmts in
        block.bstmts <- self#instrument_block_stmts block.bstmts;
        if List.length original_stmts <> List.length block.bstmts then
          Ast.mark_as_changed ();
        block)

  method! vstmt_aux stmt =
    (match stmt.skind with
    | UnspecifiedSequence seq ->
      (* CIL keeps calls from expressions such as "foo() + bar()" in an
         UnspecifiedSequence. Turn it into a block so the normal block
         instrumentation visits those calls in Frama-C's chosen order. *)
      stmt.skind <- Block (Cil.block_from_unspecified_sequence seq)
    | Loop (_, _, loc, _, _) ->
      List.iter
        (fun ghost_vi ->
          self#add_code_annot stmt (loop_invariant ~loc ghost_vi))
        self#ghost_vis
    | _ -> ());
    Cil.DoChildren
end
