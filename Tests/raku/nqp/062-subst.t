# Source: vendor/nqp/t/nqp/062-subst.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: rewritten from scratch on the method `.subst`. The source calls
#   the NQP function subst($str, /re/, $replacement, :global); in Raku the
#   same operation is $str.subst(/re/, $replacement, :g). A closure as the
#   replacement receives the match, as in the source. `:=` became `=`.
#   `$i++` returns the old value, so the closure result is 0 for the first
#   and only replacement, as in the source. One assertion was added at the
#   end (:g together with a closure), so the plan is 8 instead of 7.

use Test;

plan(8);

my $str = 'hello';

is($str.subst(/h/, 'f'), 'fello', 'We can use subst');
is($str, 'hello', '.. without side effect');

is($str.subst(/l/, 'r', :g), 'herro', 'We can use subst to replace all matches');

my $i = 0;
is($str.subst(/l/, -> $m {$i++}), 'he0lo', 'We can have a closure as replacement');
ok($i == 1, '.. and $i updated');

is($str.subst(/FOO/, 'BAR'), 'hello', "Non-existing string doesn't clobber string");
is($str.subst(/FOO/, 'BAR', :g), 'hello', "Non-existing string doesn't clobber string globally");

# Added: the source has no case that combines :g with a closure; with :g the
# closure runs once per match, in order.
my $j = 0;
is($str.subst(/l/, -> $m {$j++}, :g), 'he01o', 'A closure replacement runs for every match with :g');
