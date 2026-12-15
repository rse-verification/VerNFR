/* run.config
   DEPS: tmon.c sensors.h warnings.h utils.h tmon.h rtdb.h tmon.is
   STDOPT: +"-nfr-ispec" +"tmon.is" +"-nfr-external-call-order"
*/

/* Test: the call order in the tmon module is proved, regardless of the
   precondition of update_sat. */

#include "tmon.c"
