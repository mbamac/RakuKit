# Source: vendor/nqp/t/nqp/089-istype.t
# License: Artistic 2.0
# Omitted: nothing is dropped; 11 assertions as in the source.
# Expected values come from running the language.
# Changed: `:=` became `=`; `nqp::istype($x, T)` became `$x ~~ T`.
#   `nqp::null()` and `nqp::null_s()` (two assertions) became `Nil` and a
#   type object of the unrelated type `Str`: neither is a `Foo`. `nqp::hash()`
#   and `nqp::list()` became an empty `%hash` and an empty `@list`.

use Test;

plan(11);

class Foo {}

class Bar {}

class FooSub is Foo {}

my $foo = Foo.new;
my $bar = Bar.new;
my $sub = FooSub.new;

ok($foo ~~ Foo, 'istype, +');
ok(!($bar ~~ Foo), 'istype, -');
ok(Foo ~~ Foo, 'istype with two types, +');
ok(!(Foo ~~ Bar), 'istype with two types, -');
ok($sub ~~ Foo, 'istype with subclass, +');
ok(!($foo ~~ FooSub), 'istype with subclass, -');
ok(FooSub ~~ Foo, 'istype with subclass type, +');

ok(!(Nil ~~ Foo), 'istype on Nil');
ok(!(Str ~~ Foo), 'istype on an unrelated type object');

my %hash;
my @list;
ok(!(%hash ~~ Foo), 'istype on a hash');
ok(!(@list ~~ Foo), 'istype on a list');
