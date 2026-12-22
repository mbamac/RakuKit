// Hashes and maps as whole programs through the public API: the error of an
// odd number of elements, the order of the keys, `push` and `append`,
// `invert` and `antipairs`, conversions between `Hash` and `Map`, the types
// and defaults of typed and object hashes, the refusal of wrong keys and
// values, a hash that holds itself and the `.raku` form of a hash.
//
// Expected values come from running the language; each program is a line of a
// snippet list run one process per line with a time limit, in both
// front-ends. Two things are stated here and not taken from a run: the order
// of the keys (the language leaves it open; this implementation keeps the
// order of insertion) and the error of a list of keys without an end.

import RakuKit
import Testing

@Suite("Programs: hashes, an odd number of elements")
struct HashStageOddNumberProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("try { my %h = 1, 2, 3 }; say $!.^name; say $!.found; say $!.last", "X::Hash::Store::OddNumber\n3\n3\n"),
		PrintedCase("try { my %h = 'a' }; say $!.^name; say $!.found; say $!.last.raku", "X::Hash::Store::OddNumber\n1\n\"a\"\n"),
		PrintedCase("{ my %h = a => 1, 'b'; CATCH { when X::Hash::Store::OddNumber { say \"caught \", .found, \" \", .last } } }", "caught 3 b\n"),
		PrintedCase(
			"my %h; try { %h = <a b c d e> }; say $! ~~ X::Hash::Store::OddNumber; say $!.found; say $!.last; say %h.elems", "True\n5\ne\n0\n"),
		PrintedCase("try { my %h = (1..3) }; say $!.^name; say $!.found", "X::Hash::Store::OddNumber\n3\n"),
		PrintedCase("try { my $h = %(1, 2, 3) }; say $!.^name", "X::Hash::Store::OddNumber\n"),
		PrintedCase("try { Map.new(1) }; say $!.^name; say $!.found", "X::Hash::Store::OddNumber\n1\n"),
		PrintedCase("try { Hash.new('x', 'y', 'z') }; say $!.^name; say $!.found; say $!.last", "X::Hash::Store::OddNumber\n3\nz\n"),
		PrintedCase("try { my Int %h = a => 1, 'b' }; say $!.^name", "X::Hash::Store::OddNumber\n"),
		PrintedCase("try { my %h{Any} = 1 }; say $!.^name; say $!.found", "X::Hash::Store::OddNumber\n1\n"),
		PrintedCase("try { my %h is Map = 1, 2, 3 }; say $!.^name", "X::Hash::Store::OddNumber\n"),
	]

	@Test("it is a typed error with what was found and the last element", arguments: HashStageOddNumberProgramTests.cases)
	func anOddNumberOfElementsIsATypedError(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, the order of the keys")
struct HashStageOrderProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my %h; %h<b> = 1; %h<a> = 2; %h<c> = 3; say %h.keys; say %h.values; say %h.kv; say %h.pairs",
			"(b a c)\n(1 2 3)\n(b 1 a 2 c 3)\n(b => 1 a => 2 c => 3)\n"),
		// A removed key that is stored again comes last
		PrintedCase(
			"my %h = b => 1, a => 2, c => 3; %h<b>:delete; %h<b> = 9; say %h.keys; say %h.values; say %h.kv; say %h.pairs",
			"(a c b)\n(2 3 9)\n(a 2 c 3 b 9)\n(a => 2 c => 3 b => 9)\n"),
		// A new value leaves the key where it was
		PrintedCase("my %h = b => 1, a => 2; %h<b> = 5; say %h.keys; say %h.antipairs; for %h { print .key }; say ''", "(b a)\n(5 => b 2 => a)\nba\n"),
		PrintedCase("my %h{Any}; %h{3} = 'c'; %h{1} = 'a'; %h{2} = 'b'; say %h.keys; %h{3}:delete; %h{3} = 'd'; say %h.values", "(3 1 2)\n(a b d)\n"),
		PrintedCase("my %h; %h<z y x w v u> = 1..6; say %h.keys; say %h.kv.elems", "(z y x w v u)\n12\n"),
		// Enough keys for the table to grow
		PrintedCase("my %h; %h{$_} = $_ for 1..100; %h{50}:delete; %h{50} = 0; say %h.keys.head(3); say %h.keys.tail(2)", "(1 2 3)\n(100 50)\n"),
	]

	@Test("keys, values, kv and pairs follow the order of insertion", arguments: HashStageOrderProgramTests.cases)
	func keysComeInTheOrderTheyWereInserted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

