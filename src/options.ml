let help_msg = "Plugin for varifying non-functional requirements"

module Self = Plugin.Register
  (struct
    let name = "VerNFR"
    let shortname = "nfr"
    let help = help_msg
  end)

module Enabled = Self.False
(struct
  let option_name = "-vernfr"
  let help = "when on (off by default), " ^ help_msg
end)


module NfrLogFile = Self.String
(struct
  let option_name = "-nfr-logfile"
  let default = Printf.sprintf "nfr-log.txt.%d" (Unix.getpid ())
  let arg_name = "log-file"
  let help = "Exact path for API output logs, e.g. from Eva and WP; the default path includes the process ID"
end)






module ISpecFile = Self.String
(struct
  let option_name = "-nfr-ispec"
  let default = ""
  let arg_name = "ispec-file"
  let help = "File path to interface file" 
end)


module CheckTypedefs = Self.False
(struct
  let option_name = "-nfr-typedefs"
  let help = "when on (off by default), emits a warning if a 'raw' type is used instead of a typedef, whenever a typedef exists" 
end)

module CheckStatic = Self.False
(struct
  let option_name = "-nfr-static-vars"
  let help = "when on (off by default), emits a warning if a global variable does not have static storage" 
end)

module CheckOnlyEntries = Self.False
(struct
  let option_name = "-nfr-only-entries"
  let help = "when on (off by default), emits a warning if function is declared that is not in the \
    list of entry-point functions in the specification. This option SHOULD ALWAYS be used in combination with the \
    frama-c kernel option '-keep-unused-functions all'" 
end)

module CheckCalls = Self.False
(struct
  let option_name = "-nfr-check-calls"
  let help = "when on (off by default), emits a warning if any external function \
    call is to a function not in the whitelist in the specification \
    (does not emit warnings for calls to local functions (with static storage))" 
end)

module CheckFunPtrs = Self.False
(struct
  let option_name = "-nfr-fun-ptrs"
  let help = "when on (off by default), emits a warning if any function call is a call \
    to a function pointer. Verification is at call sites." 
end)

module CheckNoACSL = Self.False
(struct
  let option_name = "-nfr-no-acsl"
  let help = "when on (off by default), emits a warning if there are any ACSL annotations. \
              Checks global annotations, function contracts, and statement annotations"
end)

module AllowedACSL = Self.String_set
(struct
  let option_name = "-nfr-acsl-allow"
  let arg_name = "c1,c2,..."
  let help = "comma-separated whitelist of ACSL annotation categories that -nfr-no-acsl \
              does not warn about (empty by default, i.e., all ACSL is reported). \
              Allowed categories: assert (assert and check), loop-invariant, loop-assigns, \
              loop-variant, lemma, predicate, logic-function, static-contracts \
              (function contracts on static functions with implementations). \
              Annotations with the admit modifier and recursive logic definitions \
              are always reported"
end)

module CheckNoDefs = Self.False
(struct
  let option_name = "-nfr-no-fun-defs"
  let help = "when on (off by default), emits a warning if any function is defined in an included h-file" 
end)

module ChecNoPtrArith = Self.False
(struct
  let option_name = "-nfr-ptr-arith"
  let help = "when on (off by default), emits a warning if any pointer arithmetic is detected" 
end)

module CheckProperInit = Self.False
(struct 
  let option_name = "-nfr-proper-init"
  let help = "when on (off by defualt), emits a warning if any global variable is used before being explicilty initialised"
end)


module CheckEntriesDeclared = Self.False 
(struct 
  let option_name = "-nfr-all-entries-declared"
  let help = "when on (off by defualt), emits a warning if not all entrypoints\
     in the ispec file are declared\
     (intended to be used for a header file)"
end)

module CheckEntriesDefined = Self.False 
(struct 
  let option_name = "-nfr-all-entries-defined"
  let help = "when on (off by defualt), emits a warning if not all entrypoints\
     in the ispec file are defined\
     (intended to be used for a C file)"
end)

module CheckPtrLiterals = Self.False 
(struct 
  let option_name = "-nfr-check-ptr-literals"
  let help = "when on (off by defualt), emits a warning if a pointer literal is detected \
    , which is defined as a cast from a int literal to a pointer"
end)

module CheckExternalCallOrder = Self.False 
(struct 
  let option_name = "-nfr-external-call-order"
  let help = "when on (off by defualt), if the external call order in the interface specification is not respected."
end)

module PrintCallOrder = Self.False
(struct
  let option_name = "-nfr-call-order-print"
  let help = "when on (off by default), prints the generated proof code for external call-order verification"
end)

module ProveCallOrder = Self.True
(struct
  let option_name = "-nfr-call-order-wp"
  let help = "when on (on by default), runs WP internally on generated external call-order harnesses"
end)

module KeepCallOrderAnnotations = Self.False
(struct
  let option_name = "-nfr-call-order-keep-annotations"
  let help = "when on (off by default), keeps user ACSL annotations as hypotheses in external call-order proofs; this may make results unsound"
end)


module CheckAll = Self.False
(struct
  let option_name = "-nfr-all"
  let help = "when on (off by default), runs all nfr checks by vernfr" 
end)
