/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the first call to step is harmless, but the second one calls bar before
   any call to foo. */

#include "extern_defs.h"

static int initialized = 0;

void step(void) {
  if (initialized) {
    bar();
  }
  initialized = 1;
}
