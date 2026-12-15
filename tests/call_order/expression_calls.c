/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: several calls in one expression. Only the first call to bar_value, which
   Frama-C evaluates before foo_value, violates foo_value < bar_value. */

#include "extern_defs.h"

static int result;

void step(void) {
  result = bar_value() + foo_value();
  result = foo_value() + bar_value();
}
