use Test;
plan 6;
is-deeply 1, 1, 'ints equal';
is-deeply 1, 1.0, 'int vs rat';
is-deeply 'a', 'a', 'strs equal';
is-deeply 1, '1', 'int vs str';
is-deeply True, True, 'bools equal';
is-deeply Nil, Nil, 'nil';
