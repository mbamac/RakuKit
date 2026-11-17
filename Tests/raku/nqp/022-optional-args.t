# Source: vendor/nqp/t/nqp/022-optional-args.t
# License: Artistic 2.0
# Omitted: the assertion "illegal optional args dies ok" (source assertion 6):
#   it compiles a string with the NQP compiler object (nqp::getcomp('nqp').eval),
#   which has no counterpart in the NQP-level subset of Raku (EVAL is not part
#   of it). The source plan says 7 but the source runs 6 assertions; plan is 5.
# Changed: nqp::isconcrete($y) became $y.defined (an omitted optional
#   parameter is Any, not null).

# test optional arguments and parameters

use Test;

plan(5);

sub f1 ($x, $y!, $z?) { 1 }
ok(f1(1, 2), 'optional args ignorable');
ok(f1(2, 2, 2), 'optional args passable');

sub f2 ($x?, $y?) { 1 }
ok(f2(), 'only optional args');

sub f3 ($x, $y?) {
	$y.defined
		?? 'optional args get passed values'
		!! 'unpassed optional args are undef'
}
is(f3(2), 'unpassed optional args are undef', 'unpassed optional args are undef');
is(f3(8, 3), 'optional args get passed values', 'optional args get passed values');
