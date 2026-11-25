# Source: vendor/nqp/t/nqp/050-regex.t
# License: Artistic 2.0
# Omitted (the source plans 7 assertions, 3 are rewritten below):
#   - the four assertions that call NQPMatch.parse with :rule, :p and :c
#     ('Can parse "a" with <alpha> and :p(0)', ':p(off-range)', ':c(off-range)',
#     ':p(far-off-range)'): they test the start-position options of the NQP
#     parse method, which Raku does not have. Parsing itself returns in
#     stage 10.
# Changed: nothing else.

use Test;

plan(3);

ok(?('ABC' ~~ /:i abc/), ':i works with literals');
ok(?('ABC' ~~ /:i 'abc'/), ':i works with single-quoted literals');
ok(?('ABC' ~~ /:i "abc"/), ':i works with double-quoted literals');
