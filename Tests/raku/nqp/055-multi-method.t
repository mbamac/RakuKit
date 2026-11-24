# Source: vendor/nqp/t/nqp/055-multi-method.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; all 4 assertions are kept.
# Changed: `:=` became `=`; the Test module provides `ok`. Two extra
#   assertions (the inherited candidates stay visible from `Baz`, and the
#   `proto` of `Quux` hides them) were added after the original four: the
#   plan is 6. Neither exercises more than the source already declares.

use Test;

plan(6);

class Foo {
	proto method bar($x?) { * }
	multi method bar() { 42 }
	multi method bar($x) { 2 * $x }
}

my $x = Foo.new();

ok($x.bar() == 42);

ok($x.bar(5) == 10);

class Baz is Foo {
	multi method bar() { 37 }
}

my $y = Baz.new();

ok($y.bar() == 37);

class Quux is Foo {
	proto method bar() { * }
	multi method bar() { 37 }
}

my $z = Quux.new();

ok($z.bar() == 37);

# the candidates of the parent are still reachable through the child
ok($y.bar(5) == 10, 'a child without its own proto sees the candidates of the parent');
dies-ok({ $z.bar(5) }, 'a child with its own proto hides the candidates of the parent');
