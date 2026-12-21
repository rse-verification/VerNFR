/* run.config
   EXIT: 1
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: calls through function pointers and recursive calls are reported, since
   they may hide calls to external functions. */

#include "extern_defs.h"

static void recurse(int n) {
  if (n > 0) {
    recurse(n - 1);
  }
}

void step(void) {
  void (*callback)(void) = bar;
  callback();
  recurse(3);
}
