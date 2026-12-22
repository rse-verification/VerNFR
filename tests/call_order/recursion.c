/* run.config
   EXIT: 1
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: recursive functions are rejected before inlining, including a
   function with several recursive calls and other helpers to inline. */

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
