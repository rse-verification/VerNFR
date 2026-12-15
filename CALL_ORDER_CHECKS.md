# External Call-Order Checks

VerNFR implements `external_call_order` checking for interface specifications.
The check is enabled with `-nfr-external-call-order`, and it is also run by
`-nfr-all`.

The checker verifies call-order constraints of the form:

```c
external_call_order: { foo < bar }
```

Verification is performed under the `entry_order` constraints from the same
interface specification. In other words, VernFR checks that the external
call-order constraints hold for every allowed order of the module's entry-point
functions.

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

4. It computes every topological order of the module entry points allowed by
   `entry_order`. Each allowed entry-point schedule gets a generated harness.

5. Each harness calls the entry points in its schedule, with a generated havoc
   function before the first entry and between entries. This models ordinary
   global-state changes between calls while preserving generated call-order
   ghost state. Calls to opaque external functions are preceded by havoc for
   globals that other modules can access.

6. Loop invariants state that a called flag set on loop entry remains set.
   Entry-point parameters are supplied as arbitrary harness locals. WP is run
   on the generated harnesses, and VernFR reports only generated call-order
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
call-order proof. In that mode, the result relies on those annotations and WP
may use them as hypotheses.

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

The entry order means the generated harness calls `f_init()`, then models a
possible environment step, then calls `f_main()`:

```c
void __nfr_call_order_harness_0(void)
{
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
flag is still `0` at that point in the harness. WP therefore cannot prove the
check, and VernFR reports:

```text
Call-order constraint foo < bar was not proved
```

## Entry-Order Schedules

The checker treats `entry_order` as a partial order. If several entry functions
are unordered, it enumerates every topological schedule that satisfies the
declared entry-order assumptions and generates one harness per schedule.

This matters because an external call-order guarantee must hold for every entry
sequence that the interface specification allows. If `entry_order` contains a
cycle, no meaningful harness order exists, so the checker reports the cycle
instead of generating harnesses. The number of harnesses can grow factorially
when many entry points are unordered, because each permitted topological order
is checked.

## Current Scope

The checker currently tracks direct calls to named external functions,
including CIL's direct-call form for local initialization from a function call.
Calls through function pointers, recursive or variadic calls that remain after
inlining, undefined entry points, and harnesses WP cannot analyze are reported
as unverified. Entry points with parameters are called with arbitrary values.
The checker reports each failed call-order check at most once per source
location, even when several generated harnesses reach it.

C does not specify the evaluation order of some expressions containing
multiple function calls, such as `foo() + bar()`. For these expressions, the
checker converts Frama-C's `UnspecifiedSequence` into a block and instruments
the calls in the order Frama-C chooses. The checker therefore verifies
Frama-C's assumed order; it does not check every evaluation order permitted by
C, so another permitted order may still violate a call-order constraint.
