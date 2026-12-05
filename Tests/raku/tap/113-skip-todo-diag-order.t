use Test;
plan 4;
ok 1, 'one';
todo 'a', 2;
ok 0, 'two';
ok 0, 'three';
skip 'b';
diag 'end';
