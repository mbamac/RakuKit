// Types of attributes: the smileys, the pragma `use attributes`, `Mu` and `Nil`,
// hashes with a type of keys, native types, the type of the own class, lists of
// attributes and the traits of the user.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: attributes with a smiley or a type")
struct AttributeSmileyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has Int:U $.a is rw }; say A.new.a.raku; my $o = A.new; try $o.a = 1; say $!.^name"#, "Int\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has Int:D $.a = 1 }; try A.new(a => Int); say $!.^name; try A.new(a => Nil); say $!.^name"#, "X::TypeCheck::Assignment\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has Int:D $.a is required }; say A.new(a => 3).a"#, "3\n"),
		PrintedCase(#"class A { has Int:D $.a is default(3) }; say A.new.a, A.new(a => Nil).a"#, "33\n"),
		PrintedCase(#"class A { has Int:D() $.x }; say A.new.x.raku"#, "Int\n"),
		PrintedCase(#"class A { has Int:D ($.a, $.b) }; say A.new.a.raku, A.new.b.raku; try A.new(a => Int); say $!.^name; say A.new(a => 5).a"#, "IntInt\nX::TypeCheck::Assignment\n5\n"),
		PrintedCase(#"class A { has Int:D @.a }; say A.new.a.elems; say A.new(a => (1, 2)).a; try A.new(a => (Int,)); say $!.^name; say A.new.a[0].raku"#, "0\n[1 2]\nX::TypeCheck::Assignment\nInt\n"),
	]

	@Test("every assignment is checked against the smiley", arguments: AttributeSmileyProgramTests.cases)
	func smileys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let defaultCases: [PrintedCase] = [
		PrintedCase(#"class A { has Int $.a = -4 }; say A.new.a"#, "-4\n"),
		PrintedCase(#"class A { has Int $.a = 1 + 0.5 }; try A.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has Int:D $.a = Int.new.WHAT }; try A.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has Str $.a = "a{1}" }; say A.new.a"#, "a1\n"),
		PrintedCase(#"class A { has Int $.a = Nil }; say A.new.a.raku"#, "Int\n"),
		PrintedCase(#"class A { has Int:D $.a = Nil }; try A.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"subset P of Int where * > 0; class A { has P $.a = -4 }; try A.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"subset P of Int where * > 0; class A { has P $.a }; say A.new.a.raku; try A.new(a => -1); say $!.^name; try A.new(a => "x"); say $!.^name"#, "P\nX::TypeCheck::Assignment\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has Int @.b = 1, 2; has Int %.h = a => 1 }; say A.new.b, A.new.h"#, "[1 2]{a => 1}\n"),
		PrintedCase(#"class A { has @.a = 5; has Int @.b = "x" }; try A.new; say $!.message"#, "Type check failed for an element of @!b; expected Int but got Str (\"x\")\n"),
		PrintedCase(#"class A { has &.a = 5 }; try A.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"role R[::T] { has T $.a = "x" }; class B does R[Int] { }; try B.new; say $!.^name"#, "X::TypeCheck::Assignment\n"),
	]

	@Test("a default that is not known to be wrong is checked when it runs", arguments: AttributeSmileyProgramTests.defaultCases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let neverCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has Int:D $.a = Int }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Int (Int) to attribute '$!a', it expects: Int:D"),
		RaisedCase(#"say 'x'; class A { has Int:D $.a = Str }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (Str) to attribute '$!a', it expects: Int:D"),
		RaisedCase(#"say 'x'; class A { has Int:U $.a = 42 }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Int (42) to attribute '$!a', it expects: Int:U"),
		RaisedCase(#"say 'x'; class A { has Int:U $.a = "x" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '$!a', it expects: Int:U"),
		RaisedCase(#"say 'x'; class A { has Int:_ $.a = "x" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int $.a = 4.5 }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Rat (4.5) to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Num $.a = 5 }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Int (5) to attribute '$!a', it expects: Num"),
		RaisedCase(#"say 'x'; class A { has Int $a = "x" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int $!a = "x" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; role R { has Int $.a = "x" }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int(Str) $.x = 4.5 }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"say 'x'; class A { has Int(Str) $.x = Rat }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"say 'x'; class A { has int $.a = "x" }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"say 'x'; class A { has str $.a = 4 }"#, "X::TypeCheck::Attribute::Default", nil),
	]

	@Test("a default that can never fit is refused when compiling", arguments: AttributeSmileyProgramTests.neverCases)
	func never(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let missingCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has Int:D $a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; role R { has Int:D $.a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; class A { has Any:D $.a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Any:D needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; subset P of Int where * > 0; class A { has P:D $.a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type P:D needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; class A { has Int:foo $.a }"#, "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
		RaisedCase(#"say 'x'; class A { has $.a := 5 }"#, "X::Comp::AdHoc", "Cannot use := to initialize an attribute"),
		RaisedCase(#"say 'x'; class A { has Int:D $.a := Int }"#, "X::Comp::AdHoc", "Cannot use := to initialize an attribute"),
	]

	@Test("a definite type needs a value, and other declarations refused", arguments: AttributeSmileyProgramTests.missingCases)
	func missing(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: use attributes")
struct AttributePragmaProgramTests {
	static let cases: [PrintedCase] = [
		// The pragma adds the smiley to a type written without one.
		PrintedCase(#"use attributes :D; class A { has Int $.a = 1 }; try A.new(a => Int); say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"use attributes :U; class A { has Int $.a }; say A.new.a.raku; try A.new(a => 1); say $!.^name"#, "Int\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"use attributes :D; class A { has Int:_ $.a }; say A.new.a.raku"#, "Int\n"),
		PrintedCase(#"use attributes :D; class A { has Int $.a is default(4) }; say A.new.a"#, "4\n"),
		PrintedCase(#"use attributes :D; class A { has Int $.a is required }; say A.new(a => 3).a"#, "3\n"),
		// Elements of positional and associative attributes.
		PrintedCase(#"use attributes :D; class A { has @.a; has %.h }; say A.new.a.^name; say A.new.h.^name; try A.new(a => (Int,)); say $!.^name; try A.new(h => (b => Int)); say $!.^name"#, "Array[Any:D]\nHash[Any:D]\nX::TypeCheck::Assignment\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"use attributes :D; class A { has Int @.a }; say A.new.a.^name"#, "Array[Int:D]\n"),
		PrintedCase(#"use attributes :D; class A { has $.a = 5 }; say A.new.a; try A.new(a => Int); say $!.^name"#, "5\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"use attributes :D; class A { has &.c }; say A.new.c.^name"#, "Callable\n"),
		// Not the class attribute, variables or parameters.
		PrintedCase(#"use attributes :D; class A { my Int $.x; method m(Int $y?) { $y.raku } }; say A.x.raku, A.new.m; my Int $z; say $z.raku"#, "IntInt\nInt\n"),
		PrintedCase(#"use attributes :D; role R[::T] { has T $.a }; class A does R[Int] { }; say A.new.a.raku"#, "Int\n"),
		// A list of attributes does not take the pragma.
		PrintedCase(#"use attributes :D; class A { has Int ($.a, $.b) }; say A.new.a.raku, A.new(a => Int).a.raku"#, "IntInt\n"),
	]

	@Test("the smiley of the pragma is added to attribute types", arguments: AttributePragmaProgramTests.cases)
	func pragma(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; use attributes :D; class A { has Int $.a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D (implicit :D by pragma) needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; use attributes :D; role R { has Int $.a }"#, "X::Syntax::Variable::MissingInitializer", "Attribute definition of type Int:D (implicit :D by pragma) needs to be marked as required or given an initializer"),
		RaisedCase(#"say 'x'; use attributes :D; class A { has $.a }"#, "X::Syntax::Variable::MissingInitializer", nil),
		RaisedCase(#"say 'x'; use attributes :D; class A { has $!a }"#, "X::Syntax::Variable::MissingInitializer", nil),
		RaisedCase(#"say 'x'; use attributes :U; class A { has $.a = 5 }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"say 'x'; use attributes"#, "X::Pragma::MustOneOf", "'attributes' pragma expects one parameter out of :D, :U or :_."),
		RaisedCase(#"say 'x'; no attributes"#, "X::Pragma::CannotWhat", "'no attributes' is not an option."),
		RaisedCase(#"say 'x'; use attributes "bar""#, "X::Pragma::UnknownArg", "Unknown argument '\"bar\"' specified with the 'attributes' pragma."),
		RaisedCase(#"say 'x'; use attributes :U, :D"#, "X::Pragma::OnlyOne", "The 'attributes' pragma only takes one argument."),
		RaisedCase(#"say 'x'; use attributes :foo"#, "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("what the pragma refuses", arguments: AttributePragmaProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: attributes of special types")
struct AttributeSpecialTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has Mu $.x }; say A.new.x.raku; say A.new(x => 1|2).x.raku"#, "Mu\nany(1, 2)\n"),
		PrintedCase(#"class A { has Int $.x is rw; has $.y is rw is default(3) = 5 }; my $o = A.new(x => 1); $o.x = Nil; $o.y = Nil; say $o.x.raku, $o.y"#, "Int3\n"),
		PrintedCase(#"class A { has $.x; has @!a; has %!h; method n { $!x.VAR.name, @!a.VAR.name, %!h.VAR.name } }; say A.new.n"#, "($!x @!a %!h)\n"),
		// Hashes with a type of keys.
		PrintedCase(#"class A { has %.h{Int} }; say A.new.h.^name; say A.new(h => (1 => 2)).h.keys.head.^name"#, "Hash[Any,Int]\nInt\n"),
		PrintedCase(#"class A { has Int %.h{Str} }; say A.new.h.^name"#, "Hash[Int,Str]\n"),
		PrintedCase(#"class A { has %!h{Int} = 1 => 2; method k { %!h.keyof, %!h{1} } }; say A.new.k"#, "((Int) 2)\n"),
		PrintedCase(#"class A { has %.h{Int(Str)} }; my $o = A.new; $o.h{"3"} = 4; say $o.h.keys.head.raku"#, "3\n"),
		PrintedCase(#"class A { has %.h{Int} }; try A.new(h => ("a" => 1)); say $!.^name"#, "X::TypeCheck::Binding::Parameter\n"),
		// Native types.
		PrintedCase(#"class A { has int $.a is rw }; my $o = A.new; $o.a++; $o.a += 2; say $o.a"#, "3\n"),
		PrintedCase(#"class A { has int $.a }; try A.new.a = 1; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"class A { has int $a; method set { $a = 7 }; method g { $a } }; my $o = A.new; $o.set; say $o.g"#, "7\n"),
		PrintedCase(#"class A { has int $!x = 5; method m { --$!x; $!x++; $!x } }; say A.new.m"#, "5\n"),
		// The own class as a type.
		PrintedCase(#"class A { has A $.attr is rw }; my $o = A.new; say $o.attr.^name; $o.attr .= new; say $o.attr.defined"#, "A\nTrue\n"),
		PrintedCase(#"class B { my B $.attr }; say B.attr.^name"#, "B\n"),
		PrintedCase(#"class Z { has Z @.a }; say Z.new(a => (Z.new,)).a.elems; try Z.new(a => (1,)); say $!.^name"#, "1\nX::TypeCheck::Assignment\n"),
	]

	@Test("Mu, Nil, typed keys, native types and the own class", arguments: AttributeSpecialTypeProgramTests.cases)
	func special(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let classRefusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has int $x; say $x }; 1"#, "X::Syntax::NoSelf", "Variable $x used where no 'self' is available"),
	]

	@Test("an attribute used in the class body", arguments: AttributeSpecialTypeProgramTests.classRefusedCases)
	func classRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: lists of attributes and traits of the user")
struct AttributeTraitUserProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has ($.a is rw, $.b) }; my $o = A.new; $o.a = 1; try $o.b = 1; say $o.a, $!.^name"#, "1X::Assignment::RO\n"),
		PrintedCase(#"class A { has ($.a = 5, $.b) }; say A.new.a, A.new.b.raku"#, "5Any\n"),
		PrintedCase(#"class A { has () }; say A.new"#, "A.new\n"),
		PrintedCase(#"class A { has ($.a, $.b) is default(4) }; say A.new"#, "A.new(a => 4, b => 4)\n"),
		PrintedCase(#"multi trait_mod:<is>(Attribute $a, :$zz!) { say $a.name, " ", $zz }; class A { has ($.a, @.b) is zz }"#, "$!a True\n@!b True\n"),
		PrintedCase(#"multi trait_mod:<is>(Attribute $a, :$zz!) { say $a.name, " ", $zz }; class A { has $.a is zz(5) is zz("q") }"#, "$!a 5\n$!a q\n"),
		PrintedCase(#"multi trait_mod:<is>(Attribute $a, :$zz!) { say $a.type.^name, " ", $a.package.^name }; class A { has Int $.a is zz }; say A.^attributes.elems"#, "Int A\n1\n"),
		PrintedCase(#"multi trait_mod:<is>(Attribute $a, :$zz!) { say "t" }; class A { has $.a is zz }; say "after"; A.new; A.new"#, "t\nafter\n"),
		PrintedCase(#"multi trait_mod:<is>(Attribute $a, :$zz!) { $a.set_rw }; class A { has $.a is zz }; my $o = A.new; $o.a = 3; say $o.a"#, "3\n"),
		PrintedCase(#"class A { has $.a is rw is readonly }; try A.new.a = 1; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(#"class A is rw { has $.a is readonly; has $.b }; my $o = A.new; $o.b = 1; try $o.a = 1; say $o.b, $!.^name"#, "1X::Assignment::RO\n"),
	]

	@Test("traits of a list and traits declared by the program", arguments: AttributeTraitUserProgramTests.cases)
	func traits(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let mixedAttributeCases: [PrintedCase] = [
		PrintedCase(#"role M { method tag { "m" } }; multi trait_mod:<is>(Attribute $a, :$zz!) { $a does M }; class A { has $.a is zz }; say A.^attributes[0].tag"#, "m\n")
	]

	@Test("a role mixed into an attribute object by a trait", arguments: AttributeTraitUserProgramTests.mixedAttributeCases)
	func mixedAttribute(_ testCase: PrintedCase) {
		withKnownIssue("a role mixed into an attribute object by a trait does not stay") {
			try expectListProgram(testCase)
		}
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.a is bar }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'bar' in an attribute declaration."),
		RaisedCase(#"say 'x'; class A { has $.a will bar { } }"#, "X::Comp::Trait::Unknown", nil),
	]

	@Test("an unknown trait of an attribute", arguments: AttributeTraitUserProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let uselessCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!a is rw }"#, "useless use of 'is rw' on $!a"),
		PrintedCase(#"class A { has $!a is readonly }"#, "useless use of 'is readonly' on $!a"),
	]

	@Test("a trait about the accessor of a private attribute is warned about", arguments: AttributeTraitUserProgramTests.uselessCases)
	func useless(_ testCase: PrintedCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(host.errors.text.contains(testCase.printed), "\(host.errors.text.debugDescription)")
	}
}
