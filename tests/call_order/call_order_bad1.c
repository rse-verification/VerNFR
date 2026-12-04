/* run.config
   DEPS: devices.h call_order.is
   STDOPT: +"-nfr-ispec call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: system_init calls configure before calibrate, violating the
   configure < calibrate call-order constraint. */

#include "devices.h"

void system_init(void) {
  power_on();
  calibrate();
  configure();  //swapped with line above
}

void system_run(void) {
  publish(sample());
}

void system_shutdown(void) {
  power_off();
}

