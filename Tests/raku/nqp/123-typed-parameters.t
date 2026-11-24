# Source: vendor/nqp/t/nqp/123-typed-parameters.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted (NQP-, VM- or 6model-specific; the source plans 64 assertions, 16
#   are omitted and the other 48 are rewritten below; plan 48):
#   - `NQPMu` as a value: 'NQPMu passed for an optional holds the type
#     object', 'NQPMu passed for a named parameter holds the type object' and
#     'an untyped parameter still takes NQPMu' (3 assertions). In Raku the
#     top of the hierarchy `Mu` is not accepted by an optional `Foo` and an
#     untyped parameter is an `Any`, so these do not carry over. The other
#     `NQPMu` assertions (refusals) became refusals of `Mu`;
#   - the failure hook of the HLL (`nqp::gethllsym`/`nqp::bindhllsym` of
#     'parameter-type-check-failure'): 'a rebound hook receives ...' and 'an
#     argument is refused even when the hook returns' (2 assertions);
#   - 6model containers (`nqp::setcontspec` with `SimpleCont`, `nqp::assign`):
#     of the nine assertions on 'the body sees the value of a container' and
#     its raw variants, four are rewritten for ordinary variables; the five
#     that need a container with a custom fetch/store are omitted: the four
#     `is raw` ones (`sees-raw`, `raw-defined` with a container) and 'an
#     untyped parameter is not deconted' (5 assertions);
#   - `is raw` parameters outside the container section ('a raw parameter is
#     passed through', 'NQPMu passed for a raw optional is checked as it is';
#     2 assertions);
#   - a null value (`nqp::null()`; 'a null is named as null', 1 assertion);
#   - typed array and hash parameters being unchecked ('typed array
#     parameter takes a list', 'typed hash parameter takes a hash'; 2
#     assertions): in Raku `Foo @xs` wants an `Array[Foo]`, a parametric
#     type that is outside this level;
#   - a typed slurpy parameter (`Foo *@xs`, 'a typed slurpy is not checked',
#     1 assertion): the language refuses to compile it.
#   The full text of the messages is not compared ('the message names the
#   parameter', 'the message names the routine', 'expected Foo but got
#   Bar', 'a refused type object names the :D constraint' and the like): the
#   class of the exception and its `expected` and `got` fields are checked
#   instead, so these assertions are rewritten, not omitted.
# Changed: `:=` became `=`; `try { ...; CATCH { $failed := 1 } }` became
#   `dies-ok({ ... })`, and where the kind of failure matters, the helper
#   `caught` returns the exception object so that its class (`.^name`) and
#   fields can be compared. The literal arguments that the language can
#   reject while compiling (`takes-foo(42)`, `takes-defined(Foo)`) are
#   passed through variables, so that the failure happens when the routine
#   is called (`required-named()` goes through an empty hash for the same
#   reason). `nqp::eqaddr(a, b)` became `a === b`; `HOW.name` became
#   `.^name`; the message assertions about a native integer and string name
#   `Int` and `Str` as the received type.

use Test;

plan(48);

class Foo {}
class FooSub is Foo {}
class Bar {}

sub takes-foo(Foo $x) { 'ok' }

# the exception thrown by the code, or an undefined value when it returns
sub caught(&code) {
	my $error;
	try {
		code();
		CATCH { default { $error = $_ } }
	}
	$error;
}

is(takes-foo(Foo.new), 'ok', 'an instance of the declared type is accepted');
is(takes-foo(FooSub.new), 'ok', 'an instance of a subclass is accepted');
is(takes-foo(Foo), 'ok', 'the type object of the declared type is accepted');

my $e = caught({ takes-foo(Bar.new) });
ok($e.defined, 'an instance of another type is refused');
is($e.^name, 'X::TypeCheck::Binding::Parameter', 'the failure is a type check failure in binding');
ok($e.expected === Foo, 'the exception names the expected type');
ok($e.got ~~ Bar, 'the exception holds the received value');

my $int = 42;
dies-ok({ takes-foo($int) }, 'an integer is refused for an object type');

my Mu $mu = Mu;
dies-ok({ takes-foo($mu) }, 'Mu is refused for an object type');

sub takes-defined(Foo:D $x) { 'ok' }
is(takes-defined(Foo.new), 'ok', 'an instance is accepted where a defined value is declared');
my $foo-type = Foo;
dies-ok({ takes-defined($foo-type) }, 'a type object is refused where a defined value is declared');

sub takes-undefined(Foo:U $x) { 'ok' }
is(takes-undefined(Foo), 'ok', 'a type object is accepted where an undefined value is declared');
my $foo-instance = Foo.new;
dies-ok({ takes-undefined($foo-instance) }, 'an instance is refused where an undefined value is declared');

