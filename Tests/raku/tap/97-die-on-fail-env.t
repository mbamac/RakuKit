BEGIN %*ENV<RAKU_TEST_DIE_ON_FAIL> = 1;
use Test;
plan 3;
ok 1, 'passes';
ok 0, 'fails and stops';
ok 1, 'never runs';
