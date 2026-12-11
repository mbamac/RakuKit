// Tests of the attributes a compile-time error hands to its exception object,
// of the places the parser reports, and of the text of an error that nothing
// catches. Expected values come from running the language; where this
// implementation reports less than the language does, the tests pin what it
// reports.

import RakuKitSyntax
import Testing

private typealias Field = SyntaxError.Field

@Suite("Syntax errors: attributes of the exception")
struct SyntaxErrorAttributeTests {
	private let obsolete = SyntaxError.Kind.obsolete(old: "o", replacement: "r", when: "in Raku")

	@Test("the attributes common to compile-time errors come in a fixed order, after those of the class")
	func compilationFields() {
		let error = SyntaxError(obsolete, at: 3, in: Source("abc def", name: "a.raku"))
		#expect(
			error.compilationFields.map { $0.name }
				== ["filename", "line", "column", "pos", "pre", "post", "is-compile-time"])
		#expect(
			error.compilationFields == [
				Field("filename", .string("a.raku")),
				Field("line", .integer(1)),
				Field("column", .undefined),
				Field("pos", .integer(3)),
				Field("pre", .string("abc")),
				Field("post", .string(" def")),
				Field("is-compile-time", .boolean(true)),
			])
	}

	@Test("the column is left undefined although the error knows it, and the error is always a compile-time one")
	func columnAndFlag() {
		let error = SyntaxError(obsolete, at: 5, in: Source("abc def"))
		#expect(error.column == 6)
		let fields = error.compilationFields
		#expect(fields.first { $0.name == "column" }?.value == .undefined)
		#expect(fields.first { $0.name == "is-compile-time" }?.value == .boolean(true))
		// Nothing names the list of expected words: it stays empty in the exception.
		#expect(fields.contains { $0.name == "highexpect" } == false)
		#expect(fields.contains { $0.name == "modules" } == false)
	}

	@Test("the file name is the name of the source as it was given")
	func filename() {
		let named = SyntaxError(obsolete, at: 0, in: Source("x", name: "EVAL_7"))
		#expect(named.compilationFields.first?.value == .string("EVAL_7"))
		let fromCommandLine = SyntaxError(obsolete, at: 0, in: Source("x"))
		#expect(fromCommandLine.compilationFields.first?.value == .string("-e"))
		let unnamed = SyntaxError(obsolete, at: 0, in: Source("x", name: ""))
		#expect(unnamed.compilationFields.first?.value == .string(""))
	}

	@Test("the attributes of the exception are those of its class followed by the common ones")
	func exceptionFields() {
		let error = SyntaxError(obsolete, at: 3, in: Source("abc def"))
		#expect(error.exceptionFields == obsolete.fields + error.compilationFields)
		#expect(
			error.exceptionFields.map { $0.name }
				== ["old", "replacement", "when", "filename", "line", "column", "pos", "pre", "post", "is-compile-time"])
		let undeclared = SyntaxError(.undeclared(what: "Variable", symbol: "$y"), at: 0, in: Source("$y"))
		#expect(
			undeclared.exceptionFields.map { $0.name }
				== ["what", "symbol", "filename", "line", "column", "pos", "pre", "post", "is-compile-time"])
		let plain = SyntaxError(.illegalDecimal, at: 0, in: Source("1."))
		#expect(plain.exceptionFields == plain.compilationFields)
	}

	@Test("the line of an error is counted from one")
	func lineField() {
		let error = SyntaxError(obsolete, at: 4, in: Source("a\nb\ncd"))
		#expect(error.compilationFields.first { $0.name == "line" }?.value == .integer(3))
	}

	@Test("the position the parser reached is the position of the error unless said otherwise")
	func detectedPositionDefault() {
		let source = Source("abc def")
		#expect(SyntaxError(obsolete, at: 3, in: source).detectedPosition == 3)
		#expect(SyntaxError(obsolete, at: 99, in: source).detectedPosition == 7)
		#expect(SyntaxError(obsolete, at: -2, in: source).detectedPosition == 0)
	}

	@Test("the position the parser reached may differ from the position of the error and is reported as pos")
	func detectedPositionGiven() {
		let source = Source("abc def")
		let error = SyntaxError(obsolete, at: 1, in: source, detectedAt: 5)
		#expect(error.position == 1)
		#expect(error.detectedPosition == 5)
		#expect(error.pre == "a")
		#expect(error.post == "bc def")
		#expect(error.compilationFields.first { $0.name == "pos" }?.value == .integer(5))
	}

	@Test("a position reached beyond the text is moved to its edge")
	func detectedPositionClamping() {
		let source = Source("abc")
		#expect(SyntaxError(obsolete, at: 1, in: source, detectedAt: 99).detectedPosition == 3)
		#expect(SyntaxError(obsolete, at: 1, in: source, detectedAt: -4).detectedPosition == 0)
	}
}

