/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: no user annotations are needed to prove that foo has been called inside
   and after loops. Non-terminating loops are not an issue. */

#include "extern_defs.h"

void step(void) {
  foo();
  for (int i = 0; i < 3; i++) {
    bar();
  }
  while (1) {
    bar();
  }
}
