/* run.config
   DEPS: entry_order_cycle.is
   STDOPT: +"-nfr-ispec entry_order_cycle.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec entry_order_cycle.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: cyclic entry_order assumptions are rejected instead of generating
   harnesses from an impossible schedule. */

void cycle_a(void) {
}

void cycle_b(void) {
}