@Suite("Syntax errors: places reported by the parser")
struct SyntaxErrorParsedPositionTests {
	@Test("two terms in a row point at the end of the first, and the parser had read past the space after it")
	func twoTerms() {
		let rejected = failure(of: "1 1)")
		let error = rejected?.primary
		#expect(error?.kind == .confused(reason: "Two terms in a row"))
		#expect(error?.position == 1)
		#expect(error?.detectedPosition == 2)
		#expect(error?.pre == "1")
		#expect(error?.post == " 1)")
		#expect(error?.exceptionFields.first { $0.name == "pos" }?.value == .integer(2))
	}

	@Test("the same holds after a statement and with more than one space")
	func twoTermsLater() {
		let after = failure(of: "my $x = 1; 1 1")
		#expect(after?.primary.position == 12)
		#expect(after?.primary.detectedPosition == 13)
		#expect(after?.primary.pre == "my $x = 1; 1")
		#expect(after?.primary.post == " 1")
		let spaced = failure(of: "1  1")
		#expect(spaced?.primary.position == 1)
		#expect(spaced?.primary.detectedPosition == 3)
		#expect(spaced?.primary.post == "  1")
	}

	@Test("an undeclared variable is marked in front of its name, and the parser had read the whole name")
	func undeclaredVariable() {
		let rejected = failure(of: "$nope", declared: [])
		let error = rejected?.primary
		#expect(error?.kind == .undeclared(what: "Variable", symbol: "$nope"))
		#expect(error?.position == 0)
		#expect(error?.pre == "<BOL>")
		#expect(error?.post == "$nope")
		#expect(error?.detectedPosition == 5)
		#expect(error?.exceptionFields.first { $0.name == "pos" }?.value == .integer(5))
	}

	@Test("the mark stands at the name, not at the space in front of it")
	func undeclaredVariableLater() {
		let rejected = failure(of: "my $a = 1; $nope + 1", declared: [])
		let error = rejected?.primary
		#expect(error?.position == 11)
		#expect(error?.pre == "my $a = 1; ")
		#expect(error?.post == "$nope + 1")
		#expect(error?.detectedPosition == 16)
	}

	@Test("an error elsewhere reports the place it points at as its pos")
	func otherErrors() {
		let rejected = failure(of: "1 ?? 2 : 3")
		let error = rejected?.primary
		#expect(error?.typeName == "X::Syntax::ConditionalOperator::SecondPartInvalid")
		#expect(error?.detectedPosition == error?.position)
	}
}

@Suite("Syntax errors: reports")
struct SyntaxErrorReportTests {
	private func error(
		_ kind: SyntaxError.Kind, at position: Int, in text: String, name: String = "a.raku", detectedAt: Int? = nil
	) -> SyntaxError {
		return SyntaxError(kind, at: position, in: Source(text, name: name), detectedAt: detectedAt)
	}

