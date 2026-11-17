# Source: vendor/nqp/t/nqp/096-array-methods.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: in Raku .push and .unshift return the array, not the pushed value,
#   so the two assertions that check the return value compare the returned
#   array (joined) instead; nqp::join(',', @array) became @array.join(',').
# Kept as in the source: a method name computed at run time (@array."$name"("e")).

use Test;

plan(9);
my @array;
@array.push("a");
is(@array.push("b").join(','), 'a,b', 'push returns the array');
@array.push("c");

is(@array.join(","), 'a,b,c', '...and inserts elements');
is('a', @array.shift, '.shift returns the right value');
is(@array.join(","), 'b,c', '...and removes the element');
is(@array.unshift('0').join(','), '0,b,c', 'unshift returns the array');
is(@array.join(","), '0,b,c', '...and inserts the element');
is('c', @array.pop, '.pop the right value');
is(@array.join(","), '0,b', '...and removes the element');

my $calculated := 'pu' ~ 'sh';
@array."$calculated"("e");

is(@array.join(","), '0,b,e', "calling a method with a runtime determined method name on an array");
