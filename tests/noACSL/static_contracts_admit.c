/* run.config
   OPT: -vernfr -nfr-no-acsl -keep-unused-functions=all -nfr-acsl-allow static-contracts
*/

/* Reported: WP assumes the postcondition without proving it. */
/*@ requires x >= 0;
    assigns \nothing;
    admit ensures \result == 42;
*/
static int admit_ensures(int x) {
  return x;
}

/* Reported: the precondition is assumed in the body, but not checked in callers. */
/*@ admit requires \false;
    ensures \result == 42;
*/
static int admit_requires(int x) {
  return x;
}

/* Reported: admit clause in a named behavior. */
/*@ behavior positive:
      assumes x > 0;
      admit ensures \result == 42;
*/
static int admit_behavior(int x) {
  return x;
}

/* Reported: admit clause for another termination kind. */
/*@ admit exits \false; */
static int admit_exits(int x) {
  return x;
}

/* Allowed: check clauses are proved, and are never assumed. */
/*@ check requires x >= 0;
    check ensures \result == x;
*/
static int check_clauses(int x) {
  return x;
}

int main(void) {
  return admit_ensures(1) + admit_requires(1) + admit_behavior(1)
    + admit_exits(1) + check_clauses(1);
}
