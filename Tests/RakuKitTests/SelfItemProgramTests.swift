// `$.name` is the result of the method taken as one item, wherever the value
// goes: what can tell a list from the same list as one item has to see the item,
// and `@.name` and `%.name` stay what the accessor gives.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: the item that $.name gives")
struct SelfItemProgramTests {
	/// A program that calls `t` of a class with a list attribute `$.l`; `show`
	/// prints a value, its number of elements and the number of turns of a
	/// `for` over it.
	static func program(_ body: String, _ printed: String) -> PrintedCase {
		let show = #"use MONKEY-SEE-NO-EVAL; sub show(\v) { my $n = 0; for v { $n++ }; say v.raku, " ", v.elems, " ", $n }; "#
		let attributes = #"class C { has $.l = (1, 2, 3); has @.a = 1, 2; has %.h = x => 1; has $.y is rw; "#
		return PrintedCase(show + attributes + body + #" }; C.new.t"#, printed)
	}

	/// The list as one item.
	static let item = "$(1, 2, 3) 3 1\n"
	/// An array that took the item for its one element.
	static let oneElement = "[(1, 2, 3),] 1 1\n"

	static let resultCases: [PrintedCase] = [
		program(#"method m { $.l }; method t { show self.m }"#, item),
		program(#"method m { return $.l }; method t { show self.m }"#, item),
		program(#"method m(--> List) { $.l }; method t { show self.m }"#, item),
		program(#"method m(--> List) { return $.l }; method t { show self.m }"#, item),
		program(#"method m returns List { $.l }; method t { show self.m }"#, item),
		program(#"method t { sub r { $.l }; show r() }"#, item),
		program(#"method t { sub r { return $.l }; show r() }"#, item),
		program(#"method t { sub r(--> List) { $.l }; show r() }"#, item),
		program(#"method t { sub r(--> List) { return $.l }; show r() }"#, item),
		program(#"method m is rw { $.l }; method t { show self.m }"#, item),
		program(#"method m is raw { $.l }; method t { show self.m }"#, item),
		program(#"method m is raw { return $.l }; method t { show self.m }"#, item),
		program(#"method m { if True { return $.l }; 0 }; method t { show self.m }"#, item),
		program(#"method m { for 1 { return $.l } }; method t { show self.m }"#, item),
		program(#"method m { if True { $.l } }; method t { show self.m }"#, item),
		program(#"method m { do { $.l } }; method t { show self.m }"#, item),
		program(#"method m { True ?? $.l !! 0 }; method t { show self.m }"#, item),
		program(#"method m { when 1 { }; $.l }; method t { show self.m }"#, item),
		program(#"method m { given 1 { when 1 { return $.l } } }; method t { show self.m }"#, item),
		program(#"method m { LEAVE { }; $.l }; method t { show self.m }"#, item),
		program(#"method m { CATCH { default { } }; $.l }; method t { show self.m }"#, item),
		program(#"method m { try { $.l } }; method t { show self.m }"#, item),
		program(#"method t { my &b = { $.l }; show b() }"#, item),
		program(#"method t { my &b = -> { $.l }; show b() }"#, item),
	]

	@Test("the result of a routine", arguments: SelfItemProgramTests.resultCases)
	func result(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let assignmentCases: [PrintedCase] = [
		program(#"method t { my $x = $.l; show $x }"#, item),
		program(#"method t { my $x; $x = $.l; show $x }"#, item),
		program(#"method t { my @x = $.l; show @x }"#, oneElement),
		program(#"method t { my \x = $.l; show x }"#, item),
		program(#"method t { my $x := $.l; show $x }"#, item),
		program(#"method t { my $x; EVAL '$x = $.l'; show $x }"#, item),
		program(#"method t { my @x; @x = $.l; show @x }"#, oneElement),
		program(#"method t { my @x; @x[0] = $.l; show @x }"#, oneElement),
		program(#"method t { my %x; %x<k> = $.l; show %x<k> }"#, item),
		program(#"method t { $!y = $.l; show $!y }"#, item),
		program(#"method t { $.y = $.l; show $.y }"#, item),
		program(#"method t { my ($p, $q) = $.l, 4; show $p }"#, item),
		program(#"method t { my $x = 0; $x ||= $.l; show $x }"#, item),
		program(#"method t { my $x; $x //= $.l; show $x }"#, item),
		program(#"method t { my $x = 1; $x &&= $.l; show $x }"#, item),
		// A sigilless name of an array stores a list, which the item is one
		// element of.
		program(#"method t { my @b; sub g(\x) { x = $.l }; g(@b); show @b }"#, oneElement),
		program(#"method t { my @b; my \x = @b; x = $.l; show @b }"#, oneElement),
	]

	@Test("assignment and binding", arguments: SelfItemProgramTests.assignmentCases)
	func assignment(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A `$` name bound to an array is no container that takes a value.
	static let boundTargetCases: [RaisedCase] = [
		RaisedCase(program(#"method t { my @b; my $x := @b; $x = $.l }"#, "").source, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(program(#"method t { sub f($v is rw) { }; f($.l) }"#, "").source, "X::Parameter::RW", nil),
	]

	@Test("places that refuse the item", arguments: SelfItemProgramTests.boundTargetCases)
	func boundTarget(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// The refusal does not depend on where the value comes from.
	static let boundScalarNameCases: [RaisedCase] = [
		RaisedCase(#"my @b; my $x := @b; $x = 5"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"my %h; my $x := %h; $x = 5"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"my $x := (1, 2); $x = 5"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"my @b; my $x := @b; $x = (1, 2)"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"sub f($x is raw) { $x = 5 }; my @b; f(@b)"#, "X::AdHoc", "Cannot assign to an immutable value"),
	]

	@Test("a scalar name that stands for a list", arguments: SelfItemProgramTests.boundScalarNameCases)
	func boundScalarName(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let writableNameCases: [PrintedCase] = [
		PrintedCase(#"sub f($x is raw) { $x = 5 }; my $a = 1; f($a); say $a"#, "5\n"),
		PrintedCase(#"my $a = 1; my $x := $a; $x = 5; say $a"#, "5\n"),
		PrintedCase(#"my @b = 1, 2; my \x = @b; x = 5; say @b.raku"#, "[5]\n"),
		PrintedCase(#"my @a = 1, 2; $_ = 7 for @a; say @a.raku"#, "[7, 7]\n"),
		PrintedCase(#"my @a = 1, 2; for @a { $_ = 8 }; say @a.raku"#, "[8, 8]\n"),
	]

	@Test("names that still take a value", arguments: SelfItemProgramTests.writableNameCases)
	func writableName(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		program(#"method t { sub f($v) { show $v }; f($.l) }"#, item),
		program(#"method t { sub f(@v) { show @v }; f($.l) }"#, "(1, 2, 3) 3 3\n"),
		program(#"method t { sub f($v is copy) { show $v }; f($.l) }"#, item),
		program(#"method t { sub f($v is raw) { show $v }; f($.l) }"#, item),
		program(#"method t { sub f(\v) { show v }; f($.l) }"#, item),
		program(#"method t { sub f(|c) { show c[0]; say c.raku }; f($.l) }"#, item + "\\($(1, 2, 3))\n"),
		program(#"method t { sub f(*@v) { show @v }; f($.l) }"#, oneElement),
		program(#"method t { sub f(+@v) { show @v }; f($.l) }"#, oneElement),
		program(#"method t { sub f(**@v) { show @v }; f($.l) }"#, oneElement),
		program(#"method t { sub f(:$v) { show $v }; f(v => $.l); f(:v($.l)) }"#, item + item),
		program(#"method t { sub f(*%n) { show %n<v> }; f(v => $.l) }"#, item),
		program(#"method t { sub f($a, \v) { show v }; f($.l, $.l) }"#, item),
		program(#"method t { sub f($v, *@w) { show $v; show @w }; f($.l, $.l) }"#, item + oneElement),
		program(#"method t { sub f($v, $w?) { show $v; show $w }; f($.l, $.l) }"#, item + item),
		program(#"method t { sub f($v = 0) { show $v }; f($.l) }"#, item),
		program(#"method t { sub f(List $v) { show $v }; f($.l) }"#, item),
		program(#"method t { sub f($v where *.elems) { show $v }; f($.l) }"#, item),
		program(#"method t { multi f($v) { show $v }; multi f($v, $w) { }; f($.l) }"#, item),
		program(#"method t { multi f(\v) { show v }; multi f(\v, $w) { }; f($.l) }"#, item),
		program(#"method t { proto f(|) {*}; multi f(*@v) { show @v }; f($.l) }"#, oneElement),
		program(#"method f($v) { show $v }; method t { self.f($.l) }"#, item),
		program(#"method f(\v) { show v }; method t { self.f($.l) }"#, item),
		program(#"method f(*@v) { show @v }; method t { self.f($.l) }"#, oneElement),
		program(#"method f(|c) { show c[0] }; method t { $.f($.l) }"#, item),
		program(#"method t { my &f = -> \v { show v }; f($.l) }"#, item),
		program(#"method t { my &f = sub (*@v) { show @v }; f($.l) }"#, oneElement),
	]

	@Test("an argument of a routine of the program", arguments: SelfItemProgramTests.parameterCases)
	func parameter(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtinCases: [PrintedCase] = [
		program(#"method t { say $.l }"#, "(1 2 3)\n"),
		program(#"method t { say elems($.l), " ", join("-", $.l) }"#, "3 1 2 3\n"),
		program(#"method t { my @x; push @x, $.l; show @x }"#, oneElement),
		program(#"method t { my @x; @x.push($.l); show @x }"#, oneElement),
		program(#"method t { show flat($.l).List }"#, "(1, 2, 3) 3 3\n"),
		program(#"method t { show flat($.l, 4).List }"#, "($(1, 2, 3), 4) 2 2\n"),
		program(#"method t { show reverse($.l).List }"#, "(3, 2, 1) 3 3\n"),
		program(#"method t { show list($.l) }"#, "($(1, 2, 3),) 1 1\n"),
		program(#"method t { show map({ $_ }, $.l).List }"#, "($(1, 2, 3),) 1 1\n"),
		program(#"method t { my \z = zip($.l, (4, 5)); say z.raku }"#, "(($(1, 2, 3), 4),).Seq\n"),
	]

	@Test("an argument of a built-in routine", arguments: SelfItemProgramTests.builtinCases)
	func builtin(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// A wrapper sees the arguments of the call, also when it comes from a text
	// that names the routine only while the program runs.
	static let wrapCases: [PrintedCase] = [
		program(#"method t { sub f($v) { }; &f.wrap(-> |c { show c[0] }); f($.l) }"#, item),
		program(#"method t { sub f($v) { }; &f.wrap(-> \v { show v }); f($.l) }"#, item),
		program(#"method t { sub f($v) { }; EVAL '&f.wrap(-> |c { show c[0] })'; f($.l) }"#, item),
		program(#"method t { sub f($v) { }; EVAL '&' ~ 'f.wrap(-> |c { show c[0] })'; f($.l) }"#, item),
		program(#"method t { sub f($v) { }; EVAL '&' ~ 'f.wrap(-> *@a { show @a })'; f($.l) }"#, oneElement),
	]

	@Test("an argument of a wrapped routine", arguments: SelfItemProgramTests.wrapCases)
	func wrapped(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let operatorCases: [PrintedCase] = [
		program(#"method t { show ($.l ~~ Any) }"#, "Bool::True 1 1\n"),
		program(#"method t { my $r = (5 ~~ $.l); say $r.raku }"#, "Bool::False\n"),
		program(#"method t { show ($.l && $.l) }"#, item),
		program(#"method t { show ($.l || 0) }"#, item),
		program(#"method t { show (0 || $.l) }"#, item),
		program(#"method t { show ($.l // 0) }"#, item),
		program(#"method t { show (Any // $.l) }"#, item),
		program(#"method t { my @x = ($.l && $.l); show @x }"#, oneElement),
		program(#"method t { my @x = ($.l || 0); show @x }"#, oneElement),
		program(#"method t { my @x = ($.l // 0); show @x }"#, oneElement),
		program(#"method t { sub f(\v) { show v }; f($.l || 0); f($.l && $.l); f($.l // 0) }"#, item + item + item),
		program(#"method t { show ($.l, 4) }"#, "($(1, 2, 3), 4) 2 2\n"),
		program(#"method t { my @x = $.l, $.l; show @x }"#, "[(1, 2, 3), (1, 2, 3)] 2 2\n"),
		program(#"method t { show ($.l,) }"#, "($(1, 2, 3),) 1 1\n"),
		program(#"method t { show ($.l xx 2).List }"#, "((1, 2, 3), (1, 2, 3)) 2 2\n"),
		program(
			#"method t { say $.l + 1, " ", $.l * 2, " ", -$.l, " ", ?$.l, " ", !$.l, " ", +$.l, " ", ~$.l, " ", $.l x 2, " ", $.l ~ "!" }"#,
			"4 6 -3 True False 3 1 2 3 1 2 31 2 3 1 2 3!\n"),
		program(#"method t { say $.l == 3, " ", $.l eq "1 2 3", " ", 2 < $.l < 4, " ", $.l eqv (1, 2, 3), " ", $.l === $.l }"#, "True True True True True\n"),
		program(#"method t { say $.l eqv $(1, 2, 3), " ", $.l.raku eq '$(1, 2, 3)' }"#, "True True\n"),
		program(#"method t { say ($.l X 9).elems, " ", ($.l Z (7, 8, 9)).elems }"#, "1 1\n"),
		program(#"method t { if $.l { say "y" }; say $.l ?? "a" !! "b" }"#, "y\na\n"),
	]

	@Test("an operand", arguments: SelfItemProgramTests.operatorCases)
	func operand(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let useCases: [PrintedCase] = [
		program(#"method t { my $n = 0; for $.l { $n++ }; say $n }"#, "1\n"),
		program(#"method t { my $n = 0; $n++ for $.l; say $n }"#, "1\n"),
		program(#"method t { my $n = 0; for $.l, 4 { $n++ }; say $n }"#, "2\n"),
		program(#"method t { my $n = 0; for $.l.list { $n++ }; say $n }"#, "3\n"),
		program(#"method t { say $.l.map({ $_ * 2 }).raku, " ", $.l.elems }"#, "(2, 4, 6).Seq 3\n"),
		program(#"method t { say $.l.raku, " ", $.l.perl }"#, "$(1, 2, 3) $(1, 2, 3)\n"),
		program(#"method t { say $.l.VAR.raku, " ", $.l.VAR.^name }"#, "(1, 2, 3) Scalar\n"),
		program(#"method t { say $.l.WHAT.raku, " ", $.l.^name }"#, "List List\n"),
		program(#"method t { say "<$.l[]> <$.l.elems()> <{ $.l }> <$($.l)>" }"#, "<1 2 3> <3> <1 2 3> <1 2 3>\n"),
		program(#"method t { show [$.l] }"#, oneElement),
		program(#"method t { show [$.l,] }"#, oneElement),
		program(#"method t { show [$.l, 4] }"#, "[(1, 2, 3), 4] 2 2\n"),
		program(#"method t { my @x = [$.l]; show @x }"#, oneElement),
		program(#"method t { my %x = k => $.l; show %x<k> }"#, item),
		program(#"method t { my %x = "k", $.l; show %x<k> }"#, item),
		program(#"method t { show { k => $.l }<k> }"#, item),
		program(#"method t { show %(k => $.l)<k> }"#, item),
		program(#"method t { show (k => $.l).value }"#, item),
	]

	@Test("loops, invocants, strings and literals", arguments: SelfItemProgramTests.useCases)
	func use(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// `@.a` and `%.h` are not items; `$.a` of the same attribute is one.
	static let otherSigilCases: [PrintedCase] = [
		program(#"method t { show @.a; show $.a }"#, "[1, 2] 2 2\n$[1, 2] 2 1\n"),
		program(#"method t { my @x = @.a; show @x; my $x = @.a; show $x }"#, "[1, 2] 2 2\n$[1, 2] 2 1\n"),
		program(#"method t { sub f(*@v) { show @v }; f(@.a); f($.a) }"#, "[1, 2] 2 2\n[[1, 2],] 1 1\n"),
		program(#"method m { @.a }; method t { show self.m }"#, "[1, 2] 2 2\n"),
		program(#"method m { $.a }; method t { show self.m }"#, "$[1, 2] 2 1\n"),
		program(#"method t { my $n = 0; for @.a { $n++ }; for $.a { $n++ }; say $n }"#, "3\n"),
		program(#"method t { show [@.a]; show [$.a] }"#, "[1, 2] 2 2\n[[1, 2],] 1 1\n"),
		program(#"method t { say %.h.raku, " ", $.h.raku; my $n = 0; for %.h { $n++ }; for $.h { $n++ }; say $n }"#, "{:x(1)} ${:x(1)}\n2\n"),
		program(#"method m { %.h }; method t { show self.m }"#, "{:x(1)} 1 1\n"),
	]

	@Test("@.name and %.name beside $.name", arguments: SelfItemProgramTests.otherSigilCases)
	func otherSigil(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
