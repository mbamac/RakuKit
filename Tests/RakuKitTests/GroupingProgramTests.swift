// `classify`, `categorize`, their `-list` forms and `pairup`, run as whole
// programs through the public API: the type of the result, keys of several
// levels, `:into` and `:as`, the text forms and the errors.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the result of classify and categorize")
struct GroupingResultProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say classify({ $_ %% 2 }, (1,2,3)).^name"#, "Hash[Mu,Mu,Any]\n"),
		PrintedCase(#"say (1,2,3).categorize({ $_ %% 2 }).^name"#, "Hash[Mu,Mu,Any]\n"),
		PrintedCase(#"my %h := (1,2,3).classify(* %% 2); say %h{True}.raku; say %h{False}.raku; say %h.keys.map(*.^name).sort.join(",")"#, "$[2]\n$[1, 3]\nBool,Bool\n"),
		PrintedCase(#"my %h := (1,2).classify(* %% 2); say %h.of.raku; say %h.keyof.raku; say %h{'none'}.raku"#, "Mu\nMu\nAny\n"),
		PrintedCase(#"say (1,2).classify({ "k" }).raku"#, "(my Mu %{Mu} = :k($[1, 2]))\n"),
		PrintedCase(#"say (1,2).classify({ 5 }).raku"#, "(my Mu %{Mu} = 5 => $[1, 2])\n"),
		PrintedCase(#"say ().classify(* %% 2).raku; say ().classify(* %% 2).gist"#, "(my Mu %{Mu})\n{}\n"),
		PrintedCase(#"say (1,2).classify({ "k" }).gist"#, "{k => [1 2]}\n"),
		PrintedCase(#"my $h = (1,2).classify({ "k" }); say $h.raku"#, "$(my Mu %{Mu} = :k($[1, 2]))\n"),
		PrintedCase(#"my %g = (1,2).classify({ "k" }); say %g.raku"#, "{:k($[1, 2])}\n"),
		PrintedCase(#"my @a = 1,2; my %h := @a.classify({ "k" }); %h<k>[0] = 9; say @a; say %h<k>"#, "[1 2]\n[9 2]\n"),
		PrintedCase(#"say (1,2,3).classify({ (1,2,3)[$_ - 1] == 2 ?? "b" !! "a" }){"a"}.^name"#, "Array\n"),
		PrintedCase(#"try { (1,2).classify }; say $!.^name; try { (1,2).categorize }; say $!.^name"#, "X::AdHoc\nX::AdHoc\n"),
		PrintedCase(#"say classify(&lc, ()).raku"#, "(my Mu %{Mu})\n"),
		PrintedCase(#"say Int.classify({ 1 }).keys.raku"#, "(1,).Seq\n"),
	]

	@Test("the result is a hash of object keys holding arrays", arguments: GroupingResultProgramTests.cases)
	func result(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: mappers and keys of classify and categorize")
struct GroupingKeyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my %h := (1,2,3).classify({ $_ == 1 ?? 1 !! $_ == 2 ?? "1" !! 1.0 }); say %h.elems"#, "3\n"),
		PrintedCase(#"my %h := (1,1,2).classify(*); say %h{1}.raku; say %h{2}.raku"#, "$[1, 1]\n$[2]\n"),
		PrintedCase(#"my %m = a => "x", b => "y"; my %h := <a b c>.classify(%m); say %h{"x"}.raku; say %h{Any}.raku"#, "$[\"a\"]\n$[\"c\"]\n"),
		PrintedCase(#"my @m = "x", "y", "x"; my %h := (0,1,2,5).classify(@m); say %h<x>.raku; say %h{Any}.raku"#, "$[0, 2]\n$[5]\n"),
		PrintedCase(#"my %h := (1,2).classify({ Nil }); say %h.keys.raku"#, "(Nil,).Seq\n"),
		PrintedCase(#"my %h := (1,2).classify({ Int }); say %h.keys.raku"#, "(Int,).Seq\n"),
		PrintedCase(#"my %h := (1,2).classify({ any(1,2) }); say %h.elems; say %h.values.raku"#, "1\n($[1, 2],).Seq\n"),
		PrintedCase(#"try { (1,2).classify(3) }; say $!.^name; try { (1,2).classify(Int) }; say $!.^name"#, "X::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(#"try { (1,2).classify(*+1, :as(%(a => 1))) }; say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"my @seen; my %h := (1,2,3).classify(* %% 2, :as({ @seen.push($_); $_ * 10 })); say %h{False}.raku; say @seen.elems"#, "$[10, 30]\n3\n"),
		PrintedCase(#"my %h := (1,2,3).categorize({ ($_ %% 2, "all") }); say %h{"all"}.raku; say %h{True}.raku; say %h{False}.raku"#, "$[1, 2, 3]\n$[2]\n$[1, 3]\n"),
		PrintedCase(#"my %h := (1,2,3).categorize({ $_ == 2 ?? () !! "x" }); say %h{"x"}.raku; say %h.elems"#, "$[1, 3]\n1\n"),
		PrintedCase(#"say (1,2,3).categorize({ () }).raku"#, "(my Mu %{Mu})\n"),
		PrintedCase(#"my %h := (1,2).categorize({ ("a", "a") }); say %h<a>.raku"#, "$[1, 1, 2, 2]\n"),
		PrintedCase(#"my %h := (1,2).categorize({ Nil }); say %h.keys.raku"#, "(Nil,).Seq\n"),
	]

	@Test("a mapper may be code, a hash or a list, and keys keep their type", arguments: GroupingKeyProgramTests.cases)
	func keys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: keys of several levels")
struct GroupingLevelProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (1,).classify({ (1, $_) }).raku"#, "(my Mu %{Mu} = 1 => $(my Mu %{Mu} = 1 => $[1]))\n"),
		PrintedCase(#"my %h := (1,2,3).classify({ ($_ %% 2, "l") }); say %h{True}<l>.raku; say %h{False}<l>.raku; say %h{True}.^name"#, "$[2]\n$[1, 3]\nHash[Mu,Mu,Any]\n"),
		PrintedCase(#"my %h := (1,2).classify({ $(1,2) }); say %h{1}{2}.raku"#, "$[1, 2]\n"),
		PrintedCase(#"my %h := (1,2).classify({ 1..2 }); say %h{1}{2}.raku"#, "$[1, 2]\n"),
		PrintedCase(#"my %h := (1,2).classify({ (1,) }); say %h{1}.raku"#, "$[1, 2]\n"),
		PrintedCase(#"my %h := (1,2,3).categorize({ (($_ %% 2, "l"), ("all", "m")) }); say %h{"all"}<m>.raku; say %h{True}<l>.raku"#, "$[1, 2, 3]\n$[2]\n"),
		PrintedCase(#"try { (1,2).classify({ $_ == 1 ?? (1,2) !! 3 }) }; say $!.^name; say $!.name; say $!.method"#, "X::Invalid::ComputedValue\nmapper\nclassify-list\n"),
		PrintedCase(#"try { (1,2).classify({ $_ == 1 ?? (1,2) !! (1,2,3) }) }; say $!.^name"#, "X::Invalid::ComputedValue\n"),
		PrintedCase(#"try { (1,2).categorize({ $_ == 1 ?? "a" !! (("b","c"),) }) }; say $!.^name; say $!.method"#, "X::Invalid::ComputedValue\ncategorize-list\n"),
		PrintedCase(#"try { (1,2).classify({ $_ == 1 ?? "a" !! ("b","c") }) }; say $!.message"#, "mapper on classify-list computed to an item with different number of elements in it than previous items, which cannot be used because all values need to have the same number of elements. Mixed-level classification is not supported.\n"),
	]

	@Test("an iterable key makes levels, and all items need as many", arguments: GroupingLevelProgramTests.cases)
	func levels(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: classify and categorize into an object that is there")
struct GroupingIntoProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my %h; my $r := (1,2,3).classify(* %% 2, :into(%h)); say $r =:= %h; say %h{"True"}.raku; say %h.keys.sort.join(",")"#, "True\n$[2]\nFalse,True\n"),
		PrintedCase(#"my %h = x => 1; %h<True> = [9]; (1,2,3).classify(* %% 2, :into(%h)); say %h<True>.raku; say %h<x>"#, "$[9, 2]\n1\n"),
		PrintedCase(#"my %h{Any}; (1,2,3).classify(* %% 2, :into(%h)); say %h{True}.raku; say %h.keys.map(*.^name).unique.join(",")"#, "$[2]\nBool\n"),
		PrintedCase(#"my %h = True => 5; try { (1,2).classify(* %% 2, :into(%h)) }; say $!.^name"#, "X::Multi::NoMatch\n"),
		PrintedCase(#"my Int %h; try { (1,2).classify(* %% 2, :into(%h)) }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"say (1,2,3).classify(* %% 2, :into(Hash)).^name"#, "Hash\n"),
		PrintedCase(#"my $b = (1,2,3).classify(* %% 2, :into(BagHash)); say $b.^name; say $b{False}; say $b{True}"#, "BagHash\n2\n1\n"),
		PrintedCase(#"try { my $b = bag(); (1,2).classify(* %% 2, :into($b)); 1 }; say $!.^name; say $!.method"#, "X::Immutable\nclassify-list\n"),
		PrintedCase(#"my %h; (1,2,3).categorize({ $_ > 1 ?? ("a","b") !! "a" }, :into(%h), :as({ -$_ })); say %h<a>.raku; say %h<b>.raku"#, "$[-1, -2, -3]\n$[-2, -3]\n"),
		PrintedCase(#"my %h; classify({ "k" }, (1,2), :into(%h), :as({ -$_ })); say %h<k>.raku"#, "$[-1, -2]\n"),
		PrintedCase(#"my %h; (1,2).classify({ (1, $_) }, :into(%h)); say %h<1>.^name; say %h<1><2>.raku"#, "Hash\n$[2]\n"),
	]

	@Test("the values are added to the object named by :into", arguments: GroupingIntoProgramTests.cases)
	func into(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: classify-list and categorize-list")
struct GroupingListFormProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my %h; %h.classify-list({ $_ %% 2 }, 1, 2, 3); say %h<True>.raku; say %h<False>.raku"#, "$[2]\n$[1, 3]\n"),
		PrintedCase(#"my %h; my $l = (1,2,3); %h.classify-list({ $_ %% 2 }, $l); say %h<False>.raku"#, "$[1, 3]\n"),
		PrintedCase(#"my $b = BagHash.new; $b.classify-list({ $_ %% 2 }, 1, 2, 3); say $b{False}; say $b{True}"#, "2\n1\n"),
		PrintedCase(#"my $b = <a>.BagHash; $b.classify-list({ "a" }, 1, 2); say $b<a>"#, "3\n"),
		PrintedCase(#"my $m = MixHash.new; $m.classify-list({ $_ %% 2 }, 1, 2, 3); say $m{False}"#, "2\n"),
		PrintedCase(#"my $b = BagHash.new; $b.categorize-list({ <a b> }, 1, 2); say $b<a>; say $b<b>"#, "2\n2\n"),
		PrintedCase(#"try { bag().classify-list({ 1 }, 1) }; say $!.^name; say $!.method"#, "X::Immutable\nclassify-list\n"),
		PrintedCase(#"try { bag().classify-list({ 1 }) }; say $!.^name"#, "X::Immutable\n"),
		PrintedCase(#"try { mix().categorize-list({ 1 }, 1) }; say $!.^name; say $!.method"#, "X::Immutable\ncategorize-list\n"),
		PrintedCase(#"try { BagHash.new.classify-list({ (1,2) }, 1) }; say $!.^name; say $!.reason"#, "X::Invalid::ComputedValue\nBagHash cannot be nested and so does not support multi-level classification\n"),
		PrintedCase(#"try { BagHash.new.categorize-list({ ((1,2),) }, 1) }; say $!.^name; say $!.reason"#, "X::Invalid::ComputedValue\nBagHash cannot be nested and so does not support multi-level categorization\n"),
		PrintedCase(#"try { SetHash.new.classify-list({ 1 }, 1) }; say $!.^name"#, "X::Method::NotFound\n"),
	]

	@Test("the forms that take a list add to the invocant", arguments: GroupingListFormProgramTests.cases)
	func listForms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: pairup")
struct PairupProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (:a(1), "b", 2).pairup.raku"#, "(:a(1), :b(2)).Seq\n"),
		PrintedCase(#"my %h = x => 1; say (%h, "k", 2).pairup.raku"#, "(:x(1), :k(2)).Seq\n"),
		PrintedCase(#"my %h = x => 1; say ($%h, 2).pairup.raku"#, "({:x(1)} => 2,).Seq\n"),
		PrintedCase(#"my $s = (1,2,3).pairup; say "made"; try { $s.eager }; say $!.^name"#, "made\nX::Pairup::OddNumber\n"),
		PrintedCase(#"try { (1,2,3).pairup.eager }; say $!.message"#, "Odd number of elements found for .pairup()\n"),
		PrintedCase(#"say Int.pairup.raku"#, "().Seq\n"),
		PrintedCase(#"say ().pairup.raku"#, "().Seq\n"),
		PrintedCase(#"my $x = 1; my $p = (:a($x),).pairup.head; $x = 2; say $p.value"#, "1\n"),
	]

	@Test("pairup makes pairs of the values and takes pairs as they are", arguments: PairupProgramTests.cases)
	func pairup(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the text of pairs and of hashes with object keys")
struct PairTextProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say (True => 1).raku; say (True => False).raku"#, ":True(1)\n:!True\n"),
		PrintedCase(#"say ((True) => 1).raku; say ((True) => False).raku"#, "Bool::True => 1\nBool::True => Bool::False\n"),
		PrintedCase(#"say Pair.new(True, 1).raku; say Pair.new(Any, 1).raku; say Pair.new(Str, 1).raku"#, "Bool::True => 1\n(Any) => 1\n(Str) => 1\n"),
		PrintedCase(#"say ((Int) => 1).raku; say ((Nil) => 1).raku"#, "(Int) => 1\n(Nil) => 1\n"),
		PrintedCase(#"say ((a => 1) => 2).raku; say (:a(:b(1))).raku"#, "(:a(1)) => 2\n:a(:b(1))\n"),
		PrintedCase(#"say ((1, 2) => 3).raku; say (5 => "a").raku"#, "(1, 2) => 3\n5 => \"a\"\n"),
		PrintedCase(#"say Pair.new("a b", 1).raku; say Pair.new("1a", 1).raku; say Pair.new("", 1).raku"#, "\"a b\" => 1\n\"1a\" => 1\n\"\" => 1\n"),
		PrintedCase(#"say Pair.new("a-b", 1).raku; say Pair.new("A::B", 1).raku"#, ":a-b(1)\n\"A::B\" => 1\n"),
		PrintedCase(#"say (:a).raku; say (:!a).raku"#, ":a\n:!a\n"),
		PrintedCase(#"say ((Nil) => 1).gist; say ((Int) => 1).gist; say ((a => 1) => 2).gist"#, "Nil => 1\n(Int) => 1\n(a => 1) => 2\n"),
		PrintedCase(#"my %h{Any}; %h{True} = 1; say %h.raku; say %h.gist"#, "(my Any %{Any} = Bool::True => 1)\n{True => 1}\n"),
		PrintedCase(#"my %h{Any}; say %h.raku"#, "(my Any %{Any})\n"),
		PrintedCase(#"my %h{Any}; %h{Any} = 1; say %h.raku"#, "(my Any %{Any} = (Any) => 1)\n"),
		PrintedCase(#"my %h{Int}; %h{5} = 1; say %h.raku"#, "(my Any %{Int} = 5 => 1)\n"),
		PrintedCase(#"my Int %h{Str}; %h<a> = 1; say %h.raku"#, "(my Int %{Str} = :a(1))\n"),
		PrintedCase(#"my $h = :{ (1,2) => 3 }; say $h.raku"#, "$(my Mu %{Mu} = (1, 2) => 3)\n"),
		PrintedCase(#"say :{ a => 1 }.^name; say :{ a => 1 }.raku"#, "Hash[Mu,Mu,Any]\n(my Mu %{Mu} = :a(1))\n"),
		PrintedCase(#"my %h := :{}; %h<a> = 1; my %g = %h; say %g.raku"#, "{:a(1)}\n"),
	]

	@Test("keys that are not plain words are written so that they read back", arguments: PairTextProgramTests.cases)
	func text(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
