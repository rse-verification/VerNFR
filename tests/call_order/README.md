# Call-order examples

These examples cover the `entry_order` and `external_call_order` syntax used by
interface specifications. The suite also contains the older
`simple_call_order` case, merged here so `tests/call_order` is the single ptests
suite for call-order behavior.

Basic constraints:

- `call_order_ok.c` follows the specified external call order.
- `call_order_bad1.c` intentionally calls `calibrate` before `configure`.
- `call_order_bad2.c` additionally never calls `power_on`.
- `simple_call_order_good.c` and `simple_call_order_bad.c` use the separate
  `simple_call_order.is` spec from the original external-call-order test. The
  latter intentionally calls `bar` before `foo`.

Entry points:

- `call_order_havoc_*.c` check that entry points cannot rely on mutable global
  variables, including static globals, set by earlier entry-point calls, but
  can rely on constants.
- `repeated_entry_bad.c` violates the order only in the second call to an entry
  point.
- `entry_order_empty.c`, `entry_order_cycle.c`, and `entry_order_many.c` cover
  empty, cyclic, and many-entry `entry_order` specifications. The many-entry
  case checks that harness generation is linear in the number of entries.
- `entry_params.c` has entry points with parameters.
- `entry_undefined.c` lacks definitions for some entry points.

Function bodies:

- `helper_good.c` and `helper_bad.c` call external functions in static helpers.
- `expression_calls.c` has multiple calls in an expression with unspecified C
  evaluation order; the checker uses the order chosen by Frama-C.
- `loop_good.c` and `loop_bad.c` call external functions in loops.
- `external_effects_bad.c` depends on variables that external functions may
  change.
- `user_annotations_bad.c` checks that annotations are ignored by default and
  can be retained with `-nfr-call-order-keep-annotations`.
- `goto_loop.c`, `recursion.c`, `recursion_indirect.c`, and
  `unsupported_calls.c` contain unsupported code, which must be reported.

Useful command:

```sh
frama-c -vernfr -nfr-ispec call_order.is -nfr-check-calls \
  -nfr-external-call-order -keep-unused-functions all -keep-unused-types \
  call_order_ok.c
```

See [External Call-Order Checks](../../CALL_ORDER_CHECKS.md) for how the checker
works.
