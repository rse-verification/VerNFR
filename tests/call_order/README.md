# Call-order examples

These examples cover the `entry_order` and `external_call_order` syntax used by
interface specifications. The suite also contains the older
`simple_call_order` case, merged here so `tests/call_order` is the single ptests
suite for call-order behavior.

- `call_order_ok.c` follows the specified external call order.
- `call_order_bad1.c` follows the specified external call order.
- `call_order_bad2.c` intentionally calls `calibrate` before `configure`.
- `simple_call_order_bad.c` intentionally calls `bar` before `foo`, using the
  separate `simple_call_order.is` spec from the original external-call-order
  test.

Useful command:

```sh
frama-c -vernfr -nfr-ispec call_order.is -nfr-check-calls \
  -nfr-external-call-order -keep-unused-functions all -keep-unused-types \
  call_order_ok.c
```

Note: the checker for `external_call_order` now resolves the specification
constraints, instruments calls with ghost state and assertions, generates
entry-point harnesses, runs WP on those harnesses by default, and reports
constraint-specific diagnostics when a generated proof obligation is not
proved.
