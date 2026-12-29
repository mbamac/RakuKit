// The class that stands in for a role: what a method call on a role does, the
// names that do not make one, and a role as the parent of a class.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a method call on a role")
struct RolePunCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { method m { self.^name } }; say R.m, " ", R.new.^name"#, "R R\n"),
		PrintedCase(#"role R { }; say R.new.WHAT === R.new.WHAT, " ", R.^pun === R.new.WHAT, " ", R.new.WHAT === R"#, "True True False\n"),
		PrintedCase(#"role R[::T] { }; say R[Int].new.^name"#, "R[Int]\n"),
		PrintedCase(#"role R { }; say R.new ~~ R, " ", R ~~ R.^pun, " ", R.new.isa(R), " ", R.WHAT === R"#, "True False False True\n"),
		PrintedCase(#"role R { }; say R.^pun.^mro.map(*.^name).join(" ")"#, "R Any Mu\n"),
		PrintedCase(#"class P { }; role R is P { }; say R.new.^mro.map(*.^name).join(" ")"#, "R P Any Mu\n"),
		PrintedCase(#"role R { method m { self === R.^pun } }; say R.m"#, "True\n"),
		PrintedCase(#"role R { method m { 1 } }; say R.?nope, " ", R.?m, " ", R."m"()"#, "Nil 1 1\n"),
		PrintedCase(#"role R { method CALL-ME($x) { "called $x" } }; say R(5)"#, "called 5\n"),
		PrintedCase(#"role R { }; my $o = R.new; say R($o) === $o"#, "True\n"),
		PrintedCase(#"role R { method AT-POS($i) { "at $i" } }; my $r = R; say $r[1]"#, "at 1\n"),
		PrintedCase(#"role R is Int { }; say R.new, " ", R.new.^mro.map(*.^name).join(" ")"#, "0 R Int Cool Any Mu\n"),
		PrintedCase(#"say Positional.new.^name, " ", Real.new.^name"#, "Positional Real\n"),
	]

	@Test("the role is turned into a class of its name", arguments: RolePunCallProgramTests.cases)
	func pun(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The role has a stub, so a call that made the class would fail.
	static let keptCases: [PrintedCase] = [
		PrintedCase(#"role R { method m { ... } }; say R.^name, " ", R.defined, " ", R.so, " ", R.Bool, " ", R.not"#, "R False False False True\n"),
		PrintedCase(#"role R { method m { ... } }; say R.gist, " ", R.raku, " ", R.ACCEPTS(Int)"#, "(R) R False\n"),
		PrintedCase(#"role R { method m { ... } }; R.sink; R.item; R.WHICH; R.WHERE; R.WHY; say "ok""#, "ok\n"),
		PrintedCase(#"role R { method m { ... } }; my $x = R // 5; say $x, " ", ?(R === R), " ", (a => R).value === R"#, "5 True True\n"),
		// The method of the role itself is not asked for these names.
		PrintedCase(#"role R { method defined { "mine" }; method gist { "mine" } }; say R.defined, " ", R.gist"#, "False (R)\n"),
	]

	@Test("some names are answered without a class", arguments: RolePunCallProgramTests.keptCases)
	func kept(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { method m { ... } }; R.new"#, "X::AdHoc", "Method 'm' must be implemented by R because it is required by roles: R."),
		RaisedCase(#"role R { method m { 1 } }; R.nosuch"#, "X::Method::NotFound", nil),
	]

	@Test("a call that cannot be answered", arguments: RolePunCallProgramTests.errorCases)
	func failed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a role as the parent of a class")
struct RolePunParentProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"role R { method m { "R" } }; class C is R { method m { "C>" ~ callsame() } }; say C.m"#, "C>R\n"),
		PrintedCase(#"role R[$v] { method v { $v } }; class C is R[3] { }; say C.v, " ", C ~~ R, " ", C ~~ R[3], " ", C.^mro.map(*.^name).join(" ")"#, "3 True True C R[Int] Any Mu\n"),
		PrintedCase(#"role R[$v] { }; class C is R[3] { }; say C.^mro[1] === R[3].^pun"#, "True\n"),
		PrintedCase(#"role R[$v] { method v { $v } }; class C { also is R[3] }; say C.v"#, "3\n"),
		PrintedCase(#"role R[$v] { }; class C is R[3] is R[4] { }; say C.^mro.elems"#, "5\n"),
		PrintedCase(#"role R { submethod BUILD { print "build " } }; class C is R { }; C.new; say "end""#, "build end\n"),
		PrintedCase(#"role R { method m { 1 } }; class C is R does R { }; say C.m"#, "1\n"),
		PrintedCase(#"role R { method m { "R" } }; class C is R { method m { "C" } }; say C.new.R::m"#, "R\n"),
	]

	@Test("the parent is the class that stands in for the role", arguments: RolePunParentProgramTests.cases)
	func parent(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"role R { method m { ... } }; class C is R { method m { 1 } }"#, "X::AdHoc", "Class C can't pun role R because it has required methods: m. Did you mean to use \"does\" instead?"),
	]

	@Test("a role with a stub cannot be a parent", arguments: RolePunParentProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
