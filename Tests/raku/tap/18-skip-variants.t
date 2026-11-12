use Test;
plan 6;
skip 'reason one';
skip 'reason two', 2;
skip;
skip 1;
skip '', 1;
skip 'has # hash', 1;
