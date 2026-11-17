# Source: vendor/nqp/t/nqp/068-associative-for.t
# License: Artistic 2.0
# Omitted: the two assertions "iterator returns itself" and "iterator returns
#   itself again" (source assertions 15 and 16): they compare the identity of
#   an NQP iterator object with the value of nqp::shift, which is specific to
#   the NQP iterator protocol. The plan is 17.
# Changed: the order of a hash is not specified, so nothing is asserted inside
#   the loop; the loop records what it sees per key and the assertions come
#   afterwards in a fixed order (output is the same for every hash order).
#   nqp::iterval($_) / nqp::iterkey_s($_) of the "lowlevel way" became the
#   list $_.kv; a Pair stringifies as "key<TAB>value" (the source expects the
#   key alone); the `else { ok(0) }` branches are gone, the count and sum
#   assertions cover them. The explicit iterator (nqp::iterator, nqp::shift,
#   nqp::istrue) became an array of the pairs of the hash with .shift and its
#   truth value. := stays for hash elements and lexicals.

use Test;

plan(17);

my %h;

%h<a> := 1000;
%h<b> := 200;
%h{1} := 30;
%h{'c'} := 4;

my $count := 0;
my $sum := 0;
my %low;
my %str;
my %val;
for %h {
	$count := $count + 1;
	$sum := $sum + $_.value;
	my @kv = $_.kv;
	%low{@kv[0]} = @kv[1];
	%str{$_.key} = ~$_;
	%val{$_.key} = $_.value;
}

ok(%low<a> == 1000,'correct value for key a - lowlevel way');
ok(%low<b> == 200,'correct value for key b - lowlevel way');
ok(%low<1> == 30,'correct value for key 1 - lowlevel way');
ok(%low<c> == 4,'correct value for key 4 - lowlevel way');

is(%str<a>, "a\t1000", 'keyvalue pair stringifies correctly for key a');
ok(%val<a> == 1000,'correct value for key a');
is(%str<b>, "b\t200", 'keyvalue pair stringifies correctly for key b');
ok(%val<b> == 200,'correct value for key b');
ok(%val<1> == 30,'correct value for key 1');
ok(%val<c> == 4,'correct value for key 4');

ok($sum == 1234,"we iterate over the correct keys");
ok($count == 4, "we iterate the correct number of times");

my @it = %h.pairs;
@it.shift;
@it.shift;
@it.shift;
ok(?@it, "iterator is true while we haven't iterator over everything");
@it.shift;
ok(!@it, "iterator is false when we have iterated over everything");


{
	my %h;
	%h<a> := 100;
	%h<b> := 7;
	my @iter = %h.pairs;

	my $first = @iter.shift;
	my $first_key = $first.key;
	my $first_val = $first.value;

	my $second = @iter.shift;
	my $second_key = $second.key;
	my $second_val = $second.value;

	ok(
		($first_key eq 'a' && $second_key eq  'b') || ($first_key eq 'b' && $second_key eq 'a'),
		"got correct keys from iterator");

	is($first_val, %h{$first_key}, "got correct value in first iteration");
	is($second_val, %h{$second_key}, "got correct value in second iteration");
}
