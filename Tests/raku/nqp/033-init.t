# Source: vendor/nqp/t/nqp/033-init.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing.
# Changed: `:=` became `=`. The inner `our $foo;` declarations inside the INIT
# block were dropped: in Raku they create an alias that the assignment does not
# reach, so the INIT blocks use the outer package variable directly.

use Test;

# Test INIT blocks

INIT plan(4);

our $foo;

ok($foo == 2, 'after second INIT block');

INIT {
	ok($foo == 0, 'first INIT');
	$foo = 1;
}

$foo = 3;

INIT ok($foo++, 'after first INIT but before mainline');

ok($foo == 3, 'After everything else');
