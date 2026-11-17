# Source: vendor/nqp/t/nqp/063-slurp.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: the source slurps itself and expects its own length; a test with a
#   header cannot keep a fixed length, so this one slurps the data file
#   063-slurp.txt (234 characters, ASCII) that lies next to it. The path is
#   relative to the project root, which is the working directory of
#   scripts/compare.sh when it is called as
#   "scripts/compare.sh Tests/raku/nqp/063-slurp.t" from the project root
#   (the same way the source uses a path relative to the repository root).
#   nqp::chars became .chars; two assertions on the content were added.

use Test;

plan(3);

my $content := slurp("Tests/raku/nqp/063-slurp.txt");
ok($content.chars == 234, "File slurped");
ok($content.substr(0, 9) eq 'This file', "File starts as expected");
ok($content.substr(221) eq "End of data.\n", "File ends as expected");
