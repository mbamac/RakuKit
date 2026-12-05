use Test;
plan 3;
class Checker {
	method check($v) is test-assertion {
		ok $v, 'method with trait';
	}
	method plain($v) {
		ok $v, 'method without trait';
	}
}
Checker.new.check(0);
Checker.new.plain(0);
my $anon = sub ($v) is test-assertion {
	ok $v, 'anonymous with trait';
};
$anon(0);
