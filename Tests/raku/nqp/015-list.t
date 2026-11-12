# Source: vendor/nqp/t/nqp/015-list.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: the list is an array (for @list instead of for $list: a scalar
#   holding a list is one element in Raku); := became =;
#   plan(3) became a hand-written "1..3" line because the "ok" lines are
#   printed by the test itself (no Test module).

# lists and for

say('1..3');

my @list = (1,2,3);
my $indexer = 0;

for @list {
	print("ok "); print($_); say(" checking loop via indices");
}
