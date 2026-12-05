use Test;
plan 2;
subtest 'inner passes', {
	plan 2;
	ok 1, 'first';
	ok 1, 'second';
};
ok 1, 'after';
