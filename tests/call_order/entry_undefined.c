/* run.config
   DEPS: extern_defs.h entry_undefined.is
   STDOPT: +"-nfr-ispec entry_undefined.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: entry points that are declared but not defined, or missing altogether,
   are reported, and the remaining ones are checked. */

#include "extern_defs.h"

void declared_only(void);

void defined(void) {
  foo();
  bar();
}
