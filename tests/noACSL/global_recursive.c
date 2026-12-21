/* run.config
   OPT: -vernfr -nfr-no-acsl -keep-unused-functions=all -nfr-acsl-allow lemma,predicate,logic-function
*/

/* Reported: inconsistent definition, which lets WP prove the lemmas below. */
/*@ predicate paradox(integer x) = !paradox(x); */
/*@ lemma paradox_false: \forall integer x; paradox(x) ==> x != x; */
/*@ lemma paradox_true: \forall integer x; paradox(x); */
/*@ lemma absurd: \false; */

/* Reported: recursive, although well-founded for n >= 0. */
/*@ logic integer sum(integer n) = n <= 0 ? 0 : n + sum(n - 1); */

/* Reported: recursive constant. */
/*@ logic integer constant = 1 - constant; */

/* Reported: recursive occurrence below a local binding. */
/*@ logic integer nested(integer x) =
      \let g = \lambda integer k; nested(k) + 1; g(x);
*/

/* Reported: recursive definition in an axiomatic. */
/*@ axiomatic Recursive {
      logic integer rec(integer x) = 1 - rec(x);
    }
*/

/* Allowed: not recursive, although the bound variable has the same name. */
/*@ logic integer shadow(integer x) = \let shadow = x + 1; shadow; */

/* Allowed: inductive predicates are consistent. */
/*@ inductive even(integer x) {
      case even_zero: even(0);
      case even_next: \forall integer n; even(n) ==> even(n + 2);
    }
*/

int main(void) {
  return 0;
}
