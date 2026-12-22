/* run.config
   DEPS: devices.h call_order.is
   STDOPT: +"-nfr-ispec call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-keep-unused-functions" +"all" +"-keep-unused-types"
   STDOPT: +"-nfr-ispec call_order.is" +"-nfr-check-calls" +"-nfr-external-call-order" +"-nfr-no-call-order-wp" +"-nfr-call-order-print" +"-keep-unused-functions" +"all" +"-keep-unused-types"
*/

/* Test: system_init never calls power_on, so configure and power_off both
   violate their constraints. It also calls calibrate before configure. */

#include "devices.h"

void system_init(void) { //forget power on
  calibrate();
  configure();
}

void system_run(void) {
  publish(sample());
}

void system_shutdown(void) {
  power_off();
}
