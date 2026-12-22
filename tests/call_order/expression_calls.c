/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test calls in an expression with unspecified C evaluation order. The
   checker instruments them in the order chosen by Frama-C. */

#include "extern_defs.h"

static int result;

void step(void) {
  result = bar_value() + foo_value();
  result = foo_value() + bar_value();
}
