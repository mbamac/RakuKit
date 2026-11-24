# Source: vendor/nqp/t/nqp/035-prefix-sigil.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: the `%( ... )` half mentioned in the source comment has no
#   assertion in the source and is not added here.
# Changed: `:=` became `=`. TAP is written by hand with print, as in the
#   source. `@( $xyz )` calls the `list` method of the object in Raku too,
#   so the loop prints "ok 1" (two items, "ok " and "1").

# prefix sigils like @(...) and %(...)

say('1..1');

class XYZ {
	method list() {
		'ok ', '1';
	}
}

my $xyz = XYZ.new();

for @( $xyz ) {
	print( $_ );
}
print( "\n" );
