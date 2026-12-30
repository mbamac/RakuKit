// `is default` and `is dynamic` on variables, `use dynamic-scope`,
// `no strict`, the slangs, names with adverbs, the bare sigils and the errors
// of dynamic variables.
//
// Expected values come from running the language.

import Testing

@Suite("Programs: is default on a variable")
struct DefaultTraitVariableProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x is default(42); say $x; $x = 1; $x = Nil; say $x; $x = Any; say $x; undefine $x; say $x; say $x.VAR.default"#, "42\n42\n(Any)\n42\n42\n"),
		PrintedCase(#"my Int $y; say $y.VAR.default"#, "(Int)\n"),
		PrintedCase(#"my @a is default(7); say @a.elems, ' ', @a[3], ' ', @a[3]:exists; @a[1] = 1; @a[1] = Nil; say @a[1], ' ', @a[0]:delete"#, "0 7 False\n7 7\n"),
		PrintedCase(#"my @b is default(7); @b = Nil; say @b"#, "[7]\n"),
		PrintedCase(#"my %h is default(5); say %h<z>, ' ', %h<z>:exists"#, "5 False\n"),
		PrintedCase(#"my $n is default(Nil); say $n.raku"#, "Nil\n"),
		PrintedCase(#"my Mu $m is default(Mu); say $m.raku"#, "Mu\n"),
		PrintedCase(#"my ($a, $b) is default(42); say "$a $b""#, "42 42\n"),
		PrintedCase(#"class C { has ($.x, $.y) is default(42) }; say C.new.x + C.new.y"#, "84\n"),
		PrintedCase(#"role R[::T] { method m { my $x is default(T); $x.raku } }; class C does R[Int] { }; say C.m"#, "Int\n"),
		PrintedCase(#"say (my @ is default(3))[2]"#, "3\n"),
		PrintedCase(#"my % is default(42) = a => 1; say 'ok'"#, "ok\n"),
	]

	@Test("the value a variable starts with and returns to", arguments: DefaultTraitVariableProgramTests.cases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"my Int $x is default('a')"#, "X::Parameter::Default::TypeCheck", nil),
		RaisedCase(#"my Int @a is default('a')"#, "X::Parameter::Default::TypeCheck", nil),
		RaisedCase(#"my $x is default('a') of Int"#, "X::Parameter::Default::TypeCheck", nil),
		RaisedCase(#"class C { has Int $.x is default('a') }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"class C { has Int @.a is default('a') }"#, "X::TypeCheck::Attribute::Default", nil),
		RaisedCase(#"my int $x is default(1)"#, "X::Comp::Trait::NotOnNative", nil),
		RaisedCase(#"my int %a is default(1)"#, "X::Comp::Trait::NotOnNative", nil),
	]

	@Test("defaults that do not fit", arguments: DefaultTraitVariableProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: is dynamic and use dynamic-scope")
struct DynamicTraitVariableProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x is dynamic; my $y; say $x.VAR.dynamic, ' ', $y.VAR.dynamic"#, "True False\n"),
		PrintedCase(#"my @a is dynamic; @a[0] = 1; say @a.VAR.dynamic, ' ', @a[0].VAR.dynamic"#, "True True\n"),
		PrintedCase(#"my %h is dynamic; %h<k> = 1; say %h.VAR.dynamic, ' ', %h<k>.VAR.dynamic"#, "True True\n"),
		PrintedCase(#"my $x is dynamic = 1; $x = Nil; say $x.VAR.dynamic"#, "True\n"),
		PrintedCase(#"my $x is dynamic(0); say $x.VAR.dynamic"#, "False\n"),
		PrintedCase(#"my $*d; say $*d.VAR.dynamic"#, "True\n"),
		PrintedCase(#"sub g { $*a }; sub f($*a) { g() }; say f(3)"#, "3\n"),
		PrintedCase(#"sub g { $*a }; sub f($*a is copy) { $*a = 4; g() }; say f(3)"#, "4\n"),
		PrintedCase(#"sub g { $*a }; sub f($*a is rw) { $*a = 5; g() }; my $v = 1; say f($v), ' ', $v"#, "5 5\n"),
		PrintedCase(#"my $x; say $x.VAR.name, ' ', $x.VAR.^name"#, "$x Scalar\n"),
		PrintedCase(#"use dynamic-scope; my $a; my @b; { my $c; say $a.VAR.dynamic, @b.VAR.dynamic, $c.VAR.dynamic }"#, "TrueTrueTrue\n"),
		PrintedCase(#"use dynamic-scope <$a>; my $a; my $b; say $a.VAR.dynamic, ' ', $b.VAR.dynamic"#, "True False\n"),
		PrintedCase(#"use dynamic-scope <$a>; { use dynamic-scope <$b>; my $a; my $b; say $a.VAR.dynamic, ' ', $b.VAR.dynamic }"#, "False True\n"),
		PrintedCase(#"{ use dynamic-scope; }; my $z; say $z.VAR.dynamic"#, "False\n"),
		PrintedCase(#"use dynamic-scope; my ($c, $d); say $c.VAR.dynamic, $d.VAR.dynamic"#, "TrueTrue\n"),
		PrintedCase(#"use dynamic-scope; sub f { $CALLER::v }; my $v = 4; say f()"#, "4\n"),
		// A use in another block does not forbid the declaration.
		PrintedCase(#"{ my $v = $*zz.defined }; my $*zz = 1; say $*zz"#, "1\n"),
		PrintedCase(#"my $*a = 1; say $*a"#, "1\n"),
	]

	@Test("what is dynamic", arguments: DynamicTraitVariableProgramTests.cases)
	func dynamic(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"sub f($x is dynamic) { }"#, "X::Comp::Trait::Unknown", nil),
		RaisedCase(#"class C { has $.x is dynamic }"#, "X::Comp::Trait::Unknown", nil),
		RaisedCase(#"my int $x is dynamic"#, "X::Comp::Trait::NotOnNative", nil),
		RaisedCase(#"say 5.VAR.dynamic"#, "X::Method::NotFound", nil),
		RaisedCase(#"say $*a; my $*a"#, "X::Dynamic::Postdeclaration", nil),
		RaisedCase(#"say $*FOO::BAR"#, "X::Dynamic::Package", nil),
		RaisedCase(#"say $*OH::BAZ::WAZ"#, "X::Dynamic::Package", nil),
		RaisedCase(#"my $*A::b"#, "X::Dynamic::Package", nil),
	]

	@Test("dynamic variables that are refused", arguments: DynamicTraitVariableProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: no strict")
struct NoStrictProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"no strict; $x = 3; say $x"#, "3\n"),
		PrintedCase(#"no strict; @l = 1, 2; %h<a> = 4; say @l, ' ', %h<a>"#, "[1 2] 4\n"),
		PrintedCase(#"no strict; { $bb = 5 }; say $bb"#, "5\n"),
		PrintedCase(#"no strict; sub f { $cc = 6 }; f(); say $cc"#, "6\n"),
		PrintedCase(#"no strict; $gg = 1; say $OUR::gg"#, "1\n"),
		// The text of EVAL takes the pragma of the place it is called from.
		PrintedCase(#"no strict; say EVAL q[$nn = 9]"#, "9\n"),
	]

	@Test("an unknown variable is one of the package", arguments: NoStrictProgramTests.cases)
	func loose(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"no strict; nosuchsub()"#, "X::Undeclared::Symbols", nil),
		RaisedCase(#"use strict; $zz = 1"#, "X::Undeclared", nil),
		RaisedCase(#"no strict; { use strict; $qq = 1 }"#, "X::Undeclared", nil),
		RaisedCase(#"{ no strict; }; $ww = 1"#, "X::Undeclared", nil),
	]

	@Test("where the variables must still be declared", arguments: NoStrictProgramTests.errorCases)
	func strict(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: bare sigils, names with adverbs, slangs and special variables")
struct SpecialNameProgramTests {
	static let bareSigilCases: [PrintedCase] = [
		PrintedCase(#"sub f { ++$ }; f(); f(); say f()"#, "3\n"),
		PrintedCase(#"my @r; for 1..3 { @r.push(++$) }; say @r"#, "[1 2 3]\n"),
		PrintedCase(#"($, my $b) = 1, 2; say $b"#, "2\n"),
		PrintedCase(#"my $ = 5; state $ = 3; say 'ok'"#, "ok\n"),
	]

	@Test("a bare sigil is a variable of its own", arguments: SpecialNameProgramTests.bareSigilCases)
	func bareSigil(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let adverbNameCases: [PrintedCase] = [
		PrintedCase(#"my $a:b<c> = 1; say $a:b<c>"#, "1\n"),
		PrintedCase(#"my $a = 1; my $a:b = 2; my $a:b<c> = 3; say "$a {$a:b} {$a:b<c>}""#, "1 2 3\n"),
		PrintedCase(#"my $x:foo<a b> = 5; say $x:foo«a b», $x:foo['a','b'], $x:foo('a','b')"#, "555\n"),
		PrintedCase(#"constant $i = 'q'; my $v:k«$i» = 3; say $v:k<q>"#, "3\n"),
	]

	@Test("the adverbs are part of the name", arguments: SpecialNameProgramTests.adverbNameCases)
	func adverbNames(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let adverbNameErrorCases: [String] = [
		#"my $x:!y"#,
		#"say $x:foo"#,
	]

	@Test("names with adverbs that are refused", arguments: SpecialNameProgramTests.adverbNameErrorCases)
	func refusedAdverbName(_ source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error != nil, "\(source.debugDescription)")
		#expect(result.printed.isEmpty, "\(source.debugDescription)")
	}

	static let specialCases: [PrintedCase] = [
		PrintedCase(#"say $~MAIN.defined, ' ', $~Quote.^name, ' ', $~Regex ~~ Slang"#, "True Slang True\n"),
		PrintedCase(#"say $~MAIN.^mro.map(*.^name).join(' ')"#, "Slang Any Mu\n"),
		PrintedCase(#"say $?LINE.^name, ' ', $?FILE.^name"#, "Int Str\n"),
		PrintedCase(#"say $*INIT-INSTANT ~~ Instant, ' ', $*INIT-INSTANT <= INIT now"#, "True True\n"),
		PrintedCase(#"my $i = $*INIT-INSTANT; say PROCESS::<$INIT-INSTANT>.defined"#, "True\n"),
	]

	@Test("slangs and special variables", arguments: SpecialNameProgramTests.specialCases)
	func special(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let specialErrorCases: [RaisedCase] = [
		RaisedCase(#"$~MAIN = 1"#, "X::Assignment::RO", nil),
		RaisedCase(#"say $~Nope"#, "X::Comp::AdHoc", "No grammar is known for slang 'Nope'"),
		RaisedCase(#"$?LINE = 1"#, "X::Assignment::RO", nil),
	]

	@Test("special variables that cannot be changed or do not exist", arguments: SpecialNameProgramTests.specialErrorCases)
	func refusedSpecial(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let boundLiteralCases: [RaisedCase] = [
		RaisedCase(#"my $a := 5; $a = 2"#, "X::AdHoc", "Cannot assign to an immutable value"),
	]

	@Test("a variable bound to a literal cannot be assigned", arguments: SpecialNameProgramTests.boundLiteralCases)
	func boundLiteral(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let boundInstantCases: [RaisedCase] = [
		RaisedCase(#"$*INIT-INSTANT = 1"#, "X::Assignment::RO", nil),
	]

	@Test("the moment the program started cannot be assigned", arguments: SpecialNameProgramTests.boundInstantCases)
	func boundInstant(_ testCase: RaisedCase) {
		withKnownIssue("assigning to a name bound to a bare value raises X::AdHoc") {
			try expectRaised(testCase)
		}
	}
}
