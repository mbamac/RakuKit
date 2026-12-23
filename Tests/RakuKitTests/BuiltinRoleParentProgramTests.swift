// Programs about classes that inherit from a built-in role (`is Real`,
// `is Numeric`, `is Rational`): the methods they get, their place in the
// method resolution order, and that such a class changes nothing for classes
// that do the role or for plain numbers, also in later runs of the same
// interpreter.
//
// Expected values come from running the language, not from the code under
// test.

import RakuKit
import Testing

@Suite("Programs: classes that inherit from a built-in role")
struct BuiltinRoleParentProgramTests {
	static let inheritanceCases: [PrintedCase] = [
		PrintedCase("class D is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; say D.^roles(:local).elems; say D.^parents.map(*.^name).join(' '); say D.does(Real), ' ', D.does(Numeric)", "0\nReal\nTrue True\n"),
		PrintedCase("class D is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; say D.new(2).value; say D.new(2).Num.raku; say (D.new(4) * D.new(3)).raku; say D.new(4.5e0).Int; say D.new(-4).abs.raku; say D.new(4).Str; say D.new(4) < 5; say D.new(4) == 4", "2\n2e0\n12e0\n4\n4e0\n4\nTrue\nTrue\n"),
		PrintedCase("class D is Real { has $.value; multi method new($value is copy) { self.bless(:$value) }; multi method Bridge() { self.value.Num } }; say D.new(4).Real::Num.raku; say D.new(4.5e0).floor; say D.new(0).sin.raku; say D.can('sqrt').elems > 0", "4e0\n4\n0e0\nTrue\n"),
		PrintedCase("class D is Real { method Bridge { 3e0 } }; sub f(Real $x) { $x.Num }; sub g(Numeric $x) { $x + 0 }; multi m(Real $x) { 'Real' }; multi m(Any $x) { 'Any' }; say f(D.new).raku; say g(D.new).raku; say m(D.new)", "3e0\n3e0\nReal\n"),
		PrintedCase("class G is Numeric { method Numeric { 7 } }; say G.^mro.map(*.^name).join(' '); say G.^roles.map(*.^name).join(' '); say G.new ~~ Numeric, ' ', G.new ~~ Real; say G.new + 1; say G.new.Numeric", "G Numeric Any Mu\nNumeric\nTrue False\n8\n7\n"),
		// The order of the parents decides between a method of a class and one of the role.
		PrintedCase("class P { method sqrt { 'P' }; method own { 'own' } }; class Q is P is Real { method Bridge { 4e0 } }; class Q2 is Real is P { method Bridge { 4e0 } }; say Q.new.sqrt; say Q2.new.sqrt.raku; say Q.new.own; say Q.^mro.map(*.^name).join(' ')", "P\n2e0\nown\nQ P Real Any Mu\n"),
		PrintedCase("class T1 is Real { method Bridge { 4e0 } }; class T2 is Real { method Bridge { 9e0 } }; say T1.new.sqrt, ' ', T2.new.sqrt, ' ', T1.new + T2.new", "2 3 13\n"),
		PrintedCase("class T is Real { method Bridge { 4e0 }; method sqrt { 'mine' } }; say T.new.sqrt", "mine\n"),
		PrintedCase("class R is Rational { }; say R.^mro.map(*.^name).join(' ')", "R Rational Any Mu\n"),
	]

