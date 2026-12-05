use Test;
plan 3;
ok 1, 'before';
bail-out 'stopping here';
ok 1, 'never runs';
