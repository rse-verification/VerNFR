/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: a function with several recursive calls is reported without inlining
   it over and over again, even if there are other functions to inline. */

#include "extern_defs.h"

static void helper1(void) {
}

static void helper2(void) {
}

static void helper3(void) {
}

static void recurse(int n) {
  if (n > 0) {
    recurse(n - 1);
    recurse(n - 2);
  }
}

void step(void) {
  foo();
  bar();
  helper1();
  helper2();
  helper3();
  recurse(3);
}
