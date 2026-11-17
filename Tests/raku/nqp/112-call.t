# Source: vendor/nqp/t/nqp/112-call.t
# License: Artistic 2.0
# Omitted: 13 of the 56 source assertions, all specific to NQP and its object
#   model:
#   - the nine assertions about boxed natives (classes with repr('P6int'),
#     repr('P6str'), repr('P6num') and nqp::box_i/box_n/box_s);
#   - the one about nqp::isnull on a missing hash element;
#   - the three about the null native string (nqp::null_s, nqp::isnull_s).
#   The plan is 43.
# Changed: the failing calls go through a variable holding the routine
#   (my $f = &name; $f(...)): Raku rejects a call with a literal of the wrong
#   type or the wrong number of arguments while compiling, which would stop
#   the whole file; through a variable the check is made when the call runs,
#   which is what the source checks. nqp::list() as an object argument became
#   []. A num argument is a Num literal (123.1e0), a Rat does not bind to num.
#   := on the natively typed variables became = (Raku does not bind them);
#   nqp::add_i($x, 700) became $x + 700.

use Test;

plan(43);

sub one_arg_sub($arg) {
}

my $call_one_arg = &one_arg_sub;
dies-ok({ $call_one_arg('first arg', 'second arg')}, 'sub with too many arguments dies');

dies-ok({ $call_one_arg()}, 'sub with not enough arguments dies');

my sub int_arg(int $arg) {
	$arg;
}
my sub num_arg(num $arg) {
	$arg;
}
my sub str_arg(str $arg) {
	$arg;
}

my $call_int = &int_arg;
my $call_num = &num_arg;
my $call_str = &str_arg;

dies-ok({$call_int('foo')}, "can't pass str to an int arg");
dies-ok({$call_int(123.3)}, "can't pass num to an int arg");
dies-ok({$call_int([])}, "can't pass obj to an int arg");
is(int_arg(123), '123', "can pass int to an int arg");

dies-ok({$call_num('foo')}, "can't pass str to an num arg");
dies-ok({$call_num(123)}, "can't pass int to an int arg");
dies-ok({$call_num([])}, "can't pass obj to an num arg");
is(num_arg(123.1e0), '123.1', "can pass num to an num arg");

dies-ok({$call_str(123)}, "can't pass int to an str arg");
dies-ok({$call_str(123.3)}, "can't pass num to an str arg");
dies-ok({$call_str([])}, "can't pass obj to an str arg");
is(str_arg('foo'), 'foo', "can pass str to an str arg");


my sub int_named_arg(int :$arg) {
	$arg;
}
my sub num_named_arg(num :$arg) {
	$arg;
}
my sub str_named_arg(str :$arg) {
	$arg;
}

my $call_int_named = &int_named_arg;
my $call_num_named = &num_named_arg;
my $call_str_named = &str_named_arg;

dies-ok({$call_int_named(:arg('foo'))}, "can't pass str to an int named arg");
dies-ok({$call_int_named(:arg(123.3))}, "can't pass num to an int named arg");
dies-ok({$call_int_named(:arg([]))}, "can't pass obj to an int named arg");
is(int_named_arg(:arg(123)), '123', "can pass int to an int named arg");

dies-ok({$call_num_named(:arg('foo'))}, "can't pass str to an num named arg");
dies-ok({$call_num_named(:arg(123))}, "can't pass int to an int named arg");
dies-ok({$call_num_named(:arg([]))}, "can't pass obj to an num named arg");
is(num_named_arg(:arg(123.1e0)), '123.1', "can pass num to an num named arg");

dies-ok({$call_str_named(:arg(123))}, "can't pass int to an str named arg");
dies-ok({$call_str_named(:arg(123.3))}, "can't pass num to an str named arg");
dies-ok({$call_str_named(:arg([]))}, "can't pass obj to an str named arg");
is(str_named_arg(:arg('foo')), 'foo', "can pass str to an str named arg");

my sub int_required_named_arg(int :$arg!) {
	$arg;
}
my sub num_required_named_arg(num :$arg!) {
	$arg;
}
my sub str_required_named_arg(str :$arg!) {
	$arg;
}

my $call_int_required = &int_required_named_arg;
my $call_num_required = &num_required_named_arg;
my $call_str_required = &str_required_named_arg;

dies-ok({$call_int_required(:arg('foo'))}, "can't pass str to an int required named arg");
dies-ok({$call_int_required(:arg(123.3))}, "can't pass num to an int required named arg");
dies-ok({$call_int_required(:arg([]))}, "can't pass obj to an int required named arg");
is(int_required_named_arg(:arg(123)), '123', "can pass int to an int required named arg");

dies-ok({$call_num_required(:arg('foo'))}, "can't pass str to an num required named arg");
dies-ok({$call_num_required(:arg(123))}, "can't pass int to an int required named arg");
dies-ok({$call_num_required(:arg([]))}, "can't pass obj to an num required named arg");
is(num_required_named_arg(:arg(123.1e0)), '123.1', "can pass num to an num required named arg");

dies-ok({$call_str_required(:arg(123))}, "can't pass int to an str required named arg");
dies-ok({$call_str_required(:arg(123.3))}, "can't pass num to an str required named arg");
dies-ok({$call_str_required(:arg([]))}, "can't pass obj to an str required named arg");
is(str_required_named_arg(:arg('foo')), 'foo', "can pass str to an str required named arg");

sub foo(int $defaulted = 77) {
	$defaulted + 700;
}
is(foo(), 777, 'a default value for a positional int argument works');

sub bar(int :$defaulted = 77) {
	$defaulted + 700;
}

is(bar(), 777, 'a default value for a named int argument works');

is(bar(:defaulted(66)), 766, 'passing a native int argument (default not used)');

sub returns_str() {
	my str $ret;
	$ret = 'foo';
	$ret;
}

my str $get_str_as_str = returns_str();
my $get_str_as_obj := returns_str();

is($get_str_as_str, 'foo', 'returning a str');
is($get_str_as_obj, 'foo', 'returning a str');
