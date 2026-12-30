// Tests of the parser for coercion types as terms, enumerations and subsets
// with their newer forms, class variables written with a dot, and the
// traits and pragmas of attributes.

import RakuKitSyntax
import Testing

private struct UnexpectedShape: Error {}

/// The last statement of a program as an expression.
private func lastExpression(_ code: String, environment: TestEnvironment = TestEnvironment()) throws -> Expr {
	let program = try Parser.parse(code, environment: environment)
	let statement = try #require(program.statements.last)
	guard case .expression(let expression) = statement.kind else {
		Issue.record("not an expression statement: \(program.treeDescription)")
		throw UnexpectedShape()
	}
	return expression
}

/// The attributes declared directly in the body of the class the last statement declares, groups taken apart.
private func attributes(_ code: String, environment: TestEnvironment = TestEnvironment()) throws -> [AttributeDeclaration] {
	let expression = try lastExpression(code, environment: environment)
	let body: Block
	switch expression.kind {
	case .classDeclaration(let declaration), .anonymousClass(let declaration):
		body = declaration.body
	default:
		Issue.record("not a class: \(code)")
		throw UnexpectedShape()
	}
	var found: [AttributeDeclaration] = []
	for statement in body.statements {
		guard case .expression(let member) = statement.kind else {
			continue
		}
		if case .attributeDeclaration(let attribute) = member.kind {
			found.append(attribute)
		} else if case .attributeGroup(let group) = member.kind {
			found += group
		}
	}
	return found
}

