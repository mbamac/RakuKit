use Test;
plan 4;
is 1, '1', 'int vs str';
is '1.0', 1, 'str 1.0 vs int';
is 1.0, 1, 'rat vs int';
is 1.5, 1.6, 'rat vs rat';
