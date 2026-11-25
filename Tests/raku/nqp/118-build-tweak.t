# Source: vendor/nqp/t/nqp/118-build-tweak.t
# License: Artistic 2.0
# Expected values come from running the language.
# The source plans 34 assertions: 8 for the classes A, B and C (calls of
#   BUILD and TWEAK) and 26 for the classes D to I, which compose the roles
#   R, S, T, ST, RST and RT (`does`). All 34 are kept; 9 are new (plan 43).
# Omitted: the `@*TWEAKS` dynamic variable and `nqp::push`/`nqp::join`; an
#   ordinary array captured by the submethods records the order of the
#   calls instead.
# Changed: `method BUILD`/`method TWEAK` became `submethod BUILD`/
#   `submethod TWEAK` (submethods are not inherited, the construction plan
#   calls each class's own, parent first). `:=` became `=`. Six assertions
#   are new and check what the role assertions check for classes: the order
#   of the calls through three levels, attributes set by a TWEAK of the
#   class and of its parents, and the named arguments passed on to BUILD and
#   TWEAK. The three classes of the chain (P, Q, R) and S of that block are
#   named ChainP, ChainQ, ChainR and ChainS, because the roles R, S and T of
#   the role part use the names.
# Roles: in Raku 6.d the TWEAK of a role is composed like a method, so a
#   TWEAK of the class hides the one of the role. The source expects the
#   class to run first and then the roles in the order of `does`. The ports
#   of the classes D to H call the role TWEAKs explicitly from the TWEAK of
#   the class (`self.R::TWEAK()`, in the order of the source), which gives
#   the order and the values the source expects. The class I has no TWEAK in
#   the source; two roles with a TWEAK would conflict, so I got a TWEAK that
#   calls both. The last two assertions of the source check `$h` where `$i`
#   is meant; they check `$i`. Three assertions are new and check the rules
#   of 6.d: the TWEAK of a class hides the one of the role (the order and the
#   attribute of the role), and a class without a TWEAK gets the one of the
#   role. The conflict of two roles with a TWEAK (an error of the
#   composition) is checked by the program vectors, not here: it needs
#   `EVAL` to stay inside one file. Plan 43.

use Test;

plan(43);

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

class ChainP {
	has $!p;
	submethod BUILD() { @order.push('P.BUILD') }
	submethod TWEAK() { @order.push('P.TWEAK'); $!p = 42 }
	method p() { $!p }
}

class ChainQ is ChainP {
	has $!q;
	submethod BUILD() { @order.push('Q.BUILD') }
	submethod TWEAK() { @order.push('Q.TWEAK'); $!q = 666 }
	method q() { $!q }
}

class ChainR is ChainQ {
	has $!r;
	submethod TWEAK() { @order.push('R.TWEAK'); $!r = 251 }
	method r() { $!r }
}

my $r = ChainR.new;
is(@order.join(' '), 'P.BUILD P.TWEAK Q.BUILD Q.TWEAK R.TWEAK', 'parent before child, BUILD before TWEAK');
is($r.r, 251, 'was R class attribute set');
is($r.q, 666, 'was Q class attribute set');
is($r.p,  42, 'was P class attribute set');

class ChainS {
	has $.x;
	has $.y;
	submethod BUILD(:$x) { $!x = $x * 2 }
	submethod TWEAK(:$x) { $!y = $!x + $x }
}

my $s = ChainS.new(x => 5);
is($s.x, 10, 'BUILD receives the named arguments');
is($s.y, 15, 'TWEAK receives the named arguments and sees what BUILD set');

# Roles. The array of the calls is shared by all the TWEAKs.
my @tweaks;

role R {
	has $!r;
	submethod TWEAK() {
		@tweaks.push("R");
		$!r = 42;
	}
	method r() { $!r }
}

class D does R {
	has $!d;
	submethod TWEAK() {
		@tweaks.push("D");
		$!d = 666;
		self.R::TWEAK();
	}
	method d() { $!d }
}

