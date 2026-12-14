// Tests of the error values, the failure that groups them, and the source
// positions they point at.

import RakuKitSyntax
import Testing

struct KindCase: Sendable, CustomTestStringConvertible {
	let kind: SyntaxError.Kind
	let typeName: String

	var testDescription: String {
		return typeName
	}
}

@Suite("Syntax errors: classes and fields")
struct SyntaxErrorKindTests {
	static let cases: [KindCase] = [
		KindCase(kind: .confused(reason: "r"), typeName: "X::Syntax::Confused"),
		KindCase(kind: .missing(what: "block"), typeName: "X::Syntax::Missing"),
		KindCase(kind: .malformed(what: "my"), typeName: "X::Syntax::Malformed"),
		KindCase(kind: .malformedElsif(what: "else if"), typeName: "X::Syntax::Malformed::Elsif"),
		KindCase(kind: .unlessElse(keyword: "else"), typeName: "X::Syntax::UnlessElse"),
		KindCase(kind: .keywordAsFunction(word: "if", needParens: false), typeName: "X::Syntax::KeywordAsFunction"),
		KindCase(kind: .nonAssociative(left: "..", right: ".."), typeName: "X::Syntax::NonAssociative"),
		KindCase(kind: .nonListAssociative(left: "min", right: "max"), typeName: "X::Syntax::NonListAssociative"),
		KindCase(kind: .infixInTermPosition(infix: "=="), typeName: "X::Syntax::InfixInTermPosition"),
		KindCase(kind: .duplicatedPrefix(prefixes: "~~"), typeName: "X::Syntax::DuplicatedPrefix"),
		KindCase(
			kind: .conditionalPrecedenceTooLoose(symbol: "="),
			typeName: "X::Syntax::ConditionalOperator::PrecedenceTooLoose"),
		KindCase(
			kind: .conditionalSecondPartInvalid(secondPart: "::"),
			typeName: "X::Syntax::ConditionalOperator::SecondPartInvalid"),
		KindCase(
			kind: .cannotMeta(meta: "assign", symbol: "eq", dba: "", reason: "too fiddly or diffy"),
			typeName: "X::Syntax::CannotMeta"),
		KindCase(kind: .illegalDecimal, typeName: "X::Syntax::Number::IllegalDecimal"),
		KindCase(kind: .variableInitializer(name: "$x"), typeName: "X::Syntax::Variable::Initializer"),
		KindCase(kind: .nonVariableDollar, typeName: "X::Backslash::NonVariableDollar"),
		KindCase(kind: .unrecognizedBackslash(sequence: "w", suggestion: nil), typeName: "X::Backslash::UnrecognizedSequence"),
		KindCase(kind: .failGoal(dba: "d", goal: "g", lineReal: 1), typeName: "X::Comp::FailGoal"),
		KindCase(
			kind: .quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: 1),
			typeName: "X::QuoteWords::Missing::Closer"),
		KindCase(kind: .invalidParameterType(typename: "Foo"), typeName: "X::Parameter::InvalidType"),
		KindCase(kind: .regexUnterminated, typeName: "X::Syntax::Regex::Unterminated"),
		KindCase(kind: .regexNull, typeName: "X::Syntax::Regex::NullRegex"),
		KindCase(kind: .regexSolitaryQuantifier, typeName: "X::Syntax::Regex::SolitaryQuantifier"),
		KindCase(kind: .regexUnrecognizedMetachar(metachar: "-"), typeName: "X::Syntax::Regex::UnrecognizedMetachar"),
		KindCase(kind: .regexUnspace(char: " "), typeName: "X::Syntax::Regex::Unspace"),
		KindCase(kind: .regexInsignificantWhitespace, typeName: "X::Syntax::Regex::InsignificantWhitespace"),
		KindCase(kind: .undeclared(what: "Variable", symbol: "$y"), typeName: "X::Undeclared"),
		KindCase(kind: .obsolete(old: "o", replacement: "r", when: "in Raku"), typeName: "X::Obsolete"),
		KindCase(kind: .leadingZero(value: "10"), typeName: "X::Worry::P5::LeadingZero"),
		KindCase(kind: .rangePrecedence(action: "stringify"), typeName: "X::Worry::Precedence::Range"),
		KindCase(kind: .notYetImplemented(feature: "f"), typeName: "X::NYI"),
		KindCase(kind: .adHoc(payload: "p"), typeName: "X::Comp::AdHoc"),
		KindCase(kind: .custom(typeName: "X::Other", fields: [], message: "m"), typeName: "X::Other"),
	]

	@Test("every kind has the name of its exception class", arguments: SyntaxErrorKindTests.cases)
	func typeNames(_ testCase: KindCase) {
		#expect(testCase.kind.typeName == testCase.typeName)
		let error = SyntaxError(testCase.kind, at: 0, in: Source("x"))
		#expect(error.typeName == testCase.typeName)
		#expect(error.kind == testCase.kind)
		#expect(!error.message.isEmpty)
	}

	@Test("fields keep the order and the names of the exception class")
	func fields() {
		typealias Field = SyntaxError.Field
		#expect(
			SyntaxError.Kind.nonAssociative(left: "..", right: "<=>").fields
				== [Field("left", .string("..")), Field("right", .string("<=>"))])
		#expect(
			SyntaxError.Kind.failGoal(dba: "double quotes", goal: "'\"'", lineReal: 3).fields
				== [Field("dba", .string("double quotes")), Field("goal", .string("'\"'")), Field("line-real", .integer(3))])
		#expect(
			SyntaxError.Kind.quoteWordsMissingCloser(opener: "<<", closer: ">>", openerLine: 7).fields
				== [Field("opener", .string("<<")), Field("closer", .string(">>"))])
		#expect(
			SyntaxError.Kind.keywordAsFunction(word: "if", needParens: true).fields
				== [Field("word", .string("if")), Field("needparens", .boolean(true))])
		#expect(
			SyntaxError.Kind.unrecognizedBackslash(sequence: "w", suggestion: nil).fields
				== [Field("sequence", .string("w")), Field("suggestion", .undefined)])
		#expect(
			SyntaxError.Kind.unrecognizedBackslash(sequence: "1", suggestion: "$0").fields
				== [Field("sequence", .string("1")), Field("suggestion", .string("$0"))])
		#expect(
			SyntaxError.Kind.undeclared(what: "Variable", symbol: "$y").fields
				== [Field("what", .string("Variable")), Field("symbol", .string("$y"))])
		#expect(
			SyntaxError.Kind.cannotMeta(meta: "assign", symbol: "eq", dba: "d", reason: "r").fields
				== [Field("meta", .string("assign")), Field("operator", .string("eq")), Field("reason", .string("r")), Field("dba", .string("d"))])
		#expect(
			SyntaxError.Kind.rangePrecedence(action: "stringify").fields == [Field("action", .string("stringify"))])
		#expect(SyntaxError.Kind.illegalDecimal.fields.isEmpty)
		#expect(SyntaxError.Kind.nonVariableDollar.fields.isEmpty)
		#expect(SyntaxError.Kind.invalidParameterType(typename: "Foo").fields == [Field("typename", .string("Foo"))])
		#expect(SyntaxError.Kind.regexUnrecognizedMetachar(metachar: "-").fields == [Field("metachar", .string("-"))])
		#expect(SyntaxError.Kind.regexUnspace(char: " ").fields == [Field("char", .string(" "))])
		#expect(SyntaxError.Kind.regexUnterminated.fields.isEmpty)
		#expect(SyntaxError.Kind.regexNull.fields.isEmpty)
		#expect(SyntaxError.Kind.regexSolitaryQuantifier.fields.isEmpty)
		#expect(SyntaxError.Kind.regexInsignificantWhitespace.fields.isEmpty)
		#expect(
			SyntaxError.Kind.custom(typeName: "X::Other", fields: [Field("a", .integer(1))], message: "m").fields
				== [Field("a", .integer(1))])
	}

	@Test("messages are the sentences of the language")
	func messages() {
		#expect(SyntaxError.Kind.nonVariableDollar.message == "Non-variable $ must be backslashed")
		// Two sentences, one to a line, whatever their length.
		#expect(
			SyntaxError.Kind.rangePrecedence(action: "apply a Slip flattener to").message
				== "To apply a Slip flattener to a range, parenthesize the whole range.\n"
				+ "(Or parenthesize the whole endpoint expression, if you meant that.)")
		#expect(SyntaxError.Kind.illegalDecimal.message == "Decimal point must be followed by digit")
		#expect(
			SyntaxError.Kind.variableInitializer(name: "$x").message
				== "Cannot use variable $x in declaration to initialize itself")
		#expect(
			SyntaxError.Kind.nonAssociative(left: "..", right: "..").message
				== "Operators '..' and '..' are non-associative and require parentheses")
		#expect(
			SyntaxError.Kind.nonListAssociative(left: "min", right: "max").message
				== "Only identical operators may be list associative; since 'min' and 'max' differ, "
				+ "they are non-associative and you need to clarify with parentheses")
		#expect(
			SyntaxError.Kind.conditionalPrecedenceTooLoose(symbol: "=").message
				== "Precedence of = is too loose to use inside ?? !!; please parenthesize")
		#expect(
			SyntaxError.Kind.unrecognizedBackslash(sequence: "w", suggestion: nil).message
				== "Unrecognized backslash sequence: '\\w'")
		#expect(
			SyntaxError.Kind.cannotMeta(meta: "assign", symbol: "eq", dba: "", reason: "too fiddly or diffy").message
				== "Cannot assign eq because  operators are too fiddly or diffy")
		// The text is broken into lines of at most 72 columns: before the quoted bracket for `<`, before the word in parentheses for `<<`
		#expect(
			SyntaxError.Kind.quoteWordsMissingCloser(opener: "<", closer: ">", openerLine: 1).message
				== "Unable to parse quote-words subscript; couldn't find '>' (corresponding\n'<' was at line 1)")
		#expect(
			SyntaxError.Kind.quoteWordsMissingCloser(opener: "<<", closer: ">>", openerLine: 3).message
				== "Unable to parse quote-words subscript; couldn't find '>>'\n(corresponding '<<' was at line 3)")
		#expect(SyntaxError.Kind.notYetImplemented(feature: "Regexes").message == "Regexes not yet implemented. Sorry.")
		#expect(
			SyntaxError.Kind.invalidParameterType(typename: "Foo").message
				== "Invalid typename 'Foo' in parameter declaration.")
		#expect(SyntaxError.Kind.regexUnterminated.message == "Regex not terminated.")
		#expect(
			SyntaxError.Kind.regexNull.message
				== "Null regex not allowed. Please use .comb if you wanted to produce a\nsequence of characters from a string.")
		#expect(SyntaxError.Kind.regexSolitaryQuantifier.message == "Quantifier quantifies nothing")
		#expect(
			SyntaxError.Kind.regexUnrecognizedMetachar(metachar: "-").message
				== "Unrecognized regex metacharacter - (must be quoted to match literally)")
		#expect(
			SyntaxError.Kind.regexUnspace(char: " ").message
				== "No unspace allowed in regex; if you meant to match the literal\ncharacter, please enclose in single quotes (' ') or use a backslashed\nform like \\x20.")
		#expect(SyntaxError.Kind.regexInsignificantWhitespace.message.hasPrefix("Space is not significant here"))
		#expect(SyntaxError.Kind.adHoc(payload: "plain").message == "plain")
		#expect(SyntaxError.Kind.undeclared(what: "Variable", symbol: "$y").message.hasPrefix("Variable '$y' is not declared"))
		#expect(SyntaxError.Kind.custom(typeName: "X::Other", fields: [], message: "custom text").message == "custom text")
	}
}