	@Test("the methods, roles and resolution order of an heir", arguments: BuiltinRoleParentProgramTests.inheritanceCases)
	func inheritance(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let typeObjectCases: [PrintedCase] = [
		// The role itself answers the same whether or not a class inherits
		// from it.
		PrintedCase("for <sqrt exp log log2 log10 sin> -> $m { try { Real.\"$m\"().sink; CATCH { default { say .^name } } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Numeric::Uninitialized\n"),
		PrintedCase("class D is Real { method Bridge { 3e0 } }; for <sqrt exp log log2 log10 sin> -> $m { try { Real.\"$m\"().sink; CATCH { default { say .^name } } } }", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Numeric::Uninitialized\n"),
		PrintedCase("class D is Real { method Bridge { 3e0 } }; try { D.sqrt.sink; CATCH { default { say .^name } } }", "X::Multi::NoMatch\n"),
		// A class that says its number with `Num` and not with `Bridge`.
		PrintedCase("class N does Real { method Num { 4e0 } }; for <sqrt exp log log2 log10> -> $m { try { N.\"$m\"().sink; CATCH { default { say .^name } } } }; say N.new.sqrt; say N.new.log2", "X::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\nX::Multi::NoMatch\n2\n2\n"),
	]

	@Test("functions on the type object of an heir and of the role", arguments: BuiltinRoleParentProgramTests.typeObjectCases)
	func typeObjects(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase("class I is Real { method Bridge { 4e0 } }; class J does Real { method Bridge { 9e0 } }; for I, J -> \\t { say t.new.sqrt, ' ', t.new + 1, ' ', t.new ~~ Real; say t.^mro.map(*.^name).join(' '); say t.^roles.map(*.^name).join(' ') }", "2 5 True\nI Real Any Mu\nReal Numeric\n3 10 True\nJ Any Mu\nReal Numeric\n"),
		PrintedCase("class J does Real { method Bridge { 9e0 } }; class I is Real { method Bridge { 4e0 } }; for J, I -> \\t { say t.new.sqrt, ' ', t.new + 1, ' ', t.new ~~ Real; say t.^mro.map(*.^name).join(' '); say t.^roles.map(*.^name).join(' ') }", "3 10 True\nJ Any Mu\nReal Numeric\n2 5 True\nI Real Any Mu\nReal Numeric\n"),
		// Plain numbers stay as they were. The role Rational is shown without
		// its parameters: a deliberate difference of this program, whose
		// numeric roles are not parameterized per type of number.
		PrintedCase("class I is Real { method Bridge { 4e0 } }; say 1.^mro.map(*.^name).join(' '); say 1.^roles.map(*.^name).join(' '); say 1.5.^roles.map(*.^name).join(' ')", "Int Cool Any Mu\nReal Numeric\nRational Real Numeric\n"),
		PrintedCase("class I is Real { method Bridge { 4e0 } }; say 1 ~~ Real; say Real.^name; say 2.sqrt; say (1, 2).sum; multi m(Int $x) { 'Int' }; multi m(Real $x) { 'Real' }; say m(1), ' ', m(1.5), ' ', m(I.new)", "True\nReal\n1.4142135623730951\n3\nInt Real Real\n"),
		PrintedCase("use Test; class I is Real { method Bridge { 2e0 } }; is-approx I.new, 2e0, 'heir'; is-approx I.new.sqrt, 2e0.sqrt, 'root'; done-testing", "ok 1 - heir\nok 2 - root\n1..2\n"),
	]

	@Test("classes that inherit and classes that do, plain numbers, and Test", arguments: BuiltinRoleParentProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("an heir declared in one run leaves the next run of the interpreter as it should be")
	func laterRun() throws {
		let host = try CollectedInterpreter()
		let first = host.run("class I is Real { method Bridge { 4e0 } }; say I.new.sqrt; say I.^mro.map(*.^name).join(' ')")
		#expect(first.error == nil, "\(String(describing: first.error))")
		#expect(first.printed == "2\nI Real Any Mu\n")
		let second = host.run("class K is Real { method Bridge { 9e0 } }; class J does Real { method Bridge { 16e0 } }; say K.new.sqrt, ' ', K.new + 1; say J.new.sqrt, ' ', J.new + 1; say K.^mro.map(*.^name).join(' '); say J.^mro.map(*.^name).join(' '); say K.^roles.map(*.^name).join(' '); say J.^roles.map(*.^name).join(' '); say 1 ~~ Real, ' ', 2.sqrt")
		#expect(second.error == nil, "\(String(describing: second.error))")
		#expect(second.printed == "3 10\n4 17\nK Real Any Mu\nJ Any Mu\nReal Numeric\nReal Numeric\nTrue 1.4142135623730951\n")
	}
}
