// `EXPORTHOW`: a module that gives another metaclass to a package declarator
// or adds a declarator, in the current and the old form, the scope of the
// replacement, `EVAL` in it, the calls a metaclass gets for a declaration and
// the three errors.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let modules: [String: String] = [
	"Pony": """
		my package EXPORTHOW {
			class SUPERSEDE::class is Metamodel::ClassHOW {
				method tryit($) { "pony" }
			}
		}

		""",
	"Pony2": """
		my package EXPORTHOW {
			class SUPERSEDE::class is Metamodel::ClassHOW { }
		}

		""",
	"Controllers": """
		role Controller { }
		my package EXPORTHOW {
			class DECLARE::controller is Metamodel::ClassHOW {
				method compose(Mu $type) {
					self.add_role($type, Controller);
					callsame;
				}
			}
		}

		""",
	"Monsters": """
		package EXPORTHOW {
			package DECLARE {
				class pokemon is Metamodel::ClassHOW { }
				class digi-mon is Metamodel::ClassHOW { method kind($) { "digi" } }
			}
		}

		""",
	"Constants": """
		class ModelHOW is Metamodel::ClassHOW { method kind($) { "model" } }
		my package EXPORTHOW {
			package DECLARE {
				constant model = ModelHOW;
			}
		}

		""",
	"OldStyle": """
		class OldHOW is Metamodel::ClassHOW { method kind($) { "old" } }
		my package EXPORTHOW {}
		EXPORTHOW::<class> = OldHOW;

		""",
	"OldWho": """
		class WhoHOW is Metamodel::ClassHOW { method kind($) { "who" } }
		my package EXPORTHOW {}
		EXPORTHOW.WHO<class> = WhoHOW;

		""",
	"Grammars": """
		my package EXPORTHOW {
			class SUPERSEDE::grammar is Metamodel::GrammarHOW { method kind($) { "g" } }
		}

		""",
	"Traced": """
		class TracedHOW is Metamodel::ClassHOW {
			has $.composing is rw;
			method new_type(*%n) { say "new_type ", %n<name>; callsame }
			method add_parent(Mu \\t, Mu \\p) { say "add_parent ", p.^name unless $!composing; callsame }
			method add_role(Mu \\t, Mu \\r) { say "add_role ", r.^name unless $!composing; callsame }
			method add_attribute(Mu \\t, $a) { say "add_attribute ", $a.name unless $!composing; callsame }
			method add_method(Mu \\t, $n, $c) { say "add_method ", $n unless $!composing || $n eq "POPULATE" || $n eq "x"; callsame }
			method add_multi_method(Mu \\t, $n, $c) { say "add_multi_method ", $n unless $!composing; callsame }
			method compose(Mu \\t) { say "compose"; $!composing = True; callsame }
		}
		my package EXPORTHOW {
			package DECLARE {
				constant traced = TracedHOW;
			}
		}

		""",
	"Attributed": """
		my package EXPORTHOW {
			class SUPERSEDE::class is Metamodel::ClassHOW {
				has $.memo = "dflt";
				has @!seen;
				method add_method(Mu \\t, $n, $c) { @!seen.push($n); callsame }
				method seen($) { @!seen.grep(* eq "m").elems }
			}
		}

		""",
	"Plain": """
		unit module Plain;
		sub plain() is export { "plain" }

		""",
	"Invalid": """
		my package EXPORTHOW {
			class BBQ::class { }
		}

		""",
	"Compose": """
		my package EXPORTHOW {
			class COMPOSE::class is Metamodel::ClassHOW { }
		}

		""",
	"Nothing": """
		my package EXPORTHOW {
			class SUPERSEDE::nobody is Metamodel::ClassHOW { }
		}

		""",
	"Taken": """
		my package EXPORTHOW {
			class DECLARE::class is Metamodel::ClassHOW { }
		}

		""",
	"RoleSuperseded": """
		my package EXPORTHOW {
			class SUPERSEDE::role is Metamodel::ParametricRoleGroupHOW { }
		}

		""",
	"RoleDeclared": """
		my package EXPORTHOW {
			class DECLARE::grouping is Metamodel::ParametricRoleGroupHOW { }
		}

		""",
]

