# Source: vendor/nqp/t/nqp/025-class.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; the source plans 12 assertions and all 12 are kept.
# Changed: `:=` became `=` except for the bindings of the objects and of the
#   argument lists; `nqp::iseq_n(nqp::add_n(ABC, 0.0), 0.0)` and
#   `nqp::add_i(ABC, 0) == 0` became `ABC + 0.0 == 0.0` and `ABC + 0 == 0`
#   (the numification of a type object gives 0 and a warning on stderr);
#   `$foo := $foo + $x` became an assignment. The source calls `.new()` with
#   no arguments; the Raku default `new` is the same.

use Test;

plan(12);

class XYZ {
	method foo($x) {
		is($x, 'ok 1');
	}
}

my $xyz = XYZ.new();

$xyz.foo('ok 1');


# test that a class can start with Q

class QRS {
	method foo($x) {
		is($x, 'ok 2');
	}
}

my $qrs = QRS.new();

$qrs.foo('ok 2');

class ABC {
	my $foo = 15;
	my sub helper($x) {
		$x*2;
	}
	method foo($x) {
		helper($x);
	}
	method bar($x) {
		$foo = $foo + $x;
		$foo;
	}
	method baz($a,$b,$c,:$j,:$k) {
		ok($a == 10);
		ok($b == 11);
		ok($c == 12);
		ok($j == 13);
		ok($k == 14);
	}
}

ok(ABC + 0.0 == 0.0, "a typeobject numifies correctly");
ok(ABC + 0 == 0, "a typeobject intifies correct");

my $abc = ABC.new();
ok($abc.foo(100) == 200,"using a lexical sub inside a method");
ok($abc.bar(10) == 25,"using a outer lexical inside a method");
ok($abc.bar(1) == 26,"the value of the lexical persisting");

my @args = [11,12];
my %args;
%args<k> = 14;
$abc.baz(10,|@args,:j(13),|%args);
