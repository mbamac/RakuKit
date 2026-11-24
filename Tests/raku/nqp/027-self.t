# Source: vendor/nqp/t/nqp/027-self.t
# License: Artistic 2.0
# Expected values come from running the language.
# Omitted: nothing; all 5 assertions are kept.
# Changed: `:=` became `=`; the source has no `use Test`, the test functions
#   come from the Test module here. `$!abc := 1` is an assignment.
#   `method foo()` returns the assigned 1 so that the `ok` calls on `uno`,
#   `des` and `tres` still see a true value. `Foo.new.quat` reads `$!abc`
#   of a new object, which is undefined: the sum is 2 or 3 with a warning
#   on stderr, as in the source where the value is null.

use Test;

plan(5);

class Foo {
	has $!abc;

	method foo() { $!abc = 1 };

	method uno() {
		self.foo();
	};

	method des() {
		if 1 {
			self.foo();
		}
	};

	method tres($a) {
		if 1 {
			self.foo();
		}
	};

	method quat() {
		for 2,3 -> $a {
			ok($a + $!abc, 'Can access attribute within lexical block');
		}
	}
};

ok(Foo.new.uno, "Can access self within method");
ok(Foo.new.des, "Can access self within sub-block");
ok(Foo.new.tres(42), "Can access self within method with signature");

Foo.new.quat;
