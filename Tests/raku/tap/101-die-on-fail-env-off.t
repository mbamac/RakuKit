BEGIN %*ENV<RAKU_TEST_DIE_ON_FAIL> = 0;
use Test;
plan 2;
ok 0, 'fails';
ok 1, 'continues';
