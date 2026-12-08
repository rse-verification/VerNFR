/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: calls made by (nested) static helper functions count, so foo < bar
   holds. */

#include "extern_defs.h"

static void call_foo(void) {
  foo();
}

static void start(void) {
  call_foo();
}

void step(void) {
  start();
  bar();
}