	@Test("a single error is reported under a heading that names the source, with the place marked")
	func singlePlain() {
		let single = error(.confused(reason: "Two terms in a row"), at: 1, in: "1 1)", detectedAt: 2)
		#expect(
			single.report()
				== "===SORRY!=== Error while compiling a.raku\nTwo terms in a row\nat a.raku:1\n------> 1<HERE> 1)")
		#expect(single.report(style: .plain) == single.report())
		#expect(single.report(style: .plain, withHeading: false) == "Two terms in a row\nat a.raku:1\n------> 1<HERE> 1)")
	}

	@Test("code given on the command line is reported under the name -e")
	func singleFromCommandLine() {
		let rejected = failure(of: "1 1)")
		#expect(
			rejected?.report()
				== "===SORRY!=== Error while compiling -e\nTwo terms in a row\nat -e:1\n------> 1<HERE> 1)")
		#expect(rejected?.report(style: .plain) == rejected?.report())
	}

	@Test("an error on a later line names the line, and the text shown is that line only")
	func laterLine() {
		let later = error(.missing(what: "block"), at: 5, in: "ab\ncd e")
		#expect(
			later.report() == "===SORRY!=== Error while compiling a.raku\nMissing block\nat a.raku:2\n------> cd<HERE> e")
	}

	@Test("a source without a name is reported without one, and without a line when the error is on the first")
	func unnamed() {
		let first = error(.confused(reason: "Two terms in a row"), at: 1, in: "1 1)", name: "")
		#expect(first.report() == "===SORRY!=== Error while compiling:\nTwo terms in a row\n------> 1<HERE> 1)")
		let second = error(.confused(reason: "Two terms in a row"), at: 3, in: "a\nb c", name: "")
		#expect(second.report() == "===SORRY!=== Error while compiling:\nTwo terms in a row\nat line 2\n------> b<HERE> c")
	}

	@Test("the report marks the ends of the line with the words the error carries")
	func lineEnds() {
		let atStart = error(.illegalDecimal, at: 0, in: "1.")
		#expect(atStart.report(withHeading: false) == "Decimal point must be followed by digit\nat a.raku:1\n------> <BOL><HERE>1.")
		let atEnd = error(.illegalDecimal, at: 2, in: "1.")
		#expect(atEnd.report(withHeading: false) == "Decimal point must be followed by digit\nat a.raku:1\n------> 1.<HERE><EOL>")
	}

	@Test("a report for a terminal marks the place with an eject sign and colours the heading and the text")
	func singleTerminal() {
		let single = error(.confused(reason: "Two terms in a row"), at: 1, in: "1 1)", detectedAt: 2)
		let report = single.report(style: .terminal)
		#expect(
			report
				== "\u{1B}[31m===\u{1B}[0mSORRY!\u{1B}[31m===\u{1B}[0m Error while compiling a.raku\n"
				+ "Two terms in a row\nat a.raku:1\n"
				+ "------> \u{1B}[32m1\u{1B}[33m\u{23CF}\u{1B}[31m 1)\u{1B}[0m")
		#expect(report.contains("\u{23CF}"))
		#expect(report.contains("\u{1B}["))
		#expect(report.contains("<HERE>") == false)
	}

	@Test("a plain report has no colours and no eject sign")
	func plainHasNoEscapes() {
		let report = error(.confused(reason: "x"), at: 1, in: "1 1)").report()
		#expect(report.contains("\u{1B}") == false)
		#expect(report.contains("\u{23CF}") == false)
		#expect(report.contains("<HERE>"))
	}

	@Test("a report does not end with a line break")
	func noFinalLineBreak() {
		#expect(error(.illegalDecimal, at: 0, in: "1.").report().hasSuffix("\n") == false)
		let group = ParseFailure(panic: error(.illegalDecimal, at: 0, in: "1."), worries: [error(.illegalDecimal, at: 0, in: "1.")])
		#expect(group.report().hasSuffix("\n") == false)
		#expect(group.report(style: .terminal).hasSuffix("\n") == false)
	}
}

