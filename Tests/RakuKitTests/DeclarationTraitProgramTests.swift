// Traits declared in one module and used in another, and traits of a program on
// an enumeration and a subset.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let wrapper = """
	unit module Wrapper;
	multi sub trait_mod:<is>(Sub $routine, :$wrapped!) is export {
		$routine.wrap(-> |c { "wrapped " ~ callsame })
	}

	"""

private let user = """
	unit module User;
	use Wrapper;
	sub greet() is wrapped is export { "hello" }

	"""

private let marker = """
	unit module Marker;
	multi sub trait_mod:<is>(Mu:U $type, :$marked!) is export {
		say "marked ", $type.^name, " ", $marked
	}

	"""

@Suite("Programs: a trait of another module")
struct ModuleTraitProgramTests {
	private func run(_ source: String) throws -> ProgramResult {
		let directory = try ModuleDirectory()
		try directory.write("Wrapper.rakumod", wrapper)
		try directory.write("User.rakumod", user)
		try directory.write("Marker.rakumod", marker)
		var configuration = Interpreter.Configuration()
		configuration.modulePaths = [directory.path]
		let host = try CollectedInterpreter(configuration: configuration)
		return host.run(source)
	}

	static let cases: [PrintedCase] = [
		// The module that uses the trait, seen from its importer.
		PrintedCase("use User; say greet()", "wrapped hello\n"),
		PrintedCase("use Wrapper; sub f() is wrapped { 'f' }; say f()", "wrapped f\n"),
		// Traits of a module and of the program run in the order they are written.
		PrintedCase(
			#"use Wrapper; multi sub trait_mod:<is>(Sub $r, :$mine!) { $r.wrap(-> |c { "mine " ~ callsame }) }; sub f() is wrapped is mine { "f" }; say f()"#,
			"mine wrapped f\n"),
		PrintedCase(
			#"use Wrapper; multi sub trait_mod:<is>(Sub $r, :$mine!) { $r.wrap(-> |c { "mine " ~ callsame }) }; sub f() is mine is wrapped { "f" }; say f()"#,
			"wrapped mine f\n"),
		PrintedCase("use Marker; say 'run'; enum E is marked <A B>", "marked E True\nrun\n"),
		PrintedCase("use Marker; say 'run'; subset S of Int is marked(7)", "marked S 7\nrun\n"),
	]

	@Test("a module uses a trait declared in another module", arguments: ModuleTraitProgramTests.cases)
	func used(_ testCase: PrintedCase) throws {
		let result = try run(testCase.source)
		#expect(result.error == nil, "\(testCase.source): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source)")
	}

	@Test("the importer of the user does not see the trait")
	func notPassedOn() throws {
		let result = try run("say 'x'; use User; sub g() is wrapped { }")
		#expect(result.error?.typeName == "X::Comp::Trait::Unknown")
		#expect(result.error?.message == "Can't use unknown trait 'is' -> 'wrapped' in sub declaration.")
		#expect(result.printed == "")
	}
}

private let noting = #"multi trait_mod:<is>(Mu:U $t, :$foo!) { say $t.^name, " ", $foo }; "#

@Suite("Programs: a trait of the program on an enumeration or a subset")
struct TypeDeclarationTraitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(noting + #"say "run"; enum E is foo <A B>"#, "E True\nrun\n"),
		PrintedCase(noting + #"say "run"; subset S of Int is foo"#, "S True\nrun\n"),
		PrintedCase(noting + #"enum E is foo(5) <A>; subset S is foo("s")"#, "E 5\nS s\n"),
		PrintedCase(noting + #"sub f { enum E is foo <A> }; f; f; say "end""#, "E True\nend\n"),
		// The enumeration has no values yet when the trait is asked.
		PrintedCase(#"multi trait_mod:<is>(Mu:U $t, :$foo!) { say $t.^enum_value_list.elems, " ", $t.HOW.^name }; enum E is foo <A B>"#, "0 Perl6::Metamodel::EnumHOW\n"),
		PrintedCase(#"multi trait_mod:<is>(Mu:U $t, :$foo!) { $t.^add_method("m", method () { "added" }) }; enum E is foo <A B>; say B.m"#, "added\n"),
		PrintedCase(#"multi trait_mod:<is>(Mu:U $t, :$foo!) { say $t.^refinee.^name }; subset S of Int is foo"#, "Int\n"),
	]

	@Test("the trait is applied once, while the program is compiled", arguments: TypeDeclarationTraitProgramTests.cases)
	func applied(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownCases: [RaisedCase] = [
		RaisedCase(#"say "x"; subset S of Int is nonesuch"#, "X::Inheritance::UnknownParent", nil),
	]

	@Test("an unknown trait is taken for a parent", arguments: TypeDeclarationTraitProgramTests.unknownCases)
	func unknown(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
