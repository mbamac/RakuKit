# Source: vendor/nqp/t/nqp/080-matches.t
# License: Artistic 2.0
# Omitted (the source plans 12 assertions, 10 are rewritten below):
#   - '.\"!dump_str\" works correctly': !dump_str is a private method of the
#     NQP match class, with no Raku counterpart. The data driver of the
#     qregex files (Tests/raku/qregex/) builds the same dump text from
#     .Str, .from, .list and .hash;
#   - the call of the NQP method `.dump` in '.dump works correctly': in Raku
#     `.dump` is not the NQP method (it fails on a parse result). The
#     assertion is kept for the grammar, and builds the same text from the
#     list and the hash of the match, as the qregex driver does.
# Changed: `:=` became `=`; nqp::existskey($match, 'alpha') became
#   $match<alpha>:exists; the loops over the list and the hash of the match
#   are kept, so each runs its assertions once per element. The grammar ABC
#   is a `grammar` again and its result comes from `ABC.parse('ok 123')`.

use Test;

plan(11);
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

grammar ABC {
	token TOP { (o)(k) ' ' <integer> }
	token integer { \d+ }
}

$match = ABC.parse('ok 123');
my $dump = '';
my $index = 0;
for $match.list -> $value {
	$dump ~= "- $index: $value\n";
	$index++;
}
for $match.hash {
	$dump ~= "- " ~ $_.key ~ ": " ~ $_.value ~ "\n";
}
is($dump, "- 0: o\n- 1: k\n- integer: 123\n", "the list and the hash of a grammar parse result hold the captures");
