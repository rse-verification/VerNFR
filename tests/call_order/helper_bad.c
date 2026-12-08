/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the only call to bar is in a static helper function, and no call to foo
   precedes it. */

#include "extern_defs.h"

static void call_bar(void) {
  bar();
}

void step(void) {
  call_bar();
}