@Suite("Syntax errors: positions")
struct SyntaxErrorPositionTests {
	@Test("the text before and after the position is shown, with markers at the ends of the line")
	func context() {
		let atStart = SyntaxError(.illegalDecimal, at: 0, in: Source("abc"))
		#expect(atStart.pre == "<BOL>")
		#expect(atStart.post == "abc")
		let atEnd = SyntaxError(.illegalDecimal, at: 3, in: Source("abc"))
		#expect(atEnd.pre == "abc")
		#expect(atEnd.post == "<EOL>")
		let inside = SyntaxError(.illegalDecimal, at: 1, in: Source("abc"))
		#expect(inside.pre == "a")
		#expect(inside.post == "bc")
	}

	@Test("only the line of the position counts")
	func contextIsOneLine() {
		let source = Source("first\nsecond line\nthird")
		let error = SyntaxError(.illegalDecimal, at: 9, in: source)
		#expect(error.line == 2)
		#expect(error.column == 4)
		#expect(error.pre == "sec")
		#expect(error.post == "ond line")
		let atLineStart = SyntaxError(.illegalDecimal, at: 6, in: source)
		#expect(atLineStart.pre == "<BOL>")
		let atLineEnd = SyntaxError(.illegalDecimal, at: 17, in: source)
		#expect(atLineEnd.post == "<EOL>")
	}

