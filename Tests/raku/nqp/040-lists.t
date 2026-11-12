# Source: vendor/nqp/t/nqp/040-lists.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: := became =;
#   nqp::islist(X) became X ~~ List, nqp::ishash(X) became X ~~ Hash;
#   the slurpy parameter sub xyz(*@a) (a later stage) became a positional
#   parameter wrapped into a one-element list, so the three assertions about
#   an array that stays a single element stay.

use Test;

plan(18);

my $a;
$a = (8);
ok( !($a ~~ List), 'basic parens');

$a = (8,9);
ok( $a ~~ List, 'paren list');
ok( +$a == 2, 'paren list elems' );

$a = (8,);
ok( $a ~~ List, 'paren comma');
ok( +$a == 1, 'paren comma' );

$a = ();
ok( $a ~~ List, 'empty parens');
ok( +$a == 0, 'paren list elems' );

$a = [8];
ok( $a ~~ List, 'brackets of one elem');
ok( +$a == 1, 'brackets of one elem' );

$a = [7,8,9];
ok( $a ~~ List, 'brackets of 3 elems');
ok( +$a == 3, 'brackets of 3 elems' );

$a = [];
ok( $a ~~ List, 'brackets of 0 elems');
ok( +$a == 0, 'brackets of 0 elems' );

$a = {};
ok( $a ~~ Hash, 'empty braces');

$a = { 1 };
ok( !($a ~~ Hash), 'non-empty braces');

sub xyz($x) {
	my @a = ($x,);
	ok( +@a == 1, "brackets as single argument #1" );
	ok( +@a[0] == 2, "brackets as single argument #2");
	ok( @a[0][1] eq 'b', "brackets as single argument #3");
}

xyz(['a', 'b']);
