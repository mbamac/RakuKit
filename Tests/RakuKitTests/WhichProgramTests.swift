// `WHICH` of values and of objects, the types `ObjAt` and `ValueObjAt`, and
// the identity operator `===` that compares them: a value type has the text
// `Type|value`, a type object `Type|U<number>`, and a list, a hash, a
// routine or an object of a class its own identity.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of `which.txt` in `t/agents/test-writer/e22/`,
// run one process per line with a time limit in both front-ends. The numbers
// the reference puts in the texts of objects are replaced by `N`, and the
// parts of the texts of a pair, a set or a junction that the reference makes
// with a hash function are not compared: only whether two values are equal.

import RakuKit
import Testing

// Complex numbers (`1+2i`, `τ+i`) are left out until the stage that adds them.
@Suite("Programs: WHICH of values")
struct ValueWhichProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"for 42, -7, 1.5, 1/3, 1e0, -0e0, NaN, Inf, "a", "", "a b", True, False, <42>, <1.5>, v1.2, (1..3), ^3, 1..*, "a".."c" { say .^name, " | ", .WHICH.^name, " | ", .WHICH.Str }"#,
			#"""
			Int | ValueObjAt | Int|42
			Int | ValueObjAt | Int|-7
			Rat | ValueObjAt | Rat|3/2
			Rat | ValueObjAt | Rat|1/3
			Num | ValueObjAt | Num|1
			Num | ValueObjAt | Num|-0
			Num | ValueObjAt | Num|NaN
			Num | ValueObjAt | Num|Inf
			Str | ValueObjAt | Str|a
			Str | ValueObjAt | Str|
			Str | ValueObjAt | Str|a b
			Bool | ValueObjAt | Bool|1
			Bool | ValueObjAt | Bool|0
			IntStr | ValueObjAt | IntStr|Int|42|Str|42
			RatStr | ValueObjAt | RatStr|Rat|3/2|Str|1.5
			Version | ValueObjAt | Version|1.2
			Range | ValueObjAt | Range|1..3
			Range | ValueObjAt | Range|^3
			Range | ValueObjAt | Range|1..Inf
			Range | ValueObjAt | Range|"a".."c"

			"""#),
		PrintedCase("say 2**70; say (2**70).WHICH.^name; say (2**70).WHICH.Str.chars > 4", "1180591620717411303424\nValueObjAt\nTrue\n"),
		PrintedCase(
			#"for (1, 2), [1, 2], {a => 1}, Map.new((a => 1)), (1, 2).Seq, sub {}, -> {} { say .^name, " | ", .WHICH.^name, " | ", .WHICH.Str.subst(/\d+/, "N", :g) }"#,
			"List | ObjAt | List|N\nArray | ObjAt | Array|N\nHash | ObjAt | Hash|N\nMap | ObjAt | Map|N\nSeq | ObjAt | Seq|N\nSub | ObjAt | Sub|N\nBlock | ObjAt | Block|N\n"),
		PrintedCase(
			#"class C { }; my $o = C.new; say $o.WHICH.^name, " | ", $o.WHICH.Str.subst(/\d+/, "N"), " | ", $o.WHICH === $o.WHICH, " | ", C.new.WHICH === C.new.WHICH"#,
			"ObjAt | C|N | True | False\n"),
		PrintedCase(
			#"for Int, Str, Any, Mu, Nil, List, Array, Hash, Bool, Num { say .^name, " | ", .WHICH.^name, " | ", .WHICH.Str.subst(/\d+/, "N") }"#,
			"Int | ValueObjAt | Int|UN\nStr | ValueObjAt | Str|UN\nAny | ValueObjAt | Any|UN\nMu | ValueObjAt | Mu|UN\nNil | ValueObjAt | Nil|UN\nList | ValueObjAt | List|UN\nArray | ValueObjAt | Array|UN\nHash | ValueObjAt | Hash|UN\nBool | ValueObjAt | Bool|UN\nNum | ValueObjAt | Num|UN\n"),
		PrintedCase(
			#"my $a = 1; my $b = 1; say $a.WHICH === $b.WHICH, " ", $a.VAR.WHICH === $b.VAR.WHICH, " ", $a.VAR.WHICH.^name"#,
			"True False ObjAt\n"),
	]

	@Test("the text of WHICH is the type and the value for a value, the identity for an object", arguments: ValueWhichProgramTests.cases)
	func texts(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the types of WHICH and the operator ===")
struct WhichIdentityProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"say 42.WHICH === 42.WHICH, " ", "a".WHICH === ("a" ~ "").WHICH, " ", (1, 2).WHICH === (1, 2).WHICH, " ", [1].WHICH === [1].WHICH, " ", (a => 1).WHICH === (a => 1).WHICH, " ", (1..3).WHICH === (1..3).WHICH"#,
			"True True False False True True\n"),
		PrintedCase(
			#"say 42 === 42, " ", 1.5 === 3/2, " ", 1 === 1.0, " ", "a" === "a", " ", (1, 2) === (1, 2), " ", [1] === [1], " ", (a => 1) === (a => 1), " ", (1..3) === (1..3), " ", Int === Int, " ", 0e0 === -0e0, " ", NaN === NaN"#,
			"True True False True False False True True True False True\n"),
		PrintedCase(
			#"say 42.WHICH.raku; say 42.WHICH.gist; say 42.WHICH.Str.raku; say "x".WHICH.raku"#,
			#"ValueObjAt.new("Int|42")\#nInt|42\#n"Int|42"\#nValueObjAt.new("Str|x")\#n"#),
		PrintedCase(
			#"say ObjAt.new("Int|42") === 42.WHICH; say ValueObjAt.new("Int|42") === 42.WHICH; say ValueObjAt.^mro.map(*.^name)"#,
			"False\nTrue\n(ValueObjAt ObjAt Any Mu)\n"),
		PrintedCase(
			#"say 42.WHICH eq "Int|42", " ", 42.WHICH ~~ Str, " ", 42.WHICH ~~ ObjAt, " ", 42.WHICH ~~ ValueObjAt"#,
			"True False True True\n"),
		// A hash of objects keeps `42`, `"42"` and `42.0` apart.
		PrintedCase(
			#"my %h{Any}; %h{42} = 1; %h{"42"} = 2; %h{42.0} = 3; say %h.elems, " ", %h.keys.map(*.^name).sort"#,
			"3 (Int Rat Str)\n"),
		PrintedCase(
			#"say "a\tb|c".WHICH.Str.raku; say "a|b".WHICH === "a|b".WHICH"#,
			#""Str|a\tb|c"\#nTrue\#n"#),
		// A class that gives its own `WHICH` is compared by it.
		PrintedCase(
			#"class V { has $.x; multi method WHICH(V:D:) { ValueObjAt.new("V|" ~ $!x) } }; say V.new(:x(1)) === V.new(:x(1)), " ", V.new(:x(1)) eqv V.new(:x(1))"#,
			"True True\n"),
		PrintedCase(
			#"for "rt", 128944, <128944>, 4.5, NaN, ∞, .5, Int, 1..5 { say .WHICH.raku.EVAL === .WHICH }"#,
			String(repeating: "True\n", count: 9)),
	]

	@Test("=== compares the WHICH of its operands, and the text of a WHICH can be made again", arguments: WhichIdentityProgramTests.cases)
	func identity(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let compositeCases: [PrintedCase] = [
		// Pairs of values are equal when their parts are; a pair that holds a variable is its own.
		PrintedCase(
			#"say (a => 1) === (a => 1); my $v = 1; say (a => $v) === (a => 1); say (1 => 2) === (1 => 2); say ("1" => 2) === (1 => 2); say (a => 1) === (a => 2); say (1 => (2 => 3)) === (1 => (2 => 3))"#,
			"True\nFalse\nTrue\nFalse\nFalse\nTrue\n"),
		PrintedCase(
			#"say Map.new((a => 1)).WHICH === Map.new((a => 1)).WHICH; say set(1, 2).WHICH === set(2, 1).WHICH; say set(1, 2).WHICH.^name; say bag(1, 1).WHICH === bag(1, 1).WHICH"#,
			"False\nTrue\nValueObjAt\nTrue\n"),
		PrintedCase(
			#"say set(1, 2).WHICH.raku.EVAL === set(2, 1).WHICH; say SetHash.new(1) === SetHash.new(1); say set(1) === set(1); say (1|2).WHICH.^name"#,
			"True\nFalse\nTrue\nValueObjAt\n"),
		PrintedCase(
			#"say \(1, 2) === \(1, 2); say \(1, :a(2)) === \(1, :a(2)); say \(1, 2) === \(2, 1)"#,
			"True\nTrue\nFalse\n"),
		PrintedCase(
			#"say HyperWhatever.WHICH.^name; say Nil.WHICH.^name; say Nil.WHICH === Nil.WHICH; say Int.WHICH === Int.WHICH; say Int.WHICH === Str.WHICH"#,
			"ValueObjAt\nValueObjAt\nTrue\nTrue\nFalse\n"),
	]

	@Test("pairs, sets, bags, captures and type objects are equal when what they hold is", arguments: WhichIdentityProgramTests.compositeCases)
	func composite(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
