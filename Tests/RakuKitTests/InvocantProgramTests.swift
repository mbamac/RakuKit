// The invocant of a method: the ways to write it, its checks and their errors,
// `self`, `$.m`, `@.m` and `%.m`, and `self` in a class that is a list.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the invocant of a method")
struct InvocantProgramTests {
	static let formCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v = 3; method m($me: $x) { $me.v + $x + self.v } }; say A.new.m(1)"#, "7\n"),
		PrintedCase(#"class A { method m($me:) { $me === self } }; say A.m, " ", A.new.m"#, "True True\n"),
		// `$_` is a name for the invocant only when the signature says so.
		PrintedCase(#"class A { method m($_:) { .^name }; method n { .^name }; method o($_: $x) { .^name ~ $x } }; say A.m; say A.new.m; say A.n; say A.o(1)"#, "A\nA\nAny\nA1\n"),
		PrintedCase(#"class A { method m(::T $:) { T } }; say A.new.m; say A.m"#, "(A)\n(A)\n"),
		PrintedCase(#"class A { method n(::T $s: T $x) { T.^name ~ $x.^name } }; say A.n(A.new)"#, "AA\n"),
		PrintedCase(#"class A { method m(A:D:) { "D" }; method n(A:U:) { "U" } }; say A.new.m, A.n"#, "DU\n"),
		PrintedCase(#"class A { method m(A:D $s:) { "D" }; method n(A:U $s:) { "U" } }; say A.new.m, A.n"#, "DU\n"),
		PrintedCase(#"class A { method m(::?CLASS:D:) { "D" }; method n(::?CLASS:U $c:) { $c.^name } }; say A.new.m, A.n"#, "DA\n"),
		PrintedCase(#"class A { method m(::?CLASS $s: $x) { "$x" } }; class B is A { }; say A.m(1), B.m(2), B.new.m(3)"#, "123\n"),
		PrintedCase(#"class A { method m(\me:) { me.^name ~ self.^name }; method n(\me: \x) { x } }; say A.m; say A.n(4)"#, "AA\n4\n"),
		PrintedCase(#"class A { method m($:) { 5 }; method n($: $x) { $x } }; say A.m; say A.n(3)"#, "5\n3\n"),
		PrintedCase(#"class A is Array { method m(@s:) { @s.elems }; method n(@s: $x) { @s[$x] } }; say A.new(1, 2, 3).m; say A.new(1, 2, 3).n(1)"#, "3\n2\n"),
		PrintedCase(#"class A is Hash { method m(%s:) { %s.elems } }; my %h is A = a => 1; say %h.m"#, "1\n"),
		PrintedCase(#"class A { multi method m(A:U:) { "U" }; multi method m(A:D:) { "D" } }; say A.m, A.new.m"#, "UD\n"),
		PrintedCase(#"class A { method m($s: :$x = 4, *@r) { "$x @r[]" } }; say A.m(1, 2, :x(3)); say A.m"#, "3 1 2\n4 \n"),
		PrintedCase(#"class A { method m($me :) { $me.^name } }; say A.m"#, "A\n"),
		PrintedCase(#"class A { method m($me:$x) { $me.^name ~ $x } }; say A.m(1)"#, "A1\n"),
		PrintedCase(#"my $s = :($x: $y); say $s.arity"#, "2\n"),
	]

	@Test("the ways to write the invocant", arguments: InvocantProgramTests.formCases)
	func forms(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"class A { method m($self is copy:) { $self = 5; self.^name ~ $self } }; say A.new.m"#, "A5\n"),
		// The topic of a method is its own.
		PrintedCase(#"$_ = 9; class A { method m { $_.raku } }; say A.m"#, "Any\n"),
		PrintedCase(#"class A { method m { $_ = 7; self.n ~ $_ }; method n { $_ // "undef" } }; say A.m"#, "undef7\n"),
		PrintedCase(#"class A { method m { sub f { self }; f() } }; say A.m"#, "(A)\n"),
		PrintedCase(#"class A { method m { my &f = { self }; f() } }; say A.m"#, "(A)\n"),
	]

	@Test("the invocant and its container", arguments: InvocantProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let assignmentCases: [RaisedCase] = [
		RaisedCase(#"class A { method m($self:) { $self = 5 } }; A.new.m"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { method m($_: $x) { $_ = 4 } }; A.m(1)"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { method m { self = 5 } }; A.new.m"#, "X::Assignment::RO", nil),
	]

	@Test("the invocant cannot be assigned to", arguments: InvocantProgramTests.assignmentCases)
	func assignments(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// Forms of the invocant that are refused when the program is compiled, so
	// that nothing of it runs: the call of a method does not hand on the
	// container of its invocant, and a condition on it is not supported.
	static let rwRefusal = "The trait 'is rw' on an invocant not yet implemented. Sorry."
	static let rawRefusal = "The trait 'is raw' on an invocant not yet implemented. Sorry."
	static let whereRefusal = "Conditions on the invocant not yet implemented. Sorry."

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method m($self is rw:) { 5 } }; my $a = A.new; say $a.m"#, "X::NYI", rwRefusal),
		RaisedCase(#"say 'x'; class A { method m($self is rw:) { 5 } }; A.new.m"#, "X::NYI", rwRefusal),
		RaisedCase(#"say 'x'; class A { method m($self is raw:) { $self.VAR.^name } }; my $a = A.new; say $a.m"#, "X::NYI", rawRefusal),
		RaisedCase(#"say 'x'; class A { has $.v = 1; method m($s where .v > 1: $x) { "ok $x" } }; say A.new(v => 2).m(1)"#, "X::NYI", whereRefusal),
		RaisedCase(#"say 'x'; class A { has $.v = 1; multi method m($s where { .v > 1 }:) { "big" }; multi method m($s:) { "small" } }; say A.new.m"#, "X::NYI", whereRefusal),
		RaisedCase(#"say 'x'; class A { method m($s where { False }:) { } }; A.new.m"#, "X::NYI", whereRefusal),
		RaisedCase(#"say 'x'; class A { method m($s where { False }:) { } }; try A.new.m; say $!.constraint"#, "X::NYI", whereRefusal),
	]

	@Test("a form of the invocant that is refused", arguments: InvocantProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// The invocant is taken out of its container before the method is found,
	// so the method never sees the variable of the caller.
	static let lostContainerCases: [PrintedCase] = [
		PrintedCase(#"class A { method m(\s:) { s.VAR.^name } }; my $a = A.new; say $a.m; say A.new.m"#, "Scalar\nA\n"),
		PrintedCase(#"class A is Array { method m($s:) { my $i = 0; $i++ for $s; $i }; method n(\s:) { my $i = 0; $i++ for s; $i }; method o($_:) { my $i = 0; $i++ for $_; $i } }; my $a = A.new(1, 2, 3); say $a.m, " ", $a.n, " ", $a.o, " ", A.new(1, 2, 3).n"#, "1 1 1 3\n"),
	]

	@Test("an invocant that keeps the container of the caller", arguments: InvocantProgramTests.lostContainerCases)
	func keptContainer(_ testCase: PrintedCase) throws {
		withKnownIssue("the container of the invocant does not reach the method") {
			try expectListProgram(testCase)
		}
	}

	static let typeCheckCases: [RaisedCase] = [
		RaisedCase(#"class A { method m(Int $a:) { } }; A.new.m"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$a'; expected Int but got A (A.new)"),
		RaisedCase(#"class A { method m(Int:) { } }; A.m"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected Int but got A (A)"),
		RaisedCase(#"class A { method m(Int $:) { } }; A.m"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected Int but got A (A)"),
		RaisedCase(#"class A { method m(::T $s: T $x) { } }; A.m(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected A but got Int (5)"),
		RaisedCase(#"class A { method m(@s:) { } }; A.m"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '@s'; expected Positional but got A (A)"),
		// Without a declaration the invocant has the type of the class.
		RaisedCase(#"class A { method m { } }; class B { }; A.^find_method("m")(B)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected A but got B (B)"),
		RaisedCase(#"class A { method m { } }; A.^find_method("m")(5)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected A but got Int (5)"),
		RaisedCase(#"class A { method m(A $me:) { } }; class B { }; A.^find_method("m")(B)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$me'; expected A but got B (B)"),
		RaisedCase(#"class A { method m { } }; A.^find_method("m")()"#, "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RaisedCase(#"class A { method m { } }; A.^find_method("m")(A, 1)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
	]

	@Test("an invocant of the wrong type", arguments: InvocantProgramTests.typeCheckCases)
	func typeChecks(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let concretenessCases: [RaisedCase] = [
		RaisedCase(#"class A { method m(A:D $s:) { } }; A.m"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'm' must be an object instance of type 'A', not a\ntype object of type 'A'. Did you forget a '.new'?"),
		RaisedCase(#"class A { method n(A:U $s:) { } }; A.new.n"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'n' must be a type object of type 'A', not an object\ninstance of type 'A'. Did you forget a 'multi'?"),
		RaisedCase(#"class A { method m(::?CLASS:D:) { } }; A.m"#, "X::Parameter::InvalidConcreteness", "Invocant of method 'm' must be an object instance of type 'A', not a\ntype object of type 'A'. Did you forget a '.new'?"),
		RaisedCase(#"class A { multi method m(A:U:) { } }; A.new.m"#, "X::Multi::NoMatch", nil),
	]

	@Test("an invocant that is not definite enough", arguments: InvocantProgramTests.concretenessCases)
	func concreteness(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let fieldCases: [PrintedCase] = [
		PrintedCase(#"class A { method m(Int $a:) { } }; try A.new.m; say $!.symbol, " ", $!.got.^name, " ", $!.expected.^name"#, "$a A Int\n"),
		PrintedCase(#"class A { method m(Int:) { } }; try A.m; say $!.symbol"#, "<anon>\n"),
		PrintedCase(#"class A { method m(A:D $s:) { } }; try A.m; say $!.expected, " ", $!.got, " ", $!.routine, " ", $!.param, " ", $!.should-be-concrete, " ", $!.param-is-invocant"#, "A A m $s True True\n"),
		PrintedCase(#"class A { method m(A:U:) { } }; try A.new.m; say $!.param, " ", $!.should-be-concrete"#, "<anon> False\n"),
		PrintedCase(#"class A { multi method m(A:U:) { } }; try A.new.m; say $!.message.starts-with('Cannot resolve caller m(A:D: ); none of these signatures matches')"#, "True\n"),
	]

	@Test("the fields of the errors of the invocant", arguments: InvocantProgramTests.fieldCases)
	func fields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; class A { method m(\self:) { } }"#, "X::Redeclaration", "Redeclaration of symbol 'self'."),
		RaisedCase(#"say 'x'; class A { method m(\self: $x) { } }"#, "X::Redeclaration", "Redeclaration of symbol 'self'."),
		RaisedCase(#"say 'x'; class A { method m($a, $b: $c) { } }"#, "X::Syntax::Signature::InvocantMarker", "Can only use : as invocant marker in a signature after the first parameter"),
		RaisedCase(#"say 'x'; class A { method m($a: $b: $c) { } }"#, "X::Syntax::Signature::InvocantMarker", "Can only use : as invocant marker in a signature after the first parameter"),
		RaisedCase(#"say 'x'; sub f($x:) { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; sub f($x: $y) { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; my $b = -> $x: $y { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; my $b = -> $x: { }"#, "X::Syntax::Signature::InvocantNotAllowed", "Can only use the : invocant marker in the signature for a method"),
		RaisedCase(#"say 'x'; class A { method m($me:, $x) { } }"#, "X::Syntax::Malformed", "Malformed parameter"),
		RaisedCase(#"say 'x'; self"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"say 'x'; sub f { self }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"say 'x'; class A { sub f { self } }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"say 'x'; class A { self.foo }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"say 'x'; my $b = { self }"#, "X::Syntax::Self::WithoutObject", "'self' used where no object is available"),
		RaisedCase(#"say 'x'; $.foo"#, "X::Syntax::NoSelf", "Variable $.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; @.foo"#, "X::Syntax::NoSelf", "Variable @.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; %.foo"#, "X::Syntax::NoSelf", "Variable %.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; sub f { $.foo }"#, "X::Syntax::NoSelf", "Variable $.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { sub f { $.foo } }"#, "X::Syntax::NoSelf", "Variable $.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { $.foo }"#, "X::Syntax::NoSelf", "Variable $.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; { $.foo }"#, "X::Syntax::NoSelf", "Variable $.foo used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { method m { 1 }; my $x = $.m; }"#, "X::Syntax::NoSelf", "Variable $.m used where no 'self' is available"),
		RaisedCase(#"say 'x'; class A { has $.a = 5; has $.b = $.a + 1 }"#, "X::Syntax::VirtualCall", "Virtual method call $.a may not be used on partially constructed object (maybe you mean $!a for direct attribute access here?)"),
		RaisedCase(#"say 'x'; class A { has $.x; submethod BUILD(:$.x) { } }"#, "X::Syntax::VirtualCall", "Virtual method call $.x may not be used on partially constructed object (maybe you mean $!x for direct attribute access here?)"),
	]

	@Test("where an invocant or self cannot be written", arguments: InvocantProgramTests.declarationCases)
	func declarations(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let declarationFieldCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{sub f { $.foo }}; say $!.^name, " ", $!.variable"#, "X::Syntax::NoSelf $.foo\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; try EVAL Q{class A { has $.a = 1; has $.b = $.a }}; say $!.^name, " ", $!.call"#, "X::Syntax::VirtualCall $.a\n"),
	]

	@Test("the fields of the errors of self", arguments: InvocantProgramTests.declarationFieldCases)
	func declarationFields(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let selfInDefaultCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.a = 5; has $.b = self.a + 1 }; say A.new.b"#, "6\n")
	]

	@Test("self calls a method in a default value", arguments: InvocantProgramTests.selfInDefaultCases)
	func selfInDefault(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dotCases: [PrintedCase] = [
		// `$.m` is an item, `@.m` a list and `%.m` a hash.
		PrintedCase(#"class A { has $.x = (1, 2, 3); method t { my $n = 0; $n++ for $.x; my $k = 0; $k++ for @.x; say "$n $k ", $.x.^name, " ", @.x.^name } }; A.new.t"#, "1 3 List List\n"),
		PrintedCase(#"class A { has @.a = 1, 2; method t { say $.a.raku; say @.a.raku } }; A.new.t"#, "$[1, 2]\n[1, 2]\n"),
		PrintedCase(#"class A { method l { 1, 2, 3 }; method t { say $.l.raku; say @.l.raku; my @x = $.l; my @y = @.l; say @x.elems, " ", @y.elems, " ", @.l.^name } }; A.t"#, "$(1, 2, 3)\n(1, 2, 3)\n1 3 List\n"),
		PrintedCase(#"class A { method l { 5 }; method h { (a => 1, b => 2) }; method t { say @.l.raku; say %.h.raku; say $.l } }; A.t"#, "(5,)\n{:a(1), :b(2)}\n5\n"),
		PrintedCase(#"class A { method h { {a => 1} }; method t { say %.h<a>, " ", %.h.^name, " ", $.h<a> } }; A.t"#, "1 Hash 1\n"),
		PrintedCase(#"class A { method m(|c) { c.raku }; method t { say $.m; say $.m(1, 2); say $.m(1, :x); say $.m() } }; A.t"#, "\\()\n\\(1, 2)\n\\(1, :x)\n\\()\n"),
		PrintedCase(#"class A { method m(|c) { c.raku }; method t { say ($.m: 1, 2) } }; A.t"#, "\\(1, 2)\n"),
		PrintedCase(#"class A { method m(|c) { c.list }; method t { say @.m(1, 2); say %.m(1, 2).raku } }; A.t"#, "(1 2)\n{\"1\" => 2}\n"),
		PrintedCase(#"class A { method m { "m" }; method t { "a $.m b $.m() @.m[] $.m.uc() c" } }; say A.t"#, "a m b m m M c\n"),
		PrintedCase(#"class A { method m { "m" }; method t { "$.m.uc" } }; say A.t"#, "m.uc\n"),
		PrintedCase(#"class A { method m { 1 }; method t { &.m } }; say A.t"#, "1\n"),
		PrintedCase(#"class A { method m { -> $x { $x + 1 } }; method t { $.m()(4) } }; say A.t"#, "5\n"),
		PrintedCase(#"class A { method m { -> $x { $x + 1 } }; method t { $.m.(4) } }; say A.t"#, "5\n"),
		PrintedCase(#"class A { has $.v is rw = 1; method t { $.v = 5; $.v++; $.v += 2; $!v } }; say A.new.t"#, "8\n"),
		PrintedCase(#"class A { has @.v; method t { @.v = 1, 2; @.v.push(3); @.v[0] = 9; say @!v; say $.v[1] } }; A.new.t"#, "[9 2 3]\n2\n"),
		PrintedCase(#"class A { has %.v; method t { %.v = a => 1; %.v<b> = 2; say %!v.sort.List } }; A.new.t"#, "(a => 1 b => 2)\n"),
		PrintedCase(#"class A { method m { 1 }; submethod s { $.m } }; say A.s"#, "1\n"),
		PrintedCase(#"class A { method m { 1 }; method t { my &f = { $.m }; f() + (1, 2).map({ $.m }).sum } }; say A.t"#, "3\n"),
		PrintedCase(#"class A { method m { 1 }; method t { sub f { $.m }; f() } }; say A.t"#, "1\n"),
		PrintedCase(#"class A { method A-b { 1 }; method t { $.A-b + 1 } }; say A.t"#, "2\n"),
	]

	@Test("calling a method with a dot and a sigil", arguments: InvocantProgramTests.dotCases)
	func dots(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dotFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { method t { $.nosuch } }; A.t"#, "X::Method::NotFound", "No such method 'nosuch' for invocant of type 'A'"),
		RaisedCase(#"class A { method t { @.nosuch } }; A.t"#, "X::Method::NotFound", "No such method 'nosuch' for invocant of type 'A'"),
		// A private method does not answer a dot.
		RaisedCase(#"class A { method !p { 1 }; method t { $.p } }; A.t"#, "X::Method::NotFound", nil),
		RaisedCase(#"class A { method h { 1, 2, 3 }; method t { %.h } }; A.t"#, "X::Hash::Store::OddNumber", nil),
	]

	@Test("a method that is not there for a dot", arguments: InvocantProgramTests.dotFailureCases)
	func dotFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// `self` of a class that is a list flattens; a variable that holds it does not.
	static let listClassCases: [PrintedCase] = [
		PrintedCase(#"class A is Array { method m { my $i = 0; $i++ for self; $i }; method n { my $i = 0; $i++ for $.list; $i } }; my $a = A.new(1, 2, 3); say $a.m, " ", $a.n, " ", A.new(1, 2, 3).m"#, "3 1 3\n"),
		PrintedCase(#"class A is Array { method m { (self,).flat.elems }; method n { my @x = self; @x.elems }; method o { flat(self, 1).elems }; method p { self.map({ 1 }).elems } }; my $a = A.new(1, 2, 3); say $a.m, " ", $a.n, " ", $a.o, " ", $a.p"#, "3 3 4 3\n"),
		PrintedCase(#"class A is Array { method me { self }; method r { return self } }; my $a = A.new(1, 2, 3); my @x = $a.me; my @y = $a.r; my $n = 0; $n++ for $a.me; say @x.elems, " ", @y.elems, " ", $n"#, "3 3 3\n"),
		PrintedCase(#"class A is Hash { method m { my $i = 0; $i++ for self; $i } }; my $a = A.new; $a<a> = 1; $a<b> = 2; say $a.m"#, "2\n"),
		PrintedCase(#"class A is List { method m { my $i = 0; $i++ for self; $i } }; say A.new(1, 2, 3).m"#, "3\n"),
	]

	@Test("self in a class that is a list", arguments: InvocantProgramTests.listClassCases)
	func listClasses(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let arrowCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; Foo->new"#, "X::Obsolete", nil),
		RaisedCase(#"say 'x'; my $foo = 5; $foo->num"#, "X::Obsolete", nil),
	]

	@Test("an arrow is no method call", arguments: InvocantProgramTests.arrowCases)
	func arrow(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
