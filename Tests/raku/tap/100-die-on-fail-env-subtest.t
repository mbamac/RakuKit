BEGIN %*ENV<RAKU_TEST_DIE_ON_FAIL> = 1;
use Test;
plan 2;
subtest 'inner failure does not stop inside', {
	plan 2;
	ok 0, 'inner fails';
	ok 1, 'inner continues';
};
ok 1, 'never runs';
