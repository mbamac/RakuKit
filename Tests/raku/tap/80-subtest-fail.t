use Test;
plan 2;
subtest 'inner fails', {
	plan 2;
	ok 1, 'first';
	ok 0, 'second';
};
ok 1, 'after';