my $d = D.new;
is(@tweaks.join(""), "DR", 'Instantiating class D works');
is($d.d, 666, 'was D class attribute set');
is($d.r,  42, 'was R role attribute set');

role S {
	has $!s;
	submethod TWEAK() {
		@tweaks.push("S");
		$!s = 137;
	}
	method s() { $!s }
}

role T {
	has $!t;
	submethod TWEAK() {
		@tweaks.push("T");
		$!t = 384;
	}
	method t() { $!t }
}

class E does R does S does T {
	has $!e;
	submethod TWEAK() {
		@tweaks.push("E");
		$!e = 314;
		self.R::TWEAK();
		self.S::TWEAK();
		self.T::TWEAK();
	}
	method e() { $!e }
}

@tweaks = ();
my $e = E.new;
is(@tweaks.join(""), "ERST", 'Instantiating class E works');
is($e.e, 314, 'was E class attribute set');
is($e.r,  42, 'was R role attribute set');
is($e.s, 137, 'was S role attribute set');
is($e.t, 384, 'was T role attribute set');

role ST does S does T { }

class F does R does ST {
	has $!f;
	submethod TWEAK() {
		@tweaks.push("F");
		$!f = 274;
		self.R::TWEAK();
		self.S::TWEAK();
		self.T::TWEAK();
	}
	method f() { $!f }
}

@tweaks = ();
my $f = F.new;
is(@tweaks.join(""), "FRST", 'Instantiating class F works');
is($f.f, 274, 'was F class attribute set');
is($f.r,  42, 'was R role attribute set');
is($f.s, 137, 'was S role attribute set');
is($f.t, 384, 'was T role attribute set');

role RST does R does S does T { }

class G does RST {
	has $!g;
	submethod TWEAK() {
		@tweaks.push("G");
		$!g = 251;
		self.R::TWEAK();
		self.S::TWEAK();
		self.T::TWEAK();
	}
	method g() { $!g }
}

@tweaks = ();
my $g = G.new;
is(@tweaks.join(""), "GRST", 'Instantiating class G works');
is($g.g, 251, 'was G class attribute set');
is($g.r,  42, 'was R role attribute set');
is($g.s, 137, 'was S role attribute set');
is($g.t, 384, 'was T role attribute set');

class H does T does S does R {
	has $!h;
	submethod TWEAK() {
		@tweaks.push("H");
		$!h = 777;
		self.T::TWEAK();
		self.S::TWEAK();
		self.R::TWEAK();
	}
	method h() { $!h }
}

@tweaks = ();
my $h = H.new;
is(@tweaks.join(""), "HTSR", 'Instantiating class H works');
is($h.h, 777, 'was H class attribute set');
is($h.r,  42, 'was R role attribute set');
is($h.s, 137, 'was S role attribute set');
is($h.t, 384, 'was T role attribute set');

role RT does R does T { }

class I does RT {
	submethod TWEAK() {
		self.R::TWEAK();
		self.T::TWEAK();
	}
}

@tweaks = ();
my $i = I.new;
is(@tweaks.join(""), "RT", 'Instantiating class I works');
is($i.r,  42, 'was R role attribute set');
is($i.t, 384, 'was T role attribute set');

# The rules of 6.d: the TWEAK of a class hides the one of its role...
class Hiding does R {
	submethod TWEAK() { @tweaks.push("Hiding") }
}

@tweaks = ();
my $hiding = Hiding.new;
is(@tweaks.join(""), "Hiding", 'the TWEAK of the class hides the TWEAK of the role');
ok(!$hiding.r.defined, 'the attribute of the hidden role TWEAK stays unset');

# ... and a class without a TWEAK gets the one of its role.
class Plain does R { }

@tweaks = ();
my $plain = Plain.new;
is(@tweaks.join("") ~ $plain.r, "R42", 'a class without a TWEAK gets the TWEAK of the role');
