/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: user annotations are ignored. In particular, unproved or admitted ones
   must not hide that bar is called before foo. */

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
