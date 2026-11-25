# Source: vendor/nqp/t/nqp/065-how.t
# License: Artistic 2.0
# Expected values come from running the language.
# The source plans 10 assertions; 7 are kept (plan 7).
# Omitted (NQP-specific; 3 assertions):
#   - 'attributes are NQPAttributes': the class of an attribute object is
#     `NQPAttribute` in NQP and `Attribute` in Raku;
#   - 'the right numer of attributes after adding' and 'we can add an
#     attribute': `add_attribute` on an object whose class is already
#     composed is a call of the metamodel, not of the language.
# Changed: `.HOW.attributes($o, :local(1))` became `$o.^attributes(:local)`
#   and `.HOW.parents($o, ...)` became `$o.^parents(...)`;
#   `$p.HOW.name($p)` became `$p.^name`; `nqp::elems(x)` became `x.elems`.
#   `:=` became `=`. The `>= 3` check of the parents counts `NQPMu` in NQP;
#   the default `.^parents` of Raku leaves out `Any` and `Mu`, so the check
#   asks for `:all` (Descendant's parents are Bar, Foo, Any and Mu: 4).

use Test;

plan(7);

class Foo {
	has $!foo_attr;
}
class Bar is Foo {
	has $!bar_attr;
}

my $foo = Foo.new();
my @Foo-attrs = $foo.^attributes(:local);
is(@Foo-attrs[0].name, '$!foo_attr', "we can get an attribute");
my $bar = Bar.new();
ok(+$bar.^attributes(:local) == 1, "we only get local attributes");
ok(+$bar.^attributes(:!local) == 2, "we get all attributes");
ok($bar.^attributes.elems == 2, "we can skip :local");

class Descendant is Bar {
}

my $d = Descendant.new();
ok($d.^parents(:all).elems >= 3); # Bar, Foo, Any, Mu
ok($d.^parents(:local).elems == 1, 'right number of local parents');
my $local_parents = $d.^parents(:local);
is($local_parents[0].^name, 'Bar', 'we can get the name of a parent');
