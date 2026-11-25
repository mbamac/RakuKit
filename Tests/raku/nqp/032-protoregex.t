# Source: vendor/nqp/t/nqp/032-protoregex.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: `my $/ := ABC.parse(...)` became assignments to a plain variable
#   `$m` (the match is read from it instead of from `$/`); a failed `.parse`
#   returns `Nil` in Raku, and `!Nil` is true as the source expects.
# Known difference: the assertion 'correct proto candidate match' reads
#   `$<symbols><sym>`. The default front-end of Rakudo does not keep the
#   capture `<sym>` of the proto candidate in the match and fails this one
#   assertion; the other front-end (`RAKUDO_RAKUAST=0`) passes all 7. The
#   criterion for this file is therefore the older front-end.

use Test;

plan(7);

grammar ABC {

	token TOP { <symbols> .* }

	proto token symbols { <...> }

	token symbols:sym<abc>  { <sym> }
	token symbols:sym<a>    { <sym> }
	token symbols:sym<bang> { $<sym>=['!'] }
	token symbols:sym<===>  { <sym> }
}


my $m = ABC.parse('abcdef');
ok( ?$m ,           'successfully matched grammar' );
is( $m, 'abcdef', 'successful string match' );
is( $m<symbols>, 'abc', 'successful protoregex match');
is( $m<symbols><sym>, 'abc', 'correct proto candidate match' );

$m = ABC.parse('adef');
ok( ?$m ,           'successfully matched grammar' );

$m = ABC.parse('xxx');
ok( !$m ,           'successfully failed protoregex match' );

$m = ABC.parse('xxx', :rule<symbols>);
ok( !$m ,           'successfully failed protoregex match' );
