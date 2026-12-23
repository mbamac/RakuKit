// Tests of the Whatever star as an operand: which operators turn it into a
// routine of its own, how the routines of several operands merge and which
// operators keep the star or the routine as a plain value. Also the words
// the environment knows as routines but the operator table knows as terms.

import RakuKitSyntax
import Testing

// MARK: - Operators that take the star over

@Suite("Parser: the star as an operand")
struct WhateverCodeParserTests {
	@Test("an operator applied to a star is a routine that takes one argument per star", arguments: [
		TreeCase("* + 1", "(whatever-code 1 (infix + (whatever-param 0) (int 1)))"),
		TreeCase("1 + *", "(whatever-code 1 (infix + (int 1) (whatever-param 0)))"),
		TreeCase("* + *", "(whatever-code 2 (infix + (whatever-param 0) (whatever-param 1)))"),
		TreeCase(
			"* + 1 - *",
			"(whatever-code 2 (infix - (infix + (whatever-param 0) (int 1)) (whatever-param 1)))"),
		TreeCase("* > 0", "(whatever-code 1 (chain (whatever-param 0) > (int 0)))"),
		TreeCase("* === True", "(whatever-code 1 (chain (whatever-param 0) === (name True)))"),
		TreeCase("* ~ 'a'", #"(whatever-code 1 (infix ~ (whatever-param 0) (str "a")))"#),
	])
	func infixes(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a method call on a star is a routine of one argument", arguments: [
		TreeCase("*.so", "(whatever-code 1 (method so (whatever-param 0)))"),
		TreeCase("*.defined", "(whatever-code 1 (method defined (whatever-param 0)))"),
		TreeCase("*.^name", "(whatever-code 1 (meta-method name (whatever-param 0)))"),
		TreeCase("*.contains: 'not ok'", #"(whatever-code 1 (method contains (whatever-param 0) (str "not ok")))"#),
		TreeCase("*.foo(1, 2)", "(whatever-code 1 (method foo (whatever-param 0) (int 1) (int 2)))"),
	])
	func methods(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the routines of the operands merge into one, numbered from the left", arguments: [
		TreeCase(
			"*.abs + *.abs",
			"(whatever-code 2 (infix + (method abs (whatever-param 0)) (method abs (whatever-param 1))))"),
		TreeCase(
			"(* + 1) * 2",
			"(whatever-code 1 (infix * (infix + (whatever-param 0) (int 1)) (int 2)))"),
		TreeCase(
			"(* + 1) * (* - 1)",
			"(whatever-code 2 (infix * (infix + (whatever-param 0) (int 1)) (infix - (whatever-param 1) (int 1))))"),
		TreeCase(
			"*.abs + 1",
			"(whatever-code 1 (infix + (method abs (whatever-param 0)) (int 1)))"),
	])
	func merging(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a subscript takes the star in its base or in its index", arguments: [
		TreeCase("@a[*-1]", "(index (var @a) (whatever-code 1 (infix - (whatever-param 0) (int 1))))"),
		TreeCase("@a[*]", "(index (var @a) (term *))"),
	])
	func subscripts(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Operators that keep the star or the routine

@Suite("Parser: the star under an assignment with an operator")
struct WhateverCompoundAssignmentParserTests {
	static let curried: [TreeCase] = [
		TreeCase("* *= 2", "(whatever-code 1 (op= * (whatever-param 0) (int 2)))"),
		TreeCase("* += 1", "(whatever-code 1 (op= + (whatever-param 0) (int 1)))"),
		TreeCase(#"* ~= "x""#, #"(whatever-code 1 (op= ~ (whatever-param 0) (str "x")))"#),
		TreeCase("* max= 3", "(whatever-code 1 (op= max (whatever-param 0) (int 3)))"),
		TreeCase("* ,= 1", "(whatever-code 1 (invoke (call METAOP_ASSIGN (var &infix:<,>)) (whatever-param 0) (int 1)))"),
		TreeCase("$x += *", "(whatever-code 1 (op= + (var $x) (whatever-param 0)))"),
		TreeCase("* += *", "(whatever-code 2 (op= + (whatever-param 0) (whatever-param 1)))"),
		TreeCase("*+1 += 2", "(whatever-code 1 (op= + (infix + (whatever-param 0) (int 1)) (int 2)))"),
		// The comma behind the assignment ends it.
		TreeCase("* += 1, 2", "(list , (whatever-code 1 (op= + (whatever-param 0) (int 1))) (int 2))"),
	]

	@Test("the operator in front of = says whether the star makes code", arguments: WhateverCompoundAssignmentParserTests.curried)
	func makesCode(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a reversed operator with = makes code like the operator under it")
	func metaoperator() throws {
		let text = try tree("* R-= 3", declared: syntaxVariables)
		#expect(text.hasPrefix("(whatever-code 1 "), "\(text)")
	}

	@Test("an operator that keeps the star as a value, = and .= make no code",arguments: [
		"* //= 2", "* ||= 2", "* &&= 2", "* = 5", "$x = *", "* .= foo",
	])
	func staysValue(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(!text.contains("whatever-code"), "parsing \(code): \(text)")
	}
}

@Suite("Parser: the star where an operator leaves it alone")
struct WhateverValueParserTests {
	@Test("a star stays a value when an operator does not compute all its operands or builds lists and pairs", arguments: [
		TreeCase("* || 1", "(infix || (term *) (int 1))"),
		TreeCase("* && 1", "(infix && (term *) (int 1))"),
		TreeCase("* // 1", "(infix // (term *) (int 1))"),
		TreeCase("$x = *", "(assign item (var $x) (term *))"),
		TreeCase("1, *", "(list , (int 1) (term *))"),
		TreeCase("f(*)", "(call f (term *))"),
		TreeCase("(*)", "(group (term *))"),
	])
	func opaque(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine made of stars stays a value inside a list, a pair and an argument list", arguments: [
		TreeCase("(*.so, 1)", "(group (list , (whatever-code 1 (method so (whatever-param 0))) (int 1)))"),
		TreeCase("f(a => *.so)", "(call f (named a (whatever-code 1 (method so (whatever-param 0)))))"),
		TreeCase("f(*.so)", "(call f (whatever-code 1 (method so (whatever-param 0))))"),
		TreeCase("f(* + 1, 2)", "(call f (whatever-code 1 (infix + (whatever-param 0) (int 1))) (int 2))"),
	])
	func routineAsValue(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("the repetition operator xx keeps a routine in parentheses as a value, but merges one without them", arguments: [
		TreeCase(
			"(* > 1) xx 3",
			"(infix xx (group (whatever-code 1 (chain (whatever-param 0) > (int 1)))) (int 3))"),
		TreeCase(
			"* > 1 xx 3",
			"(whatever-code 1 (chain (whatever-param 0) > (infix xx (int 1) (int 3))))"),
		TreeCase("*.abs xx 2", "(whatever-code 1 (infix xx (method abs (whatever-param 0)) (int 2)))"),
		// A range does not keep it: the parentheses do not protect the routine.
		TreeCase("(* + 1) .. 5", "(whatever-code 1 (infix .. (infix + (whatever-param 0) (int 1)) (int 5)))"),
	])
	func repetition(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a range keeps a star as its end but merges a routine", arguments: [
		TreeCase("1 .. *", "(infix .. (int 1) (term *))"),
		TreeCase("1 ..^ *", "(infix ..^ (int 1) (term *))"),
		TreeCase(
			"*-1 .. 5",
			"(whatever-code 1 (infix .. (infix - (whatever-param 0) (int 1)) (int 5)))"),
	])
	func ranges(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a smartmatch turns a star into a parameter and takes a routine as the value it is", arguments: [
		TreeCase("* ~~ Int", "(whatever-code 1 (chain (whatever-param 0) ~~ (type Int)))"),
		TreeCase("$x ~~ *.so", "(chain (var $x) ~~ (whatever-code 1 (method so (whatever-param 0))))"),
		TreeCase("5 ~~ *", "(whatever-code 1 (chain (int 5) ~~ (whatever-param 0)))"),
	])
	func smartmatch(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a condition of a parameter or a subset may be a routine of stars", arguments: [
		TreeCase(
			"sub f($a where * > 0) { }",
			"(sub f (sig (param $a (where (whatever-code 1 (chain (whatever-param 0) > (int 0)))))) (block))"),
		TreeCase(
			"sub f($a where *.elems) { }",
			"(sub f (sig (param $a (where (whatever-code 1 (method elems (whatever-param 0)))))) (block))"),
		TreeCase(
			"subset Pos of Int where * > 0",
			"(subset Pos of Int (where (whatever-code 1 (chain (whatever-param 0) > (int 0)))))"),
	])
	func conditions(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}
}

