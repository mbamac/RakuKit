// Lexical methods (`my method`, `our method`), methods as values, methods
// declared inside a block or a method, and how a method object shows itself.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: my method and our method")
struct LexicalMethodProgramTests {
	static let classCases: [PrintedCase] = [
		PrintedCase(#"class A { my method r { "w" ~ self.^name }; our method o { "h" ~ self.^name }; method t { r(self) ~ o(self) } }; say A.t; say A::o(A)"#, "wAhA\nhA\n"),
		PrintedCase(#"class A { my method r { 1 }; our method o { 1 } }; say A.can("r").elems, " ", A.can("o").elems; say A.^methods.map(*.name).grep("r" | "o").elems"#, "0 0\n0\n"),
		PrintedCase(#"class A { my method r($x) { "$x" ~ self.^name }; method t { say self.&r(1); say (self.&r: 2); say r(self, 3) } }; A.t"#, "1A\n2A\n3A\n"),
		PrintedCase(#"class A { our method o($x) { "$x" ~ self.^name } }; say A.&A::o(1); say A::o(A, 2)"#, "1A\n2A\n"),
		// The name is visible before the declaration.
		PrintedCase(#"class A { method t { self.&later }; my method later { "l" } }; say A.t"#, "l\n"),
		PrintedCase(#"class A { my method p($x) { $x * 2 }; method t { (1, 2).map({ p(self, $_) }).List } }; say A.t"#, "(2 4)\n"),
		PrintedCase(#"class A { my method p { "p" }; method t { my $m = &p; say self.$m, $m(self), self.&p() } }; A.t"#, "ppp\n"),
		PrintedCase(#"class A { my method r { $!v }; has $!v = 3; method t { r(self) } }; say A.new.t"#, "3\n"),
		PrintedCase(#"class A { has $!v = 3; my method r { $!v }; method t { r(self) } }; say A.new.t"#, "3\n"),
		// A method of the same name is another thing.
		PrintedCase(#"class A { my method r { 1 }; method r { 2 }; method t { say r(self), " ", self.r } }; A.t"#, "1 2\n"),
		PrintedCase(#"class A { method r { 2 }; sub r($x) { 3 }; method t { say r(self), " ", self.r, " ", (r self:) } }; A.t"#, "3 2 2\n"),
		PrintedCase(#"class A { our method o { "a" } }; class B is A { }; say A::o(B), A::o(B.new)"#, "aa\n"),
		PrintedCase(#"class A { my $r = my method r { 1 }; method t { say $r.^name, " ", $r(self) } }; A.t"#, "Method 1\n"),
		PrintedCase(#"class A { my submethod r { 1 }; method t { r(self) } }; say A.t"#, "1\n"),
		PrintedCase(#"class A { our submethod r { 1 } }; say A::r(A)"#, "1\n"),
		PrintedCase(#"class A { has method r { 1 } }; say A.r"#, "1\n"),
		PrintedCase(#"class A { my method r { callsame.raku }; method t { r(self) } }; say A.t"#, "Nil\n"),
		PrintedCase(#"class A { my method r(:$x) { $x // "u" }; method t { say r(self, :x(1)), " ", r(self, :zz) } }; A.t"#, "1 u\n"),
		PrintedCase(#"class A { method o { &?ROUTINE.name ~ " " ~ &?ROUTINE.^name } }; say A.o"#, "o Method\n"),
		PrintedCase(#"role R { my method r { "r" ~ self.^name }; method t { r(self) } }; class A does R { }; say A.t"#, "rA\n"),
		PrintedCase(#"module M { our method o { self } }; say M::o(5)"#, "5\n"),
		PrintedCase(#"class A { our method o { return self } }; say ({ "foo" => &A::o }.<foo>(A.new)) ~~ A"#, "True\n"),
		PrintedCase(#"class A { my method p { "p" }; say(p(A)); }"#, "p\n"),
	]

	@Test("a lexical method is called as a routine, with the invocant first", arguments: LexicalMethodProgramTests.classCases)
	func lexical(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class A { my method r { } }; A.r"#, "X::Method::NotFound", "No such method 'r' for invocant of type 'A'"),
		RaisedCase(#"class A { our method o { } }; A.o"#, "X::Method::NotFound", "No such method 'o' for invocant of type 'A'"),
		RaisedCase(#"class A { my method r($x) { }; method t { (r self: 4) } }; A.t"#, "X::Method::NotFound", "No such method 'r' for invocant of type 'A'"),
		RaisedCase(#"class A { { my method inner { } } }; A.inner"#, "X::Method::NotFound", nil),
		RaisedCase(#"class A { our method o { } }; class B is A { }; B.o"#, "X::Method::NotFound", nil),
		RaisedCase(#"class A { my method r { 1 } }; A::r(A)"#, "X::AdHoc", "Could not find symbol '&r' in 'A'"),
		RaisedCase(#"class A { our method o { } }; A::o(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected A but got Int (5)"),
		RaisedCase(#"class A { my method r { }; method t { r() } }; A.t"#, "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RaisedCase(#"say 'x'; role R { our method o { 1 } }"#, "X::Declaration::OurScopeInRole", "Cannot declare our-scoped method inside of a role\n(the scope inside of a role is generic, so there is no unambiguous\npackage to install the symbol in)"),
		RaisedCase(#"say 'x'; class A { state method r { 1 } }"#, "X::Declaration::Scope", "Cannot use 'state' with method declaration"),
		RaisedCase(#"say 'x'; class A { }; self!p"#, "X::Syntax::Self::WithoutObject", nil),
		RaisedCase(#"say 'x'; class A { my multi method r(Int) { "i" } }"#, "X::NYI", nil),
		RaisedCase(#"say 'x'; method f { 1 }; f(5)"#, "X::Comp::Group", nil),
		RaisedCase(#"say 'x'; if True { my method f { 7 }; }; f(5)"#, "X::Undeclared::Symbols", nil),
	]

	@Test("what a lexical method is not", arguments: LexicalMethodProgramTests.failureCases)
	func failures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// A method of the mainline has no package to belong to.
	@Test("a has-scoped method in the mainline is useless")
	func uselessMethod() throws {
		let host = try CollectedInterpreter()
		let result = host.run("method f { 1 }; say 5")
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(result.printed == "5\n")
		let errors = host.errors.text
		#expect(
			errors.contains("Useless declaration of a has-scoped method in the mainline. Did you mean 'my method f'?"),
			"\(errors.debugDescription)")
	}

	static let mainlineCases: [PrintedCase] = [
		PrintedCase(#"our method f { self + 1 }; say f(5)"#, "6\n"),
		PrintedCase(#"my method f { self + 1 }; say f(5), " ", 5.&f, " ", &f.^name"#, "6 6 Method\n"),
		PrintedCase(#"my method f($x) { self + $x }; say f(5, 1), " ", 5.&f(2), " ", (5.&f: 3), " ", 5.?&f(1)"#, "6 7 8 6\n"),
		PrintedCase(#"my submethod f { self + 1 }; say f(5)"#, "6\n"),
	]

	@Test("a lexical method outside a class", arguments: LexicalMethodProgramTests.mainlineCases)
	func mainline(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let valueCases: [PrintedCase] = [
		PrintedCase(#"my $m = method { self.^name }; say 5.$m, " ", $m(5), " ", $m.^name; say $m.name.raku"#, "Int Int Method\n\"\"\n"),
		PrintedCase(#"my $m = method ($x) { "{self}$x" }; say 5.$m(1), " ", $m(5, 1), " ", $m.arity, " ", $m.count"#, "51 51 2 2\n"),
		PrintedCase(#"my $m = method foo { "{self}" }; say 5.$m, " ", $m.name"#, "5 foo\n"),
		PrintedCase(#"my $m = anon method foo { "{self}" }; say 5.$m, " ", $m.name"#, "5 foo\n"),
		PrintedCase(#"my $m = submethod { self.^name }; say 5.$m, " ", $m.^name"#, "Int Submethod\n"),
		PrintedCase(#"my $m = submethod foo($x) { "{self}$x" }; say 5.$m(1), " ", $m.^name, " ", $m.name"#, "51 Submethod foo\n"),
		PrintedCase(#"my $m = method (Int:D $x:) { $x + 1 }; say 5.$m"#, "6\n"),
		PrintedCase(#"my $m = method (Str $s: $n) { $s x $n }; say "a".$m(3)"#, "aaa\n"),
		PrintedCase(#"my $m = method { $_ // "undef" }; say 5.$m"#, "undef\n"),
		PrintedCase(#"my $m = method { $.abs }; say (-5).$m"#, "5\n"),
		PrintedCase(#"my $m = method (:$x) { $x // "u" }; say 5.$m(:x(1)), " ", 5.$m(:y)"#, "1 u\n"),
		PrintedCase(#"my $m = method { "{self}" }; say $m.($_) given 7"#, "7\n"),
		PrintedCase(#"class A { }; A.^add_method("z", method ($x) { "z$x" ~ self.^name }); say A.z(1)"#, "z1A\n"),
		PrintedCase(#"class A { }; A.^add_method("z", my method qq { &?ROUTINE.name }); say A.z"#, "qq\n"),
		// A named method that is a value in a class body is also its method.
		PrintedCase(#"class A { my $x = method foo { 1 }; method t { say $x.name, " ", $x.^name } }; A.t; say A.foo"#, "foo Method\n1\n"),
		// Each evaluation gives a closure of its own.
		PrintedCase(#"my @m; for 1, 2 -> $i { @m.push(method { $i }) }; my $f = @m[0]; say 5.$f, " ", @m[1](5)"#, "1 2\n"),
		PrintedCase(#"my @m; for 1, 2 -> $i { @m.push(anon method foo { $i }) }; say @m[0](5), " ", @m[1](5), " ", @m[0] === @m[1]"#, "1 2 False\n"),
		PrintedCase(#"my @a; my $n; for 1 .. 5 -> $i { @a.push(anon method foo { $n++ }) }; .($_) for @a; say $n"#, "5\n"),
	]

	@Test("a method as a value", arguments: LexicalMethodProgramTests.valueCases)
	func values(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let valueFailureCases: [RaisedCase] = [
		RaisedCase(#"my $m = method { }; $m()"#, "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RaisedCase(#"my $m = method (Int:D $x:) { }; "a".$m"#, "X::TypeCheck::Binding::Parameter", #"Type check failed in binding to parameter '$x'; expected Int but got Str ("a")"#),
		RaisedCase(#"my $m = method (Int:D $x:) { }; Int.$m"#, "X::Parameter::InvalidConcreteness", nil),
		RaisedCase(#"my $m = method (--> Int) { "x" }; 5.$m"#, "X::TypeCheck::Return", #"Type check failed for return value; expected Int but got Str ("x")"#),
		RaisedCase(#"say 'x'; my $m = method { self!p }"#, "X::Method::Private::Unqualified", "Calling private method 'p' must be fully qualified with the package containing that private method."),
	]

	@Test("a method value binds its invocant", arguments: LexicalMethodProgramTests.valueFailureCases)
	func valueFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let nestedCases: [PrintedCase] = [
		PrintedCase(#"class A { { method inner { "in" } }; method o { method nested { "ne" }; 1 } }; say A.inner, " ", A.nested, " ", A.o"#, "in ne 1\n"),
		// The variables of the outer method are those of its last run.
		PrintedCase(#"class A { method foo { my $a = 42; method bar { $a } } }; my $x = A.new; say $x.bar.raku; $x.foo; say $x.bar"#, "Any\n42\n"),
		PrintedCase(#"class A { method foo($v) { my $a = $v; method bar { $a } } }; my $x = A.new; $x.foo(1); $x.foo(2); say $x.bar, " ", A.new.bar"#, "2 2\n"),
		PrintedCase(#"class A { method foo { method bar { self.^name }; 1 } }; say A.bar, " ", A.foo"#, "A 1\n"),
	]

	@Test("a method declared inside a block or a method", arguments: LexicalMethodProgramTests.nestedCases)
	func nested(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let showCases: [PrintedCase] = [
		PrintedCase(#"class C { submethod s { } }; say C.can("s")[0].^name, " ", C.can("s")[0] ~~ Method, " ", C.can("s")[0] ~~ Submethod"#, "Submethod False True\n"),
		PrintedCase(#"say Method.^mro.map(*.^name).join(" "); say Submethod.^mro.map(*.^name).join(" ")"#, "Method Routine Block Code Any Mu\nSubmethod Routine Block Code Any Mu\n"),
		PrintedCase(#"say Method.raku, " ", Submethod.raku, " ", Method.gist"#, "Method Submethod (Method)\n"),
		PrintedCase(#"class A { method m($x) { }; method n { }; submethod s { } }; say A.^find_method("m").gist, A.^find_method("n").gist, A.^find_method("s").gist"#, "mns\n"),
		PrintedCase(#"class A { method m($x) { } }; say A.^find_method("m").raku.starts-with('method m (A $:: $x, *%_) { #`(Method|')"#, "True\n"),
		PrintedCase(#"class A { submethod s { } }; say A.^find_method("s").raku.starts-with('submethod s (A $:: *%_) { #`(Submethod|')"#, "True\n"),
		PrintedCase(#"say (method { }).raku.starts-with('method (Mu $:: *%_) { #`(Method|')"#, "True\n"),
		PrintedCase(#"say (method ($a: $b) { }).raku.starts-with('method ($a:: $b, *%_) { #`(Method|')"#, "True\n"),
		PrintedCase(#"class A { has $.x }; say A.^find_method("x").raku.starts-with('method x (A:D $:: *%_) { #`(Method|'); say A.^find_method("x").^name"#, "True\nMethod\n"),
		PrintedCase(#"class A { multi method m(Int) { }; multi method m(Str) { } }; say A.^find_method("m").raku; say A.^find_method("m").candidates[0].raku.starts-with('multi method m (A $:: Int $, *%_) { #`(Method|')"#, "proto method m (::T  $:: |) {*}\nTrue\n"),
		PrintedCase(#"class A { method m($x) { }; method n { }; method o(A:D $s: :$k!) { } }; say A.^find_method("m").signature.raku; say A.^find_method("n").signature.raku; say A.^find_method("o").signature.raku"#, ":(A $:: $x, *%_)\n:(A $:: *%_)\n:(A:D $s:: :$k!, *%_)\n"),
		PrintedCase(#"class A { method m($x) { } }; say A.^find_method("m").signature.gist"#, "(A $:: $x, *%_)\n"),
		PrintedCase(#"class A { method m { } }; say A.^find_method("m").package, A.^find_method("m").returns, A.^find_method("m") ~~ Routine"#, "(A)(Mu)True\n"),
	]

	@Test("how a method shows itself", arguments: LexicalMethodProgramTests.showCases)
	func shows(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
