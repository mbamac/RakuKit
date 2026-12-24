// Placeholder variables: the order of the parameters they make, `$:n`, `@_`
// and `%_`, the use of `$x` after `$^x`, and the errors with their classes.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the parameters made by placeholders")
struct PlaceholderSignatureOrderProgramTests {
	static let orderCases: [PrintedCase] = [
		PrintedCase(#"say { "$^b $^a $^c" }(1, 2, 3)"#, "2 1 3\n"),
		PrintedCase(#"say { "$^b10 $^b9" }(1, 2)"#, "1 2\n"),
		PrintedCase(#"say { "$^b @^a[]" }([1, 2], 3)"#, "3 1 2\n"),
		PrintedCase(#"say { "$:b $:a" }(a => 1, b => 2)"#, "2 1\n"),
		PrintedCase(#"{ say $^x; say $:n; say @_.raku; say %_.raku }(1, 2, 3, n => 4, m => 5)"#, "1\n4\n[2, 3]\n{:m(5)}\n"),
		PrintedCase(#"{ say @_.raku }(1, 2)"#, "[1, 2]\n"),
		PrintedCase(#"{ say $^x; say @_.raku }(1)"#, "1\n[]\n"),
		PrintedCase(#"say (sub { $^b; $^a; $:d; $:c }).signature.params.map(*.name).join(' ')"#, "$a $b $c $d\n"),
		PrintedCase(#"sub f { say $^a; say $:b }; f(1, b => 2); say &f.arity, " ", &f.count"#, "1\n2\n1 1\n"),
		PrintedCase(#"say { [+] @_ }(1, 2, 3)"#, "6\n"),
		PrintedCase(#"say (1..4).map({ $^a + $^b }).List"#, "(3 7)\n"),
		PrintedCase(#"say (3, 1, 2).sort({ $^b <=> $^a }).List"#, "(3 2 1)\n"),
		PrintedCase(#"sub f { @_.elems }; say f(1, [2, 3], (4, 5))"#, "5\n"),
	]

	@Test("positionals by name, then named ones, @_ and %_", arguments: PlaceholderSignatureOrderProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let useCases: [PrintedCase] = [
		PrintedCase(#"say { $^x + $^x }(3)"#, "6\n"),
		PrintedCase(#"say { my $r = $^x; $x + $r }(3)"#, "6\n"),
		PrintedCase(#"say { $^x; -> { $x + 1 }() }(3)"#, "4\n"),
		PrintedCase(#"say { $^x; { $^x }(5) }(3)"#, "5\n"),
		PrintedCase(#"sub f { my $x = 5; { $^a + $x }(1) }; say f()"#, "6\n"),
		PrintedCase(#"sub f { return $^x if $^x; 5 }; say f(0), " ", f(3)"#, "5 3\n"),
	]

	@Test("after the placeholder the name without the caret is the same variable", arguments: PlaceholderSignatureOrderProgramTests.useCases)
	func use(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let blockCases: [PrintedCase] = [
		PrintedCase(#"sub f { for 1..2 { print $^x } }; f(); say ''; say &f.signature.raku"#, "12\n:()\n"),
		PrintedCase(#"sub f { if 1 { say $^x } }; say &f.signature.raku"#, ":()\n"),
		PrintedCase(#"if 5 { say $^a }"#, "5\n"),
		PrintedCase(#"with 5 { say $^a }"#, "5\n"),
		PrintedCase(#"unless 0 { say $^a }"#, "0\n"),
		PrintedCase(#"{ say $_.raku; say $^a }(7)"#, "Any\n7\n"),
		PrintedCase(#"{ say $^a.WHAT }(Mu)"#, "(Mu)\n"),
		PrintedCase(#"sub f { $^a }; say f(1|2)"#, "any(1, 2)\n"),
	]

	@Test("a placeholder belongs to the nearest block", arguments: PlaceholderSignatureOrderProgramTests.blockCases)
	func block(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let callCases: [RaisedCase] = [
		RaisedCase(#"my &g = { $^a }; g()"#, "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RaisedCase(#"my &g = { $^a }; g(1, 2)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RaisedCase(#"my &g = { $:a }; g()"#, "X::AdHoc", "Required named parameter 'a' not passed"),
		RaisedCase(#"sub f { @_ }; f(a => 1)"#, "X::AdHoc", "Unexpected named argument 'a' passed"),
		RaisedCase(#"{ $^a = 5 }(3)"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"say 'x'; sub f { $^a }; f(1, 2)"#, "X::TypeCheck::Argument", "Calling f(Int, Int) will never work with declared signature (Mu $a)"),
	]

	@Test("a call that does not fit the placeholders", arguments: PlaceholderSignatureOrderProgramTests.callCases)
	func call(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: errors of placeholders")
struct PlaceholderSignatureErrorProgramTests {
	private static func overriding(_ name: String) -> String {
		"Placeholder variable '\(name)' cannot override existing signature"
	}

	static let overrideCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f($x) { $^a }"#, "X::Signature::Placeholder", overriding("$^a")),
		RaisedCase(#"say 'x'; sub f($x) { @_ }"#, "X::Signature::Placeholder", overriding("@_")),
		RaisedCase(#"say 'x'; sub f($x) { %_ }"#, "X::Signature::Placeholder", overriding("%_")),
		RaisedCase(#"say 'x'; sub f($x) { $:a }"#, "X::Signature::Placeholder", overriding("$:a")),
		RaisedCase(#"say 'x'; sub f() { $^a }"#, "X::Signature::Placeholder", overriding("$^a")),
		RaisedCase(#"say 'x'; -> { @_ }"#, "X::Signature::Placeholder", overriding("@_")),
		RaisedCase(#"say 'x'; -> $x { $^a }"#, "X::Signature::Placeholder", overriding("$^a")),
	]

	@Test("a block with a signature has no placeholders", arguments: PlaceholderSignatureErrorProgramTests.overrideCases)
	func overridden(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	private static func mainline(_ name: String) -> String {
		"Cannot use placeholder parameter \(name) outside of a sub or block"
	}

	private static let noSignature = "Placeholder variable '$^a' may not be used here because the surrounding\nblock does not take a signature."

	static let placeCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; $^a"#, "X::Placeholder::Mainline", mainline("$^a")),
		RaisedCase(#"say 'x'; @_"#, "X::Placeholder::Mainline", mainline("@_")),
		RaisedCase(#"say 'x'; %_"#, "X::Placeholder::Mainline", mainline("%_")),
		RaisedCase(#"say 'x'; $:a"#, "X::Placeholder::Mainline", mainline("$:a")),
		RaisedCase(#"say 'x'; class K { $^a }"#, "X::Placeholder::Block", noSignature),
		RaisedCase(#"say 'x'; { "{$^a}" }"#, "X::Placeholder::Block", noSignature),
		RaisedCase(#"say 'x'; sub f { CATCH { default { $^a } }; 1 }"#, "X::Placeholder::Block", noSignature),
		RaisedCase(#"say 'x'; class K { has $.x = $^a }"#, "X::Placeholder::Attribute", "Cannot use placeholder parameter $^a in an attribute initializer"),
	]

	@Test("a place that takes no placeholder", arguments: PlaceholderSignatureErrorProgramTests.placeCases)
	func place(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declaredCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; my $a = 1; { $a; $^a }(2)"#, "X::Placeholder::NonPlaceholder", "'$a' has already been used as a non-placeholder in the surrounding\nblock, so you will confuse the reader if you suddenly declare $^a here."),
		RaisedCase(#"say 'x'; my $a = 1; sub f { $a; $^a }"#, "X::Placeholder::NonPlaceholder", "'$a' has already been used as a non-placeholder in the surrounding sub,\nso you will confuse the reader if you suddenly declare $^a here."),
		RaisedCase(#"say 'x'; { my $a; $^a }"#, "X::Redeclaration", "Redeclaration of symbol '$^a' as a placeholder parameter."),
		RaisedCase(#"say 'x'; { $a; $^a }"#, "X::Undeclared", nil),
		RaisedCase(#"say 'x'; { $^a }; $a"#, "X::Undeclared", nil),
	]

	@Test("a name that is already a variable", arguments: PlaceholderSignatureErrorProgramTests.declaredCases)
	func declared(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	private static func inMethod(_ name: String, _ parameter: String) -> String {
		"Placeholder variables (eg. \(name)) cannot be used in a method.\nPlease specify an explicit signature, like method m (\(parameter)) { ... }"
	}

	static let methodCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class K { method m { $^a } }"#, "X::AdHoc", inMethod("$^a", "$a")),
		RaisedCase(#"say 'x'; class K { method m { @_ } }"#, "X::AdHoc", inMethod("@_", "@_")),
		RaisedCase(#"say 'x'; class K { method m { $:a } }"#, "X::AdHoc", inMethod("$:a", "$a")),
		RaisedCase(#"say 'x'; class K { method m($x) { @_ } }"#, "X::Signature::Placeholder", "Placeholder variable '@_' cannot override existing signature"),
	]

	@Test("a method takes no placeholders", arguments: PlaceholderSignatureErrorProgramTests.methodCases)
	func method(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let methodHashCases: [PrintedCase] = [
		PrintedCase(#"class K { method m($x) { %_.raku } }; say K.m(1, a => 2)"#, "{:a(2)}\n"),
	]

	@Test("%_ is allowed in a method with a signature", arguments: PlaceholderSignatureErrorProgramTests.methodHashCases)
	func methodHash(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let otherCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; { $^A }"#, "X::Syntax::Perl5Var", "Unsupported use of $^A variable"),
		RaisedCase(#"say 'x'; { $^B; $^a }"#, "X::Syntax::Perl5Var", "Unsupported use of $^B variable"),
		RaisedCase(#"say 'x'; sub f($^a) { }"#, "X::Parameter::Placeholder", nil),
		RaisedCase(#"say 'x'; sub f($:a) { }"#, "X::Parameter::Placeholder", "Named placeholder variables like '$:a' are not allowed in signatures.\nDid you mean: ':$a' ?"),
	]

	@Test("other placeholder errors", arguments: PlaceholderSignatureErrorProgramTests.otherCases)
	func other(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
