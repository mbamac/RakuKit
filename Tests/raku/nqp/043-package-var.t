# Source: vendor/nqp/t/nqp/043-package-var.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: := became = for the package variables ($GLOBAL::var, $ABC::def,
#   @XYZ::ghi[0], $GLOBAL::context): Raku refuses to bind to a qualified name
#   ("Cannot use bind operator with this left-hand side") but assigns to it.

# Accessing package variables directly

use Test;

plan(4);

our $var;

$GLOBAL::var = 1;
$ABC::def = 2;
@XYZ::ghi[0] = 3;
$GLOBAL::context = 4;


ok( $var == 1, '$GLOBAL::var works');


module ABC {
	our $def;
	ok( $def == 2, '$ABC::def works');
}

module XYZ {
	our @ghi;
	ok( @ghi[0] == 3, '@XYZ::ghi works');
}

ok( $*context == 4, 'contextual in GLOBAL works');
