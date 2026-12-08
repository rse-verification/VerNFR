/* run.config
   DEPS: extern_defs.h entry_params.is
   STDOPT: +"-nfr-ispec entry_params.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec entry_params.is" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: entry points with parameters are called with arbitrary arguments. The
   call to bar in p_init is guarded by the same condition as foo, but p_main
   cannot rely on that condition. */

#include "extern_defs.h"

int p_init(const int x, int *p) {
  if (x > 0) {
    foo();
  }
  if (x > 1) {
    bar();
  }
  return *p;
}

void p_main(int x) {
  if (x > 0) {
    bar();
  }
}