@Suite("Syntax errors: reports of groups")
struct SyntaxErrorGroupReportTests {
	private let source = Source("ab\ncd", name: "q.raku")

	private func error(_ kind: SyntaxError.Kind, at position: Int) -> SyntaxError {
		return SyntaxError(kind, at: position, in: source)
	}

	@Test("a group has a heading without a name, then each error with its place")
	func twoErrors() {
		let sorrow = error(.missing(what: "block"), at: 1)
		let panic = error(.malformed(what: "my"), at: 4)
		let failure = ParseFailure(panic: panic, sorrows: [sorrow])
		#expect(failure.isGroup)
		#expect(
			failure.report()
				== "===SORRY!===\nMissing block\nat q.raku:1\n------> a<HERE>b\nMalformed my\nat q.raku:2\n------> c<HERE>d")
	}

	@Test("the warnings of a group follow the errors, indented, under a line of their own")
	func errorAndWarning() {
		let panic = error(.missing(what: "block"), at: 1)
		let worry = error(.adHoc(payload: "Duplicate 'is default' trait"), at: 4)
		let failure = ParseFailure(panic: panic, worries: [worry])
		#expect(failure.isGroup)
		#expect(
			failure.report()
				== "===SORRY!===\nMissing block\nat q.raku:1\n------> a<HERE>b\n"
				+ "Other potential difficulties:\n    Duplicate 'is default' trait\n    at q.raku:2\n    ------> c<HERE>d")
	}

	@Test("a message of several lines is indented on every line")
	func wrappedWarning() {
		let panic = error(.missing(what: "block"), at: 1)
		let worry = SyntaxError(.leadingZero(value: "0"), at: 2, in: Source("my $x = 00; 1 1)", name: "h.raku"), detectedAt: nil)
		let report = ParseFailure(panic: panic, worries: [worry]).report()
		let expected = """
			Other potential difficulties:
			    Leading 0 has no meaning. If you meant to create an octal number, use
			    '0o' prefix; like, '0o0'. If you meant to create a string, please add
			    quotation marks.
			    at h.raku:1
			    ------> my<HERE> $x = 00; 1 1)
			"""
		#expect(report.hasSuffix(expected))
	}

	@Test("a group reported for a terminal has a coloured heading and no <HERE>")
	func terminalGroup() {
		let panic = error(.missing(what: "block"), at: 1)
		let worry = error(.adHoc(payload: "w"), at: 4)
		let report = ParseFailure(panic: panic, worries: [worry]).report(style: .terminal)
		#expect(report.hasPrefix("\u{1B}[31m===\u{1B}[0mSORRY!\u{1B}[31m===\u{1B}[0m\nMissing block\n"))
		#expect(report.contains("\u{23CF}"))
		#expect(report.contains("<HERE>") == false)
		#expect(report.contains("Other potential difficulties:\n    w\n    at q.raku:2\n    ------> "))
	}

	@Test("a parse that stopped on a warning-bearing error reports both")
	func parsedErrorWithWarning() {
		let rejected = failure(of: "my $x = 00; 1 1)")
		#expect(rejected?.isGroup == true)
		#expect(rejected?.worries.count == 1)
		let report = rejected?.report() ?? ""
		#expect(report.hasPrefix("===SORRY!===\nTwo terms in a row\nat -e:1\n------> my $x = 00; 1<HERE> 1)\nOther potential difficulties:\n"))
		#expect(report.hasSuffix("    at -e:1\n    ------> my $x = 00<HERE>; 1 1)"))
	}

	@Test("two errors found by one parse are reported as a group, each with its place")
	func parsedTwoErrors() {
		let rejected = failure(of: "1.")
		#expect(rejected?.isGroup == true)
		#expect(rejected?.errors.count == 2)
		let report = rejected?.report() ?? ""
		#expect(report.hasPrefix("===SORRY!===\n"))
		#expect(report.split(separator: "\n").filter { $0 == "at -e:1" }.count == 2)
	}

	@Test("warnings alone are reported under their own heading, each line ended with a line break")
	func worriesAlone() {
		let worry = error(.adHoc(payload: "Duplicate 'is default' trait"), at: 1)
		#expect(
			SyntaxError.report(worries: [worry])
				== "Potential difficulties:\n    Duplicate 'is default' trait\n    at q.raku:1\n    ------> a<HERE>b\n")
		let second = error(.adHoc(payload: "Other"), at: 4)
		#expect(
			SyntaxError.report(worries: [worry, second])
				== "Potential difficulties:\n    Duplicate 'is default' trait\n    at q.raku:1\n    ------> a<HERE>b\n"
				+ "    Other\n    at q.raku:2\n    ------> c<HERE>d\n")
	}

	@Test("no warnings, no report")
	func noWorries() {
		#expect(SyntaxError.report(worries: []) == "")
		#expect(SyntaxError.report(worries: [], style: .terminal) == "")
	}

	@Test("warnings for a terminal are coloured the same way as errors")
	func worriesTerminal() {
		let worry = error(.adHoc(payload: "w"), at: 1)
		let report = SyntaxError.report(worries: [worry], style: .terminal)
		#expect(report.hasPrefix("Potential difficulties:\n    w\n    at q.raku:1\n    ------> "))
		#expect(report.contains("\u{23CF}"))
		#expect(report.contains("<HERE>") == false)
	}
}

