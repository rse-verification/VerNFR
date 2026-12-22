/* run.config
   OPT: -vernfr -nfr-no-acsl -keep-unused-functions=all -nfr-acsl-allow static-contracts
*/

/* Allowed: static helper with implementation. */
/*@ requires x >= 0;
    ensures \result >= x;
*/
static int helper_defined(int x) {
  return x + 1;
}

/* Reported: static helper contract without implementation. */
/*@ requires x >= 0;
    ensures \result >= x;
*/
static int helper_declared(int x);

/* Reported: non-static function contract. */
/*@ requires x >= 0;
    ensures \result >= x;
*/
int entry_with_contract(int x) {
  return helper_defined(x);
}

int main(void) {
  int y = entry_with_contract(0);

  //@ assert y >= 0;

  return y;
}
