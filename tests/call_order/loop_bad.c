/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the loop body, and thus foo, may be skipped. */

#include "extern_defs.h"

void step(void) {
  while (foo_value()) {
    foo();
  }
  bar();
}
