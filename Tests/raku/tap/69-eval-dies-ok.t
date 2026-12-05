use Test;
plan 5;
eval-dies-ok 'die "x"', 'dies';
eval-dies-ok '1', 'lives';
eval-dies-ok '1 1', 'syntax error dies';
eval-dies-ok 'die "x"';
eval-dies-ok '1 + 1';
