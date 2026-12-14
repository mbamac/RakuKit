// Tests of the metaoperators: reversing (`R`), sequencing (`S`), crossing
// (`X`), zipping (`Z`), negating (`!`), the hyper marks in front of and after
// an operator, and the assignment form of each. Every form either becomes the
// node of the plain operator with the operands moved, or a call of a routine
// of the library on the routine of the operator underneath.
//
// Expected values come from running the language where they are about what a
// form means (the order of the operands, the binding of an operator next to
// another); the shape of the tree is the one the generator relies on.

import RakuKitSyntax
import Testing

// MARK: - Forms that only move the operands

@Suite("Parser: metaoperators that reorder operands")
struct ReorderingMetaoperatorParserTests {
	@Test("the sequencing form is the operator itself", arguments: [
		TreeCase("$a S+ $b", "(infix + (var $a) (var $b))"),
		TreeCase("$a S~ $b", "(infix ~ (var $a) (var $b))"),
	])
	func sequencing(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the reversing form is the operator with the operands the other way round", arguments: [
		TreeCase("$a R- $b", "(infix - (var $b) (var $a))"),
		TreeCase("$a R/ $b", "(infix / (var $b) (var $a))"),
		TreeCase("$a R** $b", "(infix ** (var $b) (var $a))"),
		// The reversed list is in parentheses: it is one value in a list of arguments.
		TreeCase("$a R, $b", "(group (list , (var $b) (var $a)))"),
		TreeCase("say $a R, $b", "(call say (group (list , (var $b) (var $a))))"),
	])
	func reversing(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a list in parentheses under a cross or a zip is made of code blocks for the operands the operator computes late", arguments: [
		TreeCase(
			"0 Xand ($a, 7)",
			"(invoke (call METAOP_CROSS (call METAOP_THUNKED (str \"and\")) (var &METAOP_REDUCE_LEFT)) (int 0) (group (list , (whatever-code 0 (var $a)) (int 7))))"),
		TreeCase(
			"0 !&& $a",
			"(invoke (call METAOP_NEGATE (call METAOP_THUNKED (str \"&&\"))) (int 0) (whatever-code 0 (var $a)))"),
	])
	func thunks(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("an operand that is not a list in parentheses is computed at once", arguments: [
		TreeCase("0 Xand @a", "(invoke (call METAOP_CROSS (var &infix:<and>) (var &METAOP_REDUCE_LEFT)) (int 0) (var @a))"),
		TreeCase("1 Xand 2", "(invoke (call METAOP_CROSS (var &infix:<and>) (var &METAOP_REDUCE_LEFT)) (int 1) (int 2))"),
	])
	func notThunked(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a cross of an operator that does not associate reduces with the routine that counts the lists", arguments: ["$a Xcmp $b", "$a Zcmp $b"])
	func nonAssociativeReducer(code: String) throws {
		let text = try tree(code)
		#expect(text.contains("(var &METAOP_REDUCE_NONASSOC)"), "parsing \(code): \(text)")
	}

	@Test("the name of a negated operator in angle brackets is the routine of the negation", arguments: [
		TreeCase("&infix:<!==>", "(call METAOP_NEGATE (var &infix:<==>))"),
		TreeCase("infix:<!==>(1, 2)", "(invoke (call METAOP_NEGATE (var &infix:<==>)) (int 1) (int 2))"),
	])
	func negatedRoutineName(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("raised digits after the hyper marks are a power applied to every element", arguments: ["$x»²", "$x>>²", "$x».²", "$x.»²"])
	func hyperPower(code: String) throws {
		let text = try tree(code)
		#expect(text.hasPrefix("(call METAOP_HYPER_POSTFIX (whatever-code 1 (infix ** (whatever-param 0) (int 2))) "), "parsing \(code): \(text)")
	}

	@Test("the reversing form of an assignment operator assigns to the right operand", arguments: [
		TreeCase("$a R+= $b", "(op= + (var $b) (var $a))"),
		TreeCase("$a S+= $b", "(op= + (var $a) (var $b))"),
	])
	func compoundAssignments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	// A reversed operator binds like the operator but associates the other way.
	@Test("the reversing form groups from the other side and binds like its operator", arguments: [
		TreeCase("$a R- $b R- $x", "(infix - (infix - (var $x) (var $b)) (var $a))"),
		TreeCase("1 + 2 R- 10", "(infix + (int 1) (infix - (int 10) (int 2)))"),
		TreeCase("2 R* 3 + 4", "(infix + (infix * (int 3) (int 2)) (int 4))"),
		TreeCase("1 R- 2", "(infix - (int 2) (int 1))"),
	])
	func priority(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a cross or a zip of the comma is a list operator of its own, not a call", arguments: [
		TreeCase("$a X $b", "(list X (var $a) (var $b))"),
		TreeCase("$a Z $b", "(list Z (var $a) (var $b))"),
		TreeCase("$a X $b X $x", "(list X (var $a) (var $b) (var $x))"),
	])
	func bareCrossAndZip(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Forms that are a call of the routine of the metaoperator

@Suite("Parser: metaoperators that call a routine of the library")
struct CallingMetaoperatorParserTests {
	@Test("the negation of a comparison is the call of the negated routine", arguments: [
		TreeCase("$a !eq $b", "(invoke (call METAOP_NEGATE (var &infix:<eq>)) (var $a) (var $b))"),
		TreeCase("$a !== $b", "(invoke (call METAOP_NEGATE (var &infix:<==>)) (var $a) (var $b))"),
		TreeCase("$a R< $b", "(invoke (call METAOP_REVERSE (var &infix:«<»)) (var $a) (var $b))"),
	])
	func singleComparisons(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a longer comparison with a metaoperator in it is one call of the chain routine", arguments: [
		TreeCase(
			"$a !== $b !== $x",
			"(call METAOP_CHAIN (var $a) (call METAOP_NEGATE (var &infix:<==>)) (var $b) (call METAOP_NEGATE (var &infix:<==>)) (var $x))"),
		TreeCase(
			"$a !eq $b eq $x",
			"(call METAOP_CHAIN (var $a) (call METAOP_NEGATE (var &infix:<eq>)) (var $b) (var &infix:<eq>) (var $x))"),
		TreeCase(
			"$a eq $b !eq $x",
			"(call METAOP_CHAIN (var $a) (var &infix:<eq>) (var $b) (call METAOP_NEGATE (var &infix:<eq>)) (var $x))"),
	])
	func chains(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the cross and the zip of an operator are one call for the whole list", arguments: [
		TreeCase(
			"$a X+ $b",
			"(invoke (call METAOP_CROSS (var &infix:<+>) (var &METAOP_REDUCE_LEFT)) (var $a) (var $b))"),
		TreeCase(
			"$a X~ $b X~ $x",
			"(invoke (call METAOP_CROSS (var &infix:<~>) (var &METAOP_REDUCE_LEFT)) (var $a) (var $b) (var $x))"),
		TreeCase(
			"$a Z+ $b",
			"(invoke (call METAOP_ZIP (var &infix:<+>) (var &METAOP_REDUCE_LEFT)) (var $a) (var $b))"),
		TreeCase(
			"$a Z~ $b Z~ $x",
			"(invoke (call METAOP_ZIP (var &infix:<~>) (var &METAOP_REDUCE_LEFT)) (var $a) (var $b) (var $x))"),
	])
	func crossAndZip(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the hyper forms name the sides that may be repeated", arguments: [
		TreeCase("$a »+« $b", "(invoke (call METAOP_HYPER (var &infix:<+>)) (var $a) (var $b))"),
		TreeCase(
			"$a «+« $b",
			"(invoke (call METAOP_HYPER (var &infix:<+>) (named dwim-left (name True))) (var $a) (var $b))"),
		TreeCase(
			"$a »+» $b",
			"(invoke (call METAOP_HYPER (var &infix:<+>) (named dwim-right (name True))) (var $a) (var $b))"),
		TreeCase(
			"$a «+» $b",
			"(invoke (call METAOP_HYPER (var &infix:<+>) (named dwim-left (name True)) (named dwim-right (name True))) (var $a) (var $b))"),
		TreeCase("$a >>+<< $b", "(invoke (call METAOP_HYPER (var &infix:<+>)) (var $a) (var $b))"),
		TreeCase(
			"$a <<+>> $b",
			"(invoke (call METAOP_HYPER (var &infix:<+>) (named dwim-left (name True)) (named dwim-right (name True))) (var $a) (var $b))"),
		TreeCase("$a »==« $b", "(invoke (call METAOP_HYPER (var &infix:<==>)) (var $a) (var $b))"),
	])
	func hyper(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the assignment form is a call of the assigning routine on the routine of the operator", arguments: [
		TreeCase(
			"$a [R-]= $b",
			"(invoke (call METAOP_ASSIGN (call METAOP_REVERSE (var &infix:<->))) (var $a) (var $b))"),
		TreeCase(
			"$a [Z+]= $b",
			"(invoke (call METAOP_ASSIGN (call METAOP_ZIP (var &infix:<+>) (var &METAOP_REDUCE_LEFT))) (var $a) (var $b))"),
		TreeCase(
			"$a »+»= $b",
			"(invoke (call METAOP_ASSIGN (call METAOP_HYPER (var &infix:<+>) (named dwim-right (name True)))) (var $a) (var $b))"),
		TreeCase("$a [&f]= $b", "(invoke (call METAOP_ASSIGN (var &f)) (var $a) (var $b))"),
	])
	func assignments(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a metaoperator in brackets is reduced with the associativity it makes", arguments: [
		TreeCase(
			"[R-] $a, $b",
			"(invoke (call METAOP_REDUCE_RIGHT (call METAOP_REVERSE (var &infix:<->))) (var $a) (var $b))"),
		TreeCase(
			"[Z+] @a, @a",
			"(invoke (call METAOP_REDUCE_LISTINFIX (call METAOP_ZIP (var &infix:<+>) (var &METAOP_REDUCE_LEFT))) (var @a) (var @a))"),
		TreeCase(
			"[\\X*] @a, @a",
			"(invoke (call METAOP_REDUCE_LISTINFIX (call METAOP_CROSS (var &infix:<*>) (var &METAOP_REDUCE_LEFT)) (name True)) (var @a) (var @a))"),
		TreeCase(
			"[»+«] @a",
			"(invoke (call METAOP_REDUCE_LEFT (call METAOP_HYPER (var &infix:<+>))) (var @a))"),
	])
	func reductions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a metaoperator named as a routine is the routine of the metaoperator", arguments: [
		TreeCase("&[R-]", "(call METAOP_REVERSE (var &infix:<->))"),
		TreeCase("&infix:<R/>", "(call METAOP_REVERSE (var &infix:</>))"),
		TreeCase("&[X+]", "(call METAOP_CROSS (var &infix:<+>) (var &METAOP_REDUCE_LEFT))"),
		TreeCase("&[-=]", "(call METAOP_ASSIGN (var &infix:<->))"),
		TreeCase("infix:<!===>(1, 2)", "(invoke (call METAOP_NEGATE (var &infix:<===>)) (int 1) (int 2))"),
	])
	func routineValues(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a star under a metaoperator makes a code block of the comparison")
	func whateverNegation() throws {
		try expectParsed(
			TreeCase(
				"* !== 3",
				"(whatever-code 1 (invoke (call METAOP_NEGATE (var &infix:<==>)) (whatever-param 0) (int 3)))"))
	}
}

