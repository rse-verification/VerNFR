# External Call-Order Checks

VerNFR implements `external_call_order` checking for interface specifications.
The check is enabled with `-nfr-external-call-order`, and it is also run by
`-nfr-all`.

The checker verifies call-order constraints of the form:

```c
external_call_order: { foo < bar }
```

Verification is performed under the `entry_order` constraints from the same
interface specification. In other words, VerNFR checks that the external
call-order constraints hold for every sequence of entry-point calls that
`entry_order` allows, including sequences that call an entry point repeatedly or
not at all.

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

The checker then builds a proof program as follows:

1. It removes all user-written ACSL annotations. WP uses annotations as
   hypotheses, so a wrong or admitted annotation could otherwise hide a
   call-order violation.

2. After every direct call to the left-hand function, it sets the flag.

   ```c
   foo();
   /*@ ghost __nfr_foo_called = 1; */
   ```

3. Before every direct call to the right-hand function, it checks that the flag
   has already been set. This is a `check` rather than an `assert`, since WP
   would assume a failed `assert` to hold in the code that follows, which could
   hide further violations.

   ```c
   /*@ check
         vernfr_call_order: nfr_call_order_foo_before_bar:
           __nfr_foo_called == 1;
   */
   bar();
   ```

4. It adds preservation contracts to the external functions in the constraint,
   so WP can assume those calls do not change the generated ghost flags.

5. It adds an invariant to every loop, stating that a flag that was set before
   the loop remains set. Flags are never cleared, so this always holds.

6. Before every call to an external function, it inserts a call to
   `__nfr_external_effects`. This generated function models that external
   functions may change global variables they have access to, i.e., non-static
   variables and static variables whose address is taken. It is omitted if there
   are no such variables.

7. It generates one harness per entry point. The harness calls the entry points
   that `entry_order` requires before that entry point, and then the entry point
   itself. Arguments of entry points are arbitrary.

8. Before each entry-point call in a harness, it inserts a call to the generated
   function `__nfr_havoc_state`, which may change all non-constant global
   variables, but not the ghost flags. This accounts for earlier calls to the
   module's entry points, which may have left its variables in any state, and for
   changes made by other modules.

9. All functions defined in the module are inlined into the harnesses, so calls
   in helper functions are checked in the context of the entry points.

10. WP is run on the generated harnesses. If a generated check cannot be proved,
    VerNFR reports the corresponding `external_call_order` constraint and the
    location of the call.

The generated code is kept in a private Frama-C project, so it does not pollute
the user's main project. The `-nfr-call-order-print` option prints that private
proof program, before inlining, for debugging and tests. The options
`-wp-timeout`, `-wp-steps`, and `-wp-par` also apply to the internal WP run;
other WP options do not, so WP uses its default prover.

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

The entry order means that `f_init()` is always called before `f_main()`, so
there are two generated harnesses:

```c
void __nfr_call_order_harness_f_init(void)
{
  __nfr_havoc_state();
  f_init();
}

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
the generated check, and VerNFR reports:

```text
Call-order constraint foo < bar was not proved (at simple_call_order_bad.c:13)
```

## Entry-Order Schedules

The checker treats `entry_order` as a partial order. An external call-order
guarantee must hold for every entry sequence that the interface specification
allows, but one harness per entry point is enough to cover all of them:

- Global variables have arbitrary values before each entry-point call, so the
  behavior of an entry point does not depend on which calls came before it.
- Earlier calls can only set more flags, never clear them.

The worst case for an entry point is therefore that only its required
predecessors have been called, once each. Their relative order does not matter.

If `entry_order` contains a cycle, no meaningful harness order exists, so the
checker reports the cycle instead of generating harnesses.

## Limitations

VerNFR reports a warning in the following cases, where the call order is not
(fully) verified:

- calls through function pointers, see also `-nfr-fun-ptrs`
- recursive functions, and variadic functions defined in the module
- loops built from `goto`, which WP does not support; WP also makes Frama-C exit
  with an error
- entry points that are not defined in the analyzed code

The check is conservative, so it may report a constraint that actually holds:

- Entry points cannot rely on values of non-constant global variables, including
  static ones and their initial values. For example, a guard such as
  `if (initialized) { bar(); }` does not show that an earlier entry-point call
  called `foo`. Use `entry_order` to express such dependencies.
- After a loop, only the ghost flags and constants are known. User-written loop
  invariants and function contracts are ignored.

The following is assumed, but not checked:

- Expressions are evaluated in the order chosen by Frama-C. In C, the evaluation
  order of the calls in `foo() + bar()` is unspecified, but VerNFR considers
  `foo` to be called first.
- External functions do not call the module's entry points, and there is no
  concurrency, e.g., interrupts.
- The memory model hypotheses of WP hold, and the code has no undefined behavior.
- Ghost code written by the user does not affect the proof. Use `-nfr-no-acsl` to
  report ghost code.
