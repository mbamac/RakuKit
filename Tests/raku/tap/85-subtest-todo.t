use Test;
plan 2;
todo 'r';
subtest 'todo subtest', {
	plan 1;
	ok 0, 'fails under todo';
};
ok 1, 'after';
