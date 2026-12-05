use Test;
plan 1;
subtest 'wrong plan', {
	plan 3;
	ok 1;
};
