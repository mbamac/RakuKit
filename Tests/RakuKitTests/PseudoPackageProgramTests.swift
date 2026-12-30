// Names looked up through the pseudo-packages whose name is written out:
// `MY`, `LEXICAL`, `OUTER`, `OUTERS`, `UNIT`, `SETTING`, `CORE`, the root
// `::` and the packages `OUR`, `GLOBAL` and `PROCESS`; reading, assigning,
// binding, closures, `EVAL`, long chains and names that nothing has.
//
// Expected values come from running the language; where it is inconsistent
// they follow its test suite.

import Testing

@Suite("Programs: reading through a pseudo-package")
struct PseudoPackageReadProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; say $MY::x, ' ', MY::<$x>, ' ', MY::{'$x'}, ' ', MY::.{'$x'}, ' ', MY.WHO.{'$x'}"#, "1 1 1 1 1\n"),
		PrintedCase(#"my $x = 1; my @a = 2, 3; my %h = k => 4; sub f { 5 }; say $MY::x, ' ', @MY::a, ' ', %MY::h<k>, ' ', &MY::f()"#, "1 [2 3] 4 5\n"),
		// `MY` looks in the blocks outside too.
		PrintedCase(#"my $x = 1; { say $MY::x; say MY::<$x> }"#, "1\n1\n"),
		PrintedCase(#"{ say MY::<&say>.defined }"#, "True\n"),
		PrintedCase(#"my $x = 1; { { say $LEXICAL::x } }"#, "1\n"),
		PrintedCase(#"my $x = 1; { say $::x; say ::<$x>; say $::<x> }"#, "1\n1\n1\n"),
		// A name with the twigil `*` is looked up dynamically through `MY`
		// and the root, and lexically through `LEXICAL`.
		PrintedCase(#"my $*k = 7; sub f { say MY::<$*k> }; f()"#, "7\n"),
		PrintedCase(#"my $*d = 2; sub f { say ::<$*d> }; f()"#, "2\n"),
		PrintedCase(#"say LEXICAL::<$*OUT>.raku"#, "Nil\n"),
		PrintedCase(#"my $x = 1; { my $x = 2; say $OUTER::x, ' ', $MY::x }"#, "1 2\n"),
		PrintedCase(#"my $x = 1; { my $x = 2; { my $x = 3; say $OUTER::x, $OUTER::OUTER::x, $MY::x } }"#, "213\n"),
		// `OUTER` asks exactly one scope, `OUTERS` all the ones outside.
		PrintedCase(#"my $x = 1; { { say $OUTER::x.raku } }"#, "Nil\n"),
		PrintedCase(#"my $x = 1; { { say $OUTERS::x } }"#, "1\n"),
		PrintedCase(#"my $x = 1; { my $x = 2; { say $UNIT::x } }"#, "1\n"),
		PrintedCase(#"{ my $z = 1; { say $UNIT::z.raku } }"#, "Nil\n"),
		PrintedCase(#"my $x = 1; say SETTING::<$x>:exists, ' ', SETTING::<&say>.defined"#, "False True\n"),
		PrintedCase(#"sub not($v) { 'mine' }; say not(1), ' ', &CORE::not(1), ' ', CORE::<&not>(0)"#, "mine False True\n"),
		PrintedCase(#"our $o = 1; say $OUR::o, ' ', OUR::<$o>"#, "1 1\n"),
		PrintedCase(#"$GLOBAL::g = 2; say $GLOBAL::g"#, "2\n"),
		PrintedCase(#"$PROCESS::FOO = 3; say $*FOO"#, "3\n"),
		// Names without a sigil.
		PrintedCase(#"class C { }; say MY::C.^name"#, "C\n"),
		PrintedCase(#"constant K = 5; say MY::K, ' ', MY::<K>"#, "5 5\n"),
		PrintedCase(#"my \s = 5; say MY::<s>"#, "5\n"),
		PrintedCase(#"enum E <aa>; say MY::E.^name, ' ', MY::<aa>"#, "E aa\n"),
	]

	@Test("what a lookup reads", arguments: PseudoPackageReadProgramTests.cases)
	func read(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownCases: [PrintedCase] = [
		PrintedCase(#"say MY::<$nosuch>:exists, ' ', MY::<$nosuch>.raku"#, "False Nil\n"),
		PrintedCase(#"say $MY::nosuch.raku"#, "Nil\n"),
		PrintedCase(#"{ say $OUTER::nosuch.raku }"#, "Nil\n"),
		// A name without a sigil that nothing has is a failure in braces.
		PrintedCase(#"my $f = MY::.{'A2'}; say $f.defined; say $f.exception.^name"#, "False\nX::NoSuchSymbol\n"),
	]

	@Test("names that nothing has", arguments: PseudoPackageReadProgramTests.unknownCases)
	func unknown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownErrorCases: [RaisedCase] = [
		RaisedCase(#"say MY::A2"#, "X::NoSuchSymbol", nil),
	]

	@Test("an unknown name written out is an error", arguments: PseudoPackageReadProgramTests.unknownErrorCases)
	func unknownWritten(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: assigning and binding through a pseudo-package")
struct PseudoPackageWriteProgramTests {
	static let assignCases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; $MY::x = 5; say $x"#, "5\n"),
		PrintedCase(#"my $x = 1; { $MY::x = 6 }; say $x"#, "6\n"),
		PrintedCase(#"my $x = 1; { $OUTER::x = 7 }; say $x"#, "7\n"),
		PrintedCase(#"my $x = 1; $MY::x++; $MY::x += 10; say $x"#, "12\n"),
		PrintedCase(#"my $x = 1; MY::<$x> = 9; say $x"#, "9\n"),
		PrintedCase(#"my $x = 1; { my $x = 2; $UNIT::x = 8; say $x }; say $x"#, "2\n8\n"),
		PrintedCase(#"my $x = 1; { my $x = 2; $OUTER::x = 5 }; say $x"#, "5\n"),
		PrintedCase(#"my @a = 1; @MY::a.push(2); say @a"#, "[1 2]\n"),
		// Values that are not removed.
		PrintedCase(#"my $x = 1; my $r = MY::<$x>:delete; say $r.defined, ' ', $r.exception.message, ' ', $x"#, "False Can not remove values from a PseudoStash 1\n"),
	]

	@Test("assignment reaches the variable itself", arguments: PseudoPackageWriteProgramTests.assignCases)
	func assign(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let assignErrorCases: [RaisedCase] = [
		RaisedCase(#"my Int $x = 1; $MY::x = 'a'"#, "X::TypeCheck::Assignment", nil),
		RaisedCase(#"$MY::nosuch = 1"#, "X::Assignment::RO", nil),
		RaisedCase(#"MY::<$nosuch> = 1"#, "X::Assignment::RO", nil),
		RaisedCase(#"my $y = 1; MY::<$new> := $y"#, "X::AdHoc", "Lexical with name '$new' does not exist in this frame"),
	]

	@Test("assignments and bindings that are refused", arguments: PseudoPackageWriteProgramTests.assignErrorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let bindCases: [PrintedCase] = [
		PrintedCase(#"my $z; my $y = 3; $MY::z := $y; $y = 4; say $z"#, "4\n"),
		PrintedCase(#"my $x = 1; my $y = 2; { $MY::x := $y }; $y = 5; say $x"#, "5\n"),
		PrintedCase(#"my $x = 1; my $y = 2; $LEXICAL::x := $y; $y = 5; say $x"#, "5\n"),
		PrintedCase(#"my $x = 1; { my $y = 2; $OUTER::x := $y }; say $x"#, "2\n"),
		PrintedCase(#"my $x = 1; { my $y = 2; $UNIT::x := $y }; say $x"#, "2\n"),
		// Routines and closures that took the variable see the new one.
		PrintedCase(#"my $x = 1; sub f { $x }; my $y = 2; $MY::x := $y; say f(); $y = 3; say f()"#, "2\n3\n"),
		PrintedCase(#"my $x = 1; my &c = { $x }; my $y = 2; ::<$x> := $y; say c()"#, "2\n"),
		PrintedCase(#"my $x = 1; my &c = { $x }; my $y = 2; $MY::x := $y; $y = 7; say c()"#, "7\n"),
	]

	@Test("binding replaces the variable", arguments: PseudoPackageWriteProgramTests.bindCases)
	func bind(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coreBindingCases: [PrintedCase] = [
		PrintedCase(#"sub f1($v) { 'f1' }; &CORE::none := &f1; say &none =:= &f1, ' ', none(2)"#, "True f1\n"),
		PrintedCase(#"$CORE::_ := 50; say $CORE::_"#, "50\n"),
		PrintedCase(#"$_ = 3; $CORE::_ := 50; say $_"#, "3\n"),
	]

	@Test("binding in CORE", arguments: PseudoPackageWriteProgramTests.coreBindingCases)
	func coreBinding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: pseudo-packages in closures and EVAL")
struct PseudoPackageNestedProgramTests {
	static let closureCases: [PrintedCase] = [
		PrintedCase(#"sub mk { my $v = 10; return sub { $MY::v } }; say mk()()"#, "10\n"),
		PrintedCase(#"sub mk($n) { -> { $OUTER::n } }; say mk(4)()"#, "4\n"),
		PrintedCase(#"my $x = 1; my &c = sub { $UNIT::x }; $x = 2; say c()"#, "2\n"),
		PrintedCase(#"my @c; for 1, 2 -> $i { @c.push({ $OUTER::i }) }; say @c.map({ $_() }).join(' ')"#, "1 2\n"),
	]

	@Test("a closure keeps the scope it was written in", arguments: PseudoPackageNestedProgramTests.closureCases)
	func closures(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let evalCases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; say EVAL q[$MY::x]"#, "1\n"),
		PrintedCase(#"my $x = 1; say EVAL q[$OUTER::x]"#, "1\n"),
		PrintedCase(#"my $x = 1; say EVAL q[my $x = 2; $SETTING::x ~ $UNIT::x]"#, "12\n"),
		PrintedCase(#"my $x = 1; EVAL q[$OUTER::x = 5]; say $x"#, "5\n"),
		PrintedCase(#"say EVAL q[&CORE::not(0)]"#, "True\n"),
	]

	@Test("from the text of EVAL", arguments: PseudoPackageNestedProgramTests.evalCases)
	func eval(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let longChainCases: [PrintedCase] = [
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; say EVAL('$' ~ 'OUTER::' x 100 ~ 'x').defined"#, "False\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; say EVAL('$' ~ 'MY::' x 100 ~ 'x')"#, "1\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; EVAL('$' ~ 'UNIT::' x 100 ~ 'x'); say 'alive'"#, "alive\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; say EVAL('$' ~ 'CALLER::' x 100 ~ 'x').defined"#, "False\n"),
		PrintedCase(#"use MONKEY-SEE-NO-EVAL; my $x = 1; EVAL('$' ~ 'SETTING::' x 100 ~ 'x'); say 'alive'"#, "alive\n"),
	]

	@Test("a hundred steps, past the last scope included", arguments: PseudoPackageNestedProgramTests.longChainCases)
	func longChains(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
