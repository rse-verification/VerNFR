/* run.config
   DEPS: extern_defs.h call_order_havoc.is
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the condition guarding foo and bar is a fixed macro, so havocing
   ordinary globals between entry-point calls does not affect this proof. */

#include "extern_defs.h"

#define X 3

void h_init(void) {
  if (X < 4) {
    foo();
  }
}

void h_main(void) {
  if (X < 4) {
    bar();
  }
}
