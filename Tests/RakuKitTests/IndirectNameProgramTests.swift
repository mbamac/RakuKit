// Names given by an expression, `::(…)`: reading, writing and binding, the
// failure for an unknown name, declarations named by a constant, and a
// pseudo-package held as a value.
//
// Expected values come from running the language; where the language is
// inconsistent they follow its test suite.

import Testing

@Suite("Programs: reading and writing by a computed name")
struct IndirectNameProgramTests {
	static let readCases: [PrintedCase] = [
		PrintedCase(#"my $x = 1; say $::('x'), ' ', ::('$x'), ' ', $::("x")"#, "1 1 1\n"),
		PrintedCase(#"package Foo { our $v = 2 }; say $::('Foo::v'), ::('$Foo::v'), ::('Foo::$v')"#, "222\n"),
		PrintedCase(#"package Foo { package B { our $w = 3 } }; my $a = 'B'; say $Foo::($a)::w"#, "3\n"),
		PrintedCase(#"package A { package B { our class C { } } }; say ::A::('B')::C.^name"#, "A::B::C\n"),
		PrintedCase(#"package Foo { our class K { } }; my $a = 'K'; say Foo::($a).^name"#, "Foo::K\n"),
		PrintedCase(#"package P { our sub g { 'g' } }; my $p = 'P'; say &::($p)::g()"#, "g\n"),
		PrintedCase(#"my @a = 4, 5; my %h = a => 6; say @::('a')[1], ' ', %::('h')<a>"#, "5 6\n"),
		PrintedCase(#"my $x = 1; my $n = 'x'; say "$::($n)""#, "1\n"),
		PrintedCase(#"class C { method m { 7 } }; my $n = 'C'; say ::($n).new.m"#, "7\n"),
		// A variable that the block only names in a text is still seen.
		PrintedCase(#"sub f { my $u = 9; return { ::('$u') } }; say f()()"#, "9\n"),
		PrintedCase(#"my $u = 9; sub g { ::('$u') }; say g()"#, "9\n"),
		PrintedCase(#"class C { method m { ::('self').^name } }; say C.new.m"#, "C\n"),
		// The variables of the caller are not seen.
		PrintedCase(#"sub g { ::('$u').defined }; sub h { my $u = 1; g() }; say h()"#, "False\n"),
		// Dynamic names.
		PrintedCase(#"say ::('$*IN') === $*IN"#, "True\n"),
		PrintedCase(#"my $*v = 3; say ::('$*v')"#, "3\n"),
		PrintedCase(#"$GLOBAL::gv = 4; say ::('$*gv')"#, "4\n"),
		PrintedCase(#"sub GLOBAL::ag { 5 }; say ::('&*ag')()"#, "5\n"),
		PrintedCase(#"say ::('%*ENV').defined"#, "True\n"),
	]

	@Test("reading", arguments: IndirectNameProgramTests.readCases)
	func read(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownCases: [PrintedCase] = [
		PrintedCase(#"my $r = ::('nope'); say $r.defined, ' ', $r.exception.^name, ' ', $r.exception.symbol, ' ', $r.exception.message"#, "False X::NoSuchSymbol nope No such symbol 'nope'\n"),
		// The whole name is in the failure.
		PrintedCase(#"my $r = $::('nope'); say $r.defined, ' ', $r.exception.symbol"#, "False $nope\n"),
		PrintedCase(#"my $r = $::('Foo::nope'); say $r.defined, ' ', $r.exception.symbol"#, "False Foo::$nope\n"),
		PrintedCase(#"my $r = ::(''); say $r.defined, " '", $r.exception.symbol, "'""#, "False ''\n"),
		PrintedCase(#"my $r = $::(''); say $r.defined, ' ', $r.exception.^name"#, "False X::NoSuchSymbol\n"),
		PrintedCase(#"say ::('Int:D').defined, ::('Array[Int]').defined, ::('Int::').defined"#, "FalseFalseFalse\n"),
	]

	@Test("an unknown name is a failure", arguments: IndirectNameProgramTests.unknownCases)
	func unknown(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let unknownErrorCases: [RaisedCase] = [
		RaisedCase(#"::('nope'); say 1"#, "X::NoSuchSymbol", "No such symbol 'nope'"),
		RaisedCase(#"::('nope').new"#, "X::NoSuchSymbol", nil),
		RaisedCase(#"$::('nope') = 1"#, "X::NoSuchSymbol", nil),
		RaisedCase(#"$::('Nope')::x = 1"#, "X::NoSuchSymbol", nil),
		RaisedCase(#"say ::Nope"#, "X::NoSuchSymbol", nil),
	]

	@Test("using an unknown name raises", arguments: IndirectNameProgramTests.unknownErrorCases)
	func unknownRaises(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let writeCases: [PrintedCase] = [
		PrintedCase(#"my $x; my $n = 'x'; $::($n) = 23; say $x"#, "23\n"),
		PrintedCase(#"my $x; $::('x') = 5, 6; say $x"#, "5\n"),
		PrintedCase(#"my @a; @::('a') = 1, 2; say @a"#, "[1 2]\n"),
		PrintedCase(#"my $x = 1; $::('x')++; say $x"#, "2\n"),
		PrintedCase(#"my $s = 'a'; $::('s') ~= 'b'; say $s"#, "ab\n"),
		PrintedCase(#"my $s = 'ab'; $::('s') .= uc; say $s"#, "AB\n"),
		PrintedCase(#"$::('OUR')::A43::x := 44; say $OUR::A43::x"#, "44\n"),
		PrintedCase(#"::('OUR')::A44 := class { method m { 7 } }; say ::('OUR')::A44.m"#, "7\n"),
		PrintedCase(#"my $x = 1; my $y = 2; $::('x') := $y; $y = 3; say $x"#, "3\n"),
		PrintedCase(#"sub f1($v) { 'f1' }; &::('CORE')::none := &f1; say &none =:= &f1"#, "True\n"),
		PrintedCase(#"$::('CORE')::_ := 50; say $::('CORE')::_"#, "50\n"),
	]

	@Test("writing and binding", arguments: IndirectNameProgramTests.writeCases)
	func write(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let rootCases: [PrintedCase] = [
		PrintedCase(#"my $bear = 2.16; say $::{'bear'}, ' ', $::<bear>, ' ', ::{'$bear'}"#, "2.16 2.16 2.16\n"),
		PrintedCase(#"my $::<!@#$> = 2.22; say $::<!@#$>"#, "2.22\n"),
		PrintedCase(#"::('&say')('hi')"#, "hi\n"),
		PrintedCase(#"::(  '&say'  )('hi')"#, "hi\n"),
	]

	@Test("a name written after the root", arguments: IndirectNameProgramTests.rootCases)
	func root(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let formErrorCases: [RaisedCase] = [
		RaisedCase(#"my $::('foo')"#, "X::Syntax::Variable::IndirectDeclaration", nil),
		RaisedCase(#"my $x = 'a'; say $::($x)bar"#, "X::Syntax::Confused", nil),
		RaisedCase(#"my $foo::; say $foo"#, "X::Undeclared", nil),
	]

	@Test("forms that are refused", arguments: IndirectNameProgramTests.formErrorCases)
	func refusedForms(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let emptyNameCases: [String] = [
		#"say ::()"#,
	]

	@Test("two colons with empty parentheses are refused", arguments: IndirectNameProgramTests.emptyNameCases)
	func emptyName(_ source: String) throws {
		let host = try CollectedInterpreter()
		let result = host.run(source)
		#expect(result.error != nil, "\(source.debugDescription)")
	}
}

@Suite("Programs: declarations named by a constant")
struct ComputedDeclarationNameProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class ::('Lit') { }; say Lit.^name"#, "Lit\n"),
		PrintedCase(#"sub ::('subby') { 1 }; say subby()"#, "1\n"),
		PrintedCase(#"my constant name = 'cn'; sub ::(name) { 2 }; say cn()"#, "2\n"),
		PrintedCase(#"class A { method ::('with space') { 3 } }; say A."with space"()"#, "3\n"),
		PrintedCase(#"class A { submethod ::('sm') { 4 } }; say A.new.sm"#, "4\n"),
		PrintedCase(#"multi sub ::('mm')(Int $n) { 'i' }; multi sub mm(Str $s) { 's' }; say mm(1), mm('a')"#, "is\n"),
		PrintedCase(#"sub ::('Li' ~ 't2') { 5 }; say Lit2()"#, "5\n"),
		PrintedCase(#"package Probe { our class ::('Lit') { } }; say Probe::Lit.^name"#, "Probe::Lit\n"),
		PrintedCase(#"my constant $?q = 20; say $?q"#, "20\n"),
	]

	@Test("the name is the value of a constant", arguments: ComputedDeclarationNameProgramTests.cases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let errorCases: [RaisedCase] = [
		RaisedCase(#"my $n = 'x'; sub ::($n) { }"#, "X::Comp::AdHoc", nil),
		RaisedCase(#"my $q = 'x'; class A { method ::($q) { } }"#, "X::Comp::AdHoc", nil),
	]

	@Test("a name that is not known when compiling", arguments: ComputedDeclarationNameProgramTests.errorCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: a pseudo-package as a value")
struct PseudoStashValueProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"say MY.^name, ' ', MY.gist"#, "MY (MY)\n"),
		PrintedCase(#"say MY::.^name, ' ', MY::.^mro.map(*.^name).join(' ')"#, "PseudoStash PseudoStash Map Cool Any Mu\n"),
		PrintedCase(#"say MY:: ~~ Hash, ' ', MY:: ~~ Map, ' ', MY:: === MY::, ' ', MY.WHO.^name"#, "False True False PseudoStash\n"),
		PrintedCase(#"package P { say OUR === P }"#, "True\n"),
		PrintedCase(#"say ::.^methods.elems == PseudoStash.^methods.elems"#, "True\n"),
		// A live view of the scope it was made in.
		PrintedCase(#"my $x = 1; my $s = MY::; $x = 2; say $s<$x>; $s<$x> = 3; say $x"#, "2\n3\n"),
		PrintedCase(#"sub f($s) { $s<$x> }; my $x = 4; say f(MY::)"#, "4\n"),
		PrintedCase(#"sub f { my $a = 1; MY:: }; my $s = f(); say $s<$a>; $s<$a> = 5; say $s<$a>"#, "1\n5\n"),
		PrintedCase(#"sub f { my $s = CALLER::; $s<$a> }; my $a is dynamic = 2; say f()"#, "2\n"),
		// Only the scope the package starts at is listed.
		PrintedCase(#"my $a; { my $b; say MY::.keys.grep({ $_ eq '$a' || $_ eq '$b' }) }"#, "($b)\n"),
		PrintedCase(#"my $a; { my $b; say OUTER::.keys.grep('$a'), ' ', OUTER::<$a>:exists }"#, "($a) True\n"),
		PrintedCase(#"{ my $only = 7; say MY::.pairs.grep(*.key eq '$only').map(*.value) }"#, "(7)\n"),
		PrintedCase(#"my $x = 1; say MY::.elems > 0, ' ', CORE::.keys.elems > 0"#, "True True\n"),
		// Adverbs, slices and keys that are computed.
		PrintedCase(#"my $x = 1; say MY::<$x>:exists, ' ', MY::<$x>:k, ' ', MY::<$x>:v"#, "True $x 1\n"),
		PrintedCase(#"my $x = 1; say MY::<$x>:p"#, "$x => 1\n"),
		PrintedCase(#"my $a = 1; my $b = 2; say MY::<$a $b>"#, "(1 2)\n"),
		PrintedCase(#"my $x = 1; my $k = '$x'; say MY::{$k}; MY::{$k} = 2; say $x"#, "1\n2\n"),
	]

	@Test("what the value is and does", arguments: PseudoStashValueProgramTests.cases)
	func value(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