private func run(_ source: String) throws -> ProgramResult {
	let directory = try ModuleDirectory()
	for (name, text) in modules {
		try directory.write("\(name).rakumod", text)
	}
	var configuration = Interpreter.Configuration()
	configuration.modulePaths = [directory.path]
	let host = try CollectedInterpreter(configuration: configuration)
	return host.run(source)
}

private func expectModuleProgram(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let result = try run(testCase.source)
	#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))", sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: a declarator replaced or added by a module")
struct DeclaratorReplacementProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("use Pony; class A { }; say A.^tryit, ' ', A.HOW.^name", "pony EXPORTHOW::SUPERSEDE::class\n"),
		PrintedCase("use Pony; class A { }; say A.HOW ~~ Metamodel::ClassHOW, ' ', A.new.^tryit", "True pony\n"),
		PrintedCase("use Controllers; controller Home { }; say Home ~~ Controller", "True\n"),
		PrintedCase("use Controllers; controller Home { has $.x; method m { 'm' ~ $?CLASS.^name } }; say Home.new(x => 1).x, Home.m", "1mHome\n"),
		PrintedCase("use Controllers; controller A { }; controller B is A { }; say B ~~ A", "True\n"),
		PrintedCase("use Monsters; pokemon P { }; digi-mon D { }; say D.^kind, ' ', P.HOW.^name.split('::').tail", "digi pokemon\n"),
		// A declarator is a word with a space behind it only.
		PrintedCase("use Controllers; sub controller($x) { \"sub $x\" }; say controller(4); my $controller = 5; say $controller", "sub 4\n5\n"),
		PrintedCase("use Constants; model M { }; say M.^kind", "model\n"),
		PrintedCase("use OldStyle; class A { }; say A.^kind, ' ', A.HOW.^name", "old OldHOW\n"),
		PrintedCase("use OldWho; class A { }; say A.^kind", "who\n"),
		PrintedCase("use Grammars; grammar G { token TOP { a } }; class C { }; say G.^kind, ' ', so G.parse('a')", "g True\n"),
		// Another declarator is left alone.
		PrintedCase("use Grammars; class C { }; say C.HOW.^name", "Perl6::Metamodel::ClassHOW\n"),
		PrintedCase("use Attributed; class A { method m { } }; say A.HOW.memo, ' ', A.^seen", "dflt 1\n"),
		PrintedCase("use Test; use Pony; class A { }; ok A.^tryit eq 'pony', 't'; done-testing", "ok 1 - t\n1..1\n"),
		// A module without EXPORTHOW loads although errors of EXPORTHOW exist.
		PrintedCase("use Plain; say plain()", "plain\n"),
	]

	@Test("new declarators, old forms and attributes of the metaclass", arguments: DeclaratorReplacementProgramTests.cases)
	func replaced(_ testCase: PrintedCase) throws {
		try expectModuleProgram(testCase)
	}

	static let scopeCases: [PrintedCase] = [
		// The replacement holds from `use` to the end of the block.
		PrintedCase("class B { }; { use Pony; class A { }; say A.^tryit; { class D { }; say D.^tryit } }; class C { }; say (try B.^tryit).defined, (try C.^tryit).defined", "pony\npony\nFalseFalse\n"),
		PrintedCase("class B { }; { use Pony; }; { use Pony2; class A { }; say A.HOW.^name }", "EXPORTHOW::SUPERSEDE::class\n"),
		PrintedCase("class P { }; { use Pony; class A is P { } ; say A.^tryit }; say P.HOW.^name", "pony\nPerl6::Metamodel::ClassHOW\n"),
		// A subclass declared outside has the ordinary metaobject.
		PrintedCase("my $base; { use Pony; class A { }; $base = A }; class B { }; say (try B.^tryit).defined", "False\n"),
		PrintedCase("{ use Pony; EVAL q|class E { }; say E.^tryit| }", "pony\n"),
		PrintedCase("{ use Controllers; EVAL q|controller E { }; say E ~~ Controller| }", "True\n"),
	]

	@Test("the lexical scope and EVAL in it", arguments: DeclaratorReplacementProgramTests.scopeCases)
	func scoped(_ testCase: PrintedCase) throws {
		try expectModuleProgram(PrintedCase("use MONKEY-SEE-NO-EVAL; " + testCase.source, testCase.printed))
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase("use Traced; role R { }; class P { }; traced K is P does R { has $.x; method m { }; submethod s { }; multi method n(Int) { } }", "new_type K\nadd_parent P\nadd_role R\nadd_attribute $!x\nadd_method m\nadd_method s\nadd_multi_method n\ncompose\n"),
		// A declaration runs when compiling, a stub only makes the type.
		PrintedCase("use Traced; say 'run'; traced Stub { ... }; traced Stub { method m { } }", "new_type Stub\nadd_method m\ncompose\nrun\n"),
	]

	@Test("the calls of a declaration in their order", arguments: DeclaratorReplacementProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectModuleProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase("use Invalid;", "X::EXPORTHOW::InvalidDirective", "Unknown EXPORTHOW directive 'BBQ' encountered during import"),
		RaisedCase("use Compose;", "X::EXPORTHOW::InvalidDirective", "Unknown EXPORTHOW directive 'COMPOSE' encountered during import"),
		RaisedCase("use Nothing;", "X::EXPORTHOW::NothingToSupersede", "There is no package declarator 'nobody' to supersede"),
		RaisedCase("use Taken;", "X::EXPORTHOW::Conflict", "'EXPORTHOW::DECLARE::class' conflicts with an existing meta-object imported into this lexical scope"),
		RaisedCase("use Pony; use Pony2;", "X::EXPORTHOW::Conflict", "'EXPORTHOW::SUPERSEDE::class' conflicts with an existing meta-object imported into this lexical scope"),
		RaisedCase("use Pony; { use Pony; }", "X::EXPORTHOW::Conflict", nil),
		RaisedCase("use Controllers; controller;", "X::Comp::AdHoc", "Whitespace required after keyword 'controller'"),
		RaisedCase("{ use Controllers }; controller Fat { }", "X::Undeclared::Symbols", nil),
	]

	@Test("the three errors of EXPORTHOW and the scope of a new word", arguments: DeclaratorReplacementProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		let result = try run("say 'x'; " + testCase.source)
		let error = try #require(result.error, "\(testCase.source.debugDescription): \(result.printed.debugDescription)")
		#expect(error.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(error.message.debugDescription)")
		if let message = testCase.message {
			#expect(error.message == message, "\(testCase.source.debugDescription)")
		}
		#expect(result.printed == "", "\(testCase.source.debugDescription)")
	}

	static let roleMetaclassCases: [RaisedCase] = [
		RaisedCase("use RoleSuperseded; role R { }", "X::NYI", nil),
		RaisedCase("use RoleDeclared; grouping R { }", "X::NYI", nil),
	]

	@Test("a declarator with the metaclass of roles is refused", arguments: DeclaratorReplacementProgramTests.roleMetaclassCases)
	func roleMetaclass(_ testCase: RaisedCase) throws {
		let result = try run(testCase.source)
		let error = try #require(result.error, "\(testCase.source.debugDescription): \(result.printed.debugDescription)")
		#expect(error.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(error.message.debugDescription)")
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase("try EVAL 'use Invalid;'; say $!.directive", "BBQ\n"),
		PrintedCase("try EVAL 'use Nothing;'; say $!.declarator", "nobody\n"),
		PrintedCase("try EVAL 'use Taken;'; say $!.directive, ' ', $!.declarator, ' ', $! ~~ X::Comp", "DECLARE class True\n"),
	]

	@Test("the fields of the errors", arguments: DeclaratorReplacementProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectModuleProgram(PrintedCase("use MONKEY-SEE-NO-EVAL; " + testCase.source, testCase.printed))
	}
}
