# Source: vendor/nqp/t/nqp/041-flat.t
# License: Artistic 2.0
# Omitted: nothing; the three NQP native lists (nqp::list_i, nqp::list_n,
#   nqp::list_s) are replaced, see below.
# Changed: nqp::list_i(7, 8), nqp::list_n(7.2, 8.3) and nqp::list_s('a', 'b')
#   became ordinary arrays (with Num literals for the num case), still
#   flattened into natively typed parameters (int, num, str).
# Kept as in the source: := on an array and on hash elements (%a<i> := 1).

# flattened arguments

use Test;

plan(12);

sub xyz($x, $y, $z) {
	ok( $x == 7, 'first argument');
	ok( $y == 8, 'second argument');
	ok( $z == 9, 'third argument');
}

sub ijk(:$i, :$j, :$k) {
	ok( $i == 1, 'first named argument');
	ok( $j == 2, 'second named argument');
	ok( $k == 3, 'third named argument');
}

my @a := [7,8,9];
xyz(|@a);

my %a;
%a<i> := 1;
%a<j> := 2;
%a<k> := 3;
ijk(|%a);

sub int_args(int $x, int $y) {
	ok( $x == 7, 'first int argument');
	ok( $y == 8, 'second int argument');
}
my @int_args = 7, 8;
int_args(|@int_args);

sub num_args(num $x, num $y) {
	ok( $x == 7.2, 'first num argument');
	ok( $y == 8.3, 'second num argument');
}
my @num_args = 7.2e0, 8.3e0;
num_args(|@num_args);

sub str_args(str $x, str $y) {
	ok( $x eq 'a', 'first str argument');
	ok( $y eq 'b', 'second str argument');
}
my @str_args = 'a', 'b';
str_args(|@str_args);
