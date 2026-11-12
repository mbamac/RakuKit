// Tests of what compiled hashes, pairs, lists written with words and
// brackets, quoting constructs, identifiers with hyphens and comments do.
// Every test that does not depend on the heap runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/hashes.programs` and `quoting.programs`,
// and each row below is one of their programs or a variation of one. The
// order the entries of a hash are kept in (the order the keys were first
// stored) is not the language's to decide, so it is stated in the rows that
// show a whole hash and only there.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Elements of a hash

@Suite("Compiled programs: hash elements")
struct HashSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my %h; %h<a> = 1; %h<a>", 1),
		ValueCase("my %h = a => 1, b => 2; %h<b>", 2),
		ValueCase("my %h = a => 1; %h{'a'}", 1),
		ValueCase("my %h; %h{1} = 'x'; %h<1>", "x"),
		ValueCase("my %h; %h<1> = 'x'; %h{1}", "x"),
		ValueCase("my %h = a => 1; my $k = 'a'; %h{$k}", 1),
		ValueCase("my $k = 'z'; my %h; %h{$k} = 5; %h<z>", 5),
		// A word between angle brackets is the key itself, whatever it looks like.
		ValueCase("my $k = 'z'; my %h = z => 1; %h<$k>", .type("Any")),
		// A key that is not there is an undefined element, and reading it
		// does not create it.
		ValueCase("my %h; %h<x>", .type("Any")),
		ValueCase("my %h; %h<x>.defined", false),
		ValueCase("my %h = a => 1; %h<x>; %h == 1", true),
		ValueCase("my %h = a => 1; %h<x>; %h.elems", 1),
		// What a hash is made of.
		ValueCase("my %h = a => 1, 'b', 2; %h<b>", 2),
		ValueCase("my %h = 'a', 1, 'b', 2; %h<a>", 1),
		ValueCase("my %h = (a => 1, b => 2); %h<b>", 2),
		ValueCase("my %h = a => 1, a => 2; %h<a>", 2),
		ValueCase("my %h = a => 1, b => 2; %h == 2", true),
		ValueCase("my %h = a => 1, b => 2; ?%h", true),
		ValueCase("my %e; ?%e", false),
		ValueCase("my %h = a => 1, b => 2; %h.elems", 2),
		ValueCase("my %e; %e.elems", 0),
		// Assigning and changing.
		ValueCase("my %h = a => 1; %h<a> = 7; %h<a>", 7),
		ValueCase("my %h = a => 1; %h<a>++; %h<a>", 2),
		ValueCase("my %h; %h<a>++; %h<a>", 1),
		ValueCase("my %h; %h<a> ~= 'x'; %h<a>", "x"),
		ValueCase("my %h; %h<a> += 5; %h<a>", 5),
		ValueCase("my %h = a => 1; %h = b => 2; %h<a>", .type("Any")),
		ValueCase("my %h = a => 1; %h = (%h, b => 2); %h == 2", true),
		ValueCase("my %h = a => 1; my %g = %h; %g<a> = 2; %h<a>", 1),
		ValueCase("my %h = a => 1; my %g := %h; %g<a> = 2; %h<a>", 2),
		// Several keys at once.
		ValueCase("my %h; %h<a b>", .list([.type("Any"), .type("Any")])),
		ValueCase("my %h = a => 1, b => 2; %h<a b>", .list([1, 2])),
		ValueCase("my %h = a => 1; %h<a x>", .list([1, .type("Any")])),
		ValueCase("my %h = a => 1, b => 2; my @v = %h<b a>; @v", .array([2, 1])),
		// A hash made of what an element does not have yet.
		ValueCase("my %h; %h<a><b> = 1; %h<a><b>", 1),
		ValueCase("my %h; %h<a><b> = 1; %h<a>.WHAT", .type("Hash")),
		ValueCase("my %h; %h<a>[2] = 1; %h<a>.WHAT", .type("Array")),
		ValueCase("my %h; %h<a>[2] = 1; %h<a>[2]", 1),
		ValueCase("my %h; %h<a>[2] = 1; %h<a>", .array([.type("Any"), .type("Any"), 1])),
		ValueCase("my $h; $h<a> = 1; $h.WHAT", .type("Hash")),
		ValueCase("my $h; $h<a> = 1; $h<a>", 1),
		ValueCase("my $h; $h<a><b> = 2; $h<a><b>", 2),
		ValueCase("my $x; $x[3] = 1; $x.WHAT", .type("Array")),
		ValueCase("my $x; $x[3] = 1; $x[3]", 1),
		ValueCase("my $x; $x[3] = 1; $x[0]", .type("Any")),
		// Reading from a variable that holds nothing yet makes nothing.
		ValueCase("my $x; $x[1]", .type("Any")),
		ValueCase("my $x; $x<a>", .type("Any")),
		ValueCase("my $x; $x[1]; $x.defined", false),
		// The elements of Nil are Nil.
		ValueCase("'abc' ~~ /x/; $/<a>", .nilValue),
		ValueCase("'abc' ~~ /x/; $/[0]", .nilValue),
	]

	@Test("a hash stores what is assigned under the text of the key, and a missing key is undefined, not created", arguments: HeapMode.allCases, HashSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let wholeHashes: [ValueCase] = [
		ValueCase("my %h = b => 2, a => 1; %h", .hash(["b", "a"], [2, 1])),
		ValueCase("my %h; %h<z> = 1; %h<a> = 2; %h<z> = 3; %h", .hash(["z", "a"], [3, 2])),
		ValueCase("my %h = a => 1, a => 2; %h", .hash(["a"], [2])),
		ValueCase("my %h; %h{3} = 'c'; %h{1} = 'a'; %h{2} = 'b'; %h", .hash(["3", "1", "2"], ["c", "a", "b"])),
		ValueCase("my %h = a => 1; %h = (%h, b => 2); %h", .hash(["a", "b"], [1, 2])),
		ValueCase("my %h = a => 1; %h = b => 2; %h", .hash(["b"], [2])),
		ValueCase("my %h; %h<a><b> = 1; %h", .hash(["a"], [.hash(["b"], [1])])),
		ValueCase("my %h; %h<a>[2] = 1; %h", .hash(["a"], [.array([.type("Any"), .type("Any"), 1])])),
		ValueCase("my $h; $h<a> = 1; $h", .hash(["a"], [1])),
		ValueCase("my $x; $x[3] = 1; $x", .array([.type("Any"), .type("Any"), .type("Any"), 1])),
		ValueCase("my %h = a => 1, 'b', 2; %h", .hash(["a", "b"], [1, 2])),
		ValueCase("my %h = a => (1, 2); %h", .hash(["a"], [.list([1, 2])])),
		ValueCase("my %h = a => [1, 2]; %h", .hash(["a"], [.array([1, 2])])),
		ValueCase("my %h = a => 1, b => 2; my %g = %h; %g", .hash(["a", "b"], [1, 2])),
		ValueCase("my %h; %h{'x y'} = 1; %h", .hash(["x y"], [1])),
		ValueCase("my %h; my $k = 5; %h{$k} = 'a'; %h", .hash(["5"], ["a"])),
		ValueCase("my %h = {a => 1}; %h", .hash(["a"], [1])),
		ValueCase("{ a => 1, b => 2 }", .hash(["a", "b"], [1, 2])),
		ValueCase("{}", .hash([], [])),
	]

	@Test("a whole hash shows its keys in the order they were first stored, with the values they hold", arguments: HeapMode.allCases, HashSemanticsTests.wholeHashes)
	func wholeHash(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let oddNumbers: [RuntimeErrorCase] = [
		RuntimeErrorCase("my %h = a => 1, 'b'", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my %h = 'a'", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
		RuntimeErrorCase("my $h = { a => 1, 2 }", "X::Hash::Store::OddNumber", "Odd number of elements found where hash initializer expected:"),
	]

	@Test("a list of an odd number of elements is not a hash", arguments: HeapMode.allCases, HashSemanticsTests.oddNumbers)
	func oddNumber(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		let firstLine = fault.message.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? ""
		#expect(firstLine == testCase.message, "\(testCase.source.debugDescription): \(firstLine)")
	}

	@Test("the message of an odd number names what was seen", arguments: HeapMode.allCases)
	func oddNumberMessage(_ mode: HeapMode) throws {
		let single = try runProgram("my %h = 'a'", mode)
		let singleFault = try #require(single.fault, "\(single.summary)")
		#expect(singleFault.message.contains("Only saw: \"a\""), "\(singleFault.message)")
		let several = try runProgram("my %h = 'a', 1, 'b'", mode)
		let severalFault = try #require(several.fault, "\(several.summary)")
		#expect(severalFault.message.contains("Found 3 (implicit) elements:"), "\(severalFault.message)")
		#expect(severalFault.message.contains("Last element seen: \"b\""), "\(severalFault.message)")
	}

	@Test("a hash that failed to be assigned keeps what it had", arguments: HeapMode.allCases)
	func failedAssignmentKeepsTheHash(_ mode: HeapMode) throws {
		let run = try runProgram("my %h = a => 1; try { %h = 'x' }; %h", mode)
		#expect(run.value == .hash(["a"], [1]), "\(run.summary)")
	}

	@Test("a key that is not a string is its text, and reading a missing key does not make it", arguments: HeapMode.allCases)
	func keysAreText(_ mode: HeapMode) throws {
		let run = try runProgram("my %h; %h{1} = 'a'; %h<1>; %h{2}; %h", mode)
		#expect(run.value == .hash(["1"], ["a"]), "\(run.summary)")
	}
}

// MARK: Pairs

@Suite("Compiled programs: pairs")
struct PairSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("(a => 1).key", "a"),
		ValueCase("(a => 1).value", 1),
		ValueCase("my $p = a => 1; $p.WHAT", .type("Pair")),
		ValueCase("(1 => 2).key", 1),
		ValueCase("(1 => 2).key.WHAT", .type("Int")),
		ValueCase("(a => 1).key.WHAT", .type("Str")),
		ValueCase("(a => 1)", .pair("a", 1)),
		ValueCase("(1 => 2)", .pair(1, 2)),
		ValueCase("(a => (b => 2))", .pair("a", .pair("b", 2))),
		ValueCase("(a => 1, b => 2)", .list([.pair("a", 1), .pair("b", 2)])),
		// A pair made from a variable holds the variable.
		ValueCase("my $x = 5; my $p = (a => $x); $x = 6; $p.value", 6),
		ValueCase("my $x = 5; my $p = (a => $x); $p.value = 7; $x", 7),
		ValueCase("my $x = 5; my $p = (a => $x + 0); $x = 6; $p.value", 5),
		ValueCase("my %h = (a => 1, b => 2); %h<b>", 2),
		ValueCase("my $x = 1; my @l = (a => $x, b => 2); @l[0].key", "a"),
	]

	@Test("a pair has a key, a value and the container its value came in", arguments: HeapMode.allCases, PairSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// MARK: Hash or block

@Suite("Compiled programs: braces as a hash or as a block")
struct BracesSemanticsTests {
	// Braces in the place of a term make a hash when they are empty, or when
	// the one statement inside starts with a pair or a hash variable; any
	// other braces make a block.
	static let values: [ValueCase] = [
		ValueCase("{}.WHAT", .type("Hash")),
		ValueCase("{ 1 }.WHAT", .type("Block")),
		ValueCase("{ a => 1 }.WHAT", .type("Hash")),
		ValueCase("{ a => 1, b => 2 }.WHAT", .type("Hash")),
		ValueCase("{ $_ => 1 }.WHAT", .type("Block")),
		ValueCase("{ 'a', 1 }.WHAT", .type("Block")),
		ValueCase("{ 1, 2 }.WHAT", .type("Block")),
		ValueCase("my %h = a => 1; { %h }.WHAT", .type("Hash")),
		ValueCase("my $h = { a => 1, b => 2 }; $h<b>", 2),
		ValueCase("my $h = {}; $h<a> = 1; $h<a>", 1),
		// Empty braces are a hash as a statement too; `{;}` and the body of
		// a construct are blocks.
		ValueCase("sub f { {} }; f().WHAT", .type("Hash")),
		ValueCase("sub f { {;} }; f()", .nilValue),
		ValueCase("sub f { if 1 {} }; f()", .nilValue),
		ValueCase("my $c = { 42 }; $c()", 42),
		ValueCase("my $c = { $_ + 1 }; $c(1)", 2),
	]

	@Test("braces are a hash when they hold a pair or a hash and nothing else, and a block otherwise", arguments: HeapMode.allCases, BracesSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("braces at the start of a statement are a block that runs", arguments: HeapMode.allCases)
	func statementBraces(_ mode: HeapMode) throws {
		let block = try runProgram("{ say 'inside' }", mode)
		#expect(block.says == [["inside"]], "\(block.summary)")
		let pair = try runProgram("{ a => 1 }; say 'after'", mode)
		#expect(pair.says == [["after"]], "\(pair.summary)")
		let empty = try runProgram("{}; say 'after'", mode)
		#expect(empty.says == [["after"]], "\(empty.summary)")
	}
}

// MARK: Lists and arrays

@Suite("Compiled programs: lists and arrays written with brackets and words")
struct BracketListSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("(8).WHAT", .type("Int")),
		ValueCase("(8,).WHAT", .type("List")),
		ValueCase("().WHAT", .type("List")),
		ValueCase("[8].WHAT", .type("Array")),
		ValueCase("[].WHAT", .type("Array")),
		// One word is the string itself, no words are an empty list.
		ValueCase("< a >.WHAT", .type("Str")),
		ValueCase("<a>.WHAT", .type("Str")),
		ValueCase("< >.WHAT", .type("List")),
		ValueCase("< >", .list([])),
		ValueCase("<a b>.WHAT", .type("List")),
		ValueCase("< a >[0]", "a"),
		ValueCase("< a >", "a"),
		// Past the end, and the index that is not an integer.
		ValueCase("my @a; @a[10] = 1; @a[10]", 1),
		ValueCase("my @a; @a[10] = 1; @a[3]", .type("Any")),
		ValueCase("my @a = 1,2,3; @a[1.5]", 2),
		ValueCase("my @a = 1,2,3; @a[1e0]", 2),
		ValueCase("my @a = 1,2,3; @a[7] = 9; @a", .array([1, 2, 3, .type("Any"), .type("Any"), .type("Any"), .type("Any"), 9])),
		ValueCase("my @a; @a[0] = 1; @a[3] = 4; @a", .array([1, .type("Any"), .type("Any"), 4])),
		// An array in an array assignment is flattened once.
		ValueCase("my @a = [1, 2]; @a", .array([1, 2])),
		ValueCase("my @a = [1, 2], 3; @a", .array([.array([1, 2]), 3])),
		ValueCase("my $a = [1, 2]; my @b = $a; @b", .array([.array([1, 2])])),
	]

	@Test("a list, an array and a word list have the type and the elements the language gives them", arguments: HeapMode.allCases, BracketListSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}
}

// MARK: Quoting

@Suite("Compiled programs: quoting constructs and escapes")
struct QuotingSemanticsTests {
	static let values: [ValueCase] = [
		// q: brackets nest, a doubled opening bracket is one.
		ValueCase("q{a {b} c}", "a {b} c"),
		ValueCase("q[a [b] c]", "a [b] c"),
		ValueCase("q<a <b> c>", "a <b> c"),
		ValueCase("q{{ab}}", "ab"),
		ValueCase("q (a b)", "a b"),
		ValueCase("q <a b>", "a b"),
		ValueCase("q{}", ""),
		ValueCase("q{a\\}b}", "a}b"),
		ValueCase("q{a\\{b}", "a{b"),
		ValueCase("q{a\\nb}", "a\\nb"),
		ValueCase("q{a\\'b}", "a\\'b"),
		// Q: nothing is an escape or a variable.
		ValueCase("Q{a\\nb}", "a\\nb"),
		ValueCase("Q{a $x}", "a $x"),
		ValueCase("Q[x [y] z]", "x [y] z"),
		// Single quotes: only \\ and \' are escapes.
		ValueCase("'a\\nb'", "a\\nb"),
		ValueCase("'a\\\\b'", "a\\b"),
		ValueCase("'a\\'b'", "a'b"),
		ValueCase("'a\\tb'", "a\\tb"),
		// qq and double quotes.
		ValueCase("qq{a\\nb}", "a\nb"),
		ValueCase("qq{a {1+1} b}", "a {1+1} b"),
		ValueCase("qq[x]", "x"),
		ValueCase("qq{}", ""),
		ValueCase("\"a\\tb\"", "a\tb"),
		ValueCase("\"\\e\"", "\u{1B}"),
		ValueCase("\"\\0\"", "\u{0}"),
		ValueCase("\"\\$x\"", "$x"),
		ValueCase("\"\\{\"", "{"),
		ValueCase("\"a\\\\b\"", "a\\b"),
		ValueCase("\"\\\"\"", "\""),
		ValueCase("'a' ~ q{b} ~ \"c\"", "abc"),
		// What interpolates and what does not.
		ValueCase("my $x = 'X'; \"$x.\"", "X."),
		ValueCase("my $x = 'X'; \"$x.foo\"", "X.foo"),
		ValueCase("my $x = 'X'; \"$x-\"", "X-"),
		ValueCase("my $x = 'X'; \"<$x>\"", "<X>"),
		ValueCase("my $x = 'X'; \"$x$x\"", "XX"),
		ValueCase("my $x = 'X'; \"{$x}[0]\"", "X[0]"),
		ValueCase("my @a = 1, 2; \"@a\"", "@a"),
		ValueCase("my %h = a => 1; \"%h\"", "%h"),
		ValueCase("my %h = a => 1; \"%h<a>\"", "1"),
		ValueCase("my %h = a => 1; \"%h{'a'}\"", "1"),
		ValueCase("my @a = 1, 2; \"@a[0]\"", "1"),
		ValueCase("\"a@b.c\"", "a@b.c"),
		ValueCase("\"x@a.y\"", "x@a.y"),
		// The characters of a number and of a name.
		ValueCase("\"\\c111\"", "o"),
		ValueCase("\"\\c[111,107]\"", "ok"),
		ValueCase("\"\\c[LATIN SMALL LETTER O]\"", "o"),
		ValueCase("\"\\c[LATIN SMALL LETTER O, LATIN SMALL LETTER K]\"", "ok"),
		ValueCase("\"\\c[latin small letter o]\"", "o"),
		ValueCase("\"\\c[ LATIN SMALL LETTER O ]\"", "o"),
		ValueCase("\"\\c[DIGIT ONE, 0x41]\"", "1A"),
		ValueCase("\"\\c[65, DIGIT ONE]\"", "A1"),
		ValueCase("\"\\c65\"", "A"),
		ValueCase("\"\\x41\"", "A"),
		ValueCase("\"\\x[42,43]\"", "BC"),
		ValueCase("\"\\x[1F600]\"", "\u{1F600}"),
		ValueCase("\"\\o101\"", "A"),
	]

	@Test("a quoting construct has the text the language gives it, and what is interpolated is the value of the variable or block", arguments: HeapMode.allCases, QuotingSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [CompileErrorCase] = [
		CompileErrorCase("1;\n\"\\c[NO SUCH NAME]\"", "X::Comp::AdHoc", line: 2),
		CompileErrorCase("1;\n\"\\c[]\"", "X::Comp::AdHoc", line: 2),
		CompileErrorCase("my $x = 1;\n\"${x}\"", "X::Obsolete", line: 2),
	]

	@Test("an escape that names nothing, and the old form of a block in a string, are errors of the syntax", arguments: HeapMode.allCases, QuotingSemanticsTests.errors)
	func compileError(_ mode: HeapMode, _ testCase: CompileErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription)")
		#expect(failure.primary.line == testCase.line, "\(testCase.testDescription)")
	}

	// The language finds this while compiling, before anything runs, and
	// reports the class X::AdHoc.
	@Test("a character past the last one of Unicode is an error found while compiling", arguments: HeapMode.allCases)
	func characterOutOfBounds(_ mode: HeapMode) throws {
		let run = try runProgram("say 'before';\n\"\\c[1114112]\"", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::AdHoc", "\(run.summary)")
		#expect(failure.primary.message == "chr codepoint 1114112 (0x110000) is out of bounds", "\(run.summary)")
		#expect(run.says.isEmpty)
	}
}

// MARK: Identifiers

@Suite("Compiled programs: identifiers with hyphens and apostrophes")
struct IdentifierSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $foo-bar = 1; $foo-bar", 1),
		ValueCase("my $don't = 2; $don't", 2),
		ValueCase("my $a1-b2 = 3; $a1-b2", 3),
		ValueCase("my $x'y'z = 4; $x'y'z", 4),
		ValueCase("my $x-_y = 5; $x-_y", 5),
		ValueCase("my $\u{E9}-\u{FC} = 6; $\u{E9}-\u{FC}", 6),
		ValueCase("sub foo-bar { 7 }; foo-bar()", 7),
		ValueCase("sub don't { 8 }; don't()", 8),
		// A hyphen before a digit ends the name.
		ValueCase("my $a = 5; $a-1", 4),
		ValueCase("my $a = 5; $a-1-1", 3),
		ValueCase("my $a = 5; $a - 1", 4),
		// The longest name wins over a subtraction.
		ValueCase("my $x-y = 4; my $x = 9; $x-y", 4),
	]

	@Test("a hyphen or an apostrophe followed by a letter belongs to the name", arguments: HeapMode.allCases, IdentifierSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the longest name is looked up, not a subtraction", arguments: HeapMode.allCases)
	func undeclaredLongName(_ mode: HeapMode) throws {
		let run = try runProgram("1;\n$a-b", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared")
		#expect(failure.primary.line == 2)
	}
}

// MARK: Comments

@Suite("Compiled programs: comments")
struct CommentSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $x = 1;\n=begin comment\n$x = 99;\n=end comment\n$x", 1),
		ValueCase("my $x = 1;\n=begin pod\n$x = 99;\n=end pod\n$x", 1),
		ValueCase("my $x = 1;\n=for comment\nignored text\n\n$x", 1),
		ValueCase("my $x = 1;\n=comment ignored text\n\n$x", 1),
		ValueCase("my $x = 1;\n  =begin comment\n  $x = 99;\n  =end comment\n$x", 1),
		ValueCase("my $x = 1;\n=begin comment\n=end comment\n$x", 1),
		ValueCase("my $x = 1; #`( $x = 9 ) $x", 1),
		ValueCase("my $x = 1; #`[ $x = 9 ] $x", 1),
		ValueCase("my $x = 1; #`(\n$x = 9\n) $x", 1),
		ValueCase("my $x = 1; #`{{ $x = 9 }} $x", 1),
		ValueCase("my $x = 1; # $x = 9\n$x", 1),
		ValueCase("my $x = 1;\n# $x = 9\n# $x = 8\n$x", 1),
	]

	@Test("a comment, an embedded comment and a Pod block that is skipped leave the program as it was", arguments: HeapMode.allCases, CommentSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the line of an error after a Pod block counts the lines of the block", arguments: HeapMode.allCases)
	func lineAfterPod(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 1;\n=begin comment\nignored\nignored\n=end comment\n$nope", mode)
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared")
		#expect(failure.primary.line == 6)
	}
}
