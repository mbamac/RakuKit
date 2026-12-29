// An attribute added by `augment`: objects made later have it, subclasses too.
// `augment` acts when the program is compiled, so an object that the program
// makes above it has the attribute as well. A private one added this way can
// also be set by `new`.

import RakuKit
import Testing

private let monkey = "use MONKEY-TYPING; "

@Suite("Programs: augment that adds attributes")
struct AugmentAttributeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(monkey + #"class A { }; augment class A { has $.t = 1 }; say A.new.t; say A.new(t => 3).t; say A.new"#, "1\n3\nA.new(t => 1)\n"),
		PrintedCase(monkey + #"class A { has $.a = 5 }; augment class A { has $.t = 1 }; say A.new(a => 6).a, A.new.t; say A.^attributes.map(*.name).join(" ")"#, "61\n$!a $!t\n"),
		// A private attribute has no accessor; new sets it.
		PrintedCase(monkey + #"class A { }; augment class A { has $!t = 2; method g { $!t } }; say A.new.g; say A.new(t => 4).g; try A.new.t; say $!.^name"#, "2\n4\nX::Method::NotFound\n"),
		PrintedCase(monkey + #"class A { }; augment class A { has $!t is built(False) = 2; method g { $!t } }; say A.new(t => 4).g"#, "2\n"),
		PrintedCase(monkey + #"class A { has $!p; method p { $!p.raku } }; augment class A { }; say A.new(p => 4).p"#, "Any\n"),
		PrintedCase(monkey + #"class A { }; class B is A { has $.b = 3 }; augment class A { has $.t = 1 }; say B.new.b, B.new.t; say B.new(t => 8).t"#, "31\n8\n"),
		PrintedCase(monkey + #"class A { }; augment class A { has $.t is required }; try A.new; say $!.^name; say A.new(t => 2).t"#, "X::Attribute::Required\n2\n"),
		PrintedCase(monkey + #"class A { }; augment class A { has @.t = 1, 2; has %.h; has int $.n }; say A.new.t; say A.new.h; say A.new.n"#, "[1 2]\n{}\n0\n"),
		PrintedCase(monkey + #"class A { }; augment class A { has Int $.t }; try A.new(t => "x"); say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(monkey + #"class A { }; augment class A { has $.t = 1; submethod TWEAK { say "tweak" }; submethod BUILD { say "build" } }; A.new; say 1"#, "build\ntweak\n1\n"),
		PrintedCase(monkey + #"class A { }; augment class A { my $.t = 1; our $.u = 2 }; say A.t, A.u"#, "12\n"),
		PrintedCase(monkey + #"role R { has $.r = 6; method z { 7 } }; class A { }; augment class A does R { }; say A.new.r, A.new.z"#, "67\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; "# + monkey + #"class A { }; EVAL q[use MONKEY-TYPING; augment class A { has $.t = 1 }]; say A.new.t"#, "1\n"),
	]

	@Test("objects made after the augment have the attribute", arguments: AugmentAttributeProgramTests.cases)
	func added(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let oldObjectCases: [PrintedCase] = [
		PrintedCase(monkey + #"class A { has $.a = 5 }; my $o = A.new; augment class A { has $.t = 1 }; say $o.a; try $o.t; say $!.^name; say $o.raku; say $o.clone.raku"#, "5\nNil\nA.new(a => 5, t => 1)\nA.new(a => 5, t => 1)\n"),
		PrintedCase(monkey + #"class A { has $.a = 5 }; my $o = A.new; augment class A { has $!t = 1; method s { $!t = 3 } }; try $o.s; say $!.^name; say $o.a"#, "Nil\n5\n"),
	]

	@Test("an object made above the augment in the program has the attribute", arguments: AugmentAttributeProgramTests.oldObjectCases)
	func oldObject(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(monkey + #"say 'x'; class A { has $.a }; augment class A { has $.a = 3 }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(monkey + #"say 'x'; class A { has $.a }; augment class A { has $!a = 3 }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(monkey + #"say 'x'; class A { has $!a = 4 }; augment class A { method g { $!a }; method h { $!nosuch } }"#, "X::Attribute::Undeclared", nil),
	]

	@Test("an attribute that exists already is refused", arguments: AugmentAttributeProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
