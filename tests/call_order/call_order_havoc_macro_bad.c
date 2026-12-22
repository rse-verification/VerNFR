/* run.config
   DEPS: extern_defs.h call_order_havoc.is
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the guards are fixed macros, but they differ: foo is skipped while
   bar is called, so foo < bar should fail. */

#include "extern_defs.h"

#define X 3

void h_init(void) {
  if (X < 3) {
    foo();
  }
}

void h_main(void) {
  if (X < 4) {
    bar();
  }
}
