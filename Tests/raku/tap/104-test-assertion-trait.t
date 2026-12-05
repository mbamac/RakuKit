use Test;
plan 4;
sub check($v) is test-assertion {
	ok $v, 'helper with trait';
}
check(0);
check(1);
check(
	0);
sub plain($v) {
	ok $v, 'helper without trait';
}
plain(0);
