BEGIN %*ENV<RAKU_TEST_DIE_ON_FAIL> = 1;
use Test;
plan 3;
todo 'r';
ok 0, 'todo does not stop';
ok 1, 'continues';
is 1, 2, 'stops';
