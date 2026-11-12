# Source: vendor/nqp/t/nqp/012-logical.t
# License: Artistic 2.0
# Omitted: three assertions that use xor with the :false(...) argument, which
#   Raku has no equivalent of (source assertions 13, 14 and 15).
# Changed: nqp::xor(A, B) became the xor operator (parenthesized as an argument);
#   nqp::null() dropped from the argument list of the "one of many" xor test
#   (it has no Raku counterpart), the remaining arguments stay;
#   "xor with several true arguments returns null" became "returns Nil" (the
#   Raku result), checked with ===;
#   my int $bar became my $bar (native types belong to a later stage);
#   := became = except where noted (binding is not what these tests check).

use Test;

# check '||', '&&', and '//'

plan(14);

my $or_no_branch = 1;
$or_no_branch || ( $or_no_branch = 0 );
ok($or_no_branch, "logical || shortcuts, branch not taken");

my $or_branch = 0;
0 || ( $or_branch = 1 );
ok($or_branch, "logical || shortcuts, branch taken");

my $and_no_branch = 0;
$and_no_branch && ( $and_no_branch = 1 );
ok(!$and_no_branch, "logical && shortcuts, branch not taken");

my $and_branch = 0;
1 && ( $and_branch = 1 );
ok($and_branch, "logicl && shortcuts, branch taken");

my $err_no_branch = 1;
$err_no_branch // ( $err_no_branch = -1 );
ok($err_no_branch == 1, "logical // shortcuts on true, branch not taken");

$err_no_branch = 0;
$err_no_branch // ( $err_no_branch = -1 );
ok($err_no_branch == 0, "logical // shortcuts on defined false, branch not taken");

my $err_branch;
$err_branch // ( $err_branch = 1 );
ok($err_branch == 1, "logical // takes branch on undef");

is(("100" xor ""), "100", "xor returns the true argument - first");
is(("" xor "100"), "100", "xor returns the true argument - second");
is((0 xor 0.0 xor () xor "" xor "100" xor ""), "100", "xor returns the true argument - one of many");
ok(("100" xor "200") === Nil, "xor with 2 true arguments returns Nil");
ok(("100" xor "200" xor "300") === Nil, "xor with 3 true arguments returns Nil");

{
	my $foo = 42;
	my $bar = $foo || 200;
	is($bar, 42, '|| when expecting an int');
}

{
	my $foo = 0;
	my $bar = $foo || 200;
	is($bar, 200, '|| when expecting an int');
}
