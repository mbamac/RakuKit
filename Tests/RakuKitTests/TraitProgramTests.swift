// Traits run as whole programs: the warnings about a repeated trait, unknown
// and invalid traits, native parameters with `is rw` and `is copy`, the
// traits that are methods of a routine, the report of deprecated code, and
// the traits a program writes itself with `trait_mod:<is>`.
//
// Expected values come from running the language, not from the code under
// test.

import Foundation
import RakuKit
import Testing

/// A program whose standard error is compared by the parts it must contain,
/// each as often as listed, and the parts it must not contain.
struct WarnedCase: Sendable, CustomTestStringConvertible {
	let source: String
	let printed: String
	let warnings: [String]
	let absent: [String]

	init(_ source: String, _ printed: String, _ warnings: [String], absent: [String] = []) {
		self.source = source
		self.printed = printed
		self.warnings = warnings
		self.absent = absent
	}

	var testDescription: String {
		source.debugDescription
	}
}

private func expectWarned(_ testCase: WarnedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
	let errors = host.errors.text
	for warning in Set(testCase.warnings) {
		let expected = testCase.warnings.filter { $0 == warning }.count
		let found = errors.components(separatedBy: warning).count - 1
		#expect(found == expected, "\(testCase.source.debugDescription): \(warning) in \(errors.debugDescription)", sourceLocation: sourceLocation)
	}
	for text in testCase.absent {
		#expect(!errors.contains(text), "\(testCase.source.debugDescription): \(errors.debugDescription)", sourceLocation: sourceLocation)
	}
}

@Suite("Programs: a trait written twice")
struct RepeatedTraitProgramTests {
	static let cases: [WarnedCase] = [
		WarnedCase(
			"sub foo1 is tighter(&[**]) is tighter(&[**]) is looser(&[**]) is looser(&[**]) is equiv(&[**]) is equiv(&[**]) {}; print 'pass'",
			"pass", ["Duplicate 'is tighter' trait", "Duplicate 'is looser' trait", "Duplicate 'is equiv' trait"]),
		WarnedCase(
			"sub a is rw is rw {}; sub b is default is default {}; sub c is raw is raw {}; -> $ is readonly is readonly {}; print 'pass'",
			"pass",
			["Duplicate 'is rw' trait", "Duplicate 'is default' trait", "Duplicate 'is raw' trait", "Duplicate 'is readonly' trait"]),
		WarnedCase("sub a is rw is rw is rw {}; print 'pass'", "pass", ["Duplicate 'is rw' trait", "Duplicate 'is rw' trait"]),
		WarnedCase(
			"sub f is assoc<left> is assoc<right> {}; sub g is pure is pure {}; sub h is export is export {}; print 'pass'", "pass",
			["Duplicate 'is assoc' trait", "Duplicate 'is pure' trait", "Duplicate 'is export' trait"]),
		WarnedCase(
			"class C { method m is rw is rw { my $ }; has $.x is rw is rw }; print 'pass'", "pass",
			["Duplicate 'is rw' trait", "Duplicate 'is rw' trait"]),
		WarnedCase(
			"sub f is nodal is nodal {}; sub g($x is copy is copy, $w is required is required) {}; sub h is DEPRECATED is DEPRECATED {}; sub i is rw is raw {}; print 'pass'",
			"pass", [], absent: ["Duplicate"]),
		WarnedCase("class C { has $!x is rw }; print 'pass'", "pass", ["useless use of 'is rw' on $!x"]),
		WarnedCase("sub f is assoc<left> is assoc<right> {}; print 'pass'", "pass", ["Duplicate 'is assoc' trait"]),
		WarnedCase("class C { method m is pure is pure { } }; print 'pass'", "pass", ["Duplicate 'is pure' trait"]),
		WarnedCase("our $x is export is export; print 'pass'", "pass", ["Duplicate 'is export' trait"]),
		WarnedCase("class D is export is export { }; print 'pass'", "pass", ["Duplicate 'is export' trait"]),
		WarnedCase("my constant X is export is export = 1; print 'pass'", "pass", ["Duplicate 'is export' trait"]),
		WarnedCase("my $x is default(1) is default(2); print 'pass'", "pass", ["Duplicate 'is default' trait"]),
		WarnedCase("class C { has $.x is default(1) is default(2) }; print 'pass'", "pass", ["Duplicate 'is default' trait"]),
		WarnedCase("sub g($x is copy is copy) { }; print 'pass'", "pass", [], absent: ["Duplicate"]),
	]

