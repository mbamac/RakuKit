# Source: vendor/nqp/t/nqp/080-matches.t
# License: Artistic 2.0
# Omitted (the source plans 12 assertions, 10 are rewritten below):
#   - '.\"!dump_str\" works correctly': !dump_str is a private method of the
#     NQP match class, with no Raku counterpart. The data driver of the
#     qregex files (Tests/raku/qregex/) builds the same dump text from
#     .Str, .from, .list and .hash;
#   - '.dump works correctly' (on a grammar parse result): .dump is NQP
#     specific as well, and the grammar form of it comes back with
#     `.parse` in stage 10.
# Changed: `:=` became `=`; nqp::existskey($match, 'alpha') became
#   $match<alpha>:exists; the loops over the list and the hash of the match
#   are kept, so each runs its assertions once per element.

use Test;

plan(10);
my $match = 'abcdef' ~~ / c(.)<alpha> /;
is( $match, 'cde', "simple match" );
for $match.list {
	is($_, 'd','correct numbered capture');
}
for $match.hash {
	is($_.key, 'alpha','the named capture is named correctly');
	is($_.value, 'e','...and it contains the right things');
}
ok( $match.from == 2, ".from works" );
ok( $match.to == 5, ".to works");
is( $match.orig, "abcdef", ".orig works");
ok( $match.chars == 3, ".chars works");

ok( $match<alpha>:exists, 'existskey on match' );
ok( !($match<beta>:exists), 'existskey on match with missing key' );