// MARK: - Prefix and postfix operators on every element

@Suite("Parser: prefix and postfix operators applied to every element")
struct HyperPrefixPostfixParserTests {
	@Test("a prefix operator with hyper marks is a call of the routine that applies it to every element", arguments: [
		TreeCase("-« $x", "(call METAOP_HYPER_PREFIX (var &prefix:<->) (var $x))"),
		TreeCase("-<< $x", "(call METAOP_HYPER_PREFIX (var &prefix:<->) (var $x))"),
		TreeCase("!« @a", "(call METAOP_HYPER_PREFIX (var &prefix:<!>) (var @a))"),
	])
	func prefixes(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a postfix operator after hyper marks is a call of the routine that applies it to every element", arguments: [
		TreeCase("$x»++", "(call METAOP_HYPER_POSTFIX (var &postfix:<++>) (var $x))"),
		TreeCase("$x>>++", "(call METAOP_HYPER_POSTFIX (var &postfix:<++>) (var $x))"),
		TreeCase("$x.»++", "(call METAOP_HYPER_POSTFIX (var &postfix:<++>) (var $x))"),
	])
	func postfixes(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method called on every element is a call of the method routine", arguments: ["$x».succ", "$x>>.succ", "@a».succ(1)"])
	func methods(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_METHOD "), "parsing \(code): \(text)")
	}

	@Test("a subscript after the marks is applied by a code block of one parameter to each node", arguments: [
		"$x»[0]", "%h»<a>", "$x»{'a'}",
	])
	func applications(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_APPLY (var "), "parsing \(code): \(text)")
		#expect(text.contains("(whatever-code 1 "), "parsing \(code): \(text)")
		#expect(text.contains("(whatever-param 0)"), "parsing \(code): \(text)")
	}

	// A call after the marks descends to the leaves, like a postfix operator.
	@Test("a call after the marks is applied by a code block of one parameter to each leaf", arguments: [
		"$x».()", "$x».&f",
	])
	func callApplications(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(call METAOP_HYPER_POSTFIX (whatever-code 1 "), "parsing \(code): \(text)")
		#expect(text.contains("(whatever-param 0)"), "parsing \(code): \(text)")
	}

	@Test("a prefix or a postfix operator with marks named as a routine is a code block of one parameter", arguments: [
		"&prefix:<-«>", "&postfix:<»i>",
	])
	func routineValues(code: String) throws {
		let text = try tree(code)
		#expect(text.hasPrefix("(whatever-code 1 (call METAOP_HYPER_"), "parsing \(code): \(text)")
	}

	@Test("marks with nothing after them are an error", arguments: ["$x»", "$x>>"])
	func lonelyMarks(code: String) {
		#expect(failure(of: code) != nil, "parsing \(code)")
	}
}

// MARK: - Refusals and errors

@Suite("Parser: the errors of metaoperators")
struct MetaoperatorErrorParserTests {
	@Test("the cross of an operator with another of its kind that does not group with it is an error", arguments: [
		("$a X+ $b X* $x", "X+", "X*"), ("$a X+ $b Z+ $x", "X+", "Z+"),
	])
	func notListAssociative(code: String, left: String, right: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.kind == .nonListAssociative(left: left, right: right), "parsing \(code)")
		#expect(rejected?.primary.typeName == "X::Syntax::NonListAssociative", "parsing \(code)")
	}

	@Test("a reversed operator that does not associate is an error when two stand together")
	func notAssociative() {
		let rejected = failure(of: "$a Rcmp $b Rcmp $x")
		#expect(rejected?.primary.kind == .nonAssociative(left: "Rcmp", right: "Rcmp"))
		#expect(rejected?.primary.typeName == "X::Syntax::NonAssociative")
	}

	@Test("the method call operator with a metaoperator is obsolete", arguments: ["3 R. 'foo'", "3 !. 'foo'", "3 X. 'foo'", "3 Z. 'foo'"])
	func obsolete(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Obsolete", "parsing \(code)")
	}

	@Test("binding and the method assignment take no zip", arguments: ["$a Z:= 2", "$a Z.= abs"])
	func cannotZip(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
	}

	@Test("the negation of an operator that gives no truth value is refused", arguments: ["$a !+ $b", "$a !* $b"])
	func notIffy(code: String) {
		let rejected = failure(of: code)
		#expect(rejected?.primary.typeName == "X::Syntax::CannotMeta", "parsing \(code)")
	}

	@Test("the negated match of the older language is reported as obsolete")
	func obsoleteNegatedMatch() {
		let rejected = failure(of: "$a !~ $b")
		#expect(rejected?.primary.typeName == "X::Obsolete")
	}

	@Test("the negated smartmatch stays its own chaining operator")
	func negatedSmartmatch() throws {
		try expectParsed(TreeCase("$a !~~ $b", "(chain (var $a) !~~ (var $b))"))
	}
}

// MARK: - Text that only looks like a metaoperator

@Suite("Parser: names and quotes that start like a metaoperator")
struct MetaoperatorLookalikeParserTests {
	@Test("a negation in front of a subscripted variable stays a prefix operator", arguments: [
		TreeCase("ok !%h<a>", #"(call ok (prefix ! (key (var %h) (words "a"))))"#),
		TreeCase("ok !$a", "(call ok (prefix ! (var $a)))"),
	])
	func negationPrefix(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a type name made of the letters of a metaoperator is a term", arguments: [
		TreeCase("say Seq", "(call say (type Seq))"),
		TreeCase("say X.new", "(call say (method new (type X)))"),
		TreeCase("say Zip.new", "(call say (method new (type Zip)))"),
	])
	func typeNames(_ testCase: TreeCase) throws {
		try expectParsed(testCase, declared: ["type:Seq", "type:X", "type:Zip"])
	}

	@Test("a word list after a routine name is not an operator", arguments: [
		TreeCase("say <<x>>", #"(call say (words "x"))"#),
		TreeCase("say <a b>", #"(call say (words "a" "b"))"#),
		TreeCase("say «x»", #"(call say (words "x"))"#),
	])
	func wordLists(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}