	@Test("a repeated trait is a warning on standard error", arguments: RepeatedTraitProgramTests.cases)
	func repeated(_ testCase: WarnedCase) throws {
		try expectWarned(testCase)
	}
}

@Suite("Programs: traits that cannot be applied")
struct TraitRefusalProgramTests {
	static let unknownCases: [RaisedCase] = [
		RaisedCase("sub f is foo { }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("class C { method m is foo { } }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("sub f($x is foo) { }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("-> $x is foo { }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("my $x is foo", "X::Comp::Trait::Unknown", nil),
		RaisedCase("class C { has $.x is foo }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("class C is Foo { }", "X::Inheritance::UnknownParent", nil),
	]

	@Test("an unknown trait is refused", arguments: TraitRefusalProgramTests.unknownCases)
	func unknown(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(
			"try EVAL 'sub f is nonesuch { }'; say $!.message.lines[0]",
			"Can't use unknown trait 'is' -> 'nonesuch' in sub declaration.\n"),
		PrintedCase(
			"try EVAL 'class C { submethod m is nonesuch { } }'; say $!.declaring", "submethod\n"),
		PrintedCase(
			"try EVAL 'sub f($x is nonesuch) { }'; say $!.message.lines[0]",
			"Can't use unknown trait 'is' -> 'nonesuch' in a parameter declaration.\n"),
		PrintedCase("try EVAL 'my $x is nonesuch'; say $!.declaring.raku", "\" variable\"\n"),
		PrintedCase("try EVAL 'class C { has $.x is nonesuch }'; say $!.type, ' ', $!.subtype, ' ', $!.declaring", "is nonesuch an attribute\n"),
	]

	@Test("the message of an unknown trait names it", arguments: TraitRefusalProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let roleTraitCases: [PrintedCase] = [
		PrintedCase(#"multi trait_mod:<is>(Mu:U $t, :$foo!) { say $t.HOW.^name.split("::").tail, " ", $t.^name }; role R is foo {}"#, "ParametricRoleHOW R\n")
	]

	@Test("a trait of the program on a role gets the variant", arguments: TraitRefusalProgramTests.roleTraitCases)
	func roleTrait(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let unsupportedCases: [RaisedCase] = [
		RaisedCase("class A is repr('CUnion') { }", "X::NYI", nil)
	]

	@Test("an unknown layout is refused", arguments: TraitRefusalProgramTests.unsupportedCases)
	func unsupported(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let packageTraitCases: [RaisedCase] = [
		RaisedCase("module M is export { }", "X::NYI", nil),
		RaisedCase("role R { }; module M does R { }", "X::NYI", nil),
		RaisedCase("package P is export { }", "X::NYI", nil),
	]

	@Test("a trait on a module or a package is refused", arguments: TraitRefusalProgramTests.packageTraitCases)
	func packageTrait(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let invalidCases: [RaisedCase] = [
		RaisedCase(
			"sub f($x is rw = 1) { }", "X::Trait::Invalid", "Cannot use 'is rw' on optional parameter '$x'."),
		RaisedCase(
			"sub f($ is rw = 1) { }", "X::Trait::Invalid", "Cannot use 'is rw' on an anonymous optional parameter."),
		RaisedCase("sub f(:$x is rw) { }", "X::Trait::Invalid", "Cannot use 'is rw' on optional parameter '$x'."),
		RaisedCase("my $x is export", "X::Comp::Trait::Scope", nil),
		RaisedCase("my int $x is default(3)", "X::Comp::Trait::NotOnNative", nil),
		RaisedCase("my Int $x is default('a')", "X::Parameter::Default::TypeCheck", nil),
		RaisedCase("sub f(--> Int) of Str { }", "X::Redeclaration", nil),
		// `is rw` wins over `is copy`, so a value without a container is refused.
		RaisedCase("sub f($x is copy is rw) { }; f(1)", "X::Parameter::RW", nil),
	]

	@Test("a known trait that does not fit is refused", arguments: TraitRefusalProgramTests.invalidCases)
	func invalid(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		PrintedCase("sub f($x is copy is rw) { $x = 5 }; my $v = 1; f($v); say $v", "5\n"),
		PrintedCase("sub f($x is rw is readonly) { $x = 5 }; my $v = 1; f($v); say $v", "5\n"),
		PrintedCase("sub f($x is copy is raw) { $x = 5 }; my $v = 1; f($v); say $v", "5\n"),
		PrintedCase("sub f($x is copy is readonly) { $x = 5; $x }; my $v = 1; say f($v), ' ', $v", "5 1\n"),
		PrintedCase("sub f(*@a is raw) { @a[0] = 5 }; my $v = 1; f($v); say $v", "5\n"),
		PrintedCase("sub f(*%h is raw) { %h<a> = 5 }; my $v = 1; f(a => $v); say $v", "5\n"),
		// An explicit `is readonly` wins over the `rw` of the `<->` form.
		PrintedCase("my $a = 1; my $b = 2; my &p = <-> $x is readonly, $y { try $x++; $y++ }; p($a, $b); say $a, ' ', $b", "1 3\n"),
	]

	@Test("pairs of parameter traits that contradict each other", arguments: TraitRefusalProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: native parameters with is rw and is copy")
struct NativeParameterTraitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f(int $x is rw) { $x = 42 }; my int $i = 1; f($i); say $i", "42\n"),
		PrintedCase("sub f(int $x is rw) { $x = 300 }; my int8 $v = 1; f($v); say $v", "44\n"),
		PrintedCase("sub f(int32 $x is rw) { $x = 42 }; my int64 $v = 1; f($v); say $v", "42\n"),
		PrintedCase("sub f(int $x is rw) { $x++; $x += 2 }; my int $i = 1; f($i); say $i", "4\n"),
		PrintedCase("sub g(int $y is rw) { $y = 7 }; sub f(int $x is rw) { g($x) }; my int $i = 1; f($i); say $i", "7\n"),
		PrintedCase("sub f(int $x is rw) { my &b = { $x = 9 }; b() }; my int $i = 1; f($i); say $i", "9\n"),
		PrintedCase("sub f(int $x is rw) { $x = 42 }; my int @a = 1, 2; f(@a[1]); say @a", "[1 42]\n"),
		PrintedCase("class C { method m(int $x is rw) { $x = 42 } }; my int $i = 1; C.m($i); say $i", "42\n"),
		PrintedCase("sub f(Int $x is rw) { $x = 5 }; my int $i = 1; f($i); say $i", "5\n"),
		PrintedCase("sub f(int $x is copy) { $x = 42; $x }; my int $i = 1; say f($i), ' ', $i", "42 1\n"),
		PrintedCase("sub f(int $x is copy) { $x = 42; $x }; say f(1)", "42\n"),
		PrintedCase("sub f(int $x is copy) { $x }; say f(True)", "1\n"),
		PrintedCase("sub f(int8 $x is copy) { $x }; say f(300)", "44\n"),
		PrintedCase(
			"multi f($x is rw) { 'rw' }; multi f($x) { 'ro' }; my $v = 1; say f($v); say f(2)", "rw\nro\n"),
		PrintedCase(
			"multi f(Int $x is copy) { 'copy' }; multi f(Int $x is rw) { 'rw' }; my Int $v = 1; say f($v); say f(2)",
			"rw\ncopy\n"),
	]

	@Test("native is rw writes to the variable of the caller, is copy to a copy", arguments: NativeParameterTraitProgramTests.cases)
	func native(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase("sub f(int $x is rw) { $x = 42 }; f(1)", "X::Parameter::RW", nil),
		RaisedCase("sub f(int $x is rw) { $x = 42 }; my $v = 1; f($v)", "X::Parameter::RW", nil),
		RaisedCase("sub f(int $x is rw) { $x = 42 }; my num $v = 1e0; f($v)", "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase("sub f(int $x) { $x = 42 }", "X::Assignment::RO::Comp", "Cannot assign to readonly variable $x"),
		RaisedCase("sub f(int $x is raw) { $x = 42 }", "X::Assignment::RO::Comp", "Cannot assign to readonly variable $x"),
		RaisedCase("-> int $x { $x = 42 }", "X::Assignment::RO::Comp", nil),
		RaisedCase("sub f(int $x) { my &b = { $x = 2 } }", "X::Assignment::RO::Comp", nil),
		RaisedCase("sub f(int $x is copy) { $x }; f(4.1e0)", "X::TypeCheck::Argument", nil),
	]

	@Test("wrong arguments and writes to a read-only native parameter", arguments: NativeParameterTraitProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("assignment to a read-only native parameter is found when compiling, ++ when running")
	func increment() throws {
		try expectRaised(RaisedCase("sub f(int $x) { $x++ }; say 'up'; f(1)", "X::Multi::NoMatch", nil, printed: "up\n"))
	}
}

@Suite("Programs: traits that are marks of a routine, and deprecated code")
struct RoutineMarkProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("sub f is default { }; say &f.default", "True\n"),
		PrintedCase("sub f is pure { }; say &f.is-pure; sub g { }; say (try &g.is-pure).defined", "True\nFalse\n"),
		PrintedCase("sub f is raw { }; say &f.rw", "True\n"),
		PrintedCase("sub f is DEPRECATED('x') { }; say &f.DEPRECATED", "x\n"),
		PrintedCase("sub f is DEPRECATED { }; say &f.^name", "Sub+{is-DEPRECATED}\n"),
		PrintedCase("my $x is default(7); say $x; $x = 1; $x = Nil; say $x", "7\n7\n"),
		PrintedCase("sub f is DEPRECATED { }; say &f.DEPRECATED", "something else\n"),
		PrintedCase("sub f is DEPRECATED('x') { }; say &f.^name", "Sub+{is-DEPRECATED}\n"),
		PrintedCase(
			"sub f is nodal {}; sub g is implementation-detail {}; say &f.nodal, \" \", &g.is-implementation-detail",
			"True True\n"),
	]

	@Test("the marks can be asked for", arguments: RoutineMarkProgramTests.cases)
	func marks(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	private static let rule = String(repeating: "=", count: 80) + "\n"
	private static let line = String(repeating: "-", count: 80) + "\n"
	private static let footer = "Please contact the author to have these occurrences of deprecated code\nadapted, so that this message will disappear!\n"

	static let reportCases: [(source: String, printed: String, report: String)] = [
		(
			"sub f is DEPRECATED { say 'f' }\nf;\nEND { say 'end' }", "f\nend\n",
			"Saw 1 occurrence of deprecated code.\n" + rule + "Sub f (from GLOBAL) seen at:\n  -e, line 2\nPlease use something else instead.\n" + line + footer
		),
		(
			"sub f is DEPRECATED(\"the 'g' sub\") { }\nf;\nf;\nf; f;", "",
			"Saw 1 occurrence of deprecated code.\n" + rule + "Sub f (from GLOBAL) seen at:\n  -e, lines 2,3,4\nPlease use the 'g' sub instead.\n" + line + footer
		),
		(
			"class C { method m is DEPRECATED(\"'n'\") { } }\nsub a is DEPRECATED(\"'c'\") { }\nC.m; C.new.m;\na;", "",
			"Saw 2 occurrences of deprecated code.\n" + rule + "Method m (from C) seen at:\n  -e, line 3\nPlease use 'n' instead.\n" + line
				+ "Sub a (from GLOBAL) seen at:\n  -e, line 4\nPlease use 'c' instead.\n" + line + footer
		),
		("sub f is DEPRECATED { say 'f' }\nsay 'end'", "end\n", ""),
	]

	@Test("the report of deprecated calls goes to standard error after END", arguments: RoutineMarkProgramTests.reportCases.map(\.source))
	func report(source: String) throws {
		let testCase = try #require(RoutineMarkProgramTests.reportCases.first { $0.source == source })
		let host = try CollectedInterpreter()
		let result = host.interpreter.run(source, sourceName: "-e")
		#expect(result.error == nil, "\(source.debugDescription): \(String(describing: result.error))")
		#expect(host.output.text == testCase.printed)
		#expect(host.errors.text == testCase.report)
	}
}

@Suite("Programs: trait_mod of the program")
struct TraitModifierProgramTests {
	static let argumentCases: [PrintedCase] = [
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo { }; say $g.raku", "Bool::True\n"),
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo(1) { }; say $g.raku", "1\n"),
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo(1, 2) { }; say $g.raku", "$(1, 2)\n"),
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo<x> { }; say $g.raku", "\"x\"\n"),
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo<x y> { }; say $g.raku", "$(\"x\", \"y\")\n"),
		PrintedCase("my $g; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo[1] { }; say $g.raku", "$[1]\n"),
		PrintedCase("my $g; constant K = 7; multi trait_mod:<is>(Routine $r, :$foo!) { $g = $foo }; sub f is foo(K) { }; say $g", "7\n"),
		PrintedCase("my $g; constant K = 7; multi trait_mod:<is>(Variable $v, :$foo!) { $g = $foo }; my $x is foo(K); say $g", "7\n"),
		PrintedCase("my $g; constant K = 7; multi trait_mod:<is>(Parameter $p, :$foo!) { $g = $foo }; sub f($a is foo(K)) { }; say $g", "7\n"),
	]

	@Test("the argument of a trait reaches the candidate", arguments: TraitModifierProgramTests.argumentCases)
	func arguments(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let objectCases: [PrintedCase] = [
		PrintedCase(
			"my @g; multi trait_mod:<is>(Mu $r, :$foo!) { @g.push: $r.^name }; sub f is foo { }; class C { method m is foo { } }; say @g.sort",
			"(Method Sub)\n"),
		PrintedCase(
			"my @g; multi trait_mod:<is>(Parameter $p, :$foo!) { @g.push: $p.name }; sub f($x is foo, :$y is foo) { }; say @g",
			"[$x $y]\n"),
		PrintedCase(
			"my @g; multi trait_mod:<is>(Attribute $a, :$foo!) { @g.push: $a.name, $a.has_accessor }; class C { has Int $.a is foo; has $!b is foo }; say @g",
			"[$!a True $!b False]\n"),
		PrintedCase(
			"my @g; multi trait_mod:<is>(Variable $v, :$foo!) { @g.push: $v.name, $v.scope }; my $x is foo; our $y is foo; say @g",
			"[$x my $y our]\n"),
		PrintedCase("multi trait_mod:<is>(Variable $v, :$foo!) { $v.var = 5 }; my $x is foo; say $x", "5\n"),
		PrintedCase(
			"my @g; multi trait_mod:<is>(Routine $r, :$foo!) { @g.push: $r.name }; sub g($a, $b) is foo { }; say @g", "[g]\n"),
		PrintedCase(
			"multi trait_mod:<is>(Routine $r, :$foo!) { $r.wrap(-> |c { \"w$foo {callsame}\" }) }; sub f is foo<a> is foo<b> { 42 }; say f",
			"wb wa 42\n"),
		PrintedCase(
			"role Rm { method hi { 'hi' } }; multi trait_mod:<is>(Routine $r, :$foo!) { $r does Rm }; sub f is foo { }; say &f ~~ Rm; say &f.hi",
			"True\nhi\n"),
	]

	@Test("a candidate receives the object of the declaration and may change it", arguments: TraitModifierProgramTests.objectCases)
	func objects(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the traits of a routine and of a later method are applied in the order of the source")
	func order() {
		withKnownIssue("the traits of the routines of a scope are applied after those of its classes") {
			try expectStageOutput(PrintedCase(
				"my @g; multi trait_mod:<is>(Mu $r, :$foo!) { @g.push: $r.^name }; sub f is foo { }; class C { method m is foo { } }; say @g",
				"[Sub Method]\n"))
		}
	}

	static let blockParameterCases: [PrintedCase] = [
		PrintedCase(
			"my @g; multi trait_mod:<is>(Parameter $p, :$foo!) { @g.push: $p.name }; -> $z is foo { }; say @g",
			"[$z]\n"),
		PrintedCase(
			"my @g; multi trait_mod:<is>(Parameter $p, :$foo!) { @g.push: $p.name }; for 1 -> $w is foo { }; say @g",
			"[$w]\n"),
	]

	@Test("a trait of the program on a parameter of a pointy block", arguments: TraitModifierProgramTests.blockParameterCases)
	func blockParameters(_ testCase: PrintedCase) {
		withKnownIssue("such a trait on a parameter of a pointy block or a loop is not yet implemented") {
			try expectStageOutput(testCase)
		}
	}

	static let changedParameterCases: [PrintedCase] = [
		PrintedCase(
			"multi trait_mod:<is>(Parameter $p, :$foo!) { $p does role { method tag { 't' } } }; sub f($x is foo) { }; say &f.signature.params[0].tag",
			"t\n"),
		PrintedCase(
			"multi trait_mod:<is>(Parameter $p, :$foo!) { $p.set_rw }; sub f($x is foo) { $x = 5 }; my $v = 1; f($v); say $v",
			"5\n"),
	]

	@Test("a candidate may change the parameter", arguments: TraitModifierProgramTests.changedParameterCases)
	func changedParameters(_ testCase: PrintedCase) {
		withKnownIssue("a trait does not change the parameter: neither set_rw nor a mixed in role stays") {
			try expectStageOutput(testCase)
		}
	}

	private static let announced = "multi trait_mod:<is>(Mu:U $t, :$foo!) { say 'foo on ', $t.^name, ' ', $foo.raku }; "

	// The traits of a stub and those of the definition are each applied, in
	// the order of the source, to the same type object.
	static let stubCases: [PrintedCase] = [
		PrintedCase(
			announced + "multi trait_mod:<is>(Mu:U $t, :$bar!) { say 'bar on ', $t.^name, ' ', $bar.raku }; "
				+ "class C is foo { ... }; say 'between'; class C is bar { method m { 42 } }; say C.m",
			"foo on C Bool::True\nbar on C Bool::True\nbetween\n42\n"),
		PrintedCase(announced + "class C is foo(1) { ... }; class C is foo(2) { }", "foo on C 1\nfoo on C 2\n"),
		PrintedCase(announced + "class D { ... }; class D is foo { }; say 'done'", "foo on D Bool::True\ndone\n"),
		PrintedCase(announced + "class E is foo { ... }; class E { }; say 'done'", "foo on E Bool::True\ndone\n"),
	]

	@Test("a stub and its definition each apply their traits", arguments: TraitModifierProgramTests.stubCases)
	func stubs(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(
			"multi trait_mod:<is>(Routine $r, :$foo!) { die 'boom' }; sub f is foo { }", "X::AdHoc", "boom"),
		RaisedCase("multi trait_mod:<is>(Routine $r, Int :$foo!) { }; sub f is foo<a> { }", "X::Comp::Trait::Unknown", nil),
		RaisedCase("multi trait_mod:<is>(Routine $r, :$foo!) { }; sub f is bar { }", "X::Comp::Trait::Unknown", nil),
	]

	@Test("errors of a candidate and traits no candidate takes", arguments: TraitModifierProgramTests.errorCases)
	func errors(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// A candidate for attributes that gives the accessor a wrapper when the
	// class is composed.
	static let attributeCases: [PrintedCase] = [
		PrintedCase(
			"""
			role Marked {
				method apply_handles($attr: Mu $pkg) {
					my $accessor = $attr.name.subst(/^../, '');
					$pkg.^find_method($accessor).wrap(sub ($obj, |args) is rw { nextsame });
				}
			}
			multi trait_mod:<is>(Attribute $a, :$wtf!) { $a.set_rw; $a does Marked }
			class Foo { has $.x is wtf = 16 }
			my $foo = Foo.new;
			say $foo.x;
			$foo.x = 64;
			say $foo.x
			""",
			"16\n64\n"),
	]

	@Test("a trait on an attribute may wrap its accessor", arguments: TraitModifierProgramTests.attributeCases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("an exported trait_mod is visible to the module that uses it")
	func exported() throws {
		let directory = try ModuleDirectory()
		try directory.write(
			"TraitMod.rakumod",
			"unit module TraitMod;\nmy @seen;\nmulti trait_mod:<is>(Routine $r, :$seen!) is export { @seen.push: $r.name }\nsub seen is export { @seen }\n")
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		let ran = host.run("use TraitMod; sub f is seen { }; say seen()")
		#expect(ran.error == nil, "\(String(describing: ran.error))")
		#expect(ran.printed == "[f]\n")
	}
}
