use Test;
plan 3;
sub check($v) {
	ok $v, 'from sub';
}
check(0);
ok(
	0,
	'spread');
is 1,
	2,
	'is spread';
