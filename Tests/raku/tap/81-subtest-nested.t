use Test;
plan 2;
subtest 'outer', {
	plan 2;
	subtest 'middle', {
		plan 2;
		ok 1, 'deep';
		subtest 'innermost', {
			plan 1;
			ok 1, 'leaf';
		};
	};
	ok 1, 'outer test';
};
ok 1, 'after';
