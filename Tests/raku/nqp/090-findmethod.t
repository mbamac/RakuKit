# Source: vendor/nqp/t/nqp/090-findmethod.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted (NQP- or 6model-specific; the source plans 16 assertions, 7 are
#   rewritten below):
#   - everything that goes through the `knowhow` kind `Bar` and its
#     metaobject: the two 'calling result of findmethod ... - knowhow
#     instance' assertions, the two 'nqp::can ... - knowhow instance'
#     assertions, 'nqp::can on a knowhow metaobj' (2), 'findmethod on a
#     knowhow metaobj' and 'can on a knowhow meta-metaobj' (2): `knowhow`,
#     `nqp::create` and the metaobject protocol with the object as an
#     argument are not in the language (9 assertions).
# Changed: `:=` became `=`. `nqp::findmethod($o, 'm')` became
#   `$o.^find_method('m')` and `nqp::can($o, 'm')` became `$o.^can('m')`,
#   used only as a true/false condition. `has $!attr` with `new(attr => ...)`
#   became `has $.attr`: in Raku only the attributes with an accessor take
#   their value from the named arguments of `new`. A missing method gives
#   an undefined `Mu` from `.^find_method` instead of an exception, so the
#   assertion 'findmethod throws for a missing method' became a call of the
#   missing method that dies, and 'tryfindmethod returns null' became an
#   `.defined` check. 'tryfindmethod works like findmethod' became 'two
#   lookups return the same method'.

use Test;

plan(7);

class Foo {
	has $.attr;
	method foo() {
		'foo';
	}
	method bar($arg) {
		'bar' ~ $!attr ~ $arg;
	}
}

my $foo = Foo.new(attr => 'frob');
is($foo.^find_method('foo')($foo), 'foo', 'calling result of find_method only with invocant');
is($foo.^find_method('bar')($foo, 'baz'), 'barfrobbaz', 'calling result of find_method with argument');

ok($foo.^find_method('foo') === $foo.^find_method('foo'), 'two lookups return the same method');

dies-ok({$foo.no_such_method_ever}, "calling a method that doesn't exist dies");

ok(!$foo.^find_method('no_such_method_ever').defined, 'find_method gives an undefined value for a missing method');

ok($foo.^can('foo'), 'can with existing method');
ok(!$foo.^can('no_such_method_ever'), 'can with missing method');
