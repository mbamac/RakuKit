# Source: vendor/nqp/t/nqp/038-quotes.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: := became =;
#   nqp::islist(X) became X ~~ List;
#   in qq{...} the inner {3+$num} is not a closure in Raku: with braces as the
#   delimiters, inner braces are a nested delimiter pair and stay literal, so
#   the expected value of that one assertion keeps the braces (the variable
#   inside them is still interpolated, the arithmetic is not evaluated).

use Test;

# interpolating quotes

plan(17);

my $abc = 'abc';

is( "xxx$abc", 'xxxabc', "basic scalar interpolation" );

is( qq{xxx $abc zzz}, 'xxx abc zzz', 'basic qq{} interpolation' );

my $num = 5;

is( "xxx {3+$num} zzz", 'xxx 8 zzz', "basic closure interpolation" );

is( qq{$abc xxx {3+$num} zzz$num}, 'abc xxx {3+5} zzz5', 'qq{} keeps inner braces as nested delimiters' );
is( qq ($abc xxx {3+$num} zzz$num), 'abc xxx 8 zzz5', 'qq () closure interpolation' );
is( qq/$abc xxx {3+$num} zzz$num/, 'abc xxx 8 zzz5', 'qq// closure interpolation' );

is( q{$abc xxx {3+$num} zzz},  '$abc xxx {3+$num} zzz', 'basic q{}  closure without interpolation' );
is( q ($abc xxx {3+$num} zzz), '$abc xxx {3+$num} zzz', 'basic q () closure without interpolation' );
is( q/$abc xxx {3+$num} zzz/,  '$abc xxx {3+$num} zzz', 'basic q//  closure without interpolation' );

is( q ($hi), '$hi', "basic q () doesn't interpolate.");
is( q/$hi/, '$hi', "basic q// doesn't interpolate.");
is( q{$hi}, '$hi', "basic q{} doesn't interpolate.");
is( q ($num), '$num', "basic q () doesn't interpolate.");
is( q/$num/, '$num', "basic q// doesn't interpolate.");
is( < a >, 'a', 'spaces around individual element stripped');

ok( +< a b > == 2, 'angle quotes correctly produce list');

ok( < > ~~ List, 'empty angle quotes correctly produce list');
