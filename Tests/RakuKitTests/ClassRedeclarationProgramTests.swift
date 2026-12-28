// Declaring a name twice: classes and other packages, methods and submethods,
// private and meta methods, attributes, and the names of built-in types that a
// program may take for its own.
//
// Expected values come from running the language, not from the code under
// test.

import Testing

@Suite("Programs: a class or method declared twice")
struct ClassRedeclarationProgramTests {
	static let classCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { }; class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"my class A { }; my class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"our class A { }; my class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"my class A { }; our class A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; { class A { } }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"{ class A { } }; { class A { } }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; role A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; module A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; package A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; grammar A { }"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; subset A of Int"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; enum A <a b>"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A { }; constant A = 3"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"enum E <x y>; class x { }"#, "X::Redeclaration", "Redeclaration of symbol 'x'."),
		RaisedCase(#"class A { }; my \A = 5"#, "X::Redeclaration", "Redeclaration of symbol 'A'."),
		RaisedCase(#"class A::B { }; class A::B { }"#, "X::Redeclaration", "Redeclaration of symbol 'A::B'."),
		RaisedCase(#"class A { class B { }; class B { } }"#, "X::Redeclaration", "Redeclaration of symbol 'B'."),
		RaisedCase(#"class A { class B { } }; class A::B { }"#, "X::Redeclaration", "Redeclaration of symbol 'A::B'."),
		RaisedCase(#"class C:ver<1> { }; class C:ver<2> { }"#, "X::Redeclaration", "Redeclaration of symbol 'C'."),
		RaisedCase(#"module M { }; module M { }"#, "X::Redeclaration", "Redeclaration of symbol 'M'."),
		RaisedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; say 'x'; EVAL 'class A { }'"#, "X::Redeclaration", "Redeclaration of symbol 'A'.", printed: "x\n"),
	]

	@Test("a name of a package is taken once", arguments: ClassRedeclarationProgramTests.classCases)
	func classes(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let allowedCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 } }; { my class A { method m { 2 } }; say A.m }; say A.m"#, "2\n1\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { }; say EVAL 'my class A { method m { 5 } }; A.m'"#, "5\n"),
		PrintedCase(#"sub f { my class A { }; A }; say f() === f()"#, "True\n"),
		PrintedCase(#"class A { }; anon class A { method m { 3 } }; say (try A.m) // 'none'"#, "none\n"),
		// A built-in name is free; the new class shadows it in its scope only.
		PrintedCase(#"class Int { method m { 3 } }; say Int.m, ' ', Int === 5.WHAT, ' ', 5 ~~ Int"#, "3 False False\n"),
		PrintedCase(#"my class Str { method m { 3 } }; say Str.m, ' ', 'a' ~~ Str"#, "3 False\n"),
		PrintedCase(#"class Any { }; say Any.^name"#, "Any\n"),
		PrintedCase(#"class X::AdHoc { method m { 3 } }; say X::AdHoc.m; try die 'a'; say $!.^name, ' ', $!.message"#, "3\nX::AdHoc a\n"),
		PrintedCase(#"class IO::Path { method m { 3 } }; say IO::Path.m, ' ', 'a'.IO.^name"#, "3 IO::Path\n"),
		PrintedCase(#"class Array is List { method m { 3 } }; my @a = 1; say Array.m, ' ', (try @a.m) // 'none'"#, "3 none\n"),
		PrintedCase(#"my \D = Int; { my class Int { method m { 3 } }; say Int.m, ' ', Int === D }; say Int === D"#, "3 False\nTrue\n"),
		PrintedCase(#"my \D = Int; { class Int { } }; say Int === D"#, "True\n"),
	]

	@Test("a name may be declared again where it does not clash", arguments: ClassRedeclarationProgramTests.allowedCases)
	func allowed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method m { }; method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { method m { }; submethod m { } }"#, "X::Method::Duplicate", "Package 'A' already has a submethod 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { submethod m { }; submethod m { } }"#, "X::Method::Duplicate", "Package 'A' already has a submethod 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { submethod m { }; method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { only method m { }; method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { proto method m(|) {*}; multi method m { }; method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { proto method m(|) {*}; proto method m(|) {*} }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"grammar A { token m { a }; token m { b } }"#, "X::Method::Duplicate", "Package 'A' already has a regex 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"grammar A { token m { a }; method m { 1 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"role A { method m { }; method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { method m { }; multi method m($x) { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'm' when an only method is also in the package 'A'"),
		RaisedCase(#"class A { multi method m($x) { }; method m { } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'm' when an only method is also in the package 'A'"),
		RaisedCase(#"grammar A { token m { a }; multi token m($x) { b } }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'm' when an only method is also in the package 'A'"),
		RaisedCase(#"class A { my method m { }; my method m { } }"#, "X::Redeclaration", "Redeclaration of method 'm'."),
		RaisedCase(#"class A { our method m { }; our method m { } }"#, "X::Redeclaration", "Redeclaration of method 'm'."),
		RaisedCase(#"use MONKEY-SEE-NO-EVAL; class A { method m { 1 }; EVAL 'method m { 2 }' }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
	]

	@Test("methods share one namespace in a class", arguments: ClassRedeclarationProgramTests.methodCases)
	func methods(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let allowedMethodCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 }; sub m { 2 } }; say A.m"#, "1\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { method m { 1 }; EVAL 'method n { 2 }' }; say A.n"#, "2\n"),
		// Equivalent candidates are refused only when they are called.
		PrintedCase(#"class A { multi method m { 1 }; multi method m { 2 } }; try A.m; say $!.^name"#, "X::Multi::Ambiguous\n"),
		// A declared method replaces the accessor, in either order.
		PrintedCase(#"class A { has $.a; method a { 5 } }; say A.new(a => 1).a"#, "5\n"),
		PrintedCase(#"class A { method a { 5 }; has $.a }; say A.new(a => 1).a"#, "5\n"),
		PrintedCase(#"class A { has $.a; submethod a { 5 } }; say A.new(a => 1).a"#, "5\n"),
		PrintedCase(#"class A { has $.a; multi method a { 5 } }; say A.new(a => 1).a"#, "5\n"),
		PrintedCase(#"class A { has $.a; multi method a($x) { 5 } }; say A.new(a => 1).a(3); try A.new(a => 1).a; say $!.^name"#, "5\nX::Multi::NoMatch\n"),
	]

	@Test("a method that does not clash", arguments: ClassRedeclarationProgramTests.allowedMethodCases)
	func allowedMethods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let attributeCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { has $.a; has $.a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $!a; has $!a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $.a; has $!a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $!a; has $.a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $a; has $a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $a; has $.a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $a; has $!a }"#, "X::Comp::AdHoc", "Package 'A' already has an attribute named '$!a'"),
		RaisedCase(#"class A { has $.a; has @.a }"#, "X::Comp::AdHoc", "Two or more attributes declared that both want an accessor method 'a'"),
		RaisedCase(#"has $.a; say 1"#, "X::Attribute::NoPackage", "You cannot declare attribute '$.a' here; maybe you'd like a class or a role?"),
		RaisedCase(#"role R { has $.a }; class A does R { has $.a }"#, "X::Role::Attribute::Exists", "Attribute '$!a' already exists in the class 'A', but a role also wishes to compose it"),
	]

	@Test("an attribute is declared once", arguments: ClassRedeclarationProgramTests.attributeCases)
	func attributes(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let allowedAttributeCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!a; has @!a }; say 'ok'"#, "ok\n"),
		PrintedCase(#"class A { has $.a; has @!a; method l { @!a.^name } }; say A.new.l"#, "Array\n"),
		// A subclass has a slot of its own; new sets both.
		PrintedCase(#"class A { has $.a = 1 }; class B is A { has $.a = 2 }; my $b = B.new; say $b.a, ' ', $b.A::a, ' ', B.new(a => 7).a, ' ', B.new(a => 7).A::a"#, "2 1 7 7\n"),
		PrintedCase(#"class A { has $.a = 1; method g { $!a } }; class B is A { has $!a = 2; method h { $!a } }; my $b = B.new; say $b.a, ' ', $b.g, ' ', $b.h"#, "1 1 2\n"),
	]

	@Test("attributes that do not clash", arguments: ClassRedeclarationProgramTests.allowedAttributeCases)
	func allowedAttributes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nestedAttributeCases: [PrintedCase] = [
		// It belongs to the class the block or the routine stands in.
		PrintedCase(#"class A { sub f { has $.b = 3 }; method m { self.b } }; say A.new.m"#, "3\n"),
		PrintedCase(#"class A { if True { has $.q = 4 }; method m { $!q } }; say A.new(q => 1).raku, A.new.m"#, "A.new(q => 1)4\n"),
		PrintedCase(#"class B { method z { has $.w } }; say B.new(w => 2).raku"#, "B.new(w => 2)\n"),
		PrintedCase(#"class E { { has $.a = 1 }; has $.b = 2 }; say E.^attributes.map(*.name).join(' ')"#, "$!a $!b\n"),
		PrintedCase(#"class F { class G { has $.g = 1 }; has $.f = 2 }; say F.new.raku, F::G.new.raku"#, "F.new(f => 2)F::G.new(g => 1)\n"),
	]

	@Test("an attribute declared in a block or a routine of the class body", arguments: ClassRedeclarationProgramTests.nestedAttributeCases)
	func nestedAttribute(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { }; class A { }}; say $!.^name, ' ', $!.symbol, ' ', $!.what"#, "X::Redeclaration A symbol\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { my method m { }; my method m { } }}; say $!.^name, ' ', $!.symbol, ' ', $!.what"#, "X::Redeclaration m method\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method m { }; submethod m { } }}; say $!.method-type, ' ', $!.method, ' ', $!.typename"#, "submethod m A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{has $.a}; say $!.^name, ' ', $!.name"#, "X::Attribute::NoPackage $.a\n"),
	]

	@Test("the errors of a redeclaration carry their fields", arguments: ClassRedeclarationProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let multiSubmethodCases: [RaisedCase] = [
		RaisedCase(#"class A { multi method m { }; multi submethod m($x) { } }"#, "X::Method::Duplicate", "Package 'A' already has a submethod 'm' (did you mean to declare a multi method?)"),
		RaisedCase(#"class A { multi submethod m($x) { }; multi method m { } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'm' (did you mean to declare a multi method?)"),
	]

	@Test("a multi method and a multi submethod share a name", arguments: ClassRedeclarationProgramTests.multiSubmethodCases)
	func multiSubmethod(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let privateDuplicateCases: [RaisedCase] = [
		RaisedCase(#"class A { method !m { }; method !m { } }"#, "X::Comp::AdHoc", "Private method 'm' already declared in package A"),
		RaisedCase(#"class A { method !m { }; multi method !m($x) { } }"#, "X::Comp::AdHoc", "Private method 'm' already declared in package A"),
	]

	@Test("a private method is declared once", arguments: ClassRedeclarationProgramTests.privateDuplicateCases)
	func privateDuplicate(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let privateNameCases: [PrintedCase] = [
		PrintedCase(#"class A { method !m { 1 }; method m { self!m + 1 } }; say A.m"#, "2\n")
	]

	@Test("a private and a public method share a name", arguments: ClassRedeclarationProgramTests.privateNameCases)
	func privateName(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let metaDuplicateCases: [RaisedCase] = [
		RaisedCase(#"class A { method ^m($a) { }; method ^m($a) { } }"#, "X::Comp::AdHoc", "Package 'A' already has a meta-method 'm'")
	]

	@Test("a method of the metaobject is declared once", arguments: ClassRedeclarationProgramTests.metaDuplicateCases)
	func metaDuplicate(_ testCase: RaisedCase) {
		withKnownIssue("methods of the metaobject, declared with ^, are not supported") {
			try expectRaised(testCase)
		}
	}

	static let classAttributeCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.a = 3; has $.a = 4 }; say A.a"#, "3\n")
	]

	@Test("a class attribute and an attribute share a name", arguments: ClassRedeclarationProgramTests.classAttributeCases)
	func classAttribute(_ testCase: PrintedCase) {
		withKnownIssue("class attributes declared with my are not supported") {
			try expectListProgram(testCase)
		}
	}
}
