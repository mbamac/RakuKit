# Source: vendor/nqp/t/nqp/029-make.t
# License: Artistic 2.0
# Omitted: the creation of the match object with NQPMatch.new(), which is
#   NQP specific; the match of a small regex stands in for it.
# Changed: the source prints `$/.ast` (`say`); here `is` checks `.made`.
#   The source calls `make` from a sub that "finds the contextual $/". In
#   Raku every sub has its own `$/` (Nil), so the sub receives the match as a
#   parameter named `$/`, which keeps the meaning: `make` inside a sub sets
#   the result of the match that the sub works on.

use Test;

plan(2);

'abc' ~~ /b/;
make 'ok 1';
is($/.made, 'ok 1', 'make sets the made value of the current match');

our sub foo($/) {
	make 'ok 2'
}

'abc' ~~ /c/;
foo($/);
is($/.made, 'ok 2', 'make inside a sub sets the made value of the match it was given');
