# Source: vendor/nqp/t/nqp/036-callable.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: a semicolon after the block bound to $sub (Raku does not end the
#   statement at a closing brace that is part of an expression).

# postcircumfix:<( )>

use Test;

plan(1);

my $sub := { ok(1, 'works'); };
$sub();
