use Test;
plan 3;
is 1e0, 1, 'num vs int';
is [1,2], '1 2', 'array vs str';
is '1.0', 1, 'str vs int fails';