// A list of keys without an end is refused. The programs must end even where
// the refusal is missing, so what may not end stays in a suite of its own.
@Suite("Programs: hashes, a lazy list of keys")
struct HashStageLazyKeyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h; try { %h{1..*} }; say $!.^name", "X::Cannot::Lazy\n")
	]

	@Test("one dimension refuses it", .timeLimit(.minutes(1)), arguments: HashStageLazyKeyProgramTests.cases)
	func aLazyListOfKeysIsRefused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

// Reads and writes are refused; `:exists` answers lazy keys of the last
// dimension as they are asked for, so only its first answers are read.
@Suite("Programs: hashes, a lazy list of keys in a dimension")
struct HashStageLazyDimensionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h; try { %h{'a';1..*} }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my %h; try { %h{1..*;'a'} }; say $!.^name", "X::Cannot::Lazy\n"),
		PrintedCase("my %h; try { %h{'a';1..*} = 1, 2 }; say $!.^name; say %h.elems", "X::Cannot::Lazy\n0\n"),
		PrintedCase("my %h; try { %h{1..*;'a'} = 1, 2 }; say $!.^name; say %h.elems", "X::Cannot::Lazy\n0\n"),
		PrintedCase("my %h = a => {1 => 'x', 3 => 'y'}; my $r := %h{'a';1..*}:exists; say $r.is-lazy; say $r[^4]", "True\n(True False True False)\n"),
	]

	@Test("a dimension refuses it", .timeLimit(.minutes(1)), arguments: HashStageLazyDimensionProgramTests.cases)
	func aLazyListOfKeysInOneDimensionIsRefused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, push and append")
struct HashStagePushProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h; %h.push('a' => 1); %h.push('a' => 2); %h.push('a' => 3); say %h<a>.raku", "$[1, 2, 3]\n"),
		PrintedCase("my %h; %h.push('a' => [1, 2]); say %h<a>.raku; %h.push('a' => 3); say %h<a>.raku", "$[1, 2]\n$[1, 2, 3]\n"),
		// push adds a list as one element, append adds its elements
		PrintedCase("my %h = a => 1; %h.push('a' => (2, 3)); say %h<a>.raku", "$[1, (2, 3)]\n"),
		PrintedCase("my %h = a => 1; %h.append('a' => (2, 3)); say %h<a>.raku", "$[1, 2, 3]\n"),
		PrintedCase("my %h; %h.append('a' => [1, 2]); say %h<a>.raku; %h.append('a' => 3); say %h<a>.raku", "$[1, 2]\n$[1, 2, 3]\n"),
		PrintedCase("my %h; %h.append('a' => (1, 2)); say %h<a>.raku", "$(1, 2)\n"),
		PrintedCase("my %h = a => [1]; %h.append('a', [2, 3]); say %h<a>.raku", "$[1, 2, 3]\n"),
		// Keys and values in turn, and pairs among them
		PrintedCase("my %h; %h.push('a', 1, 'a', 2); say %h<a>.raku", "$[1, 2]\n"),
		PrintedCase("my %h; %h.push((a => 1), 'b', 2, (a => 3)); say %h<a>.raku; say %h<b>.raku", "$[1, 3]\n2\n"),
		PrintedCase("my %h; my %g = a => 1; %h.push(%g); %h.push(%g); say %h<a>.raku", "$[1, 1]\n"),
		PrintedCase("my %h; say %h.push('a' => 1).^name; say %h.append('a' => 2).raku", "Hash\n{:a($[1, 2])}\n"),
		// A pair written with a word is a named argument and adds nothing
		PrintedCase("my %h; %h.push(a => 1); say %h.elems", "0\n"),
		PrintedCase("my @a = 1, 2; my %h; %h.push('k' => @a); say %h<k>.raku; @a.push(3); say %h<k>.raku", "$[1, 2]\n$[1, 2, 3]\n"),
		// Object and typed hashes
		PrintedCase(
			"my %h{Any}; %h.push(1 => 'a'); %h.push('1' => 'b'); %h.push(1 => 'c'); say %h.elems; say %h{1}.raku; say %h{'1'}",
			"2\n$[\"a\", \"c\"]\nb\n"),
		PrintedCase("my Int %h{Int}; %h.push(1 => 2); say %h{1}; try { %h.push(1 => 3) }; say $!.^name; say %h{1}", "2\nX::TypeCheck::Assignment\n2\n"),
		PrintedCase("my %h{Int(Str)}; %h.append('1', 'a', '1', 'b'); say %h{1}.raku; say %h.keys.raku", "$[\"a\", \"b\"]\n(1,).Seq\n"),
	]

	@Test("the values of one key are merged", arguments: HashStagePushProgramTests.cases)
	func pushAndAppendMergeValuesOfAKey(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let trailingCases: [(PrintedCase, String)] = [
		(PrintedCase("my %h; %h.push('a', 1, 'b'); say %h.elems", "1\n"), "Trailing item in Hash.push"),
		(PrintedCase("my %h; %h.append('b'); say %h.elems", "0\n"), "Trailing item in Hash.append"),
		(PrintedCase("my %h = a => 1; %h.push('a'); say %h<a>.raku", "1\n"), "Trailing item in Hash.push"),
	]

	@Test("a key without a value is left out with a warning", arguments: HashStagePushProgramTests.trailingCases)
	func aKeyWithoutAValueWarns(_ testCase: PrintedCase, _ warning: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		#expect(host.errors.text.contains(warning), "\(testCase.source.debugDescription): \(host.errors.text.debugDescription)")
	}
}

