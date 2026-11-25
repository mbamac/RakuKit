# Source: vendor/nqp/t/nqp/066-pararole.t
# License: Artistic 2.0
# Omitted (the source plans 7 assertions, 5 are rewritten below):
#   - the two assertions of ParaNameTest ('parametric method name handling
#     works (1)' and '(2)'): the role declares `method ::($n)() { $rv }`, a
#     method whose name is the role parameter. Raku does not allow this (the
#     older front-end of Rakudo refuses to compile it, "Name ::($n) is not
#     compile-time known, and can not serve as a method name"; the default
#     one compiles it, but the mixed-in object has no such method), and no
#     other form keeps the meaning.
# Changed:
#   - `$a.HOW.mixin($a, Role.HOW.curry(Role, args))` became
#     `$a does Role[args]`, a mixin of a parametric role into an object;
#   - the grammar mixin `Grammar.HOW.mixin(Grammar, Role.HOW.curry(...))`
#     became a derived grammar `grammar Derived is Base does Role[args]`;
#   - the NQP `parse` does not demand that the whole text is used, the Raku
#     one does, so TOP takes the rest of the text with `.*` and the
#     assertions read the captured `<foo>`;
#   - in Rakudo an interpolated variable ends the declarative prefix of a
#     token, so the candidate `{ $x }` of the role has no prefix and loses
#     to `sym<a>`. The candidate is therefore `{ ab $x }` with the
#     argument 'c': its declarative prefix 'ab' is longer than the one of
#     `sym<a>`, and the parameter is still used in the match, so the result
#     is 'abc';
#   - the last assertion ('... with parametrized method name') used a role
#     whose token name is a parameter, which Raku does not allow (see above);
#     the role keeps two parameters, both interpolated behind the prefix
#     'ab' (`{ ab $p $q }`, arguments 'c' and 'd'), and is mixed in the
#     same way.

use Test;

plan(5);

role ParaTest[$a] {
	method m() { $a }
}

class A {
}

my $a1 = A.new();
my $a2 = A.new();
$a1 does ParaTest["foo"];
$a2 does ParaTest["bar"];
is($a1.m, "foo", "mixin of parametric role with first arg");
is($a2.m, "bar", "mixin of parametric role with second arg");

grammar LolGrammar {
	token TOP { <foo> .* }
	proto token foo {*}
	token foo:sym<a> { <sym> }
}
role AnotherFoo[$x] {
	token foo:sym<more> { ab $x }
}
is(~LolGrammar.parse('abc')<foo>, 'a', "parametric mixin/grammar/LTM interaction (sanity)");
grammar Derived is LolGrammar does AnotherFoo['c'] { }
is(~Derived.parse('abc')<foo>, 'abc', "parametric mixin/grammar/LTM interaction");


grammar LolerGrammar {
	token TOP { <foo> .* }
	proto token foo {*}
	token foo:sym<a> { <sym> }
}
role YetAnotherFoo[$p, $q] {
	token foo:sym<more> { ab $p $q }
}
grammar Both is LolerGrammar does YetAnotherFoo['c', 'd'] { }
is(~Both.parse('abcd')<foo>, 'abcd', "parametric mixin/grammar/LTM interaction with two parameters");
