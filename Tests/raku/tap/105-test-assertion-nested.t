use Test;
plan 5;
sub inner($v) is test-assertion {
	is $v, 1, 'inner';
}
sub outer($v) is test-assertion {
	inner($v);
}
sub plain-outer($v) {
	inner($v);
}
outer(2);
plain-outer(3);
sub plain-inner($v) {
	ok $v, 'plain inner';
}
sub trait-outer($v) is test-assertion {
	plain-inner($v);
}
trait-outer(0);
outer(0);
is 1, 2, 'direct';
