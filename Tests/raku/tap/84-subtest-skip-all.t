use Test;
plan 2;
subtest 'skipped inside', sub {
	plan :skip-all<not needed>;
	ok 0, 'never runs';
};
ok 1, 'after';
