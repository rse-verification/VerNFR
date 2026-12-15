/* run.config
   DEPS: extern_defs.h entry_order_many.is
   STDOPT: +"-nfr-ispec entry_order_many.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: the number of harnesses is linear in the number of entry points, even if
   they are mostly unordered. Only e3 can rely on a call to foo in e1 or e2. */

#include "extern_defs.h"

void e1(void) {
}

void e2(void) {
  foo();
}

void e3(void) {
  bar();
}

void e4(void) {
  bar();
}

void e5(void) {
  foo();
  bar();
}

void e6(void) {
  foo();
  bar();
}

void e7(void) {
  foo();
  bar();
}

void e8(void) {
  foo();
  bar();
}

void e9(void) {
  foo();
  bar();
}

void e10(void) {
  foo();
  bar();
}
