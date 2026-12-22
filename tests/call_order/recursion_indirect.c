/* run.config
   EXIT: 1
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the call graph's function-pointer approximation detects a self-cycle
   whose recursive call is indirect. */

#include "extern_defs.h"

static void (*callback)(void);

static void indirect_recurse(void) {
  callback();
}

void step(void) {
  callback = indirect_recurse;
  indirect_recurse();
}