private func enumeration(_ code: String, environment: TestEnvironment = TestEnvironment()) throws -> EnumDeclaration {
	let expression = try lastExpression(code, environment: environment)
	guard case .enumDeclaration(let declaration) = expression.kind else {
		Issue.record("not an enumeration: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

private func subsetDeclaration(_ code: String, environment: TestEnvironment = TestEnvironment()) throws -> SubsetDeclaration {
	let expression = try lastExpression(code, environment: environment)
	guard case .subsetDeclaration(let declaration) = expression.kind else {
		Issue.record("not a subset: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

private func classDeclaration(_ code: String) throws -> ClassDeclaration {
	let expression = try lastExpression(code)
	guard case .classDeclaration(let declaration) = expression.kind else {
		Issue.record("not a class: \(code)")
		throw UnexpectedShape()
	}
	return declaration
}

/// The tree of the last statement of a program.
private func lastTree(_ code: String) throws -> String {
	return try lastExpression(code).treeDescription
}

// MARK: - Coercion types as terms

@Suite("Parser: coercion types as terms")
struct CoercionTermParserTests {
	static let coercionCases: [TreeCase] = [
		TreeCase("Int(Str)", "(coercion Int(Str))"),
		TreeCase("Int( Str )", "(coercion Int(Str))"),
		TreeCase("Int()", "(coercion Int(Any))"),
		TreeCase("Int:D(Cool)", "(coercion Int:D(Cool))"),
		TreeCase("Str(Int(Cool))", "(coercion Str(Int(Cool)))"),
		TreeCase("Int(Str)(\"8\")", "(invoke (coercion Int(Str)) (str \"8\"))"),
	]

	@Test("a type name with at most one type in its parentheses is a coercion type", arguments: CoercionTermParserTests.coercionCases)
	func coercions(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	static let callCases: [TreeCase] = [
		TreeCase("Int(\"8\")", "(call Int (str \"8\"))"),
		TreeCase("Int(Str, 1)", "(call Int (type Str) (int 1))"),
	]

	@Test("anything else in the parentheses makes a call", arguments: CoercionTermParserTests.callCases)
	func calls(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("a value of an enumeration in the parentheses is no type")
	func enumerationValueInside() throws {
		#expect(try lastTree("enum A <a>; A(a)") == "(call A (name a))")
	}

	@Test("a space in front of the parentheses makes no coercion type")
	func spaceInFront() {
		let program = try? Parser.parse("Int (Str)", environment: TestEnvironment())
		#expect(program?.treeDescription.hasPrefix("(coercion") != true)
	}
}

// MARK: - Enumerations

@Suite("Parser: enumerations without a name, with a base type and computed keys")
struct EnumerationFormsParserTests {
	@Test("an enumeration without a name declares its keys and no type", arguments: ["enum <a b>", "enum :: <a b>", "anon enum <a b>"])
	func anonymous(code: String) throws {
		let environment = TestEnvironment()
		let declaration = try enumeration(code, environment: environment)
		#expect(declaration.isAnonymous)
		#expect(declaration.keys == ["a", "b"])
		#expect(environment.declaredTypes.isEmpty)
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["a", "b"])
	}

	@Test("anon keeps the name of the values without declaring a type")
	func detached() throws {
		let environment = TestEnvironment()
		let declaration = try enumeration("anon enum E <a b>", environment: environment)
		#expect(declaration.isDetached)
		#expect(!declaration.isAnonymous)
		#expect(environment.declaredTypes.isEmpty)
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["a", "b"])
		#expect(try lastTree("anon enum E <a b>") == #"(anon enum E (keys a b) (words "a" "b"))"#)
	}

	@Test("the type in front of the keyword is the type of the values")
	func baseType() throws {
		let shown = try lastTree("my Str enum D (a => 'x')")
		#expect(shown.hasPrefix("(my enum D of Str (keys a) "), "\(shown)")
		#expect(try enumeration("my Str enum D (a => 'x')").baseType?.text == "Str")
	}

	@Test("words between angle quotes give the keys")
	func angleQuotes() throws {
		#expect(try lastTree("enum A «a b»") == #"(enum A (keys a b) (words "a" "b"))"#)
	}

	static let missingListCases = ["enum E", "enum E 'x'", "enum E of Int <a>", "my Str enum E of Int <a>"]

	@Test("an enumeration without a list, or with of, is refused", arguments: EnumerationFormsParserTests.missingListCases)
	func missingList(code: String) {
		let refused = failure(of: code, declared: [])
		#expect(refused?.typeName == "X::Comp::AdHoc", "parsing \(code)")
		#expect(refused?.primary.message == "An enum must supply an expression using <>, «», or ()", "parsing \(code)")
	}

	@Test("an enumeration without my does not belong into a role")
	func ourInRole() {
		let refused = failure(of: "role R { enum E <a> }", declared: [])
		#expect(refused?.typeName == "X::Declaration::OurScopeInRole")
	}

	static let unwrittenKeyCases = ["enum A (@x)", "enum A (1, 2)"]

	@Test("keys that are not written out are not yet implemented without an answer from the environment", arguments: EnumerationFormsParserTests.unwrittenKeyCases)
	func notYetImplemented(code: String) {
		#expect(failure(of: code, declared: ["@x"])?.typeName == "X::NYI", "parsing \(code)")
	}

	@Test("the environment supplies the keys and the value of an expression")
	func keysFromEnvironment() throws {
		let environment = TestEnvironment(declared: ["@x"])
		environment.enumKeysAnswer = EvaluatedEnumKeys(keys: ["p", "q"], value: CompileTimeValueID(7))
		let declaration = try enumeration("enum A (@x)", environment: environment)
		#expect(declaration.keys == ["p", "q"])
		#expect(declaration.compileTimeValue == CompileTimeValueID(7))
		#expect(environment.declaredTerms.map { $0.symbol.name } == ["p", "q"])
	}

	@Test("a key is a term, so an operator may follow it")
	func keyBeforeOperator() throws {
		#expect(try lastTree("enum A <a>; a - 1").contains("(name a) (int 1)"))
		#expect(try lastTree("enum A <a>; A::a - 1").contains("(call A::a) (int 1)"))
		#expect(try lastTree("module M { enum C <a> }; M::C::a + 0").contains("(call M::C::a) (int 0)"))
	}

	@Test("the keys of an enumeration are reached through the package of its type")
	func packageLookups() throws {
		#expect(try lastTree("enum E <a>; E::<a>") == #"(key (method WHO (type E)) (words "a"))"#)
		#expect(try lastTree("enum E <a>; E::.keys") == "(method keys (method WHO (type E)))")
		// A key that is computed makes a walked name through the type.
		#expect(try lastTree("enum E <a>; &E::(\"a\")") == #"(name & (step E) (step-computed (str "a")))"#)
	}
}

// MARK: - Subsets

@Suite("Parser: subsets without a name and with a type in front")
struct SubsetFormsParserTests {
	@Test("the type in front of the keyword is the type the subset narrows")
	func typeInFront() throws {
		#expect(try lastTree("my Str subset MyStr") == "(my subset MyStr of Str)")
	}

	@Test("a subset without a name declares nothing")
	func anonymous() throws {
		let environment = TestEnvironment()
		let declaration = try subsetDeclaration("subset :: of Int where * > 0", environment: environment)
		#expect(declaration.isAnonymous)
		#expect(declaration.baseType?.text == "Int")
		#expect(environment.declaredTypes.isEmpty)
	}

	@Test("the narrowed type is said once")
	func typeSaidTwice() {
		#expect(failure(of: "my Int subset S of Str", declared: [])?.typeName == "X::Comp::AdHoc")
	}

	@Test("a native type is not yet implemented")
	func native() {
		#expect(failure(of: "subset S of int", declared: [])?.typeName == "X::NYI")
	}

	@Test("a subset in a role needs my")
	func inRole() throws {
		#expect(failure(of: "role R { subset S of Int }", declared: [])?.typeName == "X::Declaration::OurScopeInRole")
		_ = try Parser.parse("role R { my subset S of Int }", environment: TestEnvironment())
	}
}

// MARK: - Class variables written with a dot

@Suite("Parser: class variables with an accessor")
struct ClassVariableParserTests {
	static let accessorCases: [TreeCase] = [
		TreeCase("class A { my $.x = 1 }", "(class A (block (my $!x (accessor) (= (int 1)))))"),
		TreeCase("class A { our @.list }", "(class A (block (our @!list (accessor))))"),
	]

	@Test("a variable with a dot stands in the tree under its private name", arguments: ClassVariableParserTests.accessorCases)
	func trees(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: [])
	}

	@Test("outside a class there is a warning and no accessor")
	func outsideClass() throws {
		var parser = Parser(source: Source("my $.a"), environment: TestEnvironment())
		let program = try parser.parseProgram()
		#expect(program.treeDescription == "(my $!a)")
		#expect(parser.worries.map { $0.message } == ["Useless generation of accessor method in mainline"])
	}

	@Test("the class keeps the names, and the private form of them is no unknown attribute")
	func classVariables() throws {
		#expect(try classDeclaration("class A { my $.x; method m { $!x } }").classVariables == ["$x"])
		#expect(try classDeclaration("class A { our $.x; method b { $!x := 1 } }").classVariables == ["$x"])
		#expect(failure(of: "class A { method m { $!x } }", declared: [])?.typeName == "X::Attribute::Undeclared")
	}

	static let duplicateCases = [
		"class A { my $.x; method x { } }", "class A { method x { }; my $.x }", "class A { my $.x; my $.x }",
		"class A { my $.x; my @.x }",
	]

	@Test("the accessor is a method of the class like any other", arguments: ClassVariableParserTests.duplicateCases)
	func duplicates(code: String) {
		let refused = failure(of: code, declared: [])
		#expect(refused?.typeName == "X::Method::Duplicate", "parsing \(code)")
		#expect(refused?.primary.fields.first { $0.name == "method" }?.value == .string("x"), "parsing \(code)")
	}

	@Test("an attribute of the same name is not in the way")
	func besideAttribute() throws {
		_ = try Parser.parse("class A { has $.x; my $.x }", environment: TestEnvironment())
	}

	@Test("our has no package in the body of a role")
	func ourInRole() {
		#expect(failure(of: "role R { our $.x }", declared: [])?.typeName == "X::Declaration::OurScopeInRole")
	}

	@Test("the private twigil belongs to has", arguments: ["class A { my $!x }", "class A { our $!x }"])
	func privateTwigil(code: String) {
		let refused = failure(of: code, declared: [])
		#expect(refused?.typeName == "X::Syntax::Variable::Twigil", "parsing \(code)")
		#expect(refused?.primary.fields.first { $0.name == "twigil" }?.value == .string("!"), "parsing \(code)")
	}
}

// MARK: - Traits, defaults and pragmas of attributes

@Suite("Parser: traits and defaults of attributes")
struct AttributeFormTraitParserTests {
	@Test("does gives the container of an attribute a role")
	func doesRole() throws {
		#expect(try lastTree("role R { }; class A { has $.x does R }") == "(class A (block (has $.x (does R))))")
	}

	@Test("a trait behind a list of attributes holds for each of them")
	func traitsOfGroup() throws {
		#expect(
			try lastTree("class A { has ($.a, $.b) is default(1) }")
				== "(class A (block (has-group (has $.a (is default (group (int 1)))) (has $.b (is default (group (int 1)))))))")
		let built = try attributes("class A { has ($.a, $.b) is built(False) }")
		#expect(built.map { $0.buildMode?.rawValue } == ["notBuilt", "notBuilt"])
		#expect(
			try lastTree("role R { }; class A { has ($.a, $.b) does R }")
				== "(class A (block (has-group (has $.a (does R)) (has $.b (does R)))))")
	}

	@Test("the current class can be the type of an attribute")
	func currentClassType() throws {
		let found = try attributes("class A { has ::?CLASS $.next }")
		#expect(found.first?.type?.name.text == "::?CLASS")
	}

	@Test("variables declared directly in a default belong to the body of the class")
	func hoisted() throws {
		let direct = try attributes("class A { has $.foo = my $x = 5; method bar { $x } }")
		#expect(direct.first?.defaultValue?.hoistedVariables == ["$x"])
		let inBlock = try attributes("class A { has $.foo = do { my $x = 5 }; }")
		#expect(inBlock.first?.defaultValue?.hoistedVariables == [])
	}

	@Test("will with an unknown moment is an unknown trait")
	func unknownWill() {
		let refused = failure(of: "class A { has $.a will bar { } }", declared: [])
		#expect(refused?.typeName == "X::Comp::Trait::Unknown")
		#expect(refused?.primary.fields.first { $0.name == "type" }?.value == .string("will"))
		#expect(refused?.primary.fields.first { $0.name == "subtype" }?.value == .string("bar"))
	}

	static let unsupportedCases = [
		"class A { has $.a will build { } }", "class A { has ($.a, $.b) where 1 }",
	]

	@Test("some forms of attributes are not yet implemented", arguments: AttributeFormTraitParserTests.unsupportedCases)
	func notYetImplemented(code: String) {
		#expect(failure(of: code, declared: [])?.typeName == "X::NYI", "parsing \(code)")
	}

	static let twigilCases: [(code: String, twigil: String)] = [
		("class A { has $?a }", "?"), ("class A { has $*a }", "*"), ("class A { has $^a }", "^"),
	]

	@Test("an attribute takes only the twigils of attributes", arguments: AttributeFormTraitParserTests.twigilCases)
	func refusedTwigils(_ testCase: (code: String, twigil: String)) {
		let refused = failure(of: testCase.code, declared: [])
		#expect(refused?.typeName == "X::Syntax::Variable::Twigil", "parsing \(testCase.code)")
		#expect(refused?.primary.fields.first { $0.name == "twigil" }?.value == .string(testCase.twigil))
		#expect(refused?.primary.fields.first { $0.name == "scope" }?.value == .string("has"))
	}

	@Test("has needs a name")
	func anonymousAttribute() {
		let refused = failure(of: "class A { has $; }", declared: [])
		#expect(refused?.typeName == "X::Comp::AdHoc")
		#expect(refused?.primary.message == "Cannot declare an anonymous 'has' scoped variable")
	}

	static let packageCases = ["module M { has $.x }", "class A { module M { has $.x } }"]

	@Test("a module cannot have attributes", arguments: AttributeFormTraitParserTests.packageCases)
	func inModule(code: String) {
		let refused = failure(of: code, declared: [])
		#expect(refused?.typeName == "X::Attribute::Package", "parsing \(code)")
		#expect(refused?.primary.fields.first { $0.name == "package-kind" }?.value == .string("module"))
		#expect(refused?.primary.fields.first { $0.name == "name" }?.value == .string("$.x"))
	}

	@Test("code kept in an attribute is called through the dot")
	func codeInAttribute() throws {
		let shown = try lastTree("class A { has &!m; method f { self.&!m() } }")
		#expect(shown.contains("(invoke (attr &!m) "), "\(shown)")
		#expect(failure(of: "class A { method f { self.&!m() } }", declared: [])?.typeName == "X::Attribute::Undeclared")
		#expect(failure(of: "$x.&!m()")?.typeName == "X::Syntax::NoSelf")
	}

	@Test("braces after handles are a term on an attribute")
	func bracesAfterHandles() throws {
		let shown = try lastTree("class A { has $.x handles { lc => \"lc\" } = \"AB\" }")
		#expect(shown.contains("(has $.x (handles "), "\(shown)")
		#expect(shown.contains("(= (str \"AB\"))"), "\(shown)")
	}

	@Test("is repr is kept on a class and not yet implemented on a role")
	func representation() throws {
		#expect(try classDeclaration("class C is repr('CStruct') { }").representation != nil)
		#expect(failure(of: "role R is repr('x') { }", declared: [])?.typeName == "X::NYI")
	}
}

// MARK: - use attributes

@Suite("Parser: the pragma for attributes")
struct AttributePragmaParserTests {
	private func environment() -> TestEnvironment {
		let environment = TestEnvironment()
		environment.attributesDefinedness = .defined
		return environment
	}

	static let missingCases: [(code: String, type: String)] = [("class { has $.a }", "Any:D"), ("class { has Int $a }", "Int:D")]

	@Test("a scalar that has to be defined needs a value", arguments: AttributePragmaParserTests.missingCases)
	func missingInitializer(_ testCase: (code: String, type: String)) {
		do {
			_ = try Parser.parse(testCase.code, environment: environment())
			Issue.record("parsed: \(testCase.code)")
		} catch let failure as ParseFailure {
			#expect(failure.typeName == "X::Syntax::Variable::MissingInitializer", "parsing \(testCase.code)")
			#expect(failure.primary.fields.first { $0.name == "type" }?.value == .string(testCase.type))
			#expect(failure.primary.fields.first { $0.name == "implicit" }?.value == .string(":D by pragma"))
		} catch {
			Issue.record("expected a ParseFailure, got \(error)")
		}
	}

	@Test("arrays and hashes get the definedness for their elements and ask for nothing")
	func containers() throws {
		let found = try attributes("class { has @.a; has %.h; has &.c }", environment: environment())
		#expect(found.map { $0.type?.text } == ["Any:D", "Any:D", nil])
	}

	@Test("a list of attributes is left alone")
	func list() throws {
		let found = try attributes("class { has ($.a, $.b) }", environment: environment())
		#expect(found.map { $0.type == nil } == [true, true])
	}

	@Test("a written definedness and a native type stay")
	func written() throws {
		let found = try attributes("class { has Int:_ $.a; has int $.b }", environment: environment())
		#expect(found.map { $0.type?.text } == ["Int:_", "int"])
	}

	@Test("a coercion type asks for no value, with the pragma or without")
	func coercion() throws {
		_ = try Parser.parse("class { has Int:D() $.x }", environment: TestEnvironment())
		_ = try Parser.parse("class { has Int() $.x }", environment: environment())
	}
}
