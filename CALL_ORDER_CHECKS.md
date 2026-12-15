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

2. Before every direct call to the right-hand function, it asserts that the
   flag has already been set.

   ```c
   /*@ assert
         vernfr_call_order: nfr_call_order_foo_before_bar:
           __nfr_foo_called == 1;
   */
   bar();
   ```

3. It adds preservation contracts to the external functions in the constraint,
   so WP can assume those calls do not change the generated ghost flags.

4. It computes every topological order of the module entry points allowed by
   `entry_order`. Each allowed entry-point schedule gets a generated harness.

5. In each harness, the checker calls the entry points in that schedule and
   inserts a generated havoc function between entry-point calls. The havoc
   function models ordinary global-state changes that may be caused by the
   surrounding system, while preserving the generated call-order ghost state.

6. WP is run on the generated harnesses. If any generated assertion cannot be
   proved, VernFR reports the corresponding `external_call_order` constraint.

The generated code is kept in a private Frama-C project, so it does not pollute
the user's main project. The `-nfr-call-order-print` option prints that private
proof program for debugging and tests.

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

The generated assertion before `bar()` requires `__nfr_foo_called == 1`, but
the flag is still `0` at that point in the harness. WP therefore cannot prove
the generated assertion, and VernFR reports:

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
instead of generating harnesses.

## Current Scope

The checker currently tracks direct calls to named external functions,
including CIL's direct-call form for local initialization from a function call.
Indirect calls through function pointers are outside this call-order check and
are covered separately by the function-pointer checks.

C does not specify the evaluation order of some expressions containing
multiple function calls, such as `foo() + bar()`. When Frama-C represents these
calls as an unspecified sequence, the checker uses the order chosen by
Frama-C; it does not analyze every order permitted by C. A result involving
such an expression therefore relies on that chosen order, and another
permitted order may violate the call-order constraint.
