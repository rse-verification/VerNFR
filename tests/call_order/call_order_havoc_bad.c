/* run.config
   DEPS: extern_defs.h call_order_havoc.is
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec call_order_havoc.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the generated harness must havoc globals, including static globals,
   between entry-point calls, so h_main cannot rely on h_init leaving ready set. */

#include "extern_defs.h"

static int ready = 0;

void h_init(void) {
  ready = 1;
}

void h_main(void) {
  if (ready) {
    foo();
  }
  bar();
}
