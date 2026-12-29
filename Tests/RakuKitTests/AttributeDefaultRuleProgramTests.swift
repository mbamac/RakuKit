// Default values of attributes beyond the construction order: variables declared
// in a default, `is default`, where `has` may stand, and `where`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: what a default value of an attribute sees")
struct AttributeDefaultRuleProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a = do { say "a"; 1 }; has $.b = do { say "b"; 2 }; has $.c = do { say "c"; 3 } }; A.new(b => 1)"#, "a\nc\n"),
		PrintedCase(#"class A { my $n = 0; has $.id = ++$n }; say A.new.id, A.new.id, A.new(id => 9).id, A.new.id"#, "1293\n"),
		PrintedCase(#"class A { has $.a = $_ }; $_ = 5; say A.new.a.raku"#, "Any\n"),
		PrintedCase(#"class A { has $.a = (state $n = 0)++ }; say A.new.a, A.new.a"#, "01\n"),
		PrintedCase(#"class A { has $.a = 5 if True }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { has $.a = return 5 }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { has $.a = die "x" }; try A.new; say $!.message; say A.new(a => 1).a"#, "x\n1\n"),
		PrintedCase(#"class A { has $.a = self }; my $o = A.new; say $o.a === $o"#, "True\n"),
		PrintedCase(#"class A { has $.a = self.^name; has $.b = ::?CLASS.^name; has $.c = $?CLASS.^name }; class B is A { }; say B.new"#, "B.new(a => \"B\", b => \"A\", c => \"A\")\n"),
		PrintedCase(#"class A { has Int $.a .= new(5) }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { has Array $.a .= new(1, 2) }; my $x = A.new; $x.a.push(3); say $x.a, A.new.a"#, "[1 2 3][1 2]\n"),
		PrintedCase(#"class A { has @.a = lazy 1..Inf }; say A.new.a[3], " ", A.new.a.is-lazy"#, "4 True\n"),
		PrintedCase(#"class A { has $.a = *+1 }; say A.new.a.(4)"#, "5\n"),
		PrintedCase(#"class A { has $!x; my $m = method { $!x.raku }; method g { $m } }; say A.g.(A.new)"#, "Any\n"),
	]

	@Test("an expression is run when the object is built", arguments: AttributeDefaultRuleProgramTests.cases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A variable declared in a default belongs to the body of the class.
	static let declaredCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.foo = my $x = 5; method bar { $x } }; say A.new.bar"#, "5\n"),
		PrintedCase(#"class A { has $.foo = (my $x = 5) + 1; method bar { $x } }; say A.new.foo, A.new.bar"#, "65\n"),
		PrintedCase(#"class A { has $.foo = my $x = 5; method bar { $x.raku } }; say A.bar; say A.new(foo => 3).bar"#, "Any\nAny\n"),
		PrintedCase(#"class A { has $.foo = my $x = 5; method set { $x = 9 }; method bar { $x } }; my $o = A.new; $o.set; say $o.bar; A.new; say $o.bar"#, "9\n5\n"),
		PrintedCase(#"class A { my $x; has $.foo = $x = 5; method bar { $x } }; say A.new.bar"#, "5\n"),
		PrintedCase(#"class A { has $.foo = do { my $x = 5; $x + 1 } }; say A.new.foo"#, "6\n"),
	]

	@Test("a my variable of a default is seen by the methods", arguments: AttributeDefaultRuleProgramTests.declaredCases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let isDefaultCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a is default(42) }; say A.new.a, A.new(a => Nil).a; say A.new"#, "4242\nA.new(a => 42)\n"),
		PrintedCase(#"class A { has $.a is default(42) = 7; method n { $!a = Nil; $!a } }; say A.new.a, A.new.n"#, "742\n"),
		PrintedCase(#"class A { has $.a is default(do { say "d"; 4 }) }; say "after"; A.new; A.new"#, "d\nafter\n"),
		PrintedCase(#"class A { has @.a is default(7) }; say A.new.a, A.new.a[2]; my $o = A.new; $o.a[1] = 3; say $o.a"#, "[]7\n[7 3]\n"),
		PrintedCase(#"class A { has %.a is default(7) }; say A.new.a, A.new.a<x>"#, "{}7\n"),
		PrintedCase(#"class A { has $!a is default(4); method g { $!a } }; say A.new.g"#, "4\n"),
		PrintedCase(#"class A { has $.a is default(4) is rw }; my $o = A.new; $o.a++; say $o.a"#, "5\n"),
		PrintedCase(#"class A { has $.a is default(4) is required }; try A.new; say $!.^name; say A.new(a => Nil).a"#, "X::Attribute::Required\n4\n"),
		PrintedCase(#"class A { has Int() $.a is default("4") }; say A.new.a.raku"#, "4\n"),
		PrintedCase(#"class A { has $.a is default(4) }; say A.new.clone(a => Nil).a"#, "4\n"),
		PrintedCase(#"class A { has int $.a is default(4) }; say A.new.a"#, "4\n"),
		PrintedCase(#"role R[$d] { has $.a is default($d) }; class A does R[6] { }; say A.new.a"#, "6\n"),
	]

	@Test("is default is the empty value of the container", arguments: AttributeDefaultRuleProgramTests.isDefaultCases)
	func isDefault(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let isDefaultRefusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has Int $.a is default(Nil) }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Nil (Nil) to attribute '$!a', it expects: Int"),
		RaisedCase(#"say 'x'; class A { has Int @.a is default("x") }"#, "X::TypeCheck::Attribute::Default", "Can never assign default value Str (\"x\") to attribute '@!a', it expects: Int"),
	]

	@Test("a value of is default of the wrong type", arguments: AttributeDefaultRuleProgramTests.isDefaultRefusedCases)
	func isDefaultRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let placeCases: [PrintedCase] = [
		PrintedCase(#"class A { { has $.a = 5 } }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { if False { has $.a = 5 } }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { sub f { has $.x = 7 } }; say A.new.x"#, "7\n"),
		PrintedCase(#"class A { method m { has $.x = 7 } }; say A.new.x"#, "7\n"),
		PrintedCase(#"class A { has $!a; has @!a; method m { $!a.raku, @!a.raku } }; say A.new.m"#, "(Any [])\n"),
		PrintedCase(#"class A { has $.a-b'c = 5 }; say A.new(a-b'c => 7)"#, "A.new(a-b'c => 7)\n"),
		PrintedCase(#"class A { has $.WHAT = 5; has $.new = 6 }; say 5"#, "5\n"),
		PrintedCase(#"class A { has $.a where { $_ > 3 } = 5 }; say A.new.a; try A.new(a => 1); say $!.^name"#, "5\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has $.b where * > 3 }; say A.new(b => 4).b; try A.new(b => 1); say $!.^name"#, "4\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { has $.a = 42; has $.b where *.so = $!a + 1 }; say A.new.b"#, "43\n"),
	]

	@Test("has may stand anywhere inside a class", arguments: AttributeDefaultRuleProgramTests.placeCases)
	func places(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let placeRefusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; module M { has $.x }"#, "X::Attribute::Package", "A module cannot have attributes, but you tried to declare '$.x'"),
		RaisedCase(#"say 'x'; package P { has $.x }"#, "X::Attribute::Package", "A package cannot have attributes, but you tried to declare '$.x'"),
		RaisedCase(#"say 'x'; class A { module M { has $.x } }"#, "X::Attribute::Package", "A module cannot have attributes, but you tried to declare '$.x'"),
		RaisedCase(#"say 'x'; sub f { has $.x }"#, "X::Attribute::NoPackage", "You cannot declare attribute '$.x' here; maybe you'd like a class or a role?"),
		RaisedCase(#"say 'x'; class A { has $.a = 5; has $.a = 6 }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"say 'x'; class A { has $.a = 5; has $!a = 6 }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"say 'x'; class A { has $.a; has $a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"say 'x'; class A { has @.a; has &.a }"#, "X::Comp::AdHoc", "Two or more attributes declared that both want an accessor method 'a'"),
		RaisedCase(#"say 'x'; class A { has $; }"#, "X::Comp::AdHoc", "Cannot declare an anonymous 'has' scoped variable"),
		RaisedCase(#"say 'x'; class A { has $?a }"#, "X::Syntax::Variable::Twigil", "Cannot use a '?' twigil on a 'has $?a' variable because it is reserved."),
	]

	@Test("a placeholder, a dynamic or a qualified name cannot be an attribute", arguments: ["class A { has $^a }", "class A { has $*a }", "class A { has $A::x }"])
	func strangeNames(_ source: String) throws {
		try expectNotCompiled(source)
	}

	@Test("has that cannot be", arguments: AttributeDefaultRuleProgramTests.placeRefusedCases)
	func placeRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let selfCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.a; has $.b where $!a }"#, "X::Syntax::NoSelf", "Variable $!a used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { sub f { $!a }; has $!a }"#, "X::Syntax::NoSelf", "Variable $!a used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { has $.a; sub f { $.a } }"#, "X::Syntax::NoSelf", "Variable $.a used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { has $a; sub f { $a } }"#, "X::Syntax::NoSelf", "Variable $a used where no 'self' is available"),
		RaisedCase(#"class A { has $!a = 5; method m { $!a } }; A.m"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		RaisedCase(#"class A { has $!a; method m { $!a = 6 } }; A.m"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		RaisedCase(#"class A { has @!a; method m { @!a.push: 6 } }; A.m"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		RaisedCase(#"class A { has $.a }; A.a"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
	]

	@Test("an attribute where there is no object", arguments: AttributeDefaultRuleProgramTests.selfCases)
	func noSelf(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
