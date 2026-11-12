# Source: vendor/nqp/t/nqp/018-associative.t
# License: Artistic 2.0
# Omitted: three assertions about NQPMu and nqp::null (source assertions 13,
#   14 and 19: binding the null into a hash, a null read from a hash being
#   NQPMu, a missing member as return value being NQPMu).
# Changed: := became =; nqp::hash(...) became a hash variable assigned from
#   pairs; nqp::elems became .elems; nqp::istrue(H) == 1 became ?H;
#   a missing key is Any in Raku, so "is(%h<c>, '')" became a definedness check
#   (the numeric use of the missing key stays);
#   sorted_keys(H) became H.keys.sort.reverse (the source expects the keys in
#   descending order); nqp::join/nqp::flip became .join.

use Test;

# check hash access methods

plan(20);

my %h;

%h<a> = 1;
ok(1,"# hash assignment with numeric value works");

ok(%h<a> + 1 == 2, 'hash access to numeric value');

%h<a> = 'ok 3';
is(%h<a>, 'ok 3', 'hash access to string value');

%h{1} = '4';
ok(%h{1} == 4, 'numeric hash access');

is(%h<1> + 1, "5", 'numbers stringify');

%h{'b'} = 'ok 6';
is(%h{'b'}, 'ok 6',"curly braces and single quotes work");

%h{"foo"} = "ok 7";
is(%h{"foo"}, "ok 7","curly braces and double quotes work");

%h<a> = 0;
is(%h<a>, '0',"we can fetch false values");

ok(!%h<c>.defined,"a missing key is undefined");
ok(%h<c> == 0,"a missing key behaves properly when used as number");

my %p = foo => 123, bar => 'hello';
ok(%p<foo> == 123, 'hash access on a hash created from pairs');
is(%p<bar>, 'hello', 'hash access on a hash created from pairs');

ok(%p.elems == 2, '.elems on a hash');

ok(%p == 2, 'hash can be converted to number');

my %two = foo => 1, bar => 2;
ok(?%two, 'a hash with 2 elements is true');
my %zero;
ok(!%zero, 'a hash with 0 elements is false');

my @keys = <a b c d e f g h i j>;
my @values = 1,2,3,4,5,6,7,8,9,10;

my %sh;
for @values {
	%sh{@keys[$_-1]} = $_;
}

is(%sh.keys.sort.reverse.join(""), @keys.reverse.join(""), 'did we get sorted keys');

my %eh;
is(%eh.keys.sort.reverse.join(""), "", 'did we get no keys');

%eh<a> = 1;
is(%eh.keys.sort.reverse.join(""), "a", 'did we get one key');

%eh<b> = 1;
is(%eh.keys.sort.reverse.join(""), "ba", 'did we get two keys');
