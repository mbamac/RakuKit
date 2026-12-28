// The forms of a method call: a quoted name, code instead of a name, a class
// qualified name with a mark, a list of methods, hyper calls, arguments after
// a colon, assignment, and the spellings that are refused.
//
// Expected values come from running the language; where the program takes
// another way than a defect of it, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: forms of method calls")
struct MethodCallFormProgramTests {
	static let quotedCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; my $n = "m"; say B."$n"(), ' ', B.?"$n"(), ' ', B.*"$n"().raku, ' ', B.+"$n"().raku, ' ', B.?"no$n"().raku, ' ', B.*"no$n"().raku"#, "2 2 (2, 1) (2, 1) Nil ()\n"),
		// The name is evaluated once.
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; my $k = 0; sub name { $k++; "m" }; B.?"{name()}"(); B.*"{name()}"(); B.+"{name()}"(); say $k"#, "3\n"),
		// A quoted name is a method, never a macro.
		PrintedCase(#"say 5.?"WHAT"().raku, ' ', 5."WHAT"().raku"#, "Int Int\n"),
		PrintedCase(#"class A { method WHAT { "w" } }; say A.?"WHAT"(), ' ', A.*"WHAT"()[0], ' ', A.WHAT.raku"#, "w w A\n"),
		PrintedCase(#"class A { }; say A.?""().raku, ' ', A.*""().raku; try A.""(); say $!.^name, ' [', $!.method, ']'"#, "Nil ()\nX::Method::NotFound []\n"),
		// Named arguments and a flattened capture reach the method.
		PrintedCase(#"class A { method m(*@a, *%h) { @a.raku ~ %h.raku } }; my $o = A.new; my $n = "m"; say $o."$n"(a => 1)"#, "[]{:a(1)}\n"),
		PrintedCase(#"class A { method m(*@a, *%h) { @a.raku ~ %h.raku } }; my $o = A.new; my $n = "m"; my $c = \(1, :b(2)); say $o."$n"(|$c); say $o."$n"(2, |$c, :z)"#, "[1]{:b(2)}\n[2, 1]{:b(2), :z}\n"),
	]

	@Test("a quoted method name", arguments: MethodCallFormProgramTests.quotedCases)
	func quoted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let codeCases: [PrintedCase] = [
		PrintedCase(#"my $m = method { "m" ~ self }; say 5.$m, ' ', 5.?$m, ' ', 5.*$m.raku, ' ', 5.+$m.raku"#, "m5 m5 (\"m5\",) (\"m5\",)\n"),
		PrintedCase(#"my $m = method ($x) { "m{self}$x" }; say 5.$m(1), ' ', 5.?$m(1), ' ', 5.*$m(1).raku, ' ', 5.+$m(1).raku, ' ', (5.$m: 2)"#, "m51 m51 (\"m51\",) (\"m51\",) m52\n"),
		PrintedCase(#"my $m = -> $x { "b$x" }; say 5.$m, ' ', 5.?$m, ' ', 5.*$m.raku, ' ', 5.+$m.raku"#, "b5 b5 (\"b5\",) (\"b5\",)\n"),
		PrintedCase(#"my &f = sub ($x) { "f$x" }; say 5.&f, ' ', 5.?&f, ' ', 5.*&f.raku, ' ', 5.+&f.raku"#, "f5 f5 (\"f5\",) (\"f5\",)\n"),
		PrintedCase(#"sub f($x, $y = 0) { "f$x$y" }; say 5.&f, ' ', 5.?&f(1), ' ', 5.*&f(2).raku, ' ', 5.+&f(3).raku, ' ', (5.&f: 4)"#, "f50 f51 (\"f52\",) (\"f53\",) f54\n"),
		PrintedCase(#"say 5.&{ $_ + 1 }, ' ', 5.?&{ $_ + 1 }, ' ', 5.*&{ $_ + 1 }.raku, ' ', 5.+&{ $_ + 1 }.raku"#, "6 6 (6,) (6,)\n"),
		PrintedCase(#"say 5.$(* + 1), ' ', 5.?$(* + 1), ' ', 5.*$(* + 1).raku, ' ', 5.+$(* + 1).raku"#, "6 6 (6,) (6,)\n"),
		// A multi makes one choice, so the list has one element.
		PrintedCase(#"multi f(Int $x) { "i" }; multi f($x) { "a" }; say 5.*&f.raku, ' ', "a".+&f.raku"#, "(\"i\",) (\"a\",)\n"),
		PrintedCase(#"my $f = sub ($x) { "v$x" }; say 5.&$f"#, "v5\n"),
	]

	@Test("code instead of a method name", arguments: MethodCallFormProgramTests.codeCases)
	func code(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let codeFailureCases: [RaisedCase] = [
		RaisedCase(#"my $m = method ($x) { }; 5.?$m"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"my $m = method ($x) { }; 5.*$m"#, "X::AdHoc", "Too few positionals passed; expected 2 arguments but got 1"),
		RaisedCase(#"my &g = sub (Str $x) { }; my $v = 5; $v.?&g"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"my $s = "abs"; 5.$s"#, "X::Method::NotFound", "No such method 'CALL-ME' for string 'abs'"),
		RaisedCase(#"my $s = "abs"; 5.?$s"#, "X::Method::NotFound", "No such method 'CALL-ME' for string 'abs'"),
		RaisedCase(#"my $s = "abs"; 5.*$s"#, "X::Method::NotFound", "No such method 'CALL-ME' for string 'abs'"),
		RaisedCase(#"say 'x'; 5.&nosuch"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"say 'x'; 5.?&nosuch"#, "X::Undeclared::Symbols", nil),
	]

	@Test("code that cannot be called", arguments: MethodCallFormProgramTests.codeFailureCases)
	func codeFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let qualifiedCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; say B.?A::m, ' ', B.*A::m.raku, ' ', B.+A::m.raku"#, "1 (1,) (1,)\n"),
		// A missing method or a foreign type fails also with `.?`.
		PrintedCase(#"class A { }; class B is A { }; try B.?A::nope; say $!.^name; try B.*A::nope; say $!.^name; try B.+A::nope; say $!.^name; try B.?Int::abs; say $!.^name"#, "X::Method::InvalidQualifier\nX::Method::InvalidQualifier\nX::Method::InvalidQualifier\nX::Method::InvalidQualifier\n"),
	]

	@Test("a class qualified name with a mark", arguments: MethodCallFormProgramTests.qualifiedCases)
	func qualified(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// `.@list` calls the first method of the list; `callsame` and `nextsame`
	// go on to the next one.
	static let listCases: [PrintedCase] = [
		PrintedCase(#"class T { has $.x; has $.y; has $.called is rw = 0; our method m1 () { $!called++; "$.x|$.y" }; our method m2 () { $!called++; "$.x,$.y"; nextsame() }; our method m3 () { $!called++; "$.x~$.y" }; our method m4 () { $!called++; callsame(); } }; my @c = (&T::m1, &T::m2, &T::m3); my $o = T.new(:x<p>, :y<q>); say $o.@c(), ' ', $o.called; @c.shift; $o.called = 0; say $o.@c, ' ', $o.called; @c.unshift(&T::m4); $o.called = 0; say $o.@c, ' ', $o.called"#, "p|q 1\np~q 2\np~q 3\n"),
		// A method that does not take the arguments is passed over.
		PrintedCase(#"class T { our method a(Str $s) { "s" }; our method b(Int $i) { "i" } }; my @c = &T::a, &T::b; say T.@c(1)"#, "i\n"),
		// Two `our multi method` of one name are one routine with candidates.
		PrintedCase(#"class T { our multi method m(Int $x) { 'm-Int' }; our multi method m(Num $x) { 'm-Num' } }; say &T::m.candidates.elems"#, "2\n"),
		PrintedCase(#"class T { has $.called = 0; our multi method m(Int $x) { $!called++; 'm-Int' }; our multi method m(Num $x) { $!called++; 'm-Num' }; our multi method n(Int $x) { $!called++; 'n-Int' }; our multi method n(Num $x) { $!called++; 'n-Num' } }; my $o = T.new; my @c = &T::m, &T::n; say $o.*@c(3e0).sort.join(' '); say $o.*@c(3).sort.join(' '); say $o.called; say $o.*@c().raku; say $o.*@c([]).raku"#, "m-Num n-Num\nm-Int n-Int\n4\n()\n()\n"),
		PrintedCase(#"class T { our multi method m(Int $x) { 'm-Int' }; our multi method n(Int $x) { 'n-Int' } }; my @c = &T::m, &T::n; say T.+@c(3).sort.join(' '); say T.?@c(3); say T.?@c().raku, ' ', T.?@c([]).raku"#, "m-Int n-Int\nm-Int\nNil Nil\n"),
	]

	@Test("a list of methods", arguments: MethodCallFormProgramTests.listCases)
	func methodList(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let listFailureCases: [RaisedCase] = [
		RaisedCase(#"class T { our multi method m(Int $x) { } }; my @c = &T::m; T.+@c()"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class T { our multi method m(Int $x) { } }; my @c = &T::m; T.+@c([])"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class T { our method m(Int $x) { } }; my @c = &T::m; T.@c("a")"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class T { our method m { } }; my @c = &T::m; my @o = T, T; @o».@c"#, "X::NYI", nil),
	]

	@Test("a list of methods of which none fits", arguments: MethodCallFormProgramTests.listFailureCases)
	func methodListFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let hyperCases: [PrintedCase] = [
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; my @a = A, B; say @a».?m.raku, ' ', @a».*m.raku, ' ', @a».+m.raku, ' ', @a».?nope.raku, ' ', @a».*nope.raku"#, "[1, 2] [(1,), (2, 1)] [(1,), (2, 1)] [Any, Any] [(), ()]\n"),
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; my @a = A, B; my $n = "m"; say @a».?"$n"().raku, ' ', @a».*"$n"().raku, ' ', @a».+"$n"().raku, ' ', @a>>.?m.raku"#, "[1, 2] [(1,), (2, 1)] [(1,), (2, 1)] [1, 2]\n"),
		PrintedCase(#"class A { method m { 1 } }; class C { }; my @a = A, C; say @a».?m.raku, ' ', @a».*m.raku"#, "[1, Any] [(1,), ()]\n"),
		// `elems` is called on the inner lists, `abs` on their items.
		PrintedCase(#"my @a = (1, 2), (3, 4, 5); say @a».?elems.raku, ' ', @a».*elems.raku, ' ', @a».+elems.raku"#, "(2, 3) ((2, 2), (3, 3)) ((2, 2), (3, 3))\n"),
		PrintedCase(#"my @a = -1, [-2, 3]; say @a».?abs.raku"#, "[1, [2, 3]]\n"),
		PrintedCase(#"say (-1, 2)».?abs.^name, ' ', (-1, 2)».*abs.^name, ' ', [-1, 2]».?abs.^name, ' ', [-1, 2]».*abs.^name"#, "List List Array Array\n"),
		PrintedCase(#"sub f($x) { $x + 1 }; say (1, 2)».?&f.raku, ' ', (1, 2)».*&f.raku, ' ', (1, 2)».+&f.raku"#, "(2, 3) ((2,), (3,)) ((2,), (3,))\n"),
		PrintedCase(#"my $m = method { self + 1 }; say (1, 2)».$m.raku, ' ', (1, 2)».?$m.raku, ' ', (1, 2)».*$m.raku, ' ', (1, 2)».+$m.raku"#, "(2, 3) (2, 3) ((2,), (3,)) ((2,), (3,))\n"),
		PrintedCase(#"say (-1, 2)».Int::abs.raku, ' ', (-1, 2)».?Int::abs.raku, ' ', (-1, 2)».*Int::abs.raku, ' ', (-1, 2)».+Int::abs.raku"#, "(1, 2) (1, 2) ((1,), (2,)) ((1,), (2,))\n"),
		PrintedCase(#"my %h = a => -1, b => 2; say %h».?abs.sort.List.raku"#, "(:a(1), :b(2))\n"),
		// The quoted name is evaluated once for the whole list.
		PrintedCase(#"class A { method m { 1 } }; my $k = 0; sub n { $k++; "m" }; my @a = A, A; @a».?"{n()}"(); say $k"#, "1\n"),
	]

	@Test("hyper calls", arguments: MethodCallFormProgramTests.hyperCases)
	func hyper(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let hyperFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { }; my @a = A, A; @a».+nope"#, "X::Method::NotFound", "No such method 'nope' for invocant of type 'A'"),
		RaisedCase(#"(-1, 2)».?Int::nope"#, "X::Method::InvalidQualifier", nil),
		RaisedCase(#"(-1, 2)».Str::uc"#, "X::Method::InvalidQualifier", "Cannot dispatch to method uc on Str because it is not inherited or done by Int"),
	]

	@Test("hyper calls that fail", arguments: MethodCallFormProgramTests.hyperFailureCases)
	func hyperFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// Arguments after a colon are added to those in the parentheses.
	static let colonCases: [PrintedCase] = [
		PrintedCase(#"class A { method doit(*@a) { @a.join("|") } }; say (A.doit(1): 2, 3); say (A.doit(1, 2): 3); $_ = A; say (.doit(1): 2, 3); say (.doit\  (1, 2): 3)"#, "1|2|3\n1|2|3\n1|2|3\n1|2|3\n")
	]

	@Test("arguments in parentheses and after a colon", arguments: MethodCallFormProgramTests.colonCases)
	func colon(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let spellingCases: [PrintedCase] = [
		PrintedCase(#"$_ = -5; say .?abs, ' ', .+abs[0], ' ', .?nope.raku, ' ', .*nope.raku"#, "5 5 Nil ()\n"),
		PrintedCase(#"say (-1, 2).map(*.?abs).List.raku"#, "(1, 2)\n"),
		PrintedCase(#"class A { method m { 3 } }; my $x = A; say "$x.?m() $x.*m()""#, "3 3\n"),
		// The postfix binds tighter than the prefix minus.
		PrintedCase(#"say -5.?abs, ' ', -5.*&abs"#, "-5 -1\n"),
		PrintedCase(#"say 5.?abs ?? "y" !! "n""#, "y\n"),
		PrintedCase(#"my $x = -5; my $n = "abs"; $x.="$n"(); say $x"#, "5\n"),
		PrintedCase(#"my $x = -5; my $m = method { self - 1 }; $x.=$m; say $x"#, "-6\n"),
		PrintedCase(#"my $x = -5; $x.=&abs; say $x"#, "5\n"),
		PrintedCase(#"my $x = -5; $x.=Int::abs; say $x"#, "5\n"),
		// The method of the named class runs, not the one of the object.
		PrintedCase(#"class A { method m { 1 } }; class B is A { method m { 2 } }; my $x = B.new; $x.=A::m; say $x"#, "1\n"),
		PrintedCase(#"my Int $x .= Int::new(5); say $x"#, "5\n"),
		PrintedCase(#"class B { has $.v = 3 }; my B $b .= B::new; say $b.v"#, "3\n"),
	]

	@Test("spellings and places of the calls", arguments: MethodCallFormProgramTests.spellingCases)
	func spelling(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let macroCases: [String] = [
		"1.*WHAT", "1.?WHAT", "1.+HOW", "1.?VAR", "1.*WHO", "1.?DEFINITE", "1.?REPR", "1.?WHERE",
		"my $x = 1; $x.*WHAT", "sub f { 1.*WHAT }",
	]

	@Test("a mark is refused on a macro", arguments: MethodCallFormProgramTests.macroCases)
	func markOnMacro(_ source: String) throws {
		let mark = source.contains(".*") ? "*" : (source.contains(".+") ? "+" : "?")
		try expectRaised(RaisedCase("say 'x'; \(source)", "X::Comp::AdHoc", "Cannot use .\(mark) on a non-identifier method call"))
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; my @a = 1, 2; @a».?WHAT"#, "X::Comp::AdHoc", "Cannot use .? on a non-identifier method call"),
		RaisedCase(#"say 'x'; 1.WHAT(1)"#, "X::Syntax::Argument::MOPMacro", "Cannot give arguments to WHAT"),
		RaisedCase(#"say 'x'; class A { }; my $n = "m"; A.?"$n""#, "X::Comp::AdHoc", "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."),
		RaisedCase(#"say 'x'; class A { }; my $n = "m"; (A.*"$n": 4)"#, "X::Comp::AdHoc", "Quoted method name requires parenthesized arguments. If you meant to concatenate two strings, use '~'."),
		RaisedCase(#"say 'x'; 1.?^name"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; 1.*^name"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; my $x = -5; $x.?=abs"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; my $x = -5; $x.*=abs"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; 5.? abs"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; my %h; 5.%h"#, "X::Syntax::Malformed", "Malformed postfix call"),
		RaisedCase(#"say 'x'; 5 .?abs"#, "X::Syntax::Malformed", "Malformed postfix call (only basic method calls that exclusively use a dot can be detached)"),
		RaisedCase(#"say 'x'; my @a = -1, 2; @a».?=abs"#, "X::Syntax::Malformed", "Malformed postfix"),
	]

	@Test("spellings that are refused", arguments: MethodCallFormProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let noAssignmentCases = [
		"my $x = -5; $x.=?abs",
		"class A { method !p { 7 }; method m { my $x = self; $x.=!p } }",
	]

	@Test("there is no assignment form with a mark", arguments: MethodCallFormProgramTests.noAssignmentCases)
	func noAssignment(_ source: String) throws {
		try expectNotCompiled(source)
	}

	static let assignmentFailureCases: [RaisedCase] = [
		RaisedCase(#"my $x = -5; $x.=nope"#, "X::Method::NotFound", "No such method 'nope' for invocant of type 'Int'")
	]

	@Test("assignment of a method that is missing", arguments: MethodCallFormProgramTests.assignmentFailureCases)
	func assignmentFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
