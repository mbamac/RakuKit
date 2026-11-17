# Source: vendor/nqp/t/nqp/021-contextual.t
# License: Artistic 2.0
# Omitted: 19 of the 33 source assertions, all specific to NQP and its
#   dynamic-scope introspection:
#   - "getlexdyn gets the variable from the caller" and the null check for a
#     missing variable (nqp::getlexdyn, nqp::isnull);
#   - the null check of nqp::getlexcaller for a missing variable;
#   - the fourteen nqp::getlexreldyn / nqp::getlexrelcaller assertions
#     (they walk context objects returned by nqp::ctx());
#   - the two nqp::bindlexdyn assertions.
# Changed: nqp::getlexdyn('$*foo') became a plain read of $*foo;
#   nqp::getlexcaller('$*bar') became a plain read of $*bar, and the local
#   $*baz of layer3 was removed, so that reading $*baz traverses the callers
#   (the source's second getlexcaller assertion). The plan is 14.
# Kept as in the source: my $*x := ..., contextual parameters ($*x in a
#   signature, with a default value, and as a named parameter).

# Tests for contextual variables

use Test;

plan(14);

sub foo() { $*VAR }

{
	my $*VAR := 'abc';
	is($*VAR, 'abc', 'basic contextual declaration works');
	is(foo(), 'abc', 'called subroutine sees caller $*VAR');

	sub bar() { $*VAR }

	is(bar(), 'abc', 'called subroutine sees caller $*VAR');



	{
		my $*VAR := 'def';
		is( $*VAR, 'def', 'basic nested contextual works');
		is( foo(), 'def', 'called subroutine sees caller $*VAR');
		is( bar(), 'def', 'called subroutine sees caller not outer');
	}

	is($*VAR, 'abc', 'nested contextuals don\'t affect outer ones');
}



sub simple_lookup() {
	my $foo := $*foo;
	is( $foo, 'bar', "getting dynamic variable from the caller");
}

{
	my $*foo := "bar";
	simple_lookup();
}

my $passed_value;
sub internal() {
	$passed_value := $*signatured;
}

sub bind_using_signature($*signatured) {
	internal();
}

bind_using_signature("secret value 1");
is($passed_value, "secret value 1", "setting dynamic variables using signatures");

sub bind_using_signature_with_default($*signatured = 'default value') {
	internal();
}


bind_using_signature_with_default();
is($passed_value, "default value", "setting dynamic variables using signatures with default values (no argument)");

bind_using_signature_with_default("not default value");
is($passed_value, "not default value", "setting dynamic variables using signatures with default values (passed argument)");

sub bind_using_named(:$*signatured) {
	internal();
}

bind_using_named(:signatured("secret value 2"));
is($passed_value, "secret value 2", "setting dynamic variables using a named argument");


my sub layer3() {
	ok($*bar == 300, 'dynamic lookup - immediate caller');
	ok($*baz == 100, 'dynamic lookup - more traversing');
}
my sub layer2() {
	layer3();
}
my sub layer1() {
	my $*baz := 100;
	my $*bar := 400;
	{
		my $*bar := 200;
		{
			my $*bar := 300;
			layer2();
		}
	}
}

{
	layer1();
}
