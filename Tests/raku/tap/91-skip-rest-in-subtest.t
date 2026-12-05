use Test;
plan 2;
subtest 'sub', {
	plan 3;
	ok 1;
	skip-rest 'rest skipped';
};
ok 1, 'after';
