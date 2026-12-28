// `multi method`: the candidates of the whole MRO, the choice among them,
// only and proto methods, the definedness of the invocant and the messages.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: multi methods")
struct MultiMethodProgramTests {
	static let candidateCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f($x) { "A" }; multi method f(Int $x) { "AI" } }; class B is A { multi method f(Str $x) { "BS" } }; say B.f(1), ' ', B.f("a"), ' ', B.f(1.5), ' ', A.f("a")"#, "AI BS A A\n"),
		PrintedCase(#"class A { multi method f(Int $x where * > 5) { "A5" } }; class B is A { multi method f(Int $x) { "BI" } }; say B.f(9), B.f(1)"#, "A5BI\n"),
		PrintedCase(#"class A { multi method f($x, $y?) { "A" } }; class B is A { multi method f($x) { "B" } }; say B.f(1), B.f(1, 2)"#, "BA\n"),
		PrintedCase(#"class A { multi method f(:$a!) { "Aa" } }; class B is A { multi method f() { "B" } }; say B.f, B.f(:a), B.f(:b)"#, "BBB\n"),
		PrintedCase(#"class A { multi method f() { "A" } }; class B is A { multi method f(:$a!) { "Ba" } }; say B.f, ' ', B.f(:a), ' ', B.f(:b)"#, "A Ba A\n"),
		PrintedCase(#"class A { multi method f(Int) { "AI" } }; class B is A { }; class C is B { multi method f(Str) { "CS" } }; say C.f(1), C.f("a")"#, "AICS\n"),
		// Only the candidates of the first parent with a dispatcher.
		PrintedCase(#"class P { multi method f(Int) { "PI" } }; class Q { multi method f(Str) { "QS" } }; class X is P is Q { multi method f(Rat) { "XR" } }; say X.f(1), X.f(1.5); try X.f("a"); say $!.^name"#, "PIXR\nX::Multi::NoMatch\n"),
		PrintedCase(#"class P { multi method f(Int) { "PI" } }; class Q { multi method f(Str) { "QS" } }; class X is P is Q { }; say X.f(1); try X.f("a"); say $!.^name"#, "PI\nX::Multi::NoMatch\n"),
		// A plain method between two dispatchers is passed over.
		PrintedCase(#"class G { multi method f(Int $x) { "GI" } }; class A is G { method f($x) { "A" } }; class B is A { multi method f(Str $x) { "BS" } }; say B.f("a"), B.f(1)"#, "BSGI\n"),
		PrintedCase(#"class P { multi method f(Int) { "PI" } }; role R { multi method f(Str) { "RS" } }; class A is P does R { }; say A.f(1), A.f("a")"#, "PIRS\n"),
		PrintedCase(#"role R { multi method f(Int) { "RI" } }; class A does R { multi method f(Int) { "AI" } }; say A.f(1), ' ', A.^lookup("f").candidates.elems"#, "AI 1\n"),
		PrintedCase(#"class A { multi method f(Int) { "AI" } }; my $o = A.new but role { multi method f(Str) { "RS" } }; say $o.f("a"), $o.f(1)"#, "RSAI\n"),
		PrintedCase(#"class A { multi method f(Int) { } }; class B is A { multi method f(Str) { } }; say B.^lookup("f").candidates.elems, B.can("f").elems, A.^lookup("f").candidates.elems"#, "221\n"),
		PrintedCase(#"class A { multi method f(Int) { "I" }; multi method f(Str) { "S" } }; my $m = A.^lookup("f"); say $m(A, 1), A.$m("a"), $m.cando(\(A, 1)).elems"#, "IS1\n"),
		// The candidates of the class come before those of its roles.
		PrintedCase(#"role R { multi method d(Str $x) { "S" } }; role S { multi method d(Int $x) { "I" } }; class M does R does S { multi method d(Any $x) { "a" } }; say M.^lookup("d").candidates.elems, ' ', M.^lookup("d").candidates[0].signature.raku; say M.d(1), M.d("a"), M.d(1.5)"#, "3 :(M $:: $x, *%_)\nISa\n"),
	]

	@Test("candidates of the whole MRO", arguments: MultiMethodProgramTests.candidateCases)
	func candidates(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let choiceCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f(Int $x) { "1" }; multi method f(Int $y) is default { "2" } }; say A.f(1)"#, "2\n"),
		PrintedCase(#"class A { multi method f(Int $x, $y) { "1" }; multi method f($x, Int $y) { "2" } }; say A.f(1, "a")"#, "1\n"),
		// The invocant counts: of equal parameters the subclass wins.
		PrintedCase(#"class A { multi method f(Int $x) is default { "A" } }; class B is A { multi method f(Int $y) { "B" } }; say B.f(1)"#, "B\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "A1" }; multi method f(Int $y) { "A2" } }; class B is A { multi method f(Int $z) { "B" } }; say B.f(1)"#, "B\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "A1" } }; class B is A { multi method f(Int $z) { "B" } }; class C is B { multi method f(Str $z) { "C" } }; say C.f(1)"#, "B\n"),
		PrintedCase(#"class A { multi method f(Int $x where 1..9) { "A" } }; class B is A { multi method f(Int $x where 1..5) { "B" } }; say B.f(3), B.f(7)"#, "BA\n"),
		PrintedCase(#"class A { multi method f(Int $a) { 1 }; multi method f(5) { 2 }; multi method f($x where 7) { 3 } }; say A.f(5), A.f(7)"#, "21\n"),
	]

	@Test("the choice among the candidates", arguments: MultiMethodProgramTests.choiceCases)
	func choice(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ambiguousCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f(Int $x) { }; multi method f(Int $y) { } }; try A.f(1); say $!.^name; say $!.message.lines[0]; say $!.message.contains('(A $:: Int $x, *%_)'), ' ', $!.message.contains('(A $:: Int $y, *%_)')"#, "X::Multi::Ambiguous\nAmbiguous call to 'f(A: Int)'; these signatures all match:\nTrue True\n"),
		PrintedCase(#"class A { multi method f(Int $x, $y) { }; multi method f($x, Int $y) { } }; try A.f(1, 2); say $!.message.lines[0]"#, "Ambiguous call to 'f(A: Int, Int)'; these signatures all match:\n"),
		// A wider parameter in the subclass ties with a narrower one of the parent.
		PrintedCase(#"class A { multi method f(Int $x) { } }; class B is A { multi method f($x) { } }; try B.f(1); say $!.^name; say $!.message.lines[0]; say $!.message.contains('(A $:: Int $x, *%_)'), ' ', $!.message.contains('(B $:: $x, *%_)')"#, "X::Multi::Ambiguous\nAmbiguous call to 'f(B: Int)'; these signatures all match:\nTrue True\n"),
		PrintedCase(#"class A { multi method f(Int $x, $y) { } }; class B is A { multi method f($x, Int $y) { } }; try B.f(1, 2); say $!.message.lines[0]"#, "Ambiguous call to 'f(B: Int, Int)'; these signatures all match:\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "A1" }; multi method f(Int $y) { "A2" } }; class B is A { multi method f(Str $z) { "B" } }; try B.f(1); say $!.^name; say B.f("a")"#, "X::Multi::Ambiguous\nB\n"),
		PrintedCase(#"class A { multi method f(Int $a) { }; multi method f(Int $b) { } }; try A.new.f(1); say $!.dispatcher.name, ' ', $!.capture.list.elems, ' ', $!.ambiguous.elems"#, "f 2 2\n"),
	]

	@Test("an ambiguous call", arguments: MultiMethodProgramTests.ambiguousCases)
	func ambiguous(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let onlyCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f(Int $x) { "AI" } }; class B is A { method f { "B" } }; say B.f; try B.f(1); say $!.^name"#, "B\nX::AdHoc\n"),
		PrintedCase(#"class A { method f($x) { "A" } }; class B is A { proto method f(|) {*}; multi method f(Int $x) { "BI" } }; say B.f(1); try B.f("a"); say $!.^name"#, "BI\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { has $.f = 3 }; class B is A { multi method f(Int $x) { "BI" } }; say B.new.f(1); try B.new.f; say $!.^name"#, "BI\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "AI" } }; class B is A { has $.f = 3 }; say B.new.f; try B.new.f(1); say $!.^name"#, "3\nX::AdHoc\n"),
		// A multi removes the accessor of its own class.
		PrintedCase(#"class A { has $.f = 3; multi method f(Int $x) { "AI" } }; say A.new.f(1); try A.new.f; say $!.^name"#, "AI\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { method f($x) { "A" } }; class B is A { multi method f(Int $x) { "BI" ~ callsame } }; say B.f(1); try B.f("a"); say $!.^name"#, "BIA\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi method f(Int $x) { "AI" } }; class B is A { method f($x) { "B" ~ callsame } }; say B.f(1); try B.f("a"); say $!.^name"#, "BAI\nX::Multi::NoMatch\n"),
		PrintedCase(#"class B { multi method uc { "mine" } }; say B.uc"#, "mine\n"),
		PrintedCase(#"class C is Str { multi method uc(Int $x) { "C$x" } }; say C.new(value => "a").uc(1)"#, "C1\n"),
		PrintedCase(#"class A is Int { multi method abs(Int $x) { "A$x" } }; say A.new(-5).abs(1); try A.new(-5).abs; say $!.^name"#, "A1\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { multi method gist(A:D:) { "obj" }; multi method Str(A:D:) { "str" } }; say A.new.gist, ' ', A.gist, ' ', "{A.new}""#, "obj (A) str\n"),
	]

	@Test("plain methods against multi methods", arguments: MultiMethodProgramTests.onlyCases)
	func only(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let mixedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; role R { method f { } }; class A does R { multi method f(Int) { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'f' when an only method is also in the package 'A'"),
		RaisedCase(#"say 'x'; role R { multi method f(Int) { } }; class A does R { method f { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'f' when an only method is also in the package 'A'"),
		RaisedCase(#"say 'x'; role R { multi method f(Int) { } }; role S { method f { } }; class A does R does S { }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'f' when an only method is also in the package 'A'"),
	]

	@Test("a plain and a multi method of one class", arguments: MultiMethodProgramTests.mixedCases)
	func mixed(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let protoCases: [PrintedCase] = [
		PrintedCase(#"class A { proto method f($x) {*}; multi method f(Int $x) { "I" } }; say A.f(1)"#, "I\n"),
		// The body of a proto applies to the candidates of a subclass.
		PrintedCase(#"class A { proto method f(|) { "<" ~ {*} ~ ">" }; multi method f(Int $x) { "I" } }; class B is A { multi method f(Str $x) { "S" } }; say A.f(1), B.f("a"), B.f(1)"#, "<I><S><I>\n"),
		// A proto of the subclass cuts off the candidates of the parent.
		PrintedCase(#"class A { proto method f(|) { "<" ~ {*} ~ ">" }; multi method f(Int $x) { "AI" } }; class B is A { proto method f(|) { "[" ~ {*} ~ "]" }; multi method f(Str $x) { "BS" } }; say B.f("a"); try B.f(1); say $!.^name"#, "[BS]\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { proto method f(|) { "only proto" } }; say A.f, ' ', A.f(1)"#, "only proto only proto\n"),
		// A proto checks the number of arguments, not their types.
		PrintedCase(#"class A { proto method f(Int $x) {*}; multi method f($x) { "M" } }; say A.f(1), A.f("a")"#, "MM\n"),
	]

	@Test("proto methods", arguments: MultiMethodProgramTests.protoCases)
	func proto(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let definednessCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f(A:U:) { "U" }; multi method f(A:D:) { "D" } }; class B is A { }; say A.f, A.new.f, B.f, B.new.f"#, "UDUD\n"),
		PrintedCase(#"class A { multi method f(::?CLASS:U:) { "U" }; multi method f(::?CLASS:D: $x) { "D$x" } }; say A.f, A.new.f(1); try A.new.f; say $!.^name; try A.f(1); say $!.^name"#, "UD1\nX::Multi::NoMatch\nX::Multi::NoMatch\n"),
		PrintedCase(#"class A { method f(A:D:) { "D" } }; say A.new.f"#, "D\n"),
		PrintedCase(#"class P { multi method f { "P" } }; class A is P { multi method f(A:D:) { "D" } }; say A.new.f, A.f"#, "DP\n"),
		PrintedCase(#"say Capture.elems, Range.elems, Any.elems, List.elems, Str.elems, Array.elems"#, "111111\n"),
		PrintedCase(#"say Range.Bool, ' ', Range.gist, ' ', Range.raku, ' ', Range.keys.raku; say Capture.Bool, ' ', Capture.gist, ' ', Capture.raku, ' ', Capture.keys.raku"#, "False (Range) Range ()\nFalse (Capture) Capture ()\n"),
		PrintedCase(#"quietly { say Range.Str.raku, ' ', Range.Numeric, ' ', Capture.Str.raku, ' ', Capture.Numeric }"#, "\"\" 0 \"\" 0\n"),
	]

	@Test("definedness of the invocant", arguments: MultiMethodProgramTests.definednessCases)
	func definedness(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let concretenessCases: [PrintedCase] = [
		PrintedCase(#"class A { method f(A:D:) { } }; try A.f; say $!.^name; say $!.message.lines.join(' ')"#, "X::Parameter::InvalidConcreteness\nInvocant of method 'f' must be an object instance of type 'A', not a type object of type 'A'. Did you forget a '.new'?\n"),
		PrintedCase(#"class A { method f(A:U:) { } }; try A.new.f; say $!.^name; say $!.message.lines.join(' ')"#, "X::Parameter::InvalidConcreteness\nInvocant of method 'f' must be a type object of type 'A', not an object instance of type 'A'. Did you forget a 'multi'?\n"),
		PrintedCase(#"class A { method f(A:D:) { } }; try A.f; say $!.routine, ' ', $!.expected, ' ', $!.got, ' ', $!.should-be-concrete, ' ', $!.param-is-invocant"#, "f A A True True\n"),
		// The plain `:D` method hides the one of the parent.
		PrintedCase(#"class P { method f { "P" } }; class A is P { method f(A:D:) { "D" } }; say A.new.f; try A.f; say $!.^name"#, "D\nX::Parameter::InvalidConcreteness\n"),
		PrintedCase(#"class P { method f { "P" } }; class A is P { multi method f(A:D:) { "D" } }; say A.new.f; try A.f; say $!.^name"#, "D\nX::Multi::NoMatch\n"),
	]

	@Test("an invocant of the wrong definedness", arguments: MultiMethodProgramTests.concretenessCases)
	func concreteness(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let messageCases: [RaisedCase] = [
		RaisedCase(#"class A { multi method f(Int $x) { } }; A.new.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:D: Str:D); none of these signatures matches:\n    (A $:: Int $x, *%_)"),
		RaisedCase(#"class A { multi method f(Int $x) { } }; A.f"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U: ); none of these signatures matches:\n    (A $:: Int $x, *%_)"),
		RaisedCase(#"class A { multi method f($) { } }; A.f: :foo(42)"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U: :foo(Int)); none of these signatures matches:\n    (A $:: $, *%_)"),
		RaisedCase(#"class A { multi method f($) { } }; A.f(Int, Any, [1], (1, 2), {a => 1})"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U: Int:U, Any:U, Array:D, List:D, Hash:D); none of these signatures matches:\n    (A $:: $, *%_)"),
		// The signature of an inherited candidate names its own class, and
		// those come first.
		RaisedCase(#"class A { multi method f(Int) { } }; class B is A { }; B.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f(B:U: Str:D); none of these signatures matches:\n    (A $:: Int, *%_)"),
		RaisedCase(#"class A { multi method f(Int) { } }; class B is A { multi method f(Rat) { } }; B.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f(B:U: Str:D); none of these signatures matches:\n    (A $:: Int, *%_)\n    (B $:: Rat, *%_)"),
		RaisedCase(#"class A { multi method f(Int $a, $b?, *@c, :$d, *%e --> Str) { } }; A.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U: Str:D); none of these signatures matches:\n    (A $:: Int $a, $b?, *@c, :$d, *%e --> Str)"),
		// With a literal or a condition the values are shown, not the types.
		RaisedCase(#"class A { multi method f(Int $a) { }; multi method f(5) { }; multi method f($x where 7) { } }; A.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f((A): a); none of these signatures matches:\n    (A $:: Int $a, *%_)\n    (A $:: 5, *%_)\n    (A $:: $x where { ... }, *%_)"),
		RaisedCase(#"class A { multi method f(Int $x, Str :$n!) { }; multi method f(Str $x is rw) { } }; A.f("a")"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U: Str:D); the following candidates\nmatch the type but require mutable arguments:\n    (A $:: Str $x is rw, *%_)\n\nThe following do not match for other reasons:\n    (A $:: Int $x, Str :$n!, *%_)"),
		RaisedCase(#"class A { proto method f(|) {*} }; A.f"#, "X::Multi::NoMatch", "Cannot resolve caller f(A:U); Routine does not have any candidates.  Is only the proto defined?"),
	]

	@Test("the message of a call that nothing fits", arguments: MultiMethodProgramTests.messageCases)
	func message(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"class A { multi method f(Int) { } }; try A.new.f("a"); say $!.^name, ' ', $!.dispatcher.name, ' ', $!.dispatcher.^name, ' ', $!.capture.list.elems"#, "X::Multi::NoMatch f Method 2\n")
	]

	@Test("the fields of a call that nothing fits", arguments: MultiMethodProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