	@Test("a long line is cut to 40 scalars on either side")
	func contextIsLimited() {
		let source = Source(String(repeating: "a", count: 100))
		let error = SyntaxError(.illegalDecimal, at: 50, in: source)
		#expect(error.pre == String(repeating: "a", count: 40))
		#expect(error.post == String(repeating: "a", count: 40))
	}

	@Test("a position outside the text is moved to its edge")
	func clamping() {
		let source = Source("ab\ncd")
		#expect(SyntaxError(.illegalDecimal, at: 99, in: source).position == 5)
		#expect(SyntaxError(.illegalDecimal, at: -4, in: source).position == 0)
		#expect(SyntaxError(.illegalDecimal, at: 99, in: source).line == 2)
	}

	@Test("an error knows the name of its source")
	func sourceName() {
		#expect(SyntaxError(.illegalDecimal, at: 0, in: Source("x")).sourceName == "-e")
		#expect(SyntaxError(.illegalDecimal, at: 0, in: Source("x", name: "a.raku")).sourceName == "a.raku")
	}
}

@Suite("Syntax errors: failures")
struct ParseFailureTests {
	private let first = SyntaxError(.nonAssociative(left: "..", right: ".."), at: 0, in: Source("x"))
	private let second = SyntaxError(.missing(what: "block"), at: 0, in: Source("x"))
	private let warning = SyntaxError(.leadingZero(value: "10"), at: 0, in: Source("x"))

