use Test;
plan 1;
subtest 'outer', {
	plan 1;
	subtest 'inner', {
		plan 1;
		ok 0, 'leaf fails';
	};
};