@Suite("Syntax errors: the failure as a whole")
struct ParseFailureAccessTests {
	private let source = Source("ab\ncd", name: "q.raku")

	private func error(_ kind: SyntaxError.Kind, at position: Int) -> SyntaxError {
		return SyntaxError(kind, at: position, in: source)
	}

	@Test("the errors are listed as the parser stepped over them, then the one that stopped it")
	func errorsOrder() {
		let first = error(.missing(what: "block"), at: 0)
		let second = error(.missing(what: "term"), at: 1)
		let panic = error(.malformed(what: "my"), at: 4)
		#expect(ParseFailure(panic: panic, sorrows: [first, second]).errors == [first, second, panic])
		#expect(ParseFailure(panic: panic).errors == [panic])
		#expect(ParseFailure(sorrows: [first, second])?.errors == [first, second])
	}

	@Test("warnings are no errors")
	func worriesAreNotErrors() {
		let panic = error(.malformed(what: "my"), at: 4)
		let worry = error(.adHoc(payload: "w"), at: 0)
		#expect(ParseFailure(panic: panic, worries: [worry]).errors == [panic])
	}

	@Test("the message of one error is its own message")
	func singleMessage() {
		let panic = error(.malformed(what: "my"), at: 4)
		#expect(ParseFailure(panic: panic).message == "Malformed my")
	}

	@Test("the message of a group lists the errors, then the warnings, one to a line")
	func groupMessage() {
		let first = error(.missing(what: "block"), at: 0)
		let panic = error(.malformed(what: "my"), at: 4)
		let worry = error(.adHoc(payload: "Duplicate 'is default' trait"), at: 1)
		#expect(
			ParseFailure(panic: panic, sorrows: [first], worries: [worry]).message
				== "Missing block\nMalformed my\nDuplicate 'is default' trait")
		// A warning next to a single error already makes a group.
		#expect(ParseFailure(panic: panic, worries: [worry]).message == "Malformed my\nDuplicate 'is default' trait")
	}
}

// MARK: - Declarations of variables and constants

struct DeclarationErrorCase: Sendable, CustomTestStringConvertible {
	let code: String
	let typeName: String
	let fields: [SyntaxError.Field]
	var declared: [String] = []

	var testDescription: String { code }
}

private let dynamicConstantReason = " because values cannot be constant and dynamic at the same time"

