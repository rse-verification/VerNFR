/* run.config
   DEPS: extern_defs.h simple_call_order.is
   STDOPT: +"-nfr-ispec simple_call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec simple_call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: bar is called before any foo call, so the simple foo < bar guarantee
   should fail in the generated harness. */

#include "extern_defs.h"

void f_init(void) {
  bar();
}

void f_main(void) {
  foo();
}
