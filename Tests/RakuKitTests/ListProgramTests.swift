// Arrays, lists, word lists, regexes and smartmatch as a host sees them:
// the simple value a program gives back, and the interpreters that stay
// independent. The programs with their printed output are in
// `ProgramVectorTests`.
//
// Expected values come from running the language; the programs are in
// `scripts/vectors/programs/lists.programs` and `regex.programs`.

import RakuKit
import Testing

/// Reads whatever the one matching accessor of a value gives.
private func shown(_ value: RakuValue) -> SimpleValueCase.Expected {
	if let int = value.int {
		return .int(int)
	}
	if let double = value.double {
		return .double(double)
	}
	if let string = value.string {
		return .string(string)
	}
	if let bool = value.bool {
		return .bool(bool)
	}
	return .none
}

@Suite("A byte order mark in front of a program")
struct ByteOrderMarkProgramTests {
	@Test("EVAL of a text that starts with a byte order mark runs it")
	func evalSkipsTheMark() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("EVAL \"\\x[FEFF]3 + 4\"")
		#expect(value.int == 7)
	}

	@Test("a mark that is not the first character is an error")
	func markInTheMiddle() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\u{FEFF}2")
		#expect(error.typeName == "X::Syntax::Confused", "\(error)")
	}
}

@Suite("Lists: the value of a program")
struct ListValueTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("my @a = (1,2,3); @a.elems", .int(3)),
		SimpleValueCase("my @a = 1,2,3; @a[1]", .int(2)),
		SimpleValueCase("my @a = 1,2,3; +@a", .int(3)),
		SimpleValueCase("my @a = 1,2,3; @a == 3", .bool(true)),
		SimpleValueCase("my @a = 1,2,3; ?@a", .bool(true)),
		SimpleValueCase("my @a; ?@a", .bool(false)),
		SimpleValueCase("my @a = (); @a.elems", .int(0)),
		SimpleValueCase("my @a = 5; @a.elems", .int(1)),
		SimpleValueCase("my @a = 1,2,3; @a[5] = 9; @a.elems", .int(6)),
		SimpleValueCase("my @a = 1,2,3; @a[5]; @a.elems", .int(3)),
		SimpleValueCase("my @a = 1,2,3; @a[0] = 9; @a[0] + @a[1]", .int(11)),
		SimpleValueCase("my @a = 1,2,3; my @b = @a; @b[0] = 9; @a[0]", .int(1)),
		SimpleValueCase("my @a = 1,2,3; my $x = @a; $x[0] = 9; @a[0]", .int(9)),
		SimpleValueCase("my @a = 1,2,3; my $e = @a[0]; $e = 9; @a[0]", .int(1)),
		SimpleValueCase("my @a = 1,2; @a = 7; @a.elems", .int(1)),
		SimpleValueCase("my @a = Nil; @a.elems", .int(1)),
		SimpleValueCase("my @a = (1,2),(3,4); @a.elems", .int(2)),
		SimpleValueCase("my @a = [1,2],[3,4]; @a[1][0]", .int(3)),
		SimpleValueCase("my @a = [1,2]; @a.elems", .int(2)),
		SimpleValueCase("my $a = 1; my $b = 2; ($a, $b) = ($b, $a); $a * 10 + $b", .int(21)),
		SimpleValueCase("my $c; my @d; ($c, @d) = 1, 2, 3; @d.elems", .int(2)),
		// How many elements, and the text of a list: what the built-in library
		// adds to the lists of the core
		SimpleValueCase("my @a = 1,2,3; @a[3]; @a.elems", .int(3)),
		SimpleValueCase("my @a; @a.elems", .int(0)),
		SimpleValueCase("my $x = 5; $x.elems", .int(1)),
		SimpleValueCase("'abc'.elems", .int(1)),
		SimpleValueCase("Int.elems", .int(1)),
		SimpleValueCase("(Nil,).elems", .int(1)),
		SimpleValueCase("(1, Nil, 2).elems", .int(3)),
		SimpleValueCase("<a b c>.Str", .string("a b c")),
		SimpleValueCase("[1, [2, 3]].Str", .string("1 2 3")),
		SimpleValueCase("my @a = 1,2,3; @a.Str.WHAT === Str", .bool(true)),
		SimpleValueCase("my @a = 1,2,3; @a['1']", .int(2)),
		SimpleValueCase("my @a = 1,2,3; @a[1e0]", .int(2)),
		SimpleValueCase("my $s = (1,2,3); $s.elems", .int(3)),
		SimpleValueCase("my $s = 1,2,3; $s", .int(1)),
		SimpleValueCase("(1,2,3)[1]", .int(2)),
		SimpleValueCase("(1,2,3).elems", .int(3)),
		SimpleValueCase("<a b c>.elems", .int(3)),
		SimpleValueCase("<a b c>[1]", .string("b")),
		SimpleValueCase("[1,2].elems", .int(2)),
		SimpleValueCase("(flat (1,(2,3))).elems", .int(3)),
		SimpleValueCase("(flat [1,[2,3]]).elems", .int(2)),
		SimpleValueCase("[flat 'a', <2 three>].elems", .int(3)),
		SimpleValueCase("my @a = 1,2,3; ~@a", .string("1 2 3")),
		SimpleValueCase("my @a = 1,2,3; @a.Str", .string("1 2 3")),
		SimpleValueCase("my @a = 1,2,3; @a.gist", .string("[1 2 3]")),
		SimpleValueCase("(1,2,3).Str", .string("1 2 3")),
		SimpleValueCase("my @a = 1,2,3; @a[1.7]", .int(2)),
		SimpleValueCase("my @a = 1,2,3; @a['1']", .int(2)),
		SimpleValueCase("my @a = 1,2,3; @a[3].defined", .bool(false)),
		SimpleValueCase("<5 6>[0] == 5", .bool(true)),
		SimpleValueCase("<5 6>[0] + 1", .int(6)),
		SimpleValueCase("<5 6>[0].Int", .int(5)),
		SimpleValueCase("<5 6>[0] eq '5'", .bool(true)),
		// The truth of an allomorph is the truth of its number, and joining it
		// to text makes plain text.
		SimpleValueCase("?<0>", .bool(false)),
		SimpleValueCase("so <0>", .bool(false)),
		SimpleValueCase("?<0.0>", .bool(false)),
		SimpleValueCase("?<5>", .bool(true)),
		SimpleValueCase("so <5>", .bool(true)),
		SimpleValueCase("if <0> { 1 } else { 2 }", .int(2)),
		SimpleValueCase("if <5> { 1 } else { 2 }", .int(1)),
		SimpleValueCase("<0> ?? 'y' !! 'n'", .string("n")),
		SimpleValueCase("(~<5>).WHAT === Str", .bool(true)),
		SimpleValueCase("(~<5 6>[0]).WHAT === Str", .bool(true)),
		SimpleValueCase("~<5>", .string("5")),
		SimpleValueCase("<5>.WHAT === IntStr", .bool(true)),
		SimpleValueCase("<1/2>.WHAT === Rat", .bool(true)),
		SimpleValueCase("<3.5>.WHAT === RatStr", .bool(true)),
		SimpleValueCase("<1/2 3>[0].WHAT === RatStr", .bool(true)),
		SimpleValueCase("<5>.WHAT === IntStr", .bool(true)),
		SimpleValueCase("my @a; @a[2] = 'x'; @a.elems", .int(3)),
		SimpleValueCase("(if 0 { 1 }).elems", .int(0)),
		SimpleValueCase("(1, (if 0 { 2 }), 3).elems", .int(2)),
	]

	@Test("a program with arrays and lists gives the value of its last statement", arguments: ListValueTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(shown(value) == testCase.expected, "\(testCase.testDescription)")
	}

	@Test("a list is not a simple value a host can read")
	func listsAreNotSimple() throws {
		let host = try CollectedInterpreter()
		for source in ["(1,2,3)", "my @a = 1,2,3; @a", "[1,2]", "<a b>", "()"] {
			let value = try host.evaluate(source)
			#expect(shown(value) == .none, "\(source)")
		}
	}

	@Test("the index of an array beyond what a machine integer holds is an error of the program")
	func indexTooBig() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "my @a = 1,2,3; my $big = 2**70; @a[$big]")
		#expect(error.typeName == "X::AdHoc", "\(error)")
		#expect(error.message.hasPrefix("Cannot unbox 71 bit wide bigint into native integer"), "\(error.message)")
	}

	@Test("an index that is negative is X::OutOfRange, or a compile error when it is a literal")
	func negativeIndex() throws {
		let host = try CollectedInterpreter()
		// The subscript gives a `Failure`, which throws its exception when the value is used.
		let viaVariable = try raisedError(host.interpreter, "my @a = 1,2,3; my $i = -1; @a[$i] + 1")
		#expect(viaVariable.typeName == "X::OutOfRange", "\(viaVariable)")
		#expect(viaVariable.message == "Index out of range. Is: -1, should be in 0..^Inf", "\(viaVariable.message)")
		let literal = try raisedError(host.interpreter, "my @a = 1,2,3; @a[-1]")
		#expect(literal.typeName == "X::Obsolete", "\(literal)")
		let word = try raisedError(host.interpreter, "my @a = 1,2,3; @a['x']")
		#expect(word.typeName == "X::Str::Numeric", "\(word)")
	}

	@Test("an element of a list cannot be assigned to")
	func listElementIsReadOnly() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "my $l = (1,2,3); $l[0] = 9")
		#expect(error.typeName == "X::Assignment::RO", "\(error)")
		#expect(error.message.hasPrefix("Cannot modify an immutable"), "\(error.message)")
	}

	@Test("a word list that is empty is a compile error")
	func emptyWordList() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "1;\nsay <>")
		#expect(error.typeName == "X::Obsolete", "\(error)")
		#expect(error.line == 2, "\(error)")
	}

	@Test("a large array grows past the size of a small object and keeps its elements")
	func largeArray() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			my @a;
			@a[4999] = 7;
			@a[0] = 1;
			@a.elems * 10 + @a[4999] + @a[0]
			""")
		#expect(value.int == 50_008)
	}
}

@Suite("Regex: the value of a program")
struct RegexValueTests {
	static let cases: [SimpleValueCase] = [
		SimpleValueCase("'abc' ~~ /b/; ~$/", .string("b")),
		SimpleValueCase("'abc' ~~ /b/; $/.from", .int(1)),
		SimpleValueCase("'abc' ~~ /b/; $/.to", .int(2)),
		SimpleValueCase("my $m = 'abc' ~~ /b/; $m.Str", .string("b")),
		SimpleValueCase("my $m = 'abc' ~~ /b/; ?$m", .bool(true)),
		SimpleValueCase("my $m = 'abc' ~~ /x/; ?$m", .bool(false)),
		SimpleValueCase("'abc' ~~ /x/; defined $/", .bool(false)),
		SimpleValueCase("'abc' ~~ /b/; 'abc' ~~ /x/; defined $/", .bool(false)),
		SimpleValueCase("'aaab' ~~ /a+ab/; ~$/", .string("aaab")),
		SimpleValueCase("'ab' ~~ /^a+$/; defined $/", .bool(false)),
		SimpleValueCase("'xaaay' ~~ /a+/; ~$/", .string("aaa")),
		SimpleValueCase("'xaaay' ~~ /a+/; $/.from", .int(1)),
		SimpleValueCase("'a12b' ~~ /\\d+/; ~$/", .string("12")),
		SimpleValueCase("'abc' ~~ /^abc$/; ~$/", .string("abc")),
		SimpleValueCase("\"abc\\n\" ~~ /^abc$/; defined $/", .bool(false)),
		SimpleValueCase("'a1' ~~ /<alpha>/; ~$/", .string("a")),
		SimpleValueCase("'_' ~~ /<alpha>/; defined $/", .bool(true)),
		SimpleValueCase("'é' ~~ /<alpha>/; defined $/", .bool(true)),
		SimpleValueCase("'中' ~~ /<alpha>/; defined $/", .bool(true)),
		SimpleValueCase("'1' ~~ /<alpha>/; defined $/", .bool(false)),
		SimpleValueCase("'٣' ~~ /\\d/; defined $/", .bool(true)),
		SimpleValueCase("'５' ~~ /\\d/; defined $/", .bool(true)),
		SimpleValueCase("'Ⅷ' ~~ /\\d/; defined $/", .bool(false)),
		SimpleValueCase("'²' ~~ /\\d/; defined $/", .bool(false)),
		SimpleValueCase("25 ~~ /5/; ~$/", .string("5")),
		SimpleValueCase("my $r = / 5 /; '25' ~~ $r; ~$/", .string("5")),
		SimpleValueCase("my $r = / 5 /; my $l = 5; $l ~~ $r; ~$/", .string("5")),
		SimpleValueCase("my $r = / 5 /; $r = 'abc'; 'xabcx' ~~ $r", .bool(false)),
		SimpleValueCase("'abc' ~~ /b/ ?? 'y' !! 'n'", .string("y")),
		SimpleValueCase("'abc' ~~ /x/ ?? 'y' !! 'n'", .string("n")),
		SimpleValueCase("'25' ~~ 5", .bool(false)),
		SimpleValueCase("'5' ~~ 5", .bool(true)),
		SimpleValueCase("5 ~~ '5'", .bool(true)),
		SimpleValueCase("'5.0' ~~ 5", .bool(true)),
		SimpleValueCase("5 ~~ '5.0'", .bool(false)),
		SimpleValueCase("'abc' ~~ 5", .bool(false)),
		SimpleValueCase("5 ~~ 5.0", .bool(true)),
		SimpleValueCase("5 ~~ Int", .bool(true)),
		SimpleValueCase("5 ~~ Str", .bool(false)),
		SimpleValueCase("'a' ~~ Str", .bool(true)),
		SimpleValueCase("Int ~~ 5", .bool(false)),
		SimpleValueCase("Nil ~~ 5", .bool(false)),
		SimpleValueCase("5 !~~ 5", .bool(false)),
		SimpleValueCase("'a' ~~ 'a'", .bool(true)),
		SimpleValueCase("'a' ~~ 'A'", .bool(false)),
		SimpleValueCase("' 5 ' ~~ 5", .bool(true)),
		SimpleValueCase("'0x5' ~~ 5", .bool(true)),
		// The rest of the matrix: the right side decides
		SimpleValueCase("Nil ~~ /5/; defined $/", .bool(false)),
		SimpleValueCase("5 ~~ 'abc'", .bool(false)),
		SimpleValueCase("5 ~~ 5e0", .bool(true)),
		SimpleValueCase("1e0 ~~ 1", .bool(true)),
		SimpleValueCase("'05' ~~ 5", .bool(true)),
		SimpleValueCase("'x' ~~ 5.5", .bool(false)),
		SimpleValueCase("'abc' ~~ 'abc'", .bool(true)),
		SimpleValueCase("'abc' ~~ 'abd'", .bool(false)),
		SimpleValueCase("5 !~~ 6", .bool(true)),
		SimpleValueCase("Int ~~ Int", .bool(true)),
		SimpleValueCase("Any ~~ 5", .bool(false)),
		SimpleValueCase("5 ~~ Nil", .bool(false)),
		SimpleValueCase("Nil ~~ Nil", .bool(true)),
		SimpleValueCase("5 ~~ Cool", .bool(true)),
		SimpleValueCase("5 ~~ Any", .bool(true)),
		SimpleValueCase("5 ~~ Mu", .bool(true)),
		SimpleValueCase("'a' ~~ Cool", .bool(true)),
		SimpleValueCase("True ~~ 5", .bool(false)),
		SimpleValueCase("5 ~~ True", .bool(true)),
		SimpleValueCase("5 ~~ False", .bool(false)),
		SimpleValueCase("(5 ~~ 5).WHAT === Bool", .bool(true)),
		SimpleValueCase("my $x = 5; $x ~~ 5", .bool(true)),
		SimpleValueCase("my $x = 5; $x ~~ $x", .bool(true)),
		SimpleValueCase("my $x = 5; '5' ~~ $x", .bool(true)),
		SimpleValueCase("Int ~~ Any", .bool(true)),
		SimpleValueCase("Str ~~ Int", .bool(false)),
	]

	@Test("a program that matches gives the value of its last statement", arguments: RegexValueTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate(testCase.source)
		#expect(shown(value) == testCase.expected, "\(testCase.testDescription)")
	}

	@Test("a long text is matched, with backtracking, without running out of stack")
	func longText() throws {
		let host = try CollectedInterpreter()
		let found = try host.evaluate("my $s = 'a' x 10000; ($s ~ 'b') ~~ /^a+b$/; $/.to")
		#expect(found.int == 10_001)
		let missed = try host.evaluate("my $s = 'a' x 10000; ($s ~~ /^a+b/); defined $/")
		#expect(missed.bool == false)
		let hit = try host.evaluate("my $s = 'x' x 10000 ~ 'abc'; $s ~~ /abc/; $/.from")
		#expect(hit.int == 10_000)
	}

	@Test("a regex that does not compile is a compile error with its class and line", arguments: [
		("1;\n'abc' ~~ //", "X::Syntax::Regex::NullRegex", 2),
		("1;\n'a-b' ~~ /a-b/", "X::Syntax::Regex::UnrecognizedMetachar", 2),
		("1;\n'+' ~~ /+/", "X::Syntax::Regex::SolitaryQuantifier", 2),
	] as [(String, String, Int)])
	func compileError(_ source: String, _ typeName: String, _ line: Int) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, source)
		#expect(error.typeName == typeName, "\(source.debugDescription): \(error)")
		#expect(error.line == line, "\(source.debugDescription): \(error)")
	}

	@Test("a match does not change what an earlier unmatched statement left: $/ holds the last match only")
	func lastMatchOnly() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("'abc' ~~ /b/; say ~$/; 'abc' ~~ /c/; say ~$/")
		#expect(host.output.text == "b\nc\n")
	}
}