// MARK: - Words that are terms of the operator table and routines of the environment

@Suite("Parser: time, rand and now")
struct TimeTermParserTests {
	@Test("a term of the operator table that the environment knows as a routine takes no arguments", arguments: [
		TreeCase("time > 0", "(chain (call time) > (int 0))"),
		TreeCase("rand < 1", "(chain (call rand) < (int 1))"),
		TreeCase("time()", "(call time)"),
		TreeCase("say time > 0", "(call say (chain (call time) > (int 0)))"),
		TreeCase("now - 1", "(infix - (call now) (int 1))"),
		TreeCase("my $y = rand * 2", "(my $y (= (infix * (call rand) (int 2))))"),
	])
	func asRoutine(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a routine of the program with such a name is what the word calls")
	func shadowed() throws {
		try expectParsed(TreeCase("sub rand { 5 }\nrand < 6", "(sub rand (block (int 5)))\n(chain (call rand) < (int 6))"))
	}
}

// MARK: - A routine called as a method

@Suite("Parser: routines called with a dot and an ampersand")
struct AmpersandMethodParserTests {
	@Test("the invocant is the first argument of the call", arguments: [
		TreeCase("$x.&f", "(call f (var $x))"),
		TreeCase("$x.&f(1)", "(call f (var $x) (int 1))"),
		TreeCase("$x.&f: 1, 2", "(call f (var $x) (int 1) (int 2))"),
		TreeCase("$x.&f(1).foo", "(method foo (call f (var $x) (int 1)))"),
		TreeCase(".&say", "(call say (var $_))"),
	])
	func asCall(_ testCase: TreeCase) throws {
		try expectParsed(testCase)
	}

	@Test("a block after the ampersand is called with the invocant as its first argument", arguments: ["$x.&{ 1 }", "$x.&{ $_ }(1)"])
	func blockAfterAmpersand(code: String) throws {
		let text = try tree(code, declared: syntaxVariables)
		#expect(text.hasPrefix("(invoke "), "parsing \(code): \(text)")
		#expect(text.contains("(var $x)"), "parsing \(code): \(text)")
	}

	@Test("a variable after the ampersand is not yet implemented", arguments: ["$x.&$f"])
	func notYetImplemented(code: String) {
		#expect(failure(of: code, declared: syntaxVariables)?.typeName == "X::NYI", "parsing \(code)")
	}
}
