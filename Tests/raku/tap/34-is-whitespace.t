use Test;
plan 4;
is 'ab', 'a b', 'inner space';
is "a\n", 'a', 'trailing newline';
is "a\tb", "a b", 'tab';
is 'x y', 'xy ', 'both sides';
