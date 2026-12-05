use Test;
plan 5;
eval-lives-ok '1 + 1', 'lives';
eval-lives-ok 'die "boom"', 'dies';
eval-lives-ok '1 1', 'syntax error';
eval-lives-ok '1';
eval-lives-ok 'die "x"';