@Suite("Programs: hashes, invert and antipairs")
struct HashStageInvertProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h = a => (1, 2); say %h.invert.sort(*.key); say %h.antipairs.raku", "(1 => a 2 => a)\n((1, 2) => \"a\",).Seq\n"),
		PrintedCase("my %h = a => [1, 2]; say %h.invert.sort(*.key); say %h.antipairs", "(1 => a 2 => a)\n([1 2] => a)\n"),
		PrintedCase("my %h = a => 1; say %h.invert.^name; say %h.antipairs.^name; say %h.invert.raku", "Seq\nSeq\n(1 => \"a\",).Seq\n"),
		PrintedCase("my %h = a => (); say %h.invert.elems; say %h.antipairs.elems", "0\n1\n"),
		PrintedCase("my %h = a => %(x => 1); say %h.invert.raku", "((:x(1)) => \"a\",).Seq\n"),
		PrintedCase("my %h = a => 1; say Map.new(%h.pairs).invert.raku", "(1 => \"a\",).Seq\n"),
		PrintedCase("my %h = a => 1, b => 1; my %i; %i.push(%h.invert); say %i<1>.sort", "(a b)\n"),
		PrintedCase("say %().invert.raku; say %().antipairs.raku", "().Seq\n().Seq\n"),
		PrintedCase("say (a => (1, 2)).invert.raku; say (a => (1, 2)).antipairs.raku", "(1 => \"a\", 2 => \"a\").Seq\n((1, 2) => \"a\",).Seq\n"),
		PrintedCase("my %h{Any} = 1 => 'a'; say %h.invert.raku; say %h.antipairs.raku", "(:a(1),).Seq\n(:a(1),).Seq\n"),
	]

	@Test("invert spreads a list value, antipairs keeps it", arguments: HashStageInvertProgramTests.cases)
	func invertSpreadsListValuesAndAntipairsKeepsThem(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes and maps, conversions")
struct HashStageMapProgramTests {
	static let conversionCases: [PrintedCase] = [
		PrintedCase("my %h = a => 1; my $m = %h.Map; say $m.^name; say $m<a>; %h<a> = 2; say $m<a>", "Map\n1\n1\n"),
		PrintedCase("my %h = a => 1; say %h.Hash === %h; my $m = %h.Map; say $m.Map === $m", "True\nTrue\n"),
		PrintedCase("my %h = a => 1; my $g = %h.Map.Hash; say $g.^name; $g<a> = 5; say %h<a>; say $g<a>", "Hash\n1\n5\n"),
		PrintedCase(
			"my $m = Map.new((a => 1)); say $m.^name; say $m.Hash.^name; my %h = $m.Hash; %h<a>++; say %h<a>; say $m<a>", "Map\nHash\n2\n1\n"),
		PrintedCase("say Hash.Map.raku; say Map.Hash.raku; say Hash.Hash.raku; say Map.Map.raku", "Map\nHash\nHash\nMap\n"),
		PrintedCase("say Hash.elems; say Map.elems; say Hash.keys.elems", "1\n1\n0\n"),
		PrintedCase("my %h = a => 1; say %h.Map.keyof.raku; say %h.Map.^name", "Str(Any)\nMap\n"),
		PrintedCase("my Int %h = a => 1; say %h.Map.^name; say %h.Map.of.raku; say %h.Hash.^name", "Map\nMu\nHash[Int]\n"),
		PrintedCase("my %h{Any} = 1 => 2; say %h.Map.^name; say %h.Hash.^name; say %h.Map.keys.map(*.^name)", "Map\nHash[Any,Any]\n(Str)\n"),
	]

	@Test("Map and Hash give each other", arguments: HashStageMapProgramTests.conversionCases)
	func aMapAndAHashConvertIntoEachOther(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// Only that an error is raised is stated, not which one
	static let immutableCases: [PrintedCase] = [
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a> = 2 }; say $!.defined; say $m<a>", "True\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<b> = 2 }; say $!.defined; say $m.elems", "True\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a>:delete }; say $!.defined; say $m.elems", "True\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a> := 2 }; say $!.^name; say $m<a>", "X::Bind\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m.push('a' => 2) }; say $!.defined; say $m<a>", "True\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m.append('b' => 2) }; say $!.defined; say $m.elems", "True\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { for $m.values { $_ = 9 } }; say $!.defined; say $m<a>", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1, b => 2; say %h.^name; say %h<a>; say %h.elems; say %h<c>.raku", "Map\n1\n2\nNil\n"),
		PrintedCase("my %h is Map = a => 1; try { %h<a> = 2 }; say $!.defined; say %h<a>", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { %h<b> = 2 }; say $!.defined; say %h.elems", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { %h<a>:delete }; say $!.defined; say %h.elems", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { %h = b => 2 }; say $!.defined; say %h.elems; say %h<a>", "True\n1\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { %h.push('b' => 2) }; say $!.defined; say %h.elems", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { %h<a>++ }; say $!.defined; say %h<a>", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; try { for %h.values { $_ = 9 } }; say $!.defined; say %h<a>", "True\n1\n"),
		PrintedCase("my %h is Map = a => 1; say %h ~~ Map; say %h ~~ Hash; say %h ~~ Associative", "True\nFalse\nTrue\n"),
	]

	@Test("a Map cannot be changed", arguments: HashStageMapProgramTests.immutableCases)
	func aMapIsImmutable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A `Failure` that is kept is looked at (`.so`), so that it is not thrown
	// when it is dropped
	static let refusalCases: [PrintedCase] = [
		PrintedCase("my %h is Map = a => 1, b => 2; my $r := %h<a b>:delete; say $r.map(*.^name); say %h.elems", "(Failure Failure)\n2\n"),
		PrintedCase(
			"my $m = Map.new((a => 1, b => 2)); my $r := $m<a b>:delete; say $r.elems; say $r.map({ $_ ~~ Failure }); $r.map(*.so); say $m.elems",
			"2\n(True True)\n2\n"),
		PrintedCase("my $m = Map.new((a => 1)); my $r := $m<a>:delete; say $r.^name; say $r.exception.message", "Failure\nCan not remove values from a Map\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a>:delete:k; 1 }; say $!.^name; say $!.message", "X::AdHoc\nCan not remove values from a Map\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a>:delete:exists; 1 }; say $!.^name; say $!.message", "X::AdHoc\nCan not remove values from a Map\n"),
		PrintedCase("my $m = Map.new((a => 1)); my $r := $m<a>:delete:v; say $r.^name; say $m.elems", "Failure\n1\n"),
		PrintedCase("my $m = Map.new((a => 1)); my $r := $m<a>:delete:p; say $r.^name; say $r.key; say $r.value.^name; $r.value.so", "Pair\na\nFailure\n"),
		PrintedCase("my $m = Map.new((a => 1)); my $r := $m<a>:delete:kv; say $r.elems; say $r[0]; say $r[1].^name; $r[1].so", "2\na\nFailure\n"),
		PrintedCase("my $m = Map.new((a => 1, b => 2)); my $r := $m<a b>:delete:k; say $r.raku", "(\"a\", \"b\")\n"),
		PrintedCase("my $m = Map.new((a => 1, b => 2)); try { $m<a b>:delete:exists; 1 }; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<b> = 2 }; say $!.message", "Cannot add key 'b' to an immutable Map\n"),
		PrintedCase("my $m = Map.new((a => 1)); try { $m<a> = 2 }; say $!.message", "Cannot change key 'a' in an immutable Map\n"),
		PrintedCase("my %m is Map = a => 1; try { %m = b => 2 }; say $!.^name; say %m.raku", "X::Assignment::RO\nMap.new((:a(1)))\n"),
		PrintedCase("my %m is Map; try { %m = a => 1 }; say $!.^name; say %m.elems", "X::Assignment::RO\n0\n"),
	]

	@Test("what is refused and how", arguments: HashStageMapProgramTests.refusalCases)
	func aMapRefusesRemovalAndAssignment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, types and defaults")
