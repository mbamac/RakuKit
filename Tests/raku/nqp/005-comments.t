# Source: vendor/nqp/t/nqp/005-comments.t
# License: Artistic 2.0
# Omitted: the assertions that sit in indented or nested Pod (source "ok 8" to
#   "ok 16" and the commented-out "ok 7" probe); the level covers only '#'
#   comments and simple =begin comment ... =end comment blocks.
# Omitted: the one-line forms "=for comment TEXT" and "=comment TEXT" (the
#   reference implementation rejects them at compile time in both front-ends).
#   The paragraph form "=for comment" and the empty "=comment" are kept.
# Kept as in the source: TAP is written by hand with say (no Test module).
# Renumbered: the remaining assertions are numbered 1 to 7 in order.

# check comments

say('1..7');

#Comment preceding
say("ok 1");

say("ok 2"); #Comment following

#say("not ok 3");
#          say("not ok 4");

{ say('ok 3'); } # comment
{ say('ok 4'); }

=for comment
say("not ok 5");

=begin comment
say("not ok 7");

say("not ok 8");
=end comment

say("ok 5");

=begin comment
=end comment
say("ok 6");

=comment

say("ok 7");
