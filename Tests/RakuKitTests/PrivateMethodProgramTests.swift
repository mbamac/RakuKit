// Private methods: the forms of the call, their own namespace, the moment a
// missing one is reported, inheritance, declarations and roles.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule. Long
// messages are compared with their lines joined.

import RakuKit
import Testing

@Suite("Programs: private methods")
struct PrivateMethodProgramTests {
	static let callCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { "p" }; method m { self!p } }; say A.m, A.new.m"#, "pp\n"),
		PrintedCase(#"class A { method !p($x, :$y) { "p" ~ $x ~ ($y // 0) }; method m { (self!p(1), self!p(1, :y(2)), (self!p: 3, :y(4))).join(' ') } }; say A.m"#, "p10 p12 p34\n"),
		PrintedCase(#"class A { method !p { "p" }; method m($o) { $o!p } }; say A.m(A.new)"#, "p\n"),
		PrintedCase(#"class A { method !p(A:D:) { "p" }; method m($o) { $o!p } }; say A.m(A.new)"#, "p\n"),
		PrintedCase(#"class A { method !p($x) { "p$x" }; method m { my $n = "p"; self!"p"(3) ~ self!"$n"(4) } }; say A.m"#, "p3p4\n"),
		PrintedCase(#"class A { method !p($x) { "p$x" }; method m { (self!A::p(2), (self!A::p: 3)).join(' ') } }; say A.m"#, "p2 p3\n"),
		PrintedCase(#"class A { method !p($x) { "p$x" }; method m { my @a = self, self; (@a»!p(3), @a>>!A::p(4), @a»!"p"(5)).raku } }; say A.m"#, "([\"p3\", \"p3\"], [\"p4\", \"p4\"], [\"p5\", \"p5\"])\n"),
		PrintedCase(#"class A { method !p { "p" }; method m { $_ = self; ($_!p, .self!p, self.self!p, self\ !p).join(' ') } }; say A.m"#, "p p p p\n"),
		// The usual postfixes follow, and a writable result is assigned to.
		PrintedCase(#"class A { method !p { (1, 2, 3) }; method m { (self!p[1], self!p.elems, self!p()[2]).join(' ') } }; say A.m"#, "2 3 3\n"),
		PrintedCase(#"class A { has $!x = 5; method !p is rw { $!x }; method m { self!p = 7; $!x } }; say A.new.m"#, "7\n"),
		PrintedCase(#"class A { method !p { "p" }; method m { !self!p } }; say A.m"#, "False\n"),
		PrintedCase(#"class A { method !p { "p" }; method m { "x{self!p}y\@z{self!p()}" } }; say A.m"#, "xpy@zp\n"),
		PrintedCase(#"class A { method !p-q'r { 1 }; method m { self!p-q'r } }; say A.m"#, "1\n"),
		PrintedCase(#"class A { method !WHAT { 3 }; method m { self!WHAT } }; say A.m"#, "3\n"),
		PrintedCase(#"class A { method !d($n is rw) { $n++ }; method m { my $v = 1; self!d($v); $v } }; say A.m"#, "2\n"),
		PrintedCase(#"class A { method !d(*@a, *%h) { @a.elems ~ %h.elems }; method m { self!d(1, |(2, 3), :z, |{y => 1}) } }; say A.m"#, "32\n"),
		PrintedCase(#"class A { method !d { return 5; 6 }; method m { self!d } }; say A.m"#, "5\n"),
		PrintedCase(#"class A { method !d(:$x) { $x }; method m { (self!d(:x(1)), self!d(:x(1), :y(2))).join } }; say A.m"#, "11\n"),
		PrintedCase(#"class A { method !p { &?ROUTINE.name }; method m { self!p } }; say A.m"#, "p\n"),
		PrintedCase(#"class A { method !p { callframe(0).code.name }; method m { self!p } }; say A.m"#, "p\n"),
	]

	@Test("the forms of the call", arguments: PrivateMethodProgramTests.callCases)
	func call(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// The class is the one written around the call.
	static let lexicalCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { "p" }; sub f($o) { $o!p }; method m { f(self) } }; say A.m"#, "p\n"),
		PrintedCase(#"class A { method !p { "p" }; our $v = A!p; }; say $A::v"#, "p\n"),
		PrintedCase(#"class A { has $.x = self!d; method !d { 4 } }; say A.new.x"#, "4\n"),
		PrintedCase(#"class A { has $.x; submethod BUILD { $!x = self!d(3) }; method !d($n) { $n * 2 } }; say A.new.x"#, "6\n"),
		PrintedCase(#"class A { method !d { 4 }; method m($x = self!d) { $x } }; say A.m, A.m(1)"#, "41\n"),
		PrintedCase(#"class A { method !d { 4 }; method m { (1, 2).map({ self!d + $_ }).List.raku } }; say A.m"#, "(5, 6)\n"),
		PrintedCase(#"class A { method !d { 4 }; method m { my &f = -> { self!d }; f() } }; say A.m"#, "4\n"),
		PrintedCase(#"grammar G { method !p { "p" }; method m { self!p }; token TOP { a { $/.make(self!p) } } }; say G.m, G.parse("a").made"#, "pp\n"),
		PrintedCase(#"grammar G { token TOP { <!p> a }; method !p { 1 } }; say 'ok'"#, "ok\n"),
	]

	@Test("the class around the call", arguments: PrivateMethodProgramTests.lexicalCases)
	func lexical(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let bindingFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method !p { }; method m($o) { $o!p } }; A.m(5)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class A { method !p(A:D:) { }; method m($o) { $o!p } }; A.m(A)"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"class A { method !p { }; my $c = { $_!p }; method m { $c(5) } }; A.m"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"class A { method !p { }; method m { (1, 2)»!p } }; A.m"#, "X::TypeCheck::Binding::Parameter", nil),
	]

	@Test("the invocant is checked when it is bound", arguments: PrivateMethodProgramTests.bindingFailureCases)
	func bindingFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let syntaxCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method !p { }; method m { $_ = self; .!p } }"#, "X::Syntax::Malformed", "Malformed postfix call (only basic method calls that exclusively use a dot can be detached)"),
		RaisedCase(#"say 'x'; class A { method !p { }; method m { self.!p } }"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; class A { method !p { }; method m { self.?!p } }"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; class A { method !p { }; method m { self!"p" } }"#, "X::Comp::AdHoc", "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."),
	]

	@Test("forms that are not calls", arguments: PrivateMethodProgramTests.syntaxCases)
	func syntax(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let refusedSyntaxCases = [
		"class A { method !p { }; method m { self !p } }",
		"class A { method ! p { 1 } }",
	]

	@Test("a space before or after the mark", arguments: PrivateMethodProgramTests.refusedSyntaxCases)
	func refusedSyntax(_ source: String) throws {
		try expectNotCompiled(source)
	}

	static let namespaceCases: [PrintedCase] = [
		PrintedCase(#"class A { has $!x = 5; method !x { 6 }; method m { $!x ~ self!x } }; say A.new.m"#, "56\n"),
		PrintedCase(#"class A { has $.x = 5; method !x { 6 }; method m { ($!x, $.x, self!x, self.x).join } }; say A.new.m"#, "5565\n"),
		PrintedCase(#"class A { method !p { 1 }; method p { 2 }; method m { self!p ~ self.p } }; say A.m, A.p"#, "122\n"),
		PrintedCase(#"class A { method !p { 1 } }; try A."p"(); say $!.^name; try A."!p"(); say $!.^name; say A.can("p").elems, A.^can("!p").elems; say A.^methods.map(*.name).grep('p').elems; say A.^lookup("p").raku"#, "X::Method::NotFound\nX::Method::NotFound\n00\n0\nMu\n"),
		PrintedCase(#"class A { method !p { 1 }; method m { self.*p.raku } }; say A.m"#, "()\n"),
	]

	@Test("private methods have names of their own", arguments: PrivateMethodProgramTests.namespaceCases)
	func namespace(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let missingCases: [RaisedCase] = [
		// Found when the class is compiled, whether the method is called or not.
		RaisedCase(#"say 'x'; class A { method m { self!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { method m { try self!nope; 3 } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { method !none { }; method m { self!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { method nope { }; method m { self!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { method m($o) { $o!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { has $!x = 5; method m { self!x } }"#, "X::Method::NotFound", "No such private method '!x' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { method m { BEGIN { 1 }; self!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; grammar G { method m { self!nope } }"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'G'"),
		// Qualified and quoted names are looked up when the call runs.
		RaisedCase(#"say 'x'; class A { method m { self!A::nope } }; A.m"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'", printed: "x\n"),
		RaisedCase(#"say 'x'; class A { method m { self!"nope"() } }; A.m"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'", printed: "x\n"),
		// A role reports it in the class that does it.
		RaisedCase(#"say 'x'; role R { method m { self!nope } }; class A does R { }; A.m"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'A'", printed: "x\n"),
		RaisedCase(#"say 'x'; role R { method m { self!nope } }; R.m"#, "X::Method::NotFound", "No such private method '!nope' for invocant of type 'R'", printed: "x\n"),
	]

	@Test("a private method that is missing", arguments: PrivateMethodProgramTests.missingCases)
	func missing(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let momentCases: [PrintedCase] = [
		PrintedCase(#"role R { method m { self!nope } }; say 5"#, "5\n"),
		PrintedCase(#"role R { method m { self!nope } }; class A does R { method !nope { 9 } }; say A.m"#, "9\n"),
		PrintedCase(#"class A { method m { self!q }; method !q { 4 } }; say A.m"#, "4\n"),
		PrintedCase(#"role R { method !p { 9 } }; class A does R { method m { self!p } }; say A.m"#, "9\n"),
		PrintedCase(#"use MONKEY-TYPING; class A { method m { 1 } }; augment class A { method !p { 1 }; method n { self!p } }; say A.n"#, "1\n"),
		PrintedCase(#"use MONKEY-TYPING; augment class Int { method !pp { self + 1 }; method nn { self!pp } }; say 5.nn"#, "6\n"),
		// The text of EVAL is compiled when it runs.
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { method !p { 8 }; method m { EVAL 'self!p' } }; say A.m"#, "8\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; class A { method m { EVAL 'self!nope' } }; try A.m; say $!.^name.split('+')[0], ' ', $!.method, ' ', $!.typename, ' ', $!.private"#, "X::Method::NotFound nope A True\n"),
	]

	@Test("when a private method is looked for", arguments: PrivateMethodProgramTests.momentCases)
	func moment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let inheritanceCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { 1 }; method m { self!p } }; class B is A { }; say B.m, B.new.m"#, "11\n"),
		PrintedCase(#"class A { method !p { 1 }; method m { self!p } }; class B is A { method !p { 2 }; method n { self!p } }; say B.m, B.n"#, "12\n"),
		PrintedCase(#"class A { method !p { "p" ~ self.^name.starts-with('A') }; method m { self!p } }; my $o = A.new but role { method !p { 2 } }; say $o.m"#, "pTrue\n"),
		PrintedCase(#"role R { method !p { "R" }; method m { self!p } }; class A { method !p { "A" }; method n { self!p } }; my $o = A.new but R; say $o.m, $o.n"#, "RA\n"),
	]

	@Test("private methods are not inherited", arguments: PrivateMethodProgramTests.inheritanceCases)
	func inheritance(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let subclassCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method !p { } }; class B is A { method m { self!p } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'B'"),
		RaisedCase(#"say 'x'; class A { method !p { }; class I { method n { A!p } } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'A::I'"),
		RaisedCase(#"say 'x'; role R { method !p { } }; class A does R { }; class B is A { method m { self!p } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'B'"),
	]

	@Test("a subclass and a nested class do not see them", arguments: PrivateMethodProgramTests.subclassCases)
	func subclass(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// A call that names a type that does not trust the caller, also before it
	// is known whether the method exists.
	static let permissionCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method !p { } }; class B is A { method m { self!A::p } }}; say $!.^name.split('+')[0]; say $!.method, ' ', $!.source-package, ' ', $!.calling-package; say $!.message.lines.join(' ')"#, "X::Method::Private::Permission\np A B\nCannot call private method 'p' on package 'A' because it does not trust the 'B' package.\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method !p { } }; A!A::p}; say $!.^name.split('+')[0], ' ', $!.calling-package"#, "X::Method::Private::Permission GLOBAL\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{module M { class A { method !p { } }; sub f { A!A::p } }}; say $!.source-package, ' ', $!.calling-package"#, "M::A M\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method !p { }; class I { method n { A!A::p } } }}; say $!.source-package, ' ', $!.calling-package"#, "A A::I\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { class I { method !p { } }; method m { I!I::p } }}; say $!.source-package, ' ', $!.calling-package"#, "A::I A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{role R { method !p { } }; class A does R { method m { self!R::p } }}; say $!.source-package, ' ', $!.calling-package"#, "R A\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { method !p { }; method m { self!Int::p } }}; say $!.method, ' ', $!.source-package, ' ', $!.calling-package"#, "p Int A\n"),
	]

	@Test("a type that does not trust the caller", arguments: PrivateMethodProgramTests.permissionCases)
	func permission(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let outsideCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method !p { } }; A!p"#, "X::Method::Private::Unqualified", "Calling private method 'p' must be fully qualified with the package containing that private method."),
		RaisedCase(#"say 'x'; class A { method !p { } }; A.new!p()"#, "X::Method::Private::Unqualified", "Calling private method 'p' must be fully qualified with the package containing that private method."),
		RaisedCase(#"say 'x'; class A { method !p { } }; A!"p"()"#, "X::Method::Private::Unqualified", "Calling private method 'p' must be fully qualified with the package containing that private method."),
		RaisedCase(#"say 'x'; module M { sub f { 1!foo } }"#, "X::Method::Private::Unqualified", "Calling private method 'foo' must be fully qualified with the package containing that private method."),
		RaisedCase(#"say 'x'; class A { method !p { } }; A!A::p"#, "X::Method::Private::Permission", nil),
		RaisedCase(#"say 'x'; class A { method m($o) { $o!Nowhere::p } }"#, "X::Undeclared", "Type 'Nowhere' is not declared"),
	]

	@Test("a private call outside of a class", arguments: PrivateMethodProgramTests.outsideCases)
	func outside(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationCases: [PrintedCase] = [
		PrintedCase(#"submethod !p { 1 }; method !q { 1 }; say 5"#, "5\n"),
		PrintedCase(#"class A { submethod !p { "p" }; method m { self!p } }; class B is A { }; say A.m, B.m, ' ', A.^find_private_method("p").^name"#, "pp Submethod\n"),
		PrintedCase(#"class A { multi method !p(Int) { 1 }; method m { self!p(1) } }; say A.m"#, "1\n"),
		// `my`, `our` and `anon` methods are routines, not private methods.
		PrintedCase(#"class A { my method !p { "p" }; method m { p(self) } }; say A.m"#, "p\n"),
		PrintedCase(#"class A { my method !p { "p" }; method m { &p.^name } }; say A.m"#, "Method\n"),
		PrintedCase(#"class A { our method !p { "p" } }; say &A::p.name"#, "p\n"),
		PrintedCase(#"class A { anon method !p { "p" }; method m { 5 } }; say A.m, ' ', A.^private_methods.elems"#, "5 0\n"),
	]

	@Test("forms of the declaration", arguments: PrivateMethodProgramTests.declarationCases)
	func declaration(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declarationFailureCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { multi method !p(Int) { }; multi method !p(Str) { } }"#, "X::Comp::AdHoc", "Private method 'p' already declared in package A"),
		RaisedCase(#"say 'x'; class A { proto method !p(|) {*}; multi method !p(Int) { } }"#, "X::Comp::AdHoc", "Private method 'p' already declared in package A"),
		RaisedCase(#"say 'x'; class A { method !p { }; submethod !p { } }"#, "X::Comp::AdHoc", "Private method 'p' already declared in package A"),
		RaisedCase(#"use MONKEY-TYPING; say 'x'; class A { method !p { } }; augment class A { method !p { } }"#, "X::Comp::AdHoc", "Private method 'p' already declared in package A"),
		RaisedCase(#"say 'x'; class A { my method !p { }; method m { self!p } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'A'"),
		RaisedCase(#"say 'x'; class A { our method !p { }; method m { self!p } }"#, "X::Method::NotFound", "No such private method '!p' for invocant of type 'A'"),
		// A proto alone, without candidates.
		RaisedCase(#"say 'x'; class A { proto method !p(|) {*} }"#, "X::NYI", "A private proto method not yet implemented. Sorry."),
	]

	@Test("declarations that are refused", arguments: PrivateMethodProgramTests.declarationFailureCases)
	func declarationFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let roleCases: [PrintedCase] = [
		PrintedCase(#"role R { method !p { self.^name }; method m { self!p } }; class A does R { }; say A.m, ' ', R.m"#, "A R\n"),
		PrintedCase(#"role R { method !p { 1 } }; class A does R { method !p { 2 }; method m { self!p } }; say A.m"#, "2\n"),
		// The method of the class settles a conflict of two roles.
		PrintedCase(#"role R { method !p { 1 } }; role S { method !p { 2 } }; class A does R does S { method !p { 3 }; method m { self!p } }; say A.m"#, "3\n"),
		PrintedCase(#"role R { method !p { 1 } }; role S does R { method m { self!p } }; class A does S { }; say A.m"#, "1\n"),
		PrintedCase(#"role R { method !p { 1 } }; role S { method !p { ... } }; class A does R does S { method m { self!p } }; say A.m"#, "1\n"),
		PrintedCase(#"role S { method !p { ... } }; class A does S { method p { 1 } }; say A.p"#, "1\n"),
		PrintedCase(#"role R { method !p { 1 } }; role S { method !p { 2 } }; role T does R does S { method !p { 3 }; method m { self!p } }; class A does T { }; say A.m"#, "3\n"),
		PrintedCase(#"role R { method !p { 1 } }; role S does R { }; role T does R { }; class A does S does T { method m { self!p } }; say A.m"#, "1\n"),
		PrintedCase(#"role R { method !p { 1 } }; role S { method p { 2 } }; class A does R does S { method m { self!p ~ self.p } }; say A.m"#, "12\n"),
		PrintedCase(#"role R[$n] { method !p { $n }; method m { self!p } }; class A does R[3] { }; class B does R[4] { }; say A.m, B.m"#, "34\n"),
		PrintedCase(#"role R { method !p { 1 }; method m { "p".&{ self!p } } }; class A does R { }; say A.m"#, "1\n"),
		PrintedCase(#"my $r = role { method !p { 1 }; method m { self!p } }; say (5 but $r).m"#, "1\n"),
		PrintedCase(#"role R { method !p { "R" } }; class A does R { }; class B is A does R { method m2 { self!p } }; say B.m2"#, "R\n"),
		PrintedCase(#"role R { method !p { "R" }; method k { self!p } }; class A does R { method !p { "A" } }; say A.k"#, "A\n"),
	]

	@Test("private methods of roles", arguments: PrivateMethodProgramTests.roleCases)
	func roles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let conflictCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; role R { method !p { } }; role S { method !p { } }; class A does R does S { }"#, "X::Role::Unresolved::Method", "Method 'p' must be resolved by class A because it exists in multiple roles (S, R)"),
		// A public method of the same name does not settle it.
		RaisedCase(#"say 'x'; role R { method !p { } }; role S { method !p { } }; class A does R does S { method p { } }"#, "X::Role::Unresolved::Method", "Method 'p' must be resolved by class A because it exists in multiple roles (S, R)"),
		RaisedCase(#"say 'x'; role R { multi method !p(Int) { } }; role S { multi method !p(Str) { } }; class A does R does S { }"#, "X::Role::Unresolved::Method", "Method 'p' must be resolved by class A because it exists in multiple roles (S, R)"),
		RaisedCase(#"say 'x'; role S { method p { ... } }; class A does S { method !p { } }"#, "X::Comp::AdHoc", nil),
	]

	@Test("conflicts and requirements of roles", arguments: PrivateMethodProgramTests.conflictCases)
	func conflict(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let redispatchCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { callsame.raku }; method m { self!p } }; say A.m"#, "Nil\n"),
		PrintedCase(#"class A { method p { 1 } }; class B is A { method !p { callsame.raku }; method m { self!p } }; say B.m"#, "Nil\n"),
		PrintedCase(#"class A { method !p { nextsame; 3 }; method m { self!p.raku } }; say A.m"#, "Nil\n"),
	]

	@Test("a private method has nothing to defer to", arguments: PrivateMethodProgramTests.redispatchCases)
	func redispatch(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let introspectionCases: [PrintedCase] = [
		PrintedCase(#"class A { method !p { 1 }; method !q { 2 }; method r { } }; class B is A { method !s { } }; say A.^private_methods.map(*.name).join(' '), '|', B.^private_methods.map(*.name).join(' ')"#, "p q|s\n"),
		PrintedCase(#"class A { method !p { 1 } }; my $m = A.^find_private_method("p"); say $m.^name, ' ', $m.name, ' ', $m(A), ' ', A.^find_private_method("zz").raku"#, "Method p 1 Mu\n"),
	]

	@Test("introspection of private methods", arguments: PrivateMethodProgramTests.introspectionCases)
	func introspection(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let introspectionFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method !p { } }; A.^methods(:private)"#, "X::AdHoc", "Unexpected named argument 'private' passed")
	]

	@Test("methods does not list private ones on request", arguments: PrivateMethodProgramTests.introspectionFailureCases)
	func introspectionFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
