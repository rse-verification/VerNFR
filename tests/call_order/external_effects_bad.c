/* run.config
   DEPS: extern_defs.h single_entry.is
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec single_entry.is" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: external functions may change external globals, and static variables
   whose address is taken, but not other static variables. Hence, the first two
   calls to bar violate foo < bar, but the third one is unreachable. */

#include "extern_defs.h"

void subscribe(int *flag);
void wait(void);

extern int external_flag;
static int shared_flag;
static int private_flag;

void step(void) {
  subscribe(&shared_flag);
  external_flag = 0;
  shared_flag = 0;
  private_flag = 0;
  wait();
  if (external_flag) {
    bar();
  }
  if (shared_flag) {
    bar();
  }
  if (private_flag) {
    bar();
  }
}
