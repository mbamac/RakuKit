# Source: vendor/nqp/t/nqp/118-build-tweak.t
# License: Artistic 2.0
# Expected values come from running the language.
# Stage 7 version: classes only, no roles. The source plans 34 assertions;
#   8 are kept (classes A, B and C, counting calls of BUILD and TWEAK) and
#   the other 26 belong to the classes D to I, which compose the roles R, S,
#   T, ST, RST and RT (`does`). The assertions with roles return to this file
#   with the roles in stage 8 (the file is extended then, not replaced).
# Omitted: the `@*TWEAKS` dynamic variable and `nqp::push`/`nqp::join`; an
#   ordinary array captured by the submethods records the order of the
#   calls instead.
# Changed: `method BUILD`/`method TWEAK` became `submethod BUILD`/
#   `submethod TWEAK` (submethods are not inherited, the construction plan
#   calls each class's own, parent first). `:=` became `=`. Six assertions
#   are new and check what the role assertions check for classes: the order
#   of the calls through three levels, attributes set by a TWEAK of the
#   class and of its parents, and the named arguments passed on to BUILD and
#   TWEAK. Plan 14.

use Test;

plan(14);

my $buildA = 0;
my $tweakA = 0;

class A {
	submethod BUILD() { ++$buildA }
	submethod TWEAK() { ++$tweakA }
}

A.new;
is($buildA, 1, 'did A call BUILD A');
is($tweakA, 1, 'did A call TWEAK A');

class B is A { }
B.new;
is($buildA, 2, 'did B call BUILD A');
is($tweakA, 2, 'did B call TWEAK A');

my $buildC = 0;
my $tweakC = 0;

class C is A {
	submethod BUILD() { ++$buildC }
	submethod TWEAK() { ++$tweakC }
}

C.new;
is($buildA, 3, 'did C call BUILD A');
is($tweakA, 3, 'did C call TWEAK A');
is($buildC, 1, 'did C call BUILD C');
is($tweakC, 1, 'did C call TWEAK C');

my @order;

class P {
	has $!p;
	submethod BUILD() { @order.push('P.BUILD') }
	submethod TWEAK() { @order.push('P.TWEAK'); $!p = 42 }
	method p() { $!p }
}

class Q is P {
	has $!q;
	submethod BUILD() { @order.push('Q.BUILD') }
	submethod TWEAK() { @order.push('Q.TWEAK'); $!q = 666 }
	method q() { $!q }
}

class R is Q {
	has $!r;
	submethod TWEAK() { @order.push('R.TWEAK'); $!r = 251 }
	method r() { $!r }
}

my $r = R.new;
is(@order.join(' '), 'P.BUILD P.TWEAK Q.BUILD Q.TWEAK R.TWEAK', 'parent before child, BUILD before TWEAK');
is($r.r, 251, 'was R class attribute set');
is($r.q, 666, 'was Q class attribute set');
is($r.p,  42, 'was P class attribute set');

class S {
	has $.x;
	has $.y;
	submethod BUILD(:$x) { $!x = $x * 2 }
	submethod TWEAK(:$x) { $!y = $!x + $x }
}

my $s = S.new(x => 5);
is($s.x, 10, 'BUILD receives the named arguments');
is($s.y, 15, 'TWEAK receives the named arguments and sees what BUILD set');
