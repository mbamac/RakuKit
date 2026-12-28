// The implicit `*%_` of methods: which routines have it, what it collects, the
// containers of its elements, and the variables a method cannot take from its
// body.
//
// Expected values come from running the language; `%_` in a method that has
// none is refused when compiling.

import RakuKit
import Testing

@Suite("Programs: the implicit *%_ of methods")
struct ImplicitNamedProgramTests {
	static let collectCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { %_ }; method n($x) { %_ }; method o(:$x) { %_ } }; say A.m(:a(1), :b).raku; say A.n(1, :a).raku; say A.o(:x(1), :y(2)).raku; say A.m.raku"#, "{:a(1), :b}\n{:a}\n{:y(2)}\n{}\n"),
		PrintedCase(#"class A { method m { %_.VAR.^name ~ %_.^name }; method n(*%_) { %_ } }; say A.m; say A.n(:q(1)).raku"#, "HashHash\n{:q(1)}\n"),
		PrintedCase(#"class A { method m(|c) { c.hash.keys.List } }; say A.m(:a(1))"#, "(a)\n"),
		PrintedCase(#"class A { method m(*%) { 1 } }; say A.m(:a(1))"#, "1\n"),
		PrintedCase(#"class A { method m(*@_) { @_[0] } }; say A.m("5")"#, "5\n"),
		PrintedCase(#"class A { method m(*%_) { 1 }; method n(*@_, *%_) { "@_[] {%_.raku}" } }; say A.n(1, :a)"#, "1 {:a}\n"),
		PrintedCase(#"class A { method m($x, *%_) { %_ } }; say A.m(1, :a).raku"#, "{:a}\n"),
		PrintedCase(#"class A { method m(--> Nil) { %_<a> } }; say A.m(:a(1)).raku"#, "Nil\n"),
		PrintedCase(#"class A { has $.x; method m($a, :$b = $!x) { "$a $b" } }; say A.new(x => 3).m(1, :zz)"#, "1 3\n"),
		PrintedCase(#"class A { has $.x }; say A.new(x => 3).x(:zz)"#, "3\n"),
		PrintedCase(#"class A { method m(:$x) { "$x" }; method t { self.m(|%_) } }; say A.t(:x(5), :y(6))"#, "5\n"),
		PrintedCase(#"class A { submethod s($x) { %_ } }; say A.s(1, :q).raku"#, "{:q}\n"),
		PrintedCase(#"class A { submethod s { "s" }; my method u { "u" }; method t { u(self, :zz) } }; say A.s(:zz), A.t"#, "su\n"),
		PrintedCase(#"class A { my method p { %_ }; method t { p(self, :q) } }; say A.t.raku"#, "{:q}\n"),
		PrintedCase(#"my $m = method { %_ }; say 5.$m(:a(1)).raku"#, "{:a(1)}\n"),
		PrintedCase(#"my method f($x) { %_ }; say f(5, 1, :a).raku; say 5.&f(1, :b).raku"#, "{:a}\n{:b}\n"),
		PrintedCase(#"my $m = anon method foo($x: $y) { %_ }; say 5.$m(1, :b).raku"#, "{:b}\n"),
		PrintedCase(#"class A { multi method m(:$a!) { "a" }; multi method m(:$b!) { "b" }; multi method m { "none" } }; say A.m(:a), " ", A.m(:b), " ", A.m(:c), " ", A.m(:a, :b), " ", A.m"#, "a b none a none\n"),
		PrintedCase(#"class A { method m is hidden-from-backtrace { %_ } }; say A.m(:a(1)).raku"#, "{:a(1)}\n"),
		PrintedCase(#"class A { method m is implementation-detail { %_ } }; say A.m(:a(1)).raku"#, "{:a(1)}\n"),
	]

	@Test("named arguments nobody asked for go to %_", arguments: ImplicitNamedProgramTests.collectCases)
	func collect(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let signatureCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { }; method n($x, :$y) { }; method s(A:) { }; method t(--> Int) { 1 } }; say A.^find_method("m").signature.raku; say A.^find_method("n").signature.raku; say A.^find_method("s").signature.raku; say A.^find_method("t").signature.raku"#, ":(A $:: *%_)\n:(A $:: $x, :$y, *%_)\n:(A $:: *%_)\n:(A $:: *%_ --> Int)\n"),
		PrintedCase(#"class A { method o(*%h) { }; method p(|c) { }; method q(*@a) { }; method r(**@a, *%_) { }; method m(*%) { } }; say A.^find_method("o").signature.raku; say A.^find_method("p").signature.raku; say A.^find_method("q").signature.raku; say A.^find_method("r").signature.raku; say A.^find_method("m").signature.raku"#, ":(A $:: *%h)\n:(A $:: |c)\n:(A $:: *@a, *%_)\n:(A $:: **@a, *%_)\n:(A $:: *%)\n"),
		PrintedCase(#"class A { submethod s { }; my method u { }; our method v { }; multi method w(Int) { }; method cu { &u } }; say A.^find_method("s").signature.raku; say A.cu.signature.raku; say &A::v.signature.raku; say A.^find_method("w").candidates[0].signature.raku"#, ":(A $:: *%_)\n:(A $:: *%_)\n:(A $:: *%_)\n:(A $:: Int $, *%_)\n"),
		// `*%_` counts for neither arity nor count, but it is a parameter.
		PrintedCase(#"class A { method m($x) { } }; my $s = A.^find_method("m"); say $s.arity, " ", $s.signature.params.elems, " ", $s.signature.params[*-1].name, " ", $s.signature.params[*-1].slurpy"#, "2 3 %_ True\n"),
		PrintedCase(#"grammar G { token TOP { a }; method m { 1 } }; say G.^find_method("TOP").signature.raku; say G.^find_method("m").signature.raku"#, ":(Mu $:: *%_)\n:(Mu $:: *%_)\n"),
		PrintedCase(#"class A is hidden { method m { 1 }; submethod s { 1 } }; say A.^find_method("m").signature.raku; say A.^find_method("s").signature.raku"#, ":(A $:: )\n:(A $:: )\n"),
		PrintedCase(#"class P { method m { 1 } }; class A hides P { method m { 1 } }; say A.^find_method("m").signature.raku"#, ":(A $:: *%_)\n"),
		PrintedCase(#"role R is hidden { method m { 1 } }; class A does R { }; say A.^find_method("m").signature.raku"#, ":(A $:: )\n"),
	]

	@Test("which methods have *%_", arguments: ImplicitNamedProgramTests.signatureCases)
	func signatures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hiddenCases: [PrintedCase] = [
		PrintedCase(#"class A is hidden { method n(:$x) { $x } }; say A.n(:x(2))"#, "2\n"),
		PrintedCase(#"class A is hidden { method m { 1 } }; class B is A { method m { 2 } }; say B.m(:a(1))"#, "2\n"),
		// A method of an ordinary role keeps it in a hidden class.
		PrintedCase(#"role R { method m { %_ } }; class B is hidden does R { }; say B.m(:a(1)).raku"#, "{:a(1)}\n"),
		PrintedCase(#"class A is hidden { multi method m { "one" }; multi method m($x) { "two" } }; say A.m(1)"#, "two\n"),
	]

	@Test("a hidden class", arguments: ImplicitNamedProgramTests.hiddenCases)
	func hidden(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unexpectedCases: [RaisedCase] = [
		RaisedCase(#"class A is hidden { method m { 1 } }; A.m(:a(1))"#, "X::AdHoc", "Unexpected named argument 'a' passed"),
		RaisedCase(#"class A is hidden { method n(:$x) { } }; A.n(:y)"#, "X::AdHoc", "Unexpected named argument 'y' passed"),
		RaisedCase(#"class A is hidden { submethod s { } }; A.s(:q)"#, "X::AdHoc", "Unexpected named argument 'q' passed"),
		RaisedCase(#"class A is hidden { my method p { }; method t { p(self, :q) } }; A.t"#, "X::AdHoc", "Unexpected named argument 'q' passed"),
		RaisedCase(#"role R is hidden { method m { 1 } }; class A does R { }; A.m(:q)"#, "X::AdHoc", "Unexpected named argument 'q' passed"),
		RaisedCase(#"class A { also is hidden; method m { 1 } }; A.m(:a(1))"#, "X::AdHoc", "Unexpected named argument 'a' passed"),
		// `also is hidden` reaches every method of the class.
		RaisedCase(#"class A { method m { 1 }; also is hidden; method n { 1 } }; A.m(:a(1))"#, "X::AdHoc", "Unexpected named argument 'a' passed"),
		RaisedCase(#"class A is hidden { multi method m { }; multi method m($x) { } }; A.m(:q)"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { method m($x) { } }; A.m(:x(1))"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
	]

	@Test("a method without *%_ refuses a named argument", arguments: ImplicitNamedProgramTests.unexpectedCases)
	func unexpected(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let blockCases: [PrintedCase] = [
		// A block sees the `%_` of the method; a sub has its own.
		PrintedCase(#"class A { method m { my &f = { $_ => %_ }; f(1).raku } }; say A.m(:a(1))"#, "1 => {:a(1)}\n"),
		PrintedCase(#"class A { method m { (1, 2).map({ %_<a> }).List } }; say A.m(:a(1))"#, "(1 1)\n"),
		PrintedCase(#"class A { method m { sub f { %_ }; f(:c(3)).raku } }; say A.m(:a(1))"#, "{:c(3)}\n"),
	]

	@Test("%_ inside a method", arguments: ImplicitNamedProgramTests.blockCases)
	func blocks(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let blockFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method m { my &f = { %_ }; f(:b(2)) } }; A.m(:a(1))"#, "X::AdHoc", "Unexpected named argument 'b' passed")
	]

	@Test("a block of a method takes no named arguments", arguments: ImplicitNamedProgramTests.blockFailureCases)
	func blockFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// The elements of a slurpy hash are the containers of the caller.
	static let containerCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { %_<a> = 5; %_<z> = 6; %_ } }; my %h = a => 1; say A.m(|%h).raku; say %h.raku"#, "{:a(5), :z(6)}\n{:a(5)}\n"),
		PrintedCase(#"class A { method m { %_<a> = 5; 1 } }; my $v = 1; A.m(:a($v)); say $v"#, "5\n"),
		PrintedCase(#"sub f(*%h) { %h<a> = 5 }; my $v = 1; f(:a($v)); my %q = a => 1; f(|%q); say $v, " ", %q.raku"#, "5 {:a(5)}\n"),
		PrintedCase(#"sub f(*@a) { @a[0] = 5 }; my $v = 1; f($v); my @q = 1, 2; f(@q); f(|@q); say $v, " ", @q"#, "1 [1 2]\n"),
	]

	@Test("the elements of %_ are the containers of the caller", arguments: ImplicitNamedProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let placeholderCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method m { @_.elems ~ %_.elems } }"#, "X::AdHoc", nil),
		RaisedCase(#"say 'x'; class A { method m(*%h) { %_ } }"#, "X::Signature::Placeholder", "Placeholder variable '%_' cannot override existing signature"),
		RaisedCase(#"say 'x'; class A { method m(|c) { %_ } }"#, "X::Signature::Placeholder", "Placeholder variable '%_' cannot override existing signature"),
		RaisedCase(#"say 'x'; class A is hidden { method m { %_ } }"#, "X::Signature::Placeholder", "Placeholder variable '%_' cannot override existing signature"),
		RaisedCase(#"say 'x'; class A { method m(:%_) { } }"#, "X::Redeclaration", "Redeclaration of symbol '%_'."),
	]

	@Test("variables a method cannot take from its body", arguments: ImplicitNamedProgramTests.placeholderCases)
	func placeholders(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
