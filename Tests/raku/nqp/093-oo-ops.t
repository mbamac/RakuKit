# Source: vendor/nqp/t/nqp/093-oo-ops.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted (NQP- or 6model-specific; the source plans 29 assertions, 7 are
#   rewritten below and 2 are new; plan 9):
#   - nqp::reprname on an object ('nqp::reprname on P6opaque', 1 assertion):
#     the `.REPR` form is kept;
#   - nqp::rebless and `is mixin`: 'return value of nqp::rebless', 'other
#     objects of that class do not change', 'the rebless object has new
#     methods', and the two assertions that rebless to an incompatible type
#     must die (5 assertions); changing the class of an object is not part
#     of the language;
#   - nqp::settypecache ('nqp::settypecache works', 1 assertion);
#   - nqp::objprimspec, nqp::objprimunsigned, nqp::objprimbits and the
#     `uint`/`uint64` native type objects (14 assertions): they report how
#     the VM stores a value;
#   - the `str` attribute of a class added to an object by `rebless` (1
#     assertion; a `str` attribute with no value is not read).
# Changed: `:=` became `=`. `nqp::isconcrete(x) == 1` became `x.DEFINITE`
#   and `nqp::defined(x) == 1` became `x.defined`; the 'int', 'num'
#   attributes of the `Extended` class are checked in a subclass created
#   with `new` instead of by rebless, and test that the attribute is an
#   `Int` and a `Num`. Two assertions are new and keep `defined` and
#   concreteness apart: a class whose `defined` method answers `False` is
#   still an instance (`DEFINITE`) while `.defined` follows its method.

use Test;

plan(9);

class Foo {
	method foo() {
		'bar';
	}
}
my $foo = Foo.new;

ok($foo.DEFINITE, 'DEFINITE on normal object');
ok(!Foo.DEFINITE, 'DEFINITE on typeobject');

ok($foo.defined, 'defined on normal object');
ok(!Foo.defined, 'defined with typeobject');

is($foo.REPR, 'P6opaque', 'calling the REPR method');

class Base {
}

class Extended is Base {
	has int $!int_attr;
	has num $!num_attr;
	method attrs_ok() {
		ok($!int_attr ~~ Int, 'test that an int attr is an Int');
		ok($!num_attr ~~ Num, 'test that a num attr is a Num');
	}
}

Extended.new.attrs_ok;

class NeverDefined {
	method defined() { False }
}

my $nd = NeverDefined.new;
ok($nd.DEFINITE, 'an object whose defined method says False is still an instance');
ok(!$nd.defined, 'the defined method of that object answers False');
