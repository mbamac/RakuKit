# Source: vendor/nqp/t/nqp/064-native.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: $x := 42 became $x = 42: Raku refuses to bind to a natively typed
#   variable at compile time ("Cannot bind to natively typed variable"), in
#   both front-ends; a native variable is written by assignment. The checks
#   (initial value 0, writing, reading from a nested scope, arithmetic) are
#   the source's. $y stays bound with := (an ordinary lexical).

use Test;

plan(4);

{
	my int $x;
	is(~$x, '0', 'native int initialized to 0');

	$x = 42;
	ok($x == 42, 'can set native int');

	sub foo() {
		my $y := 58;
		ok($x == 42, 'can access native ints from nested scopes');
		ok($x + $y == 100, 'can add native ints to each other');
	}
	foo();
}
