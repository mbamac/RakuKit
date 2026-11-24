# Source: vendor/nqp/t/nqp/058-attrs.t
# License: Artistic 2.0
# Expected values come from running the language.
# The source plans 35 assertions: 17 are omitted (the list below; NQP- or
#   6model-specific: 4 + 8 + 1 + 1 + 3), the other 18 are rewritten, and 7 new
#   ones (two type checks, four public attributes, the `@` attribute) stand in
#   for the omitted ones: 18 + 7 = 25, the plan.
# Omitted:
#   - the four 'getting/binding an attribute that is not in a class dies'
#     assertions (a missing attribute is a compile-time error in Raku, not a
#     run-time failure);
#   - nqp::getattr/getattr_i/_n/_s by name with the class given explicitly:
#     the four 'nqp::getattr...' assertions, the three 'nqp::getattr for an
#     int/num/str attribute gets the correct value' assertions and
#     'nqp::isint(nqp::getattr(...))' (8 assertions). The values are checked
#     through accessor methods instead (see below);
#   - the default of a native `str` attribute ('default for str', 1
#     assertion): the attribute is only set before it is read;
#   - `nqp::isnull(ClassB.new.get_attr)`, a `%` attribute that stays null
#     when `new` is overridden through `nqp::create` (1 assertion);
#   - `nqp::attrinited` after the attribute was read and with
#     `nqp::getattr` in void context (3 of its 5 assertions): reading an
#     attribute never initializes it in Raku. The other two became
#     `.defined` checks.
# Not omitted, but rewritten: the autovivification block that builds a type
#   with `NQPClassHOW`, `NQPAttribute`, `nqp::knowhow` and `:default(...)`:
#   its 4 assertions use `has $!x = EXPR` defaults (they are among the 18).
# Changed: `:=` became `=`. The source sets the private attributes by
#   `nqp::bindattr` and builds objects with `new(attr => ...)`; in Raku a
#   private `$!x` is not set from the named arguments of `new`, so the values
#   are set by methods and the public attributes (`$.x`) are the ones filled
#   from `new`. A default expression `has $!x = EXPR` is evaluated for each
#   new object, which is what the autovivification assertions check. A `%`
#   attribute is a `Hash` and an `@` attribute an `Array` after `new`.
#   `12.3` became `12.3e0`, because a bare decimal literal is a `Rat`.

use Test;

plan(25);

class Foo {
	has $!answer;
	method question($what) { $!answer = $what }
	method answer() { $!answer }
};

my $first  = Foo.new;
my $second = Foo.new;

$first.question(42);
$second.question(23);
ok($first.answer  == 42, "attributes work");
ok($second.answer == 23, "... and are not shared among objects");

dies-ok({
	Foo.answer;
}, "can't get an attribute from a type object");

dies-ok({
	Foo.question(100);
}, "can't set an attribute on a type object");

class Lowlevel {
	has int $!int;
	method get_int() {
		$!int;
	}
	method set_int($value) {
		$!int = $value;
	}

	has num $!num;
	method get_num() {
		$!num;
	}
	method set_num($value) {
		$!num = $value;
	}

	has str $!str;
	method get_str() {
		$!str;
	}
	method set_str($value) {
		$!str = $value;
	}

	has $!obj;
	method get_obj() {
		$!obj;
	}
	method set_obj($value) {
		$!obj = $value;
	}

	method defaults_ok() {
		ok($!int == 0, 'correct default for int');
		ok($!num == 0, 'correct default for num');
	}
}

my $obj = [1000, 2000];

my $low = Lowlevel.new;
ok($low.set_int(456) == 456, 'correct return value of the int setter');
$low.set_num(12.3e0);
$low.set_str("hello world");
$low.set_obj($obj);

Lowlevel.new.defaults_ok();

ok($low.get_int == 456, 'native int attribute');
ok($low.get_num == 12.3e0, 'native num attribute');
is($low.get_str, "hello world", 'native str attribute');
ok($low.get_obj === $obj, 'object attribute');

ok($low.get_int ~~ Int, 'a native int attribute is an Int');
ok($low.get_num ~~ Num, 'a native num attribute is a Num');

# public attributes are the ones that take their value from new
class Public {
	has int $.int;
	has num $.num;
	has str $.str;
	has $.obj;
}

my $pub = Public.new(int => 456, num => 12.3e0, str => 'hello world', obj => $obj);
ok($pub.int == 456, 'new fills a public int attribute');
ok($pub.num == 12.3e0, 'new fills a public num attribute');
is($pub.str, 'hello world', 'new fills a public str attribute');
ok($pub.obj === $obj, 'new fills a public object attribute');

class ClassA {
	has %!starts_with_hash;
	has @!starts_with_array;
	method get_hash() {
		%!starts_with_hash;
	}
	method get_array() {
		@!starts_with_array;
	}
}
ok(ClassA.new.get_hash ~~ Hash, 'a % attribute starts as a hash');
ok(ClassA.new.get_array ~~ Array, 'an @ attribute starts as an array');

class AttrInitedTest {
	has $!attr1;
	has $!attr2;
	method attr1_set() {
		$!attr1.defined;
	}
	method attr2_set() {
		$!attr2.defined;
	}
	method set_attr2() {
		$!attr2 = 200
	}
}
my $partial = AttrInitedTest.new;
ok(!$partial.attr1_set, 'an attribute is undefined when it was not assigned');
$partial.set_attr2;
ok($partial.attr2_set, 'an attribute is defined once assigned');

class Mutable {
	has $.counter;
	method get() {
		$.counter;
	}
	method inc() {
		$!counter = $!counter + 1;
	}
}

class Defaults {
	has $!value = Mutable.new(counter => 10);
	has $!type_object = Mutable;
	method value() { $!value }
	method type_object() { $!type_object }
}

my $a = Defaults.new;
my $b = Defaults.new;

my $got1 = $a.value;
ok($got1.get == 10, 'a default value for an attribute');

$got1.inc;

ok($a.value.get == 11, 'got the same value from the same object when fetching twice');

ok($b.value.get == 10, 'got a fresh copy when the default is evaluated for a different object');

ok($a.type_object === Mutable, 'a type object as default');
