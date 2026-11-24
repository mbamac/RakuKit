# Source: vendor/nqp/t/nqp/057-construction.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: the source builds the objects with `A.bless(foo => [...], bar => ...)`
#   and expects the private attributes `$!bar` and `@!foo` to take the values
#   of the named arguments. Raku does not do that: the default construction
#   fills only the attributes that have an accessor (`$.x`) or `is built`,
#   and leaves private attributes alone unless a `BUILD` sets them. The two
#   source assertions are therefore replaced, not rewritten one to one.
# Written from scratch for Raku semantics (plan 8):
#   - `bless` and the default `new` set public attributes of the class and of
#     its parent from the named arguments;
#   - `@.foo` takes a list;
#   - a private attribute without a `BUILD` is not set from `new`, and with
#     a default value keeps the default;
#   - an unknown named argument is ignored;
#   - a positional argument to the default `new` dies.

use Test;

plan(8);

class Parent {
	has $.bar;
	has $!hidden;

	method hidden() { $!hidden }
}
class A is Parent {
	has @.foo;
	has $!secret = 7;

	method secret() { $!secret }
}

my $x = A.bless(foo => [1, 2, 3], bar => 'BARBAR');
is(join('|', $x.foo), '1|2|3', '.bless() initializes child class attribute');
is($x.bar, 'BARBAR', '.bless() initializes parent class attribute');
ok($x ~~ A, '.bless() builds an object of the invocant class');

my $y = A.new(foo => [4, 5], bar => 'new');
is($y.bar ~ join('', $y.foo), 'new45', '.new() sets the public attributes');

my $z = A.new(hidden => 1, secret => 2);
ok(!$z.hidden.defined, 'a private attribute without BUILD is not set from new');
is($z.secret, 7, 'a private attribute keeps its default; the named argument is ignored');

my $u = A.new(nonesuch => 1);
ok(!$u.bar.defined,'an unknown named argument is ignored');

dies-ok({ A.new(1) }, 'the default new takes only named arguments');
