open GenericNFRChecker
open Cil_types
open Utils

let allowedACSLCategories =
  [ "assert"; "loop-invariant"; "loop-assigns"; "loop-variant";
    "lemma"; "predicate"; "logic-function"; "static-contracts" ]

let static_contracts_category = "static-contracts"

(* ACSL does not require recursive definitions to be well-founded, and WP
   uses the defining equation without proof, i.e., a recursive definition is
   as strong as an axiom (ACSL manual, section on recursive logic
   definitions). The kernel rejects references to logic functions and
   predicates that are not yet declared, so there is no mutual recursion, and
   looking for the defined symbol in its own body is sufficient. Inductive
   predicates are not considered here: they are always recursive, and the
   kernel only accepts them if the recursive occurrences are positive. *)
let is_recursive_definition li =
  let found = ref false in
  let visitor = object
    inherit Visitor.frama_c_inplace

    method! vlogic_info_use li' =
      if Cil_datatype.Logic_info.equal li li' then found := true;
      Cil.DoChildren

    method! vlogic_var_use lv =
      if Cil_datatype.Logic_var.equal li.l_var_info lv then found := true;
      Cil.DoChildren
  end in
  (match li.l_body with
   | LBterm t -> ignore (Visitor.visitFramacTerm visitor t)
   | LBpred p -> ignore (Visitor.visitFramacPredicate visitor p)
   | LBnone | LBreads _ | LBinductive _ -> ());
  !found

class noACSLChecker ispec = object (self)
  inherit genericNFRChecker ispec as super

  method name = "noACSLChecker"

  method noACSLInFunspec s =
      List.is_empty s.spec_behavior &&
      Option.is_none s.spec_variant &&
      Option.is_none s.spec_terminates &&
      List.is_empty s.spec_complete_behaviors &&
      List.is_empty s.spec_disjoint_behaviors

  (* Clauses with the admit modifier are assumptions, which WP does not
     prove. Only requires clauses and postconditions can have it. *)
  method private hasAdmitClause spec =
    let is_admit ip = ip.ip_content.tp_kind = Admit in
    List.exists
      (fun b ->
        List.exists is_admit b.b_requires ||
        List.exists (fun (_, ip) -> is_admit ip) b.b_post_cond)
      spec.spec_behavior

  method private staticContractAllowedForCurrentFunction =
    Options.AllowedACSL.mem static_contracts_category &&
    match self#current_kf with
    | Some kf ->
        let vi = Kernel_function.get_vi kf in
        vi_is_static vi && Kernel_function.is_definition kf
    | None -> false

  method private funspecWarningMessage name =
    match self#current_kf with
    | Some kf when Options.AllowedACSL.mem static_contracts_category ->
        let vi = Kernel_function.get_vi kf in
        if vi_is_static vi && not (Kernel_function.is_definition kf) then
          Format.asprintf
            "Found ACSL function contract for static function %s without implementation"
            name
        else
          Format.asprintf "Found ACSL function contract for %s" name
    | _ -> Format.asprintf "Found ACSL function contract for %s" name

  (** global annotations, we allow lemmas, and non-recursive functions and
      predicates *)
  method globalAnnotationCategory ga =
    match ga with
    | Dlemma (_, _, _, tp, _, _) when tp.tp_kind <> Admit -> Some "lemma"
    | Dfun_or_pred (li, _) when is_recursive_definition li -> None
    | Dfun_or_pred ({ l_type = None; _ }, _) -> Some "predicate"
    | Dfun_or_pred _ -> Some "logic-function"
    | _ -> None

  method isAllowedGlobalAnnotation ga =
    match self#globalAnnotationCategory ga with
    | Some c -> Options.AllowedACSL.mem c
    | None ->
        match ga with
        | Daxiomatic (_, l, _, _)
        | Dmodule (_, l, _, _, _) ->
            List.for_all self#isAllowedGlobalAnnotation l
        | _ -> false

  method! vglob_aux g = match g with
    | GAnnot (ga, loc) when not (self#isAllowedGlobalAnnotation ga) ->
        self#print_error ~loc:loc
          (Format.asprintf "Found global ACSL annotation %a" Printer.pp_global_annotation ga);
        Cil.SkipChildren
    | GAnnot _ -> Cil.SkipChildren
    | _ -> Cil.DoChildren

  method! vvdec vi =
    if vi.vghost then
      self#print_error ~loc:vi.vdecl
        (Format.asprintf "Found ghost declaration %a" Printer.pp_varinfo vi);
    Cil.DoChildren

  method! vstmt_aux stmt =
    if stmt.ghost then
      self#print_error ~loc:(Cil_datatype.Stmt.loc stmt)
        "Found ghost statement";
    Cil.DoChildren

  method! vspec spec =
    if not (self#noACSLInFunspec spec) then begin
      let name =
        match self#current_kf with
        | Some kf -> Kernel_function.get_name kf
        | None -> "<unknown>"
      in
      if not self#staticContractAllowedForCurrentFunction then
        self#print_error (self#funspecWarningMessage name)
      else if self#hasAdmitClause spec then
        self#print_error
          (Format.asprintf
            "Found ACSL function contract with admit clause for %s" name)
    end;
    Cil.SkipChildren

  (* Whitelist categories for statement annotations (-nfr-acsl-allow). Only
     annotations that WP must prove before using them (obligations) can be
     whitelisted; annotations with the admit modifier are assumptions and
     are never allowed. *)
  method statementAnnotationCategory ca =
    let not_admit tp = tp.tp_kind <> Admit in
    match ca.annot_content with
    | AAssert (_, tp) when not_admit tp -> Some "assert"
    | AInvariant (_, true, tp) when not_admit tp -> Some "loop-invariant"
    | AAssigns _ -> Some "loop-assigns"
    | AVariant _ -> Some "loop-variant"
    | _ -> None

  method isAllowed ca =
    match self#statementAnnotationCategory ca with
    | Some c -> Options.AllowedACSL.mem c
    | None -> false

  method! run () =
    let unknown =
      Options.AllowedACSL.fold
        (fun c acc -> if List.mem c allowedACSLCategories then acc else c :: acc)
        []
    in
    if unknown <> [] then
      Options.Self.abort "unknown ACSL categories for -nfr-acsl-allow: %s (known: %s)"
        (String.concat ", " (List.rev unknown))
        (String.concat ", " allowedACSLCategories);
    super#run ()

  method! vcode_annot ca =
    if self#isAllowed ca then Cil.SkipChildren else
    let loc =
      Option.value ~default:Fileloc.unknown
        (Cil_datatype.Code_annotation.loc ca)
    in
    let description =
      match self#current_stmt with
      | Some { skind = Loop _; _ } -> "loop ACSL annotation"
      | _ -> "statement ACSL annotation"
    in
    self#print_error ~loc
      (Format.asprintf "Found %s %a" description Printer.pp_code_annotation ca);
    Cil.SkipChildren

  end
