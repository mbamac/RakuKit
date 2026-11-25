# Source: vendor/nqp/t/nqp/045-smartmatch.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: the source matches against an inline `regex abc { ... }`
#   declaration, which Raku does not accept as a term. The named regex is
#   declared first (`my regex abc`) and used as `/^ <abc> /`: the anchor
#   gives the "regex form does not scan" assertion its meaning, because a
#   Raku match always scans. `:=` became `=`. `is($match, 1)` on a negated
#   smartmatch compares a Bool with a number in Raku, so the two assertions
#   compare `+$match`.

use Test;

plan(12);

my regex abc { c(.)e }

my $match = 'cde' ~~ /^ <abc> /;

ok( $match, "simple smart match" );
ok( $match.from == 0, "match has correct .from" );
ok( $match.to == 3, "match has correct .to");
is( $match, 'cde', "match has correct string value" );

$match = 'abcdef' ~~ /^ <abc> /;
ok( !$match, "'regex' form doesn't do :c-like scanning" );

$match = 'abcdef' ~~ / c(.)e /;
ok( $match, "simple smart match, scanning form" );
ok( $match.from == 2, "match has correct .from" );
ok( $match.to == 5, "match has correct .to");
is( $match, 'cde', "match has correct string value" );

$match = 'abcdef' ~~ / '' /;
ok( $match, "successfully match empty string (TT #1376)");

$match = '42' !~~ / 0 /;
is( +$match, 1, "negate smartmatch can work 0" );

$match = '42' !~~ / 42 /;
is( +$match, 0, "negate smartmatch can work 1" );
