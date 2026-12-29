// Programs about signatures that do not give yet what the language gives, one
// list for each reason. A case that starts to work is reported, so that it
// moves back among the other tests.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: known gaps of signatures")
struct SignatureKnownGapProgramTests {
	private static let expCandidates = "will never work with any of these multi signatures:\n    (Numeric $x)\n    (Numeric $x, Numeric $base)"

	static let builtinTypeCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; exp(Str)"#, "X::TypeCheck::Argument", "Calling exp(Str) \(expCandidates)"),
		RaisedCase(#"say 'x'; exp('2')"#, "X::TypeCheck::Argument", "Calling exp(Str) \(expCandidates)"),
		RaisedCase(#"say 'x'; exp(1, Str)"#, "X::TypeCheck::Argument", "Calling exp(Int, Str) \(expCandidates)"),
		RaisedCase(#"say 'x'; sub f { exp(Str) }"#, "X::TypeCheck::Argument", "Calling exp(Str) \(expCandidates)"),
	]

	@Test("a call of a built-in routine with a type it never takes does not compile", arguments: SignatureKnownGapProgramTests.builtinTypeCases)
	func builtinType(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let returnRwCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> 5) { return-rw 3 }; say f()"#, "3\n")
	]

	@Test("return-rw in a routine with a value after the arrow", arguments: SignatureKnownGapProgramTests.returnRwCases)
	func returnRw(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let controlCases: [PrintedCase] = [
		PrintedCase(#"say &callsame.signature.raku"#, ":()\n"),
		PrintedCase(#"say &proceed.signature.raku"#, ":( --> Nil)\n"),
	]

	@Test("the signatures of callsame and proceed", arguments: SignatureKnownGapProgramTests.controlCases)
	func control(_ testCase: PrintedCase) {
		withKnownIssue("callsame and proceed do not describe their parameters yet") {
			try expectListProgram(testCase)
		}
	}

	static let captureAssignmentCases: [RaisedCase] = [
		RaisedCase(#"sub f(::T $x) { T = 5 }; f(5)"#, "X::Assignment::RO", "Cannot modify an immutable 'Int' type object"),
	]

	@Test("assigning to a captured type", arguments: SignatureKnownGapProgramTests.captureAssignmentCases)
	func captureAssignment(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let captureMuCases: [RaisedCase] = [
		RaisedCase(#"sub f(::T $x) { T }; f(Mu)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Any but got Mu (Mu)"),
	]

	@Test("Mu does not fit a parameter that only captures its type", arguments: SignatureKnownGapProgramTests.captureMuCases)
	func captureMu(_ testCase: RaisedCase) {
		withKnownIssue("a parameter that captures its type takes Mu") {
			try expectRaised(testCase)
		}
	}

	static let roleTextCases: [PrintedCase] = [
		PrintedCase(#"role R { method m(::?CLASS:D: $x) { } }; class C does R { }; say C.^lookup('m').signature.raku"#, ":(C:D $:: $x, *%_)\n"),
		PrintedCase(#"role R[::T] { method m(T $x --> T) { $x } }; class C does R[Int] { }; say C.^lookup('m').signature.raku"#, ":(C $:: Int $x, *%_ --> Int)\n"),
	]

	@Test("the text of the signature of a method of a role names the class and the type", arguments: SignatureKnownGapProgramTests.roleTextCases)
	func roleText(_ testCase: PrintedCase) {
		withKnownIssue("the text of the signature keeps what the role wrote") {
			try expectListProgram(testCase)
		}
	}

	static let positionalRoleCases: [PrintedCase] = [
		PrintedCase(#"class C does Positional[Int] { }; sub f(Int @a) { say "ok" }; f(C.new)"#, "ok\n"),
	]

	@Test("a class that does Positional[Int] fits Int @a", arguments: SignatureKnownGapProgramTests.positionalRoleCases)
	func positionalRole(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let listBuiltinCases: [PrintedCase] = [
		PrintedCase(#"say &map.signature.raku"#, ":($, |)\n"),
		PrintedCase(#"say &grep.signature.raku"#, ":(Mu $, |)\n"),
	]

	@Test("the signatures of map and grep", arguments: SignatureKnownGapProgramTests.listBuiltinCases)
	func listBuiltin(_ testCase: PrintedCase) {
		withKnownIssue("map and grep do not describe their parameters yet") {
			try expectListProgram(testCase)
		}
	}

	static let ioCases: [PrintedCase] = [
		PrintedCase(#"sub f(IO() $x) { say $x.^name }; f('a')"#, "IO::Path\n"),
	]

	@Test("a coercion to IO", arguments: SignatureKnownGapProgramTests.ioCases)
	func io(_ testCase: PrintedCase) {
		withKnownIssue("there is no type IO yet") {
			try expectListProgram(testCase)
		}
	}

	static let enumReturnCases: [PrintedCase] = [
		PrintedCase(#"enum E <aa bb>; sub f(--> aa) { 3 }; say f().raku"#, "E::aa\n"),
	]

	@Test("a value of an enumeration after the arrow", arguments: SignatureKnownGapProgramTests.enumReturnCases)
	func enumReturn(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let associativeCases: [PrintedCase] = [
		PrintedCase(#"my Int %h{Str}; say %h ~~ Associative[Int,Str]"#, "True\n")
	]

	static let associativeMatchCases: [PrintedCase] = [
		PrintedCase(#"my Int %h{Str}; say %h ~~ Associative[Str,Str]"#, "False\n"),
		PrintedCase(#"my Int %h{Str}; say %h ~~ Associative[Int]"#, "True\n"),
	]

	static let narrowedCaptureCases: [PrintedCase] = [
		PrintedCase(#"sub g(::T:D $x) { say T.raku }; g(5)"#, "Int\n"),
	]

	@Test("a type capture that asks for an instance", arguments: SignatureKnownGapProgramTests.narrowedCaptureCases)
	func narrowedCapture(_ testCase: PrintedCase) {
		withKnownIssue("a type capture takes no smiley") {
			try expectListProgram(testCase)
		}
	}

	@Test("the role Associative with the types of values and keys", arguments: SignatureKnownGapProgramTests.associativeCases)
	func associative(_ testCase: PrintedCase) {
		withKnownIssue("a typed hash does not match Associative with the types of both values and keys") {
			try expectListProgram(testCase)
		}
	}

	@Test("a typed hash against the role Associative", arguments: SignatureKnownGapProgramTests.associativeMatchCases)
	func associativeMatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let outerCases: [PrintedCase] = [
		PrintedCase(#"my &b = -> ;; $_? is raw = OUTER::<$_> { $_ // 'none' }; say b(5)"#, "5\n"),
	]

	@Test("a topic parameter with the outer topic as its default", arguments: SignatureKnownGapProgramTests.outerCases)
	func outerTopic(_ testCase: PrintedCase) {
		withKnownIssue("the pseudo-package OUTER is not there yet") {
			try expectListProgram(testCase)
		}
	}

	static let listShapeCases: [PrintedCase] = [
		PrintedCase(#"my (@a[2], @b); say @a.shape.raku"#, "(*,)\n"),
	]

	@Test("a shape in the declaration of a list of variables", arguments: SignatureKnownGapProgramTests.listShapeCases)
	func listShape(_ testCase: PrintedCase) {
		withKnownIssue("a list of declared variables takes no shape") {
			try expectListProgram(testCase)
		}
	}

	private static let immutable = "Cannot assign to an immutable value"

	static let rawCases: [RaisedCase] = [
		RaisedCase(#"sub f($x is raw) { $x = 5 }; f(3)"#, "X::AdHoc", immutable),
	]

	@Test("assigning to a raw parameter that was given a bare value", arguments: SignatureKnownGapProgramTests.rawCases)
	func rawValue(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let immutableCases: [RaisedCase] = [
		RaisedCase(#"sub f($x is copy where { $_ = 3; True }) { }; f(5)"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f(Int() $x is rw) { $x = 9 }; my $a = '5'; f($a)"#, "X::AdHoc", immutable),
		RaisedCase(#"sub f(Int() $x) { $x = 3 }; f('5')"#, "X::AdHoc", immutable),
	]

	@Test("assigning to a bare value of a parameter", arguments: SignatureKnownGapProgramTests.immutableCases)
	func immutableValue(_ testCase: RaisedCase) {
		withKnownIssue("the message is the one of another refusal to assign") {
			try expectRaised(testCase)
		}
	}
}