@Suite("Syntax errors: declarations of variables, constants and parameters")
struct DeclarationErrorFieldTests {
	static let errorCases: [DeclarationErrorCase] = [
		DeclarationErrorCase(
			code: "my Int:D $q", typeName: "X::Syntax::Variable::MissingInitializer",
			fields: [
				Field("type", .string("Int:D")), Field("what", .string("variable")),
				Field("implicit", .string("")), Field("maybe", .undefined),
			]),
		DeclarationErrorCase(
			code: "my (Int:D $p, $q); my Int:D $r", typeName: "X::Syntax::Variable::MissingInitializer",
			fields: [
				Field("type", .string("Int:D")), Field("what", .string("variable")),
				Field("implicit", .string("")), Field("maybe", .undefined),
			]),
		DeclarationErrorCase(
			code: "my Int ($a, Str $b)", typeName: "X::Syntax::Variable::ConflictingTypes",
			fields: [Field("outer", .string("Int")), Field("inner", .string("Str"))]),
		DeclarationErrorCase(
			code: "my Int constant @q = 1", typeName: "X::ParametricConstant", fields: []),
		DeclarationErrorCase(
			code: "constant $*q = 5", typeName: "X::Syntax::Variable::Twigil",
			fields: [
				Field("twigil", .string("*")), Field("name", .string("$*q")), Field("what", .string("constant")),
				Field("scope", .string("")), Field("additional", .string(dynamicConstantReason)),
			]),
		DeclarationErrorCase(
			code: "constant x", typeName: "X::Syntax::Missing",
			fields: [Field("what", .string("initializer on constant declaration"))]),
		DeclarationErrorCase(
			code: "constant ($a, $b) = 1, 2", typeName: "X::Syntax::Missing",
			fields: [Field("what", .string("initializer on constant declaration"))]),
		DeclarationErrorCase(
			code: "constant Foo::bar = 5", typeName: "X::Syntax::Missing",
			fields: [Field("what", .string("initializer on constant declaration"))]),
		DeclarationErrorCase(
			code: "state sub f { }", typeName: "X::Declaration::Scope",
			fields: [Field("scope", .string("state")), Field("declaration", .string("sub"))]),
		DeclarationErrorCase(
			code: "state constant x = 1", typeName: "X::Declaration::Scope",
			fields: [Field("scope", .string("state")), Field("declaration", .string("constant"))]),
		DeclarationErrorCase(
			code: "my $q will foo { }", typeName: "X::Comp::Trait::Unknown",
			fields: [
				Field("type", .string("will")), Field("subtype", .string("foo")), Field("declaring", .string(" variable")),
			]),
		DeclarationErrorCase(
			code: "my $q is rw", typeName: "X::Comp::Trait::Unknown",
			fields: [
				Field("type", .string("is")), Field("subtype", .string("rw")), Field("declaring", .string(" variable")),
			]),
		DeclarationErrorCase(
			code: "my $q will leave;", typeName: "X::Syntax::Missing", fields: [Field("what", .string("block"))]),
		DeclarationErrorCase(
			code: "temp $a := 5", typeName: "X::Bind", fields: [Field("target", .undefined)], declared: ["$a"]),
		DeclarationErrorCase(
			code: "constant $k = 1; $k := 2", typeName: "X::Bind", fields: [Field("target", .undefined)]),
		DeclarationErrorCase(
			code: "say @_", typeName: "X::Placeholder::Mainline", fields: [Field("placeholder", .string("@_"))]),
		DeclarationErrorCase(
			code: "say %_", typeName: "X::Placeholder::Mainline", fields: [Field("placeholder", .string("%_"))]),
		DeclarationErrorCase(
			code: "say $:a", typeName: "X::Placeholder::Mainline", fields: [Field("placeholder", .string("$:a"))]),
		DeclarationErrorCase(
			code: "sub f($a) { @_ }", typeName: "X::Signature::Placeholder",
			fields: [Field("placeholder", .string("@_"))]),
		DeclarationErrorCase(
			code: "sub f($a) { %_ }", typeName: "X::Signature::Placeholder",
			fields: [Field("placeholder", .string("%_"))]),
		DeclarationErrorCase(
			code: "{ my $a; $^a }", typeName: "X::Redeclaration",
			fields: [
				Field("symbol", .string("$^a")), Field("postfix", .string("as a placeholder parameter")),
				Field("what", .string("symbol")),
			]),
		DeclarationErrorCase(
			code: "{YOU_ARE_HERE}", typeName: "X::Syntax::Reserved",
			fields: [
				Field("reserved", .string("use of {YOU_ARE_HERE} outside of a setting")),
				Field(
					"instead",
					.string(" (use whitespace if not a setting, or rename file with .setting extension?)")),
			]),
	]

