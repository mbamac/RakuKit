// Tests of the parser for the trait `is rw` on an attribute: the order it
// may have among the other traits, what the node tells, the two notes it can
// cause, and the forms that are not handled. Expected notes come from
// running the language with a time limit of 30 seconds.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// The attributes declared in the body of the class that is the first statement.
private func attributes(_ code: String) throws -> (declarations: [AttributeDeclaration], worries: [SyntaxError]) {
	var parser = Parser(source: Source(code), environment: TestEnvironment(declared: commonVariables))
	let program = try parser.parseProgram()
	guard let statement = program.statements.first,
		case .expression(let expression) = statement.kind,
		case .classDeclaration(let declaration) = expression.kind
	else {
		Issue.record("not a class: \(program.treeDescription)")
		throw UnexpectedShape()
	}
	var found: [AttributeDeclaration] = []
	for inner in declaration.body.statements {
		if case .expression(let expression) = inner.kind, case .attributeDeclaration(let attribute) = expression.kind {
			found.append(attribute)
		}
	}
	return (found, parser.worries)
}

/// One attribute and what the parser must tell about its traits.
struct RwTraitCase: Sendable, CustomTestStringConvertible {
	let code: String
	let isRW: Bool
	let hasDefault: Bool
	let hasCondition: Bool

	init(_ code: String, rw isRW: Bool, default hasDefault: Bool = false, where hasCondition: Bool = false) {
		self.code = code
		self.isRW = isRW
		self.hasDefault = hasDefault
		self.hasCondition = hasCondition
	}

	var testDescription: String {
		code.debugDescription
	}
}

let rwTraitCases: [RwTraitCase] = [
	RwTraitCase("class C { has $.a }", rw: false),
	RwTraitCase("class C { has $.a is rw }", rw: true),
	RwTraitCase("class C { has Int $.a is rw }", rw: true),
	// The trait among the others, in either order
	RwTraitCase("class C { has $.a is rw is default(5) }", rw: true, default: true),
	RwTraitCase("class C { has $.a is default(5) is rw }", rw: true, default: true),
	RwTraitCase("class C { has Int $.a is rw where * > 0 = 3 }", rw: true, where: true),
	RwTraitCase("class C { has Int $.a is default(5) is rw where * > 0 }", rw: true, default: true, where: true),
	// The sigils @ and % take the trait, and the node still tells it
	RwTraitCase("class C { has @.a is rw }", rw: true),
	RwTraitCase("class C { has %.h is rw }", rw: true),
	// The default and the condition alone do not make a writable attribute
	RwTraitCase("class C { has $.a is default(5) }", rw: false, default: true),
	RwTraitCase("class C { has Int $.a where * > 0 = 3 }", rw: false, where: true),
]

@Suite("Parser: is rw on an attribute")
struct AttributeRwParserTests {
	@Test("the node tells whether is rw is written, with a default and a condition beside it", arguments: rwTraitCases)
	func traits(_ testCase: RwTraitCase) throws {
		let found = try attributes(testCase.code)
		let attribute = try #require(found.declarations.first)
		#expect(attribute.isRW == testCase.isRW, "\(testCase.code)")
		#expect((attribute.traitDefault != nil) == testCase.hasDefault, "\(testCase.code)")
		#expect((attribute.traits.constraint != nil) == testCase.hasCondition, "\(testCase.code)")
		#expect(found.worries.isEmpty, "\(testCase.code): \(found.worries.map { $0.message })")
	}

	@Test("only the attribute that has the trait is writable")
	func neighbours() throws {
		let found = try attributes("class C { has $.a; has $.b is rw; has $.c }")
		#expect(found.declarations.map(\.isRW) == [false, true, false])
	}

	@Test("a role takes the trait the same way")
	func inRole() throws {
		var parser = Parser(source: Source("role R { has $.a is rw }"), environment: TestEnvironment())
		_ = try parser.parseProgram()
		#expect(parser.worries.isEmpty)
	}

	@Test("the trait written twice is noted once and counts once")
	func duplicate() throws {
		let found = try attributes("class C { has $.a is rw is rw }")
		#expect(found.declarations.first?.isRW == true)
		#expect(found.worries.map { $0.message } == ["Duplicate 'is rw' trait"])
		// The note points in front of the variable
		#expect(found.worries.first?.position == 14)
	}

	@Test("an attribute without an accessor is noted as useless with the trait", arguments: [
		"class C { has $!a is rw }",
		"class C { has $a is rw }",
	])
	func useless(_ code: String) throws {
		let found = try attributes(code)
		#expect(found.worries.map { $0.message } == ["useless use of 'is rw' on $!a"], "\(code)")
		#expect(found.worries.first?.position == 14, "\(code)")
	}

	@Test("an attribute with an accessor and the trait gives no note", arguments: [
		"class C { has $.a is rw }",
		"class C { has @.a is rw }",
		"class C { has Str $.s is rw }",
	])
	func quiet(_ code: String) throws {
		#expect(try attributes(code).worries.isEmpty, "\(code)")
	}

	@Test("the trait with an argument is not yet implemented", arguments: [
		"class C { has $.a is rw(1) }",
		"class C { has $.a is rw<x> }",
	])
	func withArgument(_ code: String) {
		var parser = Parser(source: Source(code), environment: TestEnvironment(declared: commonVariables))
		#expect(throws: (any Error).self, "\(code)") {
			_ = try parser.parseProgram()
		}
	}
}
