# External Call-Order Checks

VerNFR implements `external_call_order` checking for interface specifications.
The check is enabled with `-nfr-external-call-order`, and it is also run by
`-nfr-all`.

The checker verifies call-order constraints of the form:

```c
external_call_order: { foo < bar }
```

Verification is performed under the `entry_order` constraints from the same
interface specification. VerNFR generates one harness for each entry point,
including the entry's required predecessors.

This means that the first observable call to `bar` must not happen before
`foo` has been called. It does not mean that every `foo` call must precede
every `bar` call. Once `foo` has happened, later calls may appear in either
order.

## Algorithm

The checker turns each external call-order rule into ordinary ACSL proof
obligations over generated ghost state.

For each rule `lhs < rhs`, the checker creates a ghost flag:

```c
/*@ ghost int __nfr_lhs_called = 0; */
```

In the simple rule `foo < bar`, the generated flag is:

```c
/*@ ghost int __nfr_foo_called = 0; */
```

The checker then instruments direct calls:

1. After every direct call to the left-hand function, it sets the flag.

   ```c
   foo();
   /*@ ghost __nfr_foo_called = 1; */
   ```

2. Before every direct call to the right-hand function, it checks that the flag
   has already been set.

   ```c
   /*@ check
         vernfr_call_order: nfr_call_order_foo_before_bar:
           __nfr_foo_called == 1;
   */
   bar();
   ```

3. It inlines defined functions, so calls in helpers are checked in the
   harness context. Opaque external function declarations get preservation
   contracts so WP can assume those calls do not change generated ghost flags.

4. It computes one schedule per entry point. Each schedule contains that
   entry's transitive predecessors, followed by the entry itself.

5. Each harness calls the entries in its schedule, with a generated havoc
   function before every entry. This forgets mutable global state, including
   static globals, between calls while preserving generated call-order ghost
   state. Calls to opaque external functions are preceded by havoc for globals
   that other modules can access.

6. Loop invariants state that a called flag set on loop entry remains set.
   Entry-point parameters are supplied as arbitrary harness locals. WP is run
   on the generated harnesses, and VerNFR reports only generated call-order
   checks and loop invariants. Checks reached by multiple harnesses are
   reported once per source location and fail if any harness cannot prove them.

The generated code is kept in a private Frama-C project, so it does not pollute
the user's main project. The `-nfr-call-order-print` option prints that private
proof program for debugging and tests. The internal WP run uses
`-nfr-logfile`, `-wp-timeout`, `-wp-steps`, and `-wp-par` from the command line.

## User ACSL Annotations

By default, the call-order proof removes user ACSL annotations from its private
project. WP can use assertions, function contracts, loop invariants, and axioms
as hypotheses; an unproved or admitted annotation could otherwise hide a
call-order violation. The user's main Frama-C project is not changed.

Pass `-nfr-call-order-keep-annotations` to keep user annotations in the
call-order proof. **This opt-in may make the result unsound:** WP may use
unproved or admitted annotations as hypotheses, which can make an invalid
call-order check appear proven. The plugin prints a feedback warning when this
option is enabled.

## Simple Example

The test specification `tests/call_order/simple_call_order.is` declares two
entry points and one external call-order rule:

```c
module m1 {
  entry_functions: {
    void f_init(void), void f_main(void)
  }
  entry_order: { f_init < f_main }
  external_calls: {
    extern_defs.h: {
      void foo(void), void bar(void)
    }
  }
  external_call_order: { foo < bar }
}
```

The harness for `f_main` calls its required predecessor `f_init()` and then
`f_main()`. Before each call, it forgets the values of mutable globals:

```c
void __nfr_call_order_harness_f_main(void)
{
  __nfr_havoc_state();
  f_init();
  __nfr_havoc_state();
  f_main();
}
```

### Passing Case

`tests/call_order/simple_call_order_good.c` calls `foo()` before the first
`bar()`:

```c
void f_init(void) {
  foo();
  bar();
}

void f_main(void) {
  bar();
  foo();
}
```

The first `bar()` in `f_init()` is safe because `foo()` has just set
`__nfr_foo_called` to `1`. The later `bar()` in `f_main()` is also safe because
the generated havoc step preserves the ghost flag. The later `foo()` does not
matter: the property is about whether `bar` can happen before the first `foo`,
not about sorting all future calls.

### Failing Case

`tests/call_order/simple_call_order_bad.c` calls `bar()` in `f_init()` before
any call to `foo()`:

```c
void f_init(void) {
  bar();
}

void f_main(void) {
  foo();
}
```

The generated check before `bar()` requires `__nfr_foo_called == 1`, but the
flag has not been set at that point in the harness. WP therefore cannot prove
the check, and VerNFR reports:

```text
Call-order constraint foo < bar was not proved (at simple_call_order_bad.c:13)
```

## Entry-Order Schedules

The checker treats `entry_order` as a partial order and generates one harness
per entry point. A harness includes the entry's transitive predecessors in a
topological order, then calls the entry itself. When `entry_order` leaves
predecessors unordered, the checker chooses one deterministic order based on
their order in the interface specification; it does not try every possible
ordering. If an entry has several predecessors, all of them appear in its
harness.

Before each entry call, the harness havocs mutable globals, including static
globals, and preserves only the generated call-order flags. This makes each
entry's behavior independent of ordinary global values left by earlier
entries. Since call-order flags only change from unset to set, earlier entries
outside the target's required predecessor set can only make checks easier. The
predecessor schedule therefore covers the weakest flag state for that entry
without enumerating every permutation. The number of harnesses is linear in
the number of entry points. If `entry_order` contains a cycle, the checker
reports the cycle instead of generating harnesses.

## Current Scope

The checker currently tracks direct calls to named external functions,
including CIL's direct-call form for local initialization from a function call.
Recursion is unsupported: if Frama-C's call graph contains a direct, mutual, or
possible indirect recursive cycle, VerNFR reports an error and skips
call-order analysis before inlining any functions. Indirect-call targets are
conservatively approximated by Frama-C, so this check can report cycles that
are not feasible at runtime. Calls through function pointers, variadic calls,
undefined entry points, and harnesses WP cannot analyze are reported as
unverified. WP also does not support loops built from `goto`; Frama-C exits
with an error for those cases. Entry points with parameters are called with
arbitrary values. The checker reports each failed call-order check at most once
per source location, even when several generated harnesses reach it.

C does not specify the evaluation order of some expressions containing
multiple function calls, such as `foo() + bar()`. For these expressions, the
checker converts Frama-C's `UnspecifiedSequence` into a block and instruments
the calls in the order Frama-C chooses. The checker therefore verifies
Frama-C's assumed order; it does not check every evaluation order permitted by
C, so another permitted order may still violate a call-order constraint.

The check is conservative, so it may report constraints that actually hold.
In particular, entry points cannot rely on values of mutable globals, including
static globals and their initial values. For example, a guard such as
`if (initialized) { bar(); }` does not show that an earlier entry-point call
called `foo`. Use `entry_order` to express such dependencies.

The checker assumes, without checking it, that external functions do not call
the module's entry points, and that there is no concurrency, such as
interrupts.