struct HashStageTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("my %h; say %h.keyof.raku; say %h.of.raku; say %h{'x'}.raku", "Str(Any)\nMu\nAny\n"),
		PrintedCase("my %h; say %h<x>.raku; say %h<x y>.raku; say %h.^name", "Any\n(Any, Any)\nHash\n"),
		PrintedCase("my Int %h; say %h.keyof.raku; say %h.of.raku; say %h<x>.raku; say %h.^name", "Str(Any)\nInt\nInt\nHash[Int]\n"),
		PrintedCase("my %h{Int}; say %h.keyof.raku; say %h.of.raku; say %h{1}.raku; say %h.^name", "Int\nAny\nAny\nHash[Any,Int]\n"),
		PrintedCase("my Str %h{Int}; say %h.keyof.raku; say %h.of.raku; say %h{1}.raku; say %h.^name", "Int\nStr\nStr\nHash[Str,Int]\n"),
		PrintedCase("my %h{Any}; say %h.keyof.raku; say %h.of.raku; say %h{1}.raku; say %h.^name", "Any\nAny\nAny\nHash[Any,Any]\n"),
		PrintedCase("my %h{Any}; say %h{1}.raku; say %h{1}:exists", "Any\nFalse\n"),
		PrintedCase("my %h{Int}; say %h{1,2}.raku", "(Any, Any)\n"),
		PrintedCase("my %h is default(5); say %h<x>; say %h.of.raku", "5\nMu\n"),
		PrintedCase("my Int %h is default(7); say %h<x>; say %h.of.raku; say %h.keyof.raku", "7\nInt\nStr(Any)\n"),
		PrintedCase("my $h = :{ 1 => 2 }; say $h{9}.raku; say $h.of.raku", "Any\nMu\n"),
		PrintedCase("my $m = Map.new((a => 1)); say $m.keyof.raku; say $m.of.raku; say $m<z>.raku", "Str(Any)\nMu\nNil\n"),
		PrintedCase("my %h := Hash[Int].new; say %h.of.raku; say %h.keyof.raku; say %h<x>.raku", "Int\nStr(Any)\nInt\n"),
		PrintedCase("my %h := Hash[Int,Str].new; say %h.of.raku; say %h.keyof.raku", "Int\nStr\n"),
		PrintedCase("my Int:D %h; say %h.of.raku; say %h<x>.raku", "Int:D\nInt\n"),
		PrintedCase("say Hash.of.raku; say Hash.keyof.raku; say Map.of.raku", "Mu\nStr(Any)\nMu\n"),
		PrintedCase("my %h{Int(Str)}; say %h.keyof.raku; say %h.^name", "Int(Str)\nHash[Any,Int(Str)]\n"),
	]

	@Test("keyof, of and the value of a missing key", arguments: HashStageTypeProgramTests.cases)
	func typedHashesReportTheirTypesAndDefaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, wrong keys and values")