	@Test("a single error is reported with its own class")
	func singleError() {
		let failure = ParseFailure(panic: first)
		#expect(failure.primary == first)
		#expect(failure.panic == first)
		#expect(failure.isGroup == false)
		#expect(failure.typeName == "X::Syntax::NonAssociative")
	}

	@Test("several errors are reported as a group")
	func severalErrors() {
		let failure = ParseFailure(panic: first, sorrows: [second])
		#expect(failure.isGroup)
		#expect(failure.typeName == "X::Comp::Group")
		#expect(failure.primary == first)
		let sorrowsOnly = ParseFailure(sorrows: [first, second])
		#expect(sorrowsOnly?.isGroup == true)
		#expect(sorrowsOnly?.panic == nil)
		#expect(sorrowsOnly?.primary == first)
	}

	@Test("warnings that travel with an error make it a group")
	func warningsMakeAGroup() {
		let failure = ParseFailure(panic: first, worries: [warning])
		#expect(failure.isGroup)
		#expect(failure.typeName == "X::Comp::Group")
		#expect(failure.worries == [warning])
	}

	@Test("one error found after the parse reached the end is reported with its own class")
	func oneSorrow() {
		let failure = ParseFailure(sorrows: [second])
		#expect(failure?.isGroup == false)
		#expect(failure?.typeName == "X::Syntax::Missing")
		#expect(failure?.panic == nil)
	}

	@Test("without errors there is no failure, even with warnings")
	func noFailureWithoutErrors() {
		#expect(ParseFailure(sorrows: []) == nil)
		#expect(ParseFailure(sorrows: [], worries: [warning]) == nil)
	}
}

@Suite("Source: lines and columns")
struct SourceTests {
	@Test("lines and columns are counted from one, in scalars")
	func linesAndColumns() {
		let source = Source("ab\ncd\n\nef")
		#expect(source.line(at: 0) == 1)
		#expect(source.column(at: 0) == 1)
		#expect(source.line(at: 2) == 1)
		#expect(source.column(at: 2) == 3)
		#expect(source.line(at: 3) == 2)
		#expect(source.column(at: 4) == 2)
		#expect(source.line(at: 6) == 3)
		#expect(source.line(at: 7) == 4)
		#expect(source.column(at: 8) == 2)
		#expect(source.lineStart(at: 4) == 3)
	}

	@Test("a carriage return and a line feed together end one line", arguments: [
		("a\r\nb", 3), ("a\nb", 2), ("a\rb", 2),
	])
	func lineEndings(text: String, startOfSecondLine: Int) {
		let source = Source(text)
		#expect(source.line(at: startOfSecondLine) == 2)
		#expect(source.column(at: startOfSecondLine) == 1)
		#expect(source.line(at: startOfSecondLine - 1) == 1)
	}

	@Test("the length is the number of scalars")
	func countsScalars() {
		#expect(Source("e\u{301}😀").count == 3)
		#expect(Source("").count == 0)
	}

	@Test("text is cut out by scalar offsets and clamped to the source")
	func text() {
		let source = Source("hello world")
		#expect(source.text(in: 0..<5) == "hello")
		#expect(source.text(in: SourceRange(6, 11)) == "world")
		#expect(source.text(in: 6..<99) == "world")
		#expect(source.text(in: -3..<2) == "he")
		#expect(source.text(in: 5..<5) == "")
	}

	@Test("ranges know their size and can be joined")
	func ranges() {
		let range = SourceRange(2, 5)
		#expect(range.count == 3)
		#expect(range.union(SourceRange(4, 9)) == SourceRange(2, 9))
		#expect(range.union(SourceRange(0, 1)) == SourceRange(0, 5))
		#expect(range.union(range) == range)
	}
}
