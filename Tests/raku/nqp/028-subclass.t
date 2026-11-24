# Source: vendor/nqp/t/nqp/028-subclass.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; all 9 assertions are kept.
# Changed: `:=` became `=`; the three `$xyzhow.isa($xyz, ABC)` assertions
#   (the metaobject protocol with the object as an argument) became
#   `$xyz.isa(ABC)` and the like: the method of `Mu` answers the same
#   question and returns a `Bool`. `Parent` and `Child` each declare a `$!attr`;
#   they are separate slots, which the last three assertions check.

# class inheritance

use Test;

plan(9);

class ABC {
	method foo() {
		'ok 1';
	}

	method bar() {
		'ok 3';
	}
}

class XYZ is ABC {
	method foo() {
		'ok 2';
	}
}


my $abc = ABC.new();
my $xyz = XYZ.new();

is($abc.foo(), 'ok 1');
is($xyz.foo(), 'ok 2');
is($xyz.bar(), 'ok 3');
ok($xyz.isa(ABC));
ok($xyz.isa(XYZ));
ok(!$abc.isa(XYZ));

class Parent {
	has $!attr;
	method get_parent() {
		$!attr;
	}
	method set_parent($value) {
		$!attr = $value;
	}
	method foo() {
		100;
	}
	method use_class() {
		$?CLASS.foo;
	}
}

class Child is Parent {
	has $!attr;
	method get_child() {
		$!attr;
	}
	method set_child($value) {
		$!attr = $value;
	}
	method foo() {
		200;
	}
}

my $instance = Child.new();
$instance.set_parent(123);
$instance.set_child(456);

ok($instance.get_parent == 123, "we can get the attr from the parent class");
ok($instance.get_child == 456, "...and the child one");
ok($instance.use_class == 100, "you can call methods using \$?CLASS");