struct HashStageRefusalProgramTests {
	static let valueCases: [PrintedCase] = [
		PrintedCase("my Int %h; try { %h<a> = 'x' }; say $!.^name; say %h.elems", "X::TypeCheck::Assignment\n0\n"),
		PrintedCase("my Int %h; try { %h<a> := 'x' }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my Int %h; try { %h.push('a' => 'x') }; say $!.^name; say %h.elems", "X::TypeCheck::Assignment\n0\n"),
		PrintedCase("my Int %h; try { %h.append('a' => 'x') }; say $!.^name; say %h.elems", "X::TypeCheck::Assignment\n0\n"),
		// A second value would make an array, which is not an Int
		PrintedCase("my Int %h = a => 1; try { %h.push('a' => 2) }; say $!.^name; say %h<a>.raku", "X::TypeCheck::Assignment\n1\n"),
		PrintedCase("my Int %h; try { %h = a => 'x' }; say $!.^name", "X::TypeCheck::Assignment\n"),
		PrintedCase("my Str %h{Int}; try { %h{1} = 2 }; say $!.^name; %h{1} = 'x'; say %h{1}", "X::TypeCheck::Assignment\nx\n"),
	]

	static let keyCases: [PrintedCase] = [
		PrintedCase("my %h{Int}; try { %h{'a'} = 1 }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my %h{Int}; try { %h{'a'} := 1 }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my %h{Int}; try { %h.push('a' => 1) }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my %h{Int}; try { %h.append('a' => 1) }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my %h{Int}; try { %h = 'a' => 1 }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
		PrintedCase("my %h{Int}; try { say %h{'a'}.raku }; say $! ~~ X::TypeCheck::Binding", "True\n"),
		PrintedCase("my %h{Int}; %h{1} := 'v'; say %h{1}", "v\n"),
	]

	@Test(
		"assignment, binding and push refuse them and store nothing",
		arguments: HashStageRefusalProgramTests.valueCases + HashStageRefusalProgramTests.keyCases)
	func aTypedObjectHashRefusesWrongKeysAndValues(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coercionCases: [PrintedCase] = [
		PrintedCase("my %h{Int(Str)}; %h{'42'} = 1; say %h.keys.raku; say %h{42}; say %h{'42'}", "(42,).Seq\n1\n1\n"),
		PrintedCase(
			"my %h{Int(Str)}; %h{'1'} = 'a'; say %h{'1'}:exists; say %h{1}:exists; say %h{'1'}:delete; say %h.elems", "True\nTrue\na\n0\n"),
		PrintedCase("my %h{Int(Str)} = '1', 'a', '2', 'b'; say %h.keys.sort.raku", "(1, 2).Seq\n"),
		PrintedCase("my %h{Int(Str)}; %h.push('5' => 'q'); say %h.keys.raku", "(5,).Seq\n"),
		PrintedCase("my %h{Int(Str)}; try { %h{'x'} = 1 }; say $!.^name; say %h.elems", "X::Str::Numeric\n0\n"),
		PrintedCase("my %h{Int(Str)}; try { %h{1.5} = 1 }; say $! ~~ X::TypeCheck::Binding; say %h.elems", "True\n0\n"),
	]

	@Test("a key type with a coercion converts the key", arguments: HashStageRefusalProgramTests.coercionCases)
	func aCoercingKeyTypeConvertsTheKey(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

// The number in the name the text gives to the hash differs from run to run,
// so the program replaces it and the shape of the whole text is compared. A
// text that never ends takes the whole process down, so the suite is apart
// from the others.
@Suite("Programs: a hash that holds itself")
struct HashStageSelfProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			"my %h; %h<a> = %h; for %h.gist, %h.raku, %h.Str { say .subst(/Hash_\\d+/, 'Hash_N', :g) }",
			"(\\Hash_N = {a => Hash_N})\n((my %Hash_N) = {:a(%Hash_N)})\n(\\Hash_N = a\tHash_N)\n"),
		PrintedCase(
			"my $h = {}; $h<self> = $h; for $h.gist, $h.raku { say .subst(/Hash_\\d+/, 'Hash_N', :g) }",
			"(\\Hash_N = {self => Hash_N})\n((my %Hash_N) = ${:self(%Hash_N)})\n"),
		// The hash is reached again through an array
		PrintedCase(
			"my %h; my @a = 1, %h; %h<a> = @a; for %h.gist, %h.raku { say .subst(/Hash_\\d+/, 'Hash_N', :g) }",
			"(\\Hash_N = {a => [1 Hash_N]})\n((my %Hash_N) = {:a($[1, %Hash_N])})\n"),
	]

	@Test("gist, raku and Str end and name the hash", .timeLimit(.minutes(1)), arguments: HashStageSelfProgramTests.cases)
	func aHashThatHoldsItselfCanBeShown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: hashes, the raku form")
struct HashStageRakuFormProgramTests {
	static let roundTripCases: [PrintedCase] = [
		PrintedCase("use MONKEY-SEE-NO-EVAL; my %h = a => 1; say %h.raku; my %g = EVAL %h.raku; say %g<a>; say %g.^name", "{:a(1)}\n1\nHash\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my Int %h = a => 1; say %h.raku; my $g = EVAL %h.raku; say $g.^name; say $g.of.raku; say $g<a>",
			"(my Int % = :a(1))\nHash[Int]\nInt\n1\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my %h{Int} = 1 => 'x'; say %h.raku; my $g = EVAL %h.raku; say $g.^name; say $g.keyof.raku; say $g{1}",
			"(my Any %{Int} = 1 => \"x\")\nHash[Any,Int]\nInt\nx\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my Str %h{Int} = 1 => 'x'; say %h.raku; my $g = EVAL %h.raku; say $g.^name; say $g.of.raku; say $g.keyof.raku",
			"(my Str %{Int} = 1 => \"x\")\nHash[Str,Int]\nStr\nInt\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my %h{Any} = 1 => 'x'; say %h.raku; my $g = EVAL %h.raku; say $g.^name; say $g.keyof.raku; say $g{1}",
			"(my Any %{Any} = 1 => \"x\")\nHash[Any,Any]\nAny\nx\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; my Int %h; say %h.raku; say (EVAL %h.raku).of.raku", "(my Int %)\nInt\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; my %h{Int}; say %h.raku; say (EVAL %h.raku).keyof.raku", "(my Any %{Int})\nInt\n"),
		PrintedCase("use MONKEY-SEE-NO-EVAL; my $h = :{ 1 => 'a' }; say $h.raku; say (EVAL $h.raku){1}", "$(my Mu %{Mu} = 1 => \"a\")\na\n"),
		PrintedCase(
			"use MONKEY-SEE-NO-EVAL; my $m = Map.new((a => 1)); say $m.raku; say (EVAL $m.raku).raku", "$(Map.new((:a(1))))\n$(Map.new((:a(1))))\n"),
	]

	@Test("the text of a hash reads back as the same hash", arguments: HashStageRakuFormProgramTests.roundTripCases)
	func theRakuFormOfAHashReadsBack(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase("my %h{Any} = (1,2) => 3; say %h.raku", "(my Any %{Any} = (1, 2) => 3)\n"),
		PrintedCase("my Int %h = a => 1; my $s = %h; say $s.raku", "$(my Int % = :a(1))\n"),
		PrintedCase("my %h{Int} = 1 => 2; my $s = %h; say $s.raku", "$(my Any %{Int} = 1 => 2)\n"),
		PrintedCase("my %h = a => 1; my $s = %h; say $s.raku; say $(%h).raku", "${:a(1)}\n${:a(1)}\n"),
		PrintedCase("my %h = a => %(b => 1); say %h.raku", "{:a(${:b(1)})}\n"),
		PrintedCase("say Map.new((a => 1)).raku", "Map.new((:a(1)))\n"),
		PrintedCase("my %h is Map = a => 1; say %h.raku", "Map.new((:a(1)))\n"),
		PrintedCase("my $m = Map.new((a => 1)); my @a = $m, 2; say @a.raku", "[Map.new((:a(1))), 2]\n"),
		PrintedCase("my $m = Map.new; say $m.raku; say $m.gist", "$(Map.new)\nMap.new(())\n"),
		PrintedCase("my $m = Map.new((a => (1, 2))); say $m.raku", "$(Map.new((:a((1, 2)))))\n"),
	]

	@Test("a map or a hash in a scalar is marked as an item", arguments: HashStageRakuFormProgramTests.containerCases)
	func aMapInAScalarShowsItsContainer(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a pair as an associative value")
struct HashStagePairProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase("say (a => 1) ~~ Associative; say (a => 1) ~~ Positional; say Pair ~~ Associative", "True\nFalse\nTrue\n"),
		PrintedCase("say (a => 1).does(Associative); my %h := (a => 1); say %h<a>; say %h.^name", "True\n1\nPair\n"),
		PrintedCase("my $p = (a => 1); say $p<a>; say $p<b>.raku; say $p.keys; say $p.values", "1\nNil\n(a)\n(1)\n"),
		PrintedCase("sub f(%h) { %h<a> }; say f((a => 3))", "3\n"),
		PrintedCase("say (a => 1).Hash.raku; say (a => 1).Map.^name", "{:a(1)}\nMap\n"),
		PrintedCase("say {a => 1} ~~ Associative; say Map.new ~~ Associative; say (1,2) ~~ Associative", "True\nTrue\nFalse\n"),
	]

	@Test("a pair does Associative", arguments: HashStagePairProgramTests.cases)
	func aPairIsAssociative(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
