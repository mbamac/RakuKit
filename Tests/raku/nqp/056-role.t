# Source: vendor/nqp/t/nqp/056-role.t
# License: Artistic 2.0
# Expected values come from running the language.
# The source plans 18 assertions; all 18 are kept (plan 18).
# Omitted: nothing.
# Changed: `:=` became `=` (the attribute set in `set_attr`; the binding of
#   `$x` in the source tests nothing about binding). `X.HOW.does(X, R)` became
#   `X.^does(R)`, `$?CLASS.HOW.name($?CLASS)` became `$?CLASS.^name`,
#   `$?PACKAGE.HOW.name($?PACKAGE)` became `$?PACKAGE.^name`, and
#   `nqp::istype(a, b)` became `a ~~ b`. The class `X` of the source is
#   named `PackageUser`, because `X` is also the namespace of the exception
#   classes. The last two assertions asked `role_typecheck_list` for the roles
#   a role does; they ask `.^roles` instead (it lists the roles a role does,
#   directly and through other roles, so `Baz.^roles` is `(Bar Foo)`).

use Test;

plan(18);

role R1 {
	has $!a;
	method role_meth() { "called role method" }
	method get_attr() { $!a }
	method set_attr($v) { $!a = $v }
	method where() { "method in " ~ $?CLASS.^name }
	method override_me() { "role's method - OH NO" }
}

class CL1 does R1 { }
class CL2 does R1 {
	method override_me() { "class method beat role one - YAY" }
}

ok(CL1.^does(R1));
ok(CL2.^does(R1));

my $x = CL1.new();
is($x.role_meth(), "called role method");
$x.set_attr("yay composed attrs");
is($x.get_attr(), "yay composed attrs");

is(CL1.where(), "method in CL1");
is(CL2.where(), "method in CL2");
is(CL2.override_me(), "class method beat role one - YAY");


role R3 { method a() { 1 }; method c() { 'wtf' } }
role R4 { method b() { 2 }; method c() { 'wtf' } }
class C3 does R3 does R4 { method c() { 'resolved' } }
ok(C3.a() == 1);
ok(C3.b() == 2);
is(C3.c(), 'resolved');

ok(!C3.^does(R1));
ok(C3.^does(R3));
ok(C3.^does(R4));

role Foo {
}
class Parent does Foo {
}
class Child is Parent {
};

ok(Parent ~~ Foo, 'type check with a role directly on class');
ok(Child ~~ Foo, 'type check with a role on a parent class');

role PackageUsingRole {
	method name() {
		$?PACKAGE.^name;
	}
}
class PackageUser does PackageUsingRole {
}
is(PackageUser.name(), 'PackageUsingRole', 'using $?PACKAGE from a role');

role Bar does Foo { }
role Baz does Bar { }

my @roles = Baz.^roles;
ok(@roles[0] === Bar, 'role list includes roles done');
ok(@roles[1] === Foo, 'role list includes roles done by roles done');
