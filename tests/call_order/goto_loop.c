/* run.config
   EXIT: 1
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: WP does not support loops built from goto, which must be reported. */

#include "extern_defs.h"

void step(void) {
again:
  if (foo_value()) {
    bar();
    goto again;
  }
}