sub optional-foo(Foo $x?) { $x }
ok(optional-foo() === Foo, 'an omitted optional holds the type object');
ok(optional-foo(Foo.new).WHAT === Foo, 'a passed optional holds the argument');

sub named-foo(Foo :$x) { $x }
ok(named-foo() === Foo, 'an omitted named parameter holds the type object');
dies-ok({ named-foo(:x(Bar.new)) }, 'a named parameter of another type is refused');

dies-ok({ takes-defined($mu) }, 'Mu is refused where a defined value is declared');

sub defaulted-foo(Foo $x = FooSub) { $x }
ok(defaulted-foo() === FooSub, 'an explicit default is kept');

sub untyped($x) { $x }
is(untyped(Bar.new).^name, 'Bar', 'an untyped parameter still takes anything');

# A variable holding the argument is seen through.
my $cont = Foo.new;
sub sees-value(Foo $x) { $x === $cont }
ok(sees-value($cont), 'the body sees the argument');

class Holder {
	method check(Foo $x) { 'ok' }
	method inv(Holder:D $self: $x) { $x }
	method inv-type(Holder:U $self: $x) { $x }
}
is(Holder.new.check(Foo.new), 'ok', 'a typed method parameter is accepted');
dies-ok({ Holder.new.check(Bar.new) }, 'a typed method parameter is refused');
is(Holder.new.inv(1), 1, 'a defined invocant is accepted');
dies-ok({ Holder.inv(1) }, 'a type object invocant is refused where a defined one is declared');
is(Holder.inv-type(1), 1, 'a type object invocant is accepted where an undefined one is declared');

dies-ok({ defaulted-foo($mu) }, 'Mu passed for an optional with an explicit default is refused');
dies-ok({ defaulted-foo(Bar.new) }, 'an optional with an explicit default refuses another type');
sub defaulted-named(Foo :$x = FooSub) { $x }
ok(defaulted-named() === FooSub, 'an explicit default on a named parameter is kept');

sub required-named(Foo :$x!) { $x }
ok(required-named(:x(Foo)) === Foo, 'a required named parameter takes the type object');
dies-ok({ required-named(:x(Bar.new)) }, 'a required named parameter refuses another type');
dies-ok({ required-named(:x($mu)) }, 'a required named parameter refuses Mu');
my %no-arguments;
dies-ok({ required-named(|%no-arguments) }, 'a required named parameter is still required');

# Ordinary variables stand where the source uses 6model containers.
my $foo = Foo.new;
my $holds-foo  = $foo;
my $holds-bar  = Bar.new;
my $holds-type = Foo;

sub value-of(Foo $x) { $x }
ok(value-of($holds-foo) === $foo, 'the body sees the value of a variable');
dies-ok({ value-of($holds-bar) }, 'a variable holding another type is refused');
dies-ok({ takes-defined($holds-type) }, 'a defined parameter refuses a variable holding a type object');
my $holds-holder = Holder.new;
is($holds-holder.inv(1), 1, 'a defined invocant in a variable is accepted');

# Multi dispatch still picks by the declared types.
proto sub pick($x) {*}
multi sub pick(Foo $x) { 'foo' }
multi sub pick(Bar $x) { 'bar' }
is(pick(Foo.new), 'foo', 'a multi candidate is picked by its parameter type');
is(pick(Bar.new), 'bar', 'the other multi candidate is picked by its parameter type');
is(pick(FooSub.new), 'foo', 'a subclass instance picks the candidate of its parent');
class Picker {
	proto method pick($x) {*}
	multi method pick(Foo $x) { 'foo' }
	multi method pick(Bar $x) { 'bar' }
}
is(Picker.new.pick(Bar.new), 'bar', 'a multi method candidate is picked by its parameter type');

# A closure keeps its outer and checks on every call.
sub make-checker($tag) { sub (Foo $x) { $tag } }
my $checker = make-checker('seen');
is($checker(Foo.new), 'seen', 'a typed parameter of a closure is accepted and the outer is kept');
dies-ok({ $checker(Bar.new) }, 'a typed parameter of a closure is refused');
my $pointy = -> Foo $x { 'pointy' };
dies-ok({ $pointy(Bar.new) }, 'a typed parameter of a pointy block is refused');

# The values that fail are named by what they are.
my $e-int = caught({ takes-foo($int) });
ok($e-int.got ~~ Int, 'an integer is received as an Int');
my $str = 'str';
my $e-str = caught({ takes-foo($str) });
ok($e-str.got ~~ Str, 'a string is received as a Str');

# A definedness constraint is reported as such.
my $e-defined = caught({ takes-defined($foo-type) });
is($e-defined.^name, 'X::Parameter::InvalidConcreteness', 'a type object for :D is a concreteness failure');
my $e-undefined = caught({ takes-undefined($foo-instance) });
is($e-undefined.^name, 'X::Parameter::InvalidConcreteness', 'an instance for :U is a concreteness failure');
