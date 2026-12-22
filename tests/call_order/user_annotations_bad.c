/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-nfr-call-order-keep-annotations" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: by default user annotations are ignored, so the violation is reported.
   The second configuration keeps them and demonstrates that WP may use them as
   hypotheses. */

#include "extern_defs.h"

/*@ axiomatic inconsistent { axiom contradiction: \false; } */

/*@ ensures \false; */
void wait(void);

/*@ requires \false; */
void step(void) {
  wait();
  /*@ admit \false; */
  /*@ assert \false; */
  /*@ loop invariant \false; */
  for (int i = 0; i < 3; i++) {
  }
  bar();
}
