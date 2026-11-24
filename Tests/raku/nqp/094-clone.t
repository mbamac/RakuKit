# Source: vendor/nqp/t/nqp/094-clone.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted (NQP- or VM-specific; the source plans 13 assertions, 8 are
#   rewritten below):
#   - everything about the code object `&foo` and its clone: nqp::clone on a
#     sub, nqp::setcodeobj, nqp::getcodename and nqp::setcodename ('sanity
#     check', 'cloned sub has correct name', 'you can call a cloned sub',
#     'changing the name on the cloned sub does not affect the original',
#     'you can change the name on the cloned sub'; 5 assertions). Cloning a
#     routine is valid in Raku, but renaming it through a VM operation is
#     not, and the stage covers cloning of objects only.
# Changed: `:=` became `=`. `nqp::clone($x)` became `$x.clone`. The object
#   source builds with `Foo.new(foo => 123)`, where `$!foo` takes the value
#   in NQP; in Raku the attribute has an accessor (`has $.foo`) so that
#   `new` sets it. A scalar attribute of the clone is a new container (the
#   assertions assign to the original only). `nqp::eqaddr(Foo, Foo)` became
#   `Foo.clone === Foo`: cloning a type object returns it. The list and the
#   hash are Raku `Array` and `Hash` values and `.clone` is shallow for both.

use Test;

plan(8);

class Foo {
	has $.foo;
	method get_foo() {
		$!foo;
	}
	method set_foo($value) {
		$!foo = $value;
	}
}

ok(Foo.clone === Foo, 'clone on a type object returns it');

{
	my $c = Foo.new(foo => 123);
	my $d = $c.clone;
	$c.set_foo(456);
	ok($d.get_foo == 123, "changing an attr on the cloned object doesn't affect the orginal");
	ok($c.get_foo == 456, "we can change an attr on the new object");
}

my @list = 0,100,200,300, [400, 401, 402];

my $cloned = @list.clone;

$cloned[2] = 20;

ok($cloned[2] == 20, "we can change an element of a cloned array");
ok(@list[2] == 200, "...and the original array remains unchanged");

$cloned[4][2] = 42;

ok(@list[4][2] == 42, "cloning is shallow");

{
	my %hash;
	%hash<foo> = 123;
	my $cloned_hash = %hash.clone;
	ok($cloned_hash<foo> == 123, "the keys in a hash are cloned");
	$cloned_hash<foo> = 456;
	ok(%hash<foo> == 123, "changing the cloned hash doesn't affect the orignal");
}
