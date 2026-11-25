# Source: vendor/nqp/t/nqp/072-rolehow.t
# License: Artistic 2.0
# Expected values come from running the language.
# The source plans 12 assertions; all 12 are kept (plan 12).
# Omitted: the unused `$method` and `$name` variables (the method name of the
#   role is not checked in the source).
# Changed: `:=` became `=`. `Foo.HOW.methods(Foo)` became `Foo.^methods`,
#   `$a.HOW.mixin($a, R)` became `$a does R` (in place, as in the source),
#   `.HOW.name($a)` became `$a.^name`, `.HOW.parents($a, :local(1))` and
#   `.HOW.roles($a, :local(1))` became `.^parents(:local)` and
#   `.^roles(:local)`; `nqp::elems(x)` became `x.elems`.

use Test;

plan(12);

role Foo {
	method additional() {
		"hey new method!"
	}
}
role BarOverride {
	method bar() {
		200;
	}
}
class Bar {
	method bar() {
		100;
	}
}

my $methods = Foo.^methods;
ok($methods.elems == 1, 'Foo has only one method');

my $a = Bar.new();
ok($a.bar == 100);
$a does BarOverride;
is($a.^name, 'Bar+{BarOverride}', 'the role name is part of the generated class name');

my $parents = $a.^parents(:local);
ok($parents.elems == 1, "the generated class has only one parent");
is($parents[0].^name, 'Bar', "...and it's the correct one");

my $roles = $a.^roles(:local);
ok($roles.elems == 1, "the generated class does only one role");
is($roles[0].^name, 'BarOverride', "...and it's the correct one");

ok($a.bar == 200);

my $b = Bar.new();
$b does Foo;
ok($b.bar == 100, 'we can use non overriden methods');
is($b.additional, 'hey new method!', 'new methods are inserted');

$b does BarOverride;
ok($b.bar == 200, 'we can apply two roles to one object');
is($b.^name, 'Bar+{Foo}+{BarOverride}', 'both role names are part of the generated class name');