	@Test("the error and its attributes", arguments: DeclarationErrorFieldTests.errorCases)
	func attributes(_ errorCase: DeclarationErrorCase) {
		let rejected = failure(of: errorCase.code, declared: errorCase.declared)
		#expect(rejected?.typeName == errorCase.typeName, "parsing \(errorCase.code)")
		#expect(rejected?.primary.kind.fields == errorCase.fields, "parsing \(errorCase.code)")
	}

	@Test("a type that nothing declares is two errors: the type is not declared and the declarator is malformed", arguments: [
		("my F $q", "F"), ("my F ($a, $b)", "F"), ("my F constant x = 1", "F"), ("my Foo::Bar $q", "Foo::Bar"),
	])
	func unknownType(code: String, name: String) {
		let rejected = failure(of: code)
		#expect(rejected?.typeName == "X::Comp::Group", "parsing \(code)")
		let kinds = rejected?.errors.map { $0.typeName }
		#expect(kinds?.contains("X::Undeclared") == true, "parsing \(code)")
		#expect(kinds?.contains("X::Syntax::Malformed") == true, "parsing \(code)")
		let undeclared = rejected?.errors.first { $0.typeName == "X::Undeclared" }
		#expect(undeclared?.kind.fields == [Field("what", .string("Type")), Field("symbol", .string(name))])
		let malformed = rejected?.errors.first { $0.typeName == "X::Syntax::Malformed" }
		#expect(malformed?.kind.fields == [Field("what", .string("my"))])
	}

	@Test("the phases of a variable that are left for later", arguments: ["init", "end", "post"])
	func laterPhases(phase: String) {
		let rejected = failure(of: "my $q will \(phase) { }")
		#expect(rejected?.typeName == "X::NYI", "will \(phase)")
		#expect(rejected?.primary.kind == .notYetImplemented(feature: "Variable trait 'will \(phase) {...}'"))
	}

	@Test("the phases that are handled")
	func handledPhases() throws {
		for phase in ["begin", "check", "enter", "leave", "keep", "undo", "first", "next", "last", "pre"] {
			_ = try parsedStatements("my $q will \(phase) { }", declared: [])
		}
	}

	@Test("two phases that the language has and the parser does not take", arguments: ["compose", "final"])
	func unnamedPhases(phase: String) {
		let rejected = failure(of: "my $q will \(phase) { }")
		#expect(rejected?.primary.kind == .notYetImplemented(feature: "Variable trait 'will \(phase) {...}'"))
	}

	@Test("an initializer with a dot on a constant without a type calls the method on Mu")
	func dotInitializerOnConstant() throws {
		let text = try tree("constant C .= new", declared: [])
		#expect(text == "(constant \\C (= (method new (type Mu))))")
	}

	@Test("a constant with a type and a dot initializer misses its initializer")
	func dotInitializerOnTypedConstant() {
		let rejected = failure(of: "constant Int C .= new", declared: [])
		#expect(rejected?.primary.kind == .missing(what: "initializer on constant declaration"))
	}
}
