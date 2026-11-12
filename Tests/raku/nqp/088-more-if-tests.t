# Source: vendor/nqp/t/nqp/088-more-if-tests.t
# License: Artistic 2.0
# Omitted: nothing.
# Changed: := became =;
#   nqp::list() became the empty list ();
#   nqp::islist(X) became X ~~ List;
#   sub log was renamed to sub record (it would shadow the built-in log);
#   nqp::ifnull(A, B) became A // B, and nqp::null() became Any (an undefined
#   value), which is what // tests for.

use Test;

plan(10);
my $foo = 0;
1 if $foo++;
ok($foo == 1, "the if condition is evaluated once");

if "value001" -> $value {
	is($value, "value001", "if statement with an arrow");
} else {
}

if 0 -> $value {
} elsif 0 -> $value {
} elsif "value002" -> $value {
	is($value, "value002", "elsif statement with an arrow");
}

if () {
} else -> $list {
	ok($list ~~ List, "else with an arrow");
}

unless () -> $list {
	ok($list ~~ List, "unless with an arrow");
}

my $count = 0;

sub side-effect() {
	$count = $count + 10;
	"value003";
}

if side-effect() -> $value {
	is($value, "value003", "we get the correct value without reinvoking sideffect");
}

ok($count == 10, "side effect happens once");

my $log = '';
sub record($msg, $value) {
	$log = $log ~ $msg;
	$value;
}

is(record('a', Any) // record('b', 'value1'), 'value1', 'ifnull with null');
is(record('c', 'value2') // record('d', 'value3'), 'value2', 'ifnull without null');
is($log, 'abc', 'only the right things are evaled');
