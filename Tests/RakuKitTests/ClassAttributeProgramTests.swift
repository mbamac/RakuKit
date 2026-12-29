// Attributes of the class itself, `my $.x` and `our $.x`: one variable shared
// by the class, its instances and subclasses, with an accessor that can always
// be written to; in roles; and how they collide with methods and attributes.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a class attribute is a shared variable with an accessor")
struct ClassAttributeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = 5 }; say A.x, A.new.x, A.new(x => 9).x; say A.new(x => 9)"#, "555\nA.new\n"),
		PrintedCase(#"class A { our $.x = 5 }; say A.x, A.new.x, " ", $A::x.raku"#, "55 Any\n"),
		PrintedCase(#"class A { my $.x = 5 }; A.x = 7; say A.x, A.new.x"#, "77\n"),
		PrintedCase(#"class A { my $.x = 5 }; my $o = A.new; $o.x = 6; $o.x++; say A.x"#, "7\n"),
		PrintedCase(#"class A { our $.x = 5 }; $A::x = 8; say A.x"#, "5\n"),
		PrintedCase(#"class A { my Int $.x }; say A.x.raku"#, "Int\n"),
		PrintedCase(#"class A { my @.a = 1, 2 }; A.a.push: 3; say A.a, A.new.a"#, "[1 2 3][1 2 3]\n"),
		PrintedCase(#"class A { my @.a = 1, 2 }; A.a = 7, 8; say A.a"#, "[7 8]\n"),
		PrintedCase(#"class A { my %.h = :1a }; A.h<b> = 2; say A.h.elems, A.new.h.elems"#, "22\n"),
		PrintedCase(#"class A { our @.a = 1, 2; our %.h = :1a }; say A.a, A.h"#, "[1 2]{a => 1}\n"),
		PrintedCase(#"class A { my &.c = { 5 } }; say A.c.^name, A.c.()"#, "Block5\n"),
		PrintedCase(#"class A { state $.x = 5 }; say A.x"#, "5\n"),
		PrintedCase(#"class A { my ($.x, $.y) = 5, 6 }; say A.x, A.y"#, "56\n"),
		PrintedCase(#"class A { my $.x := 5 }; say A.x; try A.x = 4; say $!.^name"#, "5\nX::Assignment::RO\n"),
		PrintedCase(#"class A { my &.c }; A.c = { 7 }; say A.c.()"#, "7\n"),
		PrintedCase(#"class A { my $.x = 5 }; say A.can("x").elems, A.^find_method("x").name, A.?x, A.x.VAR.^name"#, "1x5Scalar\n"),
	]

	@Test("one value for the type, its instances and the outside", arguments: ClassAttributeProgramTests.cases)
	func shared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let insideCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = 5; method m { $.x } }; say A.m"#, "5\n"),
		PrintedCase(#"class A { my $.x = 5; method m { $.x++; $.x += 2; $.x } }; say A.m, A.x"#, "88\n"),
		PrintedCase(#"class A { my @.a; method m { @.a.push(1); @.a } }; A.m; say A.new.a"#, "[1]\n"),
		PrintedCase(#"class A { my $.x = 5; method m { "v$.x" } }; say A.m"#, "v5\n"),
		PrintedCase(#"class A { my $.x = 5; my $x = 6; method m { "$x $.x" } }; say A.m"#, "6 5\n"),
		PrintedCase(#"class A { my $x = 6; my $.x = 5; method m { "$x $.x" } }; say A.m"#, "6 5\n"),
		PrintedCase(#"class A { my $.x = 5; has $.a = self.x + 1 }; say A.new.a"#, "6\n"),
		PrintedCase(#"class A { has $.a = A.x; my $.x = 5 }; say A.new.a"#, "5\n"),
		PrintedCase(#"class A { my $.x = 5; method m { temp $.x = 6; self.peek }; method peek { A.x } }; say A.m, A.x"#, "65\n"),
		PrintedCase(#"class A { my A $.x }; A.x = A.new; say A.x"#, "A.new\n"),
		PrintedCase(#"class A { my $.x = ::?CLASS }; say A.x"#, "(A)\n"),
		PrintedCase(#"grammar G { my $.x = 5; token TOP { a } }; G.parse("a"); say G.x"#, "5\n"),
	]

	@Test("the class reaches it through $.x, self.x and its name", arguments: ClassAttributeProgramTests.insideCases)
	func inside(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let introspectionCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = 5; has $.y; our $.z }; say A.^attributes.map(*.name).raku"#, "(\"\\$!y\",).Seq\n"),
		PrintedCase(#"class A { my $.x = 5; has $.y; our $.z }; say A.^methods(:local).map(*.name).grep(* ne "POPULATE").sort.join(","), " ", A.^can("x").elems, A.^lookup("x").^name"#, "x,y,z 1Method\n"),
		PrintedCase(#"class A { my $.x = 5 }; say A.new.raku, A.new.Capture.raku, A.new.clone(x => 8).x"#, "A.new\\()5\n"),
		PrintedCase(#"class A { my $.x = 5 }; say A.^lookup("x").package"#, "(A)\n"),
		PrintedCase(#"class A { my $.x = 5 }; say A.x(:foo)"#, "5\n"),
	]

	@Test("it is a plain method and no attribute of the object", arguments: ClassAttributeProgramTests.introspectionCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let accessorRwCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = 5 }; say A.^lookup("x").rw"#, "False\n")
	]

	@Test("the accessor does not say it is rw", arguments: ClassAttributeProgramTests.accessorRwCases)
	func accessorRw(_ testCase: PrintedCase) {
		withKnownIssue("the accessor of a class variable says it is rw") {
			try expectListProgram(testCase)
		}
	}

	static let subclassCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = 5 }; class B is A { }; B.x = 7; say A.x, B.x"#, "77\n"),
		PrintedCase(#"class A { my $.x = 5 }; class B is A { my $.x = 6 }; B.x = 7; say A.x, B.x"#, "57\n"),
		PrintedCase(#"class A { my $.x = 5 }; class B is A { has $.x = 6 }; say A.x, B.new.x; try B.x; say $!.message"#, "56\nCannot look up attributes in a B type object. Did you forget a '.new'?\n"),
		PrintedCase(#"class A { has $.x = 5 }; class B is A { my $.x = 6 }; say A.new.x, B.new.x, B.x; say B.new"#, "566\nB.new(x => 5)\n"),
		PrintedCase(#"class A { my $.x = 5 }; class B is A { method m { $.x } }; say B.m"#, "5\n"),
	]

	@Test("subclasses share the variable unless they declare their own", arguments: ClassAttributeProgramTests.subclassCases)
	func subclass(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let attributeCases: [PrintedCase] = [
		// The class attribute wins over an attribute of the same name.
		PrintedCase(#"class A { my $.x = 5; has $.x = 6 }; say A.x, A.new.x; say A.new(x => 7); say A.^attributes.elems"#, "55\nA.new(x => 7)\n1\n"),
		PrintedCase(#"class A { has $.x = 6; my $.x = 5 }; say A.new.x"#, "5\n"),
		PrintedCase(#"class A { my $.x = 5; has $!x = 6; method m { $!x } }; say A.x, A.new.m"#, "56\n"),
		// $!x names the class attribute when the class has no attribute of that name.
		PrintedCase(#"class A { my $.x = 5; method m { $!x } }; say A.m"#, "5\n"),
		PrintedCase(#"my $var = 42; class K { our $.x; method bind { $!x := $var } }; K.bind; say K.x; $var = 23; say K.x; K.x = 19; say $var"#, "42\n23\n19\n"),
	]

	@Test("a class attribute next to an attribute", arguments: ClassAttributeProgramTests.attributeCases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let roleCases: [PrintedCase] = [
		// Every class composing the role has a variable of its own.
		PrintedCase(#"role R { my $.x = 5 }; class A does R { }; class B does R { }; A.x = 7; say A.x, B.x"#, "75\n"),
		PrintedCase(#"role R { my $.x = 5 }; say R.x"#, "5\n"),
		PrintedCase(#"role R[$v] { my $.x = $v }; class A does R[1] { }; class B does R[2] { }; say A.x, B.x"#, "12\n"),
		PrintedCase(#"role R { my $.x = 5 }; say (3 but R).x"#, "5\n"),
		PrintedCase(#"role R { my $.x = 5 }; class A does R { my $.x = 6 }; say A.x"#, "6\n"),
	]

	@Test("a class attribute of a role", arguments: ClassAttributeProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let timingCases: [PrintedCase] = [
		PrintedCase(#"class A { my $.x = do { say "init"; 1 }; say "body"; }; say "after""#, "init\nbody\nafter\n"),
		PrintedCase(#"say "before"; class A { my $.x = do { say "init"; 1 } }"#, "before\ninit\n"),
		PrintedCase(#"for 1, 2 { class A { my $.x = do { say "init"; "i" } }; A.x ~= "a"; say A.x }"#, "init\nia\ninit\nia\n"),
		PrintedCase(#"sub f { my class A { my $.x = 5 }; A.x++; A.x }; say f, f"#, "66\n"),
		PrintedCase(#"BEGIN say "begin"; class A { my $.x = 5; BEGIN say "inside"; INIT say "init" }; say A.x"#, "begin\ninside\ninit\n5\n"),
		// Declared deeper, the method exists at once and the value comes with the execution.
		PrintedCase(#"class A { method m { my $.x = 5; 1 } }; say A.x.raku; say A.m; say A.x"#, "Any\n1\n5\n"),
		PrintedCase(#"class A { method m { my $.x = 5; $.x++; $.x } }; say A.m, A.m, A.x"#, "666\n"),
		PrintedCase(#"class A { { my $.x = 5 } }; say A.x"#, "5\n"),
		PrintedCase(#"class A { for 1, 2 { my $.x = $_ } }; say A.x"#, "2\n"),
		PrintedCase(#"class A { sub f { my $.x = 5 } }; say A.x.raku"#, "Any\n"),
		PrintedCase(#"class A { sub f { my $.x = 5 }; f }; say A.x"#, "5\n"),
		PrintedCase(#"class A { method m { our $.x = 5 } }; say A.x.raku; A.m; say A.x"#, "Any\n5\n"),
		PrintedCase(#"class A { if False { my $.x = 5 } }; say A.x.raku"#, "Any\n"),
		PrintedCase(#"my $.x = 5; say 6"#, "6\n"),
		PrintedCase(#"our $.x = 5; say 6"#, "6\n"),
		PrintedCase(#"module M { my $.x = 5 }; say 5"#, "5\n"),
	]

	@Test("the value is computed when the declaration runs", arguments: ClassAttributeProgramTests.timingCases)
	func timing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let evalDeclaredCases: [PrintedCase] = [
		PrintedCase(#"class A { EVAL q[my $.x = 5] }; use MONKEY-SEE-NO-EVAL; say A.x"#, "5\n")
	]

	@Test("EVAL in the body of a class declares a variable of the class", arguments: ClassAttributeProgramTests.evalDeclaredCases)
	func evalDeclared(_ testCase: PrintedCase) {
		withKnownIssue("a class variable declared by EVAL gets no accessor") {
			try expectListProgram(testCase)
		}
	}

	static let typedCases: [PrintedCase] = [
		PrintedCase(#"class A { my Int $.x = 5 }; try A.x = "a"; say $!.message; say A.x"#, "Type check failed in assignment to $!x; expected Int but got Str (\"a\")\n5\n"),
		PrintedCase(#"class A { my Int:D $.x = 5 }; try A.x = Int; say $!.^name; say A.x"#, "X::TypeCheck::Assignment\n5\n"),
		PrintedCase(#"class A { my Int() $.x = "5" }; A.x = "8"; say A.x.raku"#, "8\n"),
		PrintedCase(#"class A { my int $.x = 5 }; say A.x; A.x = 6; say A.x"#, "5\n6\n"),
		PrintedCase(#"class A { my $.x is default(4) }; A.x = 7; A.x = Nil; say A.x"#, "4\n"),
		PrintedCase(#"class A { my $.x where * > 3 = 5 }; say A.x; try A.x = 1; say $!.^name"#, "5\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class A { my %.h{Int} = 1 => 2 }; say A.h.keyof; say A.h.^name"#, "(Int)\nHash[Any,Int]\n"),
		PrintedCase(#"class A { my $.x }; say A.x.raku; A.x = Nil; say A.x.raku"#, "Any\nAny\n"),
	]

	@Test("types, where and is default work as on a variable", arguments: ClassAttributeProgramTests.typedCases)
	func typed(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let traitCases: [PrintedCase] = [
		PrintedCase(#"multi trait_mod:<is>(Variable $v, :$zz!) { say $v.name }; class A { my $.x is zz }"#, "$.x\n")
	]

	@Test("a trait of the user gets the variable", arguments: ClassAttributeProgramTests.traitCases)
	func traits(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let notVisibleCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { my $.x = 5; method m { $x } }"#, "X::Undeclared", nil),
		RaisedCase(#"say 'x'; class A { my $.x = 5; my $.y = $x + 1 }"#, "X::Undeclared", nil),
		RaisedCase(#"say 'x'; class A { my $.x = 5 }; class B is A { method m { $x } }"#, "X::Undeclared", nil),
		RaisedCase(#"say 'x'; sub f { my $.x = 5; $x }"#, "X::Undeclared", nil),
		RaisedCase(#"say 'x'; class A { my $.x = self }"#, "X::Syntax::Self::WithoutObject", nil),
		RaisedCase(#"say 'x'; class A { my $!x = 5 }"#, "X::Syntax::Variable::Twigil", "Cannot use a '!' twigil on a 'my $!x' variable."),
		RaisedCase(#"say 'x'; class A { our $!x = 5 }"#, "X::Syntax::Variable::Twigil", "Cannot use a '!' twigil on a 'our $!x' variable."),
		RaisedCase(#"say 'x'; class A { constant $.x = 5 }"#, "X::Comp::NYI", "Constants with a '.' twigil not yet implemented. Sorry."),
		RaisedCase(#"A.x; class A { my $.x = 5 }"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"class A { my $.x = 5 }; A.x(3)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
	]

	@Test("the names that do not exist", arguments: ClassAttributeProgramTests.notVisibleCases)
	func notVisible(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { my $.x is rw = 5 }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'rw' in  variable declaration."),
		RaisedCase(#"say 'x'; class A { our $.x is rw = 5 }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'rw' in  variable declaration."),
		RaisedCase(#"say 'x'; class A { my $.x is readonly = 5 }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'readonly' in  variable declaration."),
		RaisedCase(#"say 'x'; class A { my $.x is required }"#, "X::Comp::Trait::Unknown", "Can't use unknown trait 'is' -> 'required' in  variable declaration."),
		RaisedCase(#"say 'x'; class A { my Int:D $.x }"#, "X::Syntax::Variable::MissingInitializer", "Variable definition of type Int:D needs to be given an initializer"),
		RaisedCase(#"say 'x'; role R { our $.x = 5 }"#, "X::Declaration::OurScopeInRole", "Cannot declare our-scoped variable inside of a role\n(the scope inside of a role is generic, so there is no unambiguous\npackage to install the symbol in)"),
		RaisedCase(#"say 'x'; role R { my $.x = 5 }; role Q { my $.x = 6 }; class A does R does Q { }"#, "X::Role::Unresolved::Method", "Method 'x' must be resolved by class A because it exists in multiple roles (Q, R)"),
	]

	@Test("forms that are refused", arguments: ClassAttributeProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let duplicateCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { my $.x = 5; method x { 7 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { method x { 7 }; my $.x = 5 }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { my $.x = 5; my @.x }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { my $.x = 5; my $.x = 6 }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { my $.x = 5; submethod x { 7 } }"#, "X::Method::Duplicate", "Package 'A' already has a submethod 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { { my $.x = 5 }; { my $.x = 6 } }"#, "X::Method::Duplicate", "Package 'A' already has a method 'x' (did you mean to declare a multi method?)"),
		RaisedCase(#"say 'x'; class A { multi method x { 7 }; my $.x = 5 }"#, "X::Comp::AdHoc", "Cannot have a multi candidate for 'x' when an only method is also in the package 'A'"),
	]

	@Test("a class attribute next to a method of the same name", arguments: ClassAttributeProgramTests.duplicateCases)
	func duplicates(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	@Test("an accessor declared in the mainline is warned about")
	func mainlineWarning() throws {
		let host = try CollectedInterpreter()
		let result = host.run("my $.a = 1; say 2")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "2\n")
		let warned = host.errors.text.lowercased()
		#expect(warned.contains("useless"), "\(host.errors.text.debugDescription)")
		#expect(warned.contains("accessor"), "\(host.errors.text.debugDescription)")
	}
}
