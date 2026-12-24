// `callsame`, `nextsame`, `callwith`, `nextwith`, `samewith`, `nextcallee` and
// `lastcall`: in multis, along the MRO of methods, from nested blocks and
// routines, with the containers of the arguments, and without a dispatcher.
//
// Expected values come from running the language; where a second `callsame`
// in one frame takes the next candidate, a candidate of a parent is visited
// once, `callwith` tries the next candidate with the new arguments and `map`
// passes the dispatcher on, the program follows its own rule.

import RakuKit
import Testing

@Suite("Programs: redispatch")
struct RedispatchProgramTests {
	static let multiCases: [PrintedCase] = [
		PrintedCase(#"my @l; multi f($x) { @l.push: "any $x"; "r-any" }; multi f(Int $x) { @l.push: "int $x"; "int+" ~ callsame }; say f(3), " ", @l"#, "int+r-any [int 3 any 3]\n"),
		PrintedCase(#"my @l; multi f(Any $x) { @l.push: "any"; 1 }; multi f(Cool $x) { @l.push: "cool"; callsame }; multi f(Numeric $x) { @l.push: "num"; callsame }; multi f(Int $x) { @l.push: "int"; callsame }; say f(3), " ", @l"#, "1 [int num cool any]\n"),
		PrintedCase(#"my @l; multi f(Int $x) { @l.push: "a"; callsame }; multi f(Int $x where 3) { @l.push: "w"; callsame }; multi f(3) { @l.push: "lit"; callsame }; f(3); say @l"#, "[w lit a]\n"),
		PrintedCase(#"my @l; multi f(Int $x) is default { @l.push: "def"; callsame }; multi f(Int $x where 3) { @l.push: "w"; callsame }; multi f($x) { @l.push: "any"; callsame }; f(3); say @l"#, "[w def any]\n"),
		PrintedCase(#"my @l; multi f(Int $x) { @l.push: "a"; callsame }; multi f(Int $y) is default { @l.push: "def"; callsame }; f(3); say @l"#, "[def]\n"),
		PrintedCase(#"multi f(Int $x) { my \r = callsame; say r.raku }; f(3)"#, "Nil\n"),
		PrintedCase(#"multi f(Int $x) { nextsame; 5 }; say f(3).raku"#, "Nil\n"),
		PrintedCase(#"multi f(Int $x --> Int:D) { callsame }; say f(3).raku"#, "Nil\n"),
		PrintedCase(#"multi f(Int $x) { nextcallee().raku }; say f(3)"#, "Nil\n"),
		PrintedCase(#"multi f(Str $x) { "str $x" }; multi f(Int $x) { "int " ~ callwith($x + 1) }; multi f($x) { "any $x" }; say f(3)"#, "int any 4\n"),
		PrintedCase(#"multi f(Int $x) { nextwith($x * 10); "no" }; multi f($x) { "any $x" }; say f(3)"#, "any 30\n"),
		PrintedCase(#"multi f(Int $x) { callwith(4) ~ "+" ~ callsame().raku }; multi f($x) { "any $x" }; say f(3)"#, "any 4+Nil\n"),
		// A candidate that the new arguments do not fit is passed over.
		PrintedCase(#"my @l; multi f(Any $x) { @l.push: "any $x"; "A" }; multi f(Int $x) { @l.push: "int $x"; callwith("a") }; multi f(Int $x where * > 10) { @l.push: "big $x"; callwith(5) }; multi f(Int $x where * < 0) { @l.push: "neg $x"; callwith(5) }; say f(11), " ", @l"#, "A [big 11 int 5 any a]\n"),
	]

	@Test("redispatch along the candidates of a multi", arguments: RedispatchProgramTests.multiCases)
	func multi(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	// Each further `callsame` in a frame takes the next candidate.
	static let successiveCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x) { (callsame, callsame, callsame).raku }; multi f(Cool $x) { "cool" }; multi f(Any $x) { "any" }; say f(1)"#, "(\"cool\", \"any\", Nil)\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" } }; class C is B { method m { (callsame, callsame, callsame).raku } }; say C.m"#, "(\"B\", \"A\", Nil)\n"),
	]

	@Test("each callsame takes the next candidate", arguments: RedispatchProgramTests.successiveCases)
	func successive(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let samewithCases: [PrintedCase] = [
		PrintedCase(#"multi fact(0) { 1 }; multi fact(Int $n) { $n * samewith($n - 1) }; say fact(5)"#, "120\n"),
		PrintedCase(#"sub down($n) { $n ?? "$n " ~ samewith($n - 1) !! "0" }; say down(3)"#, "3 2 1 0\n"),
		PrintedCase(#"proto f(|) { "<" ~ {*} ~ ">" }; multi f(0) { "z" }; multi f(Int $n) { samewith($n - 1) }; say f(2)"#, "<<<z>>>\n"),
		PrintedCase(#"sub f($n) { $n ?? (1..2).map({ samewith($n - 1) }).join !! "." }; say f(2)"#, "....\n"),
		PrintedCase(#"class A { multi method m(0) { "z" }; multi method m(Int $n) { "m" ~ samewith($n - 1) } }; say A.m(2)"#, "mmz\n"),
		// A plain method has to pass the invocant itself.
		PrintedCase(#"class A { method m($n) { $n ?? samewith(self, $n - 1) ~ $n !! "0" } }; say A.m(3)"#, "0123\n"),
	]

	@Test("samewith calls the same routine again", arguments: RedispatchProgramTests.samewithCases)
	func samewith(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let methodCases: [PrintedCase] = [
		PrintedCase(#"my @l; class A { method m($x) { @l.push: "A $x"; "rA" } }; class B is A { method m($x) { @l.push: "B $x"; callsame } }; class C is B { method m($x) { @l.push: "C $x"; callwith($x + 1) } }; say C.new.m(1), " ", @l"#, "rA [C 1 B 2 A 2]\n"),
		PrintedCase(#"my @l; class A { method m { @l.push: "A" } }; class B is A { method m { @l.push: "B"; callsame } }; class C is A { method m { @l.push: "C"; callsame } }; class D is B is C { method m { @l.push: "D"; callsame } }; D.m; say @l"#, "[D B C A]\n"),
		PrintedCase(#"class A { method m($x) { say callsame().raku } }; A.new.m(1)"#, "Nil\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { my &n = nextcallee; n(self, 7) ~ self.&n(8) } }; say B.new.m(1)"#, "A7A8\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { my &a = nextcallee; my \r = callsame; r.raku } }; say B.new.m(1)"#, "Nil\n"),
		PrintedCase(#"class A { method m($x) { "A$x" } }; class B is A { method m($x) { my \t = lastcall; my \r = callsame; t ~ " " ~ r.raku } }; say B.new.m(1)"#, "True Nil\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" ~ callsame } }; say B.m, " ", B."m"(), " ", B.^lookup("m")(B)"#, "BA BA BA\n"),
		PrintedCase(#"class A { submethod m { "A" } }; class B is A { submethod m { callsame().raku } }; say B.m"#, "Nil\n"),
		PrintedCase(#"class A { method m { "A" } }; class B is A { method m { "B" ~ callsame } }; class C is B { method m { "C" ~ self.B::m } }; say C.m"#, "CBA\n"),
		PrintedCase(#"role R { method m { "R>" ~ callsame } }; class A { method m { "A" } }; class B is A does R { }; say B.m"#, "R>A\n"),
		PrintedCase(#"role R { method m { "R>" ~ (callsame() // "nil") } }; class A { method m { "A>" ~ (callsame() // "nil") } }; say (A.new but R).m"#, "R>A>nil\n"),
		PrintedCase(#"my @l; class A { multi method m(Int $x) { @l.push: "A Int"; "a" } }; class B is A { multi method m(Str $x) { @l.push: "B Str"; callsame } }; say B.m(1), " ", @l"#, "a [A Int]\n"),
		PrintedCase(#"my @l; class A { method m($x) { @l.push: "A only"; "a" } }; class B is A { multi method m(Any $x) { @l.push: "B Any"; callsame }; multi method m(Int $x) { @l.push: "B Int"; callsame } }; say B.m(1), " ", @l"#, "a [B Int B Any A only]\n"),
		PrintedCase(#"my @l; class A { multi method m($x) { @l.push: "A any"; callsame }; multi method m(Int $x) { @l.push: "A int"; callsame } }; class B is A { method m($x) { @l.push: "B only"; callsame } }; B.m(1); say @l"#, "[B only A int A any]\n"),
		PrintedCase(#"my @l; class A { proto method m(|) { @l.push: "A proto"; {*} }; multi method m(Int $x) { @l.push: "A int"; "a" } }; class B is A { proto method m(|) { @l.push: "B proto"; {*} }; multi method m(Int $x) { @l.push: "B int"; callsame } }; say B.m(1), " ", @l"#, "a [B proto B int A proto A int]\n"),
		// A candidate of a parent class is visited once.
		PrintedCase(#"class A { multi method m(Int $x) { "A " ~ (callsame() // "nil") } }; class B is A { multi method m(Int $x) { "B " ~ (callsame() // "nil") } }; say B.m(1)"#, "B A nil\n"),
		PrintedCase(#"class A { multi method m(Str $x) { "A" } }; class B is A { multi method m(Int $x) { "B " ~ (callsame() // "nil") } }; say B.m(1)"#, "B nil\n"),
		PrintedCase(#"my @l; class A { multi method m(Int $x) { @l.push: "A"; callsame } }; class B is A { multi method m(Int $x) { @l.push: "B"; callsame } }; class C is B { multi method m(Int $x) { @l.push: "C"; callsame } }; C.m(1); say @l"#, "[C B A]\n"),
	]

	@Test("redispatch along the MRO", arguments: RedispatchProgramTests.methodCases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let builtinMethodCases: [PrintedCase] = [
		PrintedCase(#"class B { method Str { callsame().substr(0, 2) } }; say B.new.Str"#, "B<\n"),
		PrintedCase(#"class B { method gist { "g:" ~ callsame } }; say B.new.gist"#, "g:B.new\n"),
		PrintedCase(#"class B { method elems { callsame } }; say B.new.elems"#, "1\n"),
		PrintedCase(#"class B is Array { method push(|c) { nextwith(|c, 9) } }; my $b = B.new; $b.push(1); say $b.elems, " ", $b.List"#, "2 (1 9)\n"),
		PrintedCase(#"class B is Hash { method AT-KEY($k) { "<" ~ (callsame() // "u") ~ ">" } }; my $b = B.new; $b<a> = 3; say $b<a>"#, "<3>\n"),
		PrintedCase(#"class B is Array { method AT-POS($k) { "<" ~ (callsame() // "u") ~ ">" } }; my $b = B.new(1, 2); say $b[1], " ", $b[7]"#, "<2> <u>\n"),
		PrintedCase(#"class A { method new(|c) { my \r = callsame; r.^name ~ "!" } }; say A.new"#, "A!\n"),
		PrintedCase(#"class A { has $.x; method new($x) { nextwith(:$x) } }; say A.new(4).raku"#, "A.new(x => 4)\n"),
		PrintedCase(#"class A { has $.x; method new($x) { callwith(:$x) } }; class B is A { has $.y; method new($a, $b) { callwith($a).raku } }; say B.new(4, 5)"#, "B.new(y => Any, x => 4)\n"),
	]

	@Test("redispatch reaches built-in methods", arguments: RedispatchProgramTests.builtinMethodCases)
	func builtinMethods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nestedCases: [PrintedCase] = [
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { if True { callsame } }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { given 1 { callsame } }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { try { callsame } }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { do { callsame } }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { "<{callsame}>" }; say f(1)"#, "<any>\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { my &cs = &callsame; cs() }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { sub g { callsame }; g() }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; sub run(&c) { c() }; multi f(Int $x) { run({ callsame }) }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { my @l = 1, 2; @l.push(3); @l.map(* + 1).eager; callsame }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { my %h; %h{callsame()} = 1; %h.keys.raku }; say f(1)"#, "(\"any\",).Seq\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { my $z = callsame() if True; $z }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { sub g { nextsame }; "after " ~ g() }; say f(1)"#, "after any\n"),
		PrintedCase(#"multi f($x) { "any $x" }; multi f(Int $x) { if True { nextsame }; "no" }; say f(1)"#, "any 1\n"),
		// The blocks of the list routines pass the dispatcher on as well.
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { (1,).map({ callsame }).join }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { my $r; (1, 2).first({ $r = callsame; True }); $r }; say f(1)"#, "any\n"),
		PrintedCase(#"multi f($x) { "any" }; multi f(Int $x) { gather { take callsame }.join }; say f(1)"#, "any\n"),
	]

	@Test("blocks and plain routines pass the dispatcher on", arguments: RedispatchProgramTests.nestedCases)
	func nested(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let argumentCases: [PrintedCase] = [
		PrintedCase(#"multi f(Int $x is copy) { $x = 9; callsame }; multi f($x) { $x }; say f(3)"#, "3\n"),
		PrintedCase(#"multi f(Int $x is rw) { $x = 9; callsame }; multi f($x) { $x }; my $v = 3; say f($v), " ", $v"#, "9 9\n"),
		PrintedCase(#"multi f(Int @a) { @a.push(2); callsame }; multi f(@a) { @a.elems }; my Int @x = 1; say f(@x)"#, "2\n"),
		PrintedCase(#"multi f(Int $x) { callsame }; multi f($x is rw) { $x = 7 }; my $v = 1; f($v); say $v"#, "7\n"),
		PrintedCase(#"multi f(Int $x, :$n) { "int " ~ callsame }; multi f($x, :$n) { "$x $n" }; say f(1, :n(5))"#, "int 1 5\n"),
		PrintedCase(#"multi f(Int $x, :$n) { "int " ~ callwith($x, :n(6)) }; multi f($x, :$n) { "$x $n" }; say f(1, :n(5))"#, "int 1 6\n"),
		PrintedCase(#"multi f(Int $a, Int $b) { callwith(|(2, 3)) }; multi f($a, $b) { "$a$b" }; say f(0, 1)"#, "23\n"),
		PrintedCase(#"multi f([Int $a, Int $b]) { "i$a$b " ~ callsame }; multi f([$a, *@r]) { "a$a" }; say f([1, 2])"#, "i12 a1\n"),
	]

	@Test("callsame passes the original arguments and their containers", arguments: RedispatchProgramTests.argumentCases)
	func arguments(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v } }; class B is A { method m is rw { callsame } }; my $b = B.new; $b.m = 5; say $b.m"#, "5\n"),
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v } }; class B is A { method m { return-rw callsame } }; my $b = B.new; $b.m = 6; say $b.v"#, "6\n"),
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v } }; class B is A { method m { nextsame } }; my $b = B.new; $b.m = 7; say $b.v"#, "7\n"),
	]

	@Test("the result keeps its container", arguments: RedispatchProgramTests.containerCases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let containerRefusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.v = 1; method m is rw { $!v } }; class B is A { method m { callsame } }; B.new.m = 5"#, "X::Assignment::RO", nil),
		// The program refuses a returned value as it refuses any other.
		RaisedCase(#"class A { has $.v = 1; method m is rw { $!v } }; class B is A { method m { return callsame } }; my $b = B.new; try { $b.m = 5 }; say $b.v; $b.m = 5"#, "X::Assignment::RO", nil, printed: "1\n"),
	]

	@Test("a routine without is rw drops the container", arguments: RedispatchProgramTests.containerRefusedCases)
	func containerRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let noDispatcherNames = ["callsame", "nextsame", "callwith(1)", "nextwith(1)", "nextcallee", "lastcall"]

	@Test("a routine that is not dispatched has no dispatcher", arguments: RedispatchProgramTests.noDispatcherNames)
	func noDispatcher(_ call: String) throws {
		let name = String(call.prefix { $0 != "(" })
		try expectListProgram(PrintedCase("sub f($x) { \(call) }; try f(3); say $!.^name, \" \", $!.redispatcher", "X::NoDispatcher \(name)\n"))
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"callsame"#, "X::NoDispatcher", "callsame is not in the dynamic scope of a dispatcher"),
		RaisedCase(#"sub f($x) { nextsame }; f(3)"#, "X::NoDispatcher", "nextsame is not in the dynamic scope of a dispatcher"),
		RaisedCase(#"samewith(3)"#, "X::AdHoc", "Cannot use samewith outside of a routine"),
		RaisedCase(#"multi f($x) { "any" }; multi f(Int $x) { -> { callsame } }; my &c = f(1); c()"#, "X::NoDispatcher", nil),
		// `samewith` does not add the invocant of a plain method.
		RaisedCase(#"class A { method m($n) { $n ?? samewith($n - 1) !! "0" } }; A.m(3)"#, "X::AdHoc", nil),
		// A method that takes no arguments of the call is not skipped.
		RaisedCase(#"class A { method m(Str $x) { } }; class B is A { method m(Int $x) { callsame } }; B.m(1)"#, "X::TypeCheck::Binding::Parameter", nil),
		RaisedCase(#"multi f(Int $x) { "I" }; multi f(Int $x where 3) { callwith(1, 2) }; f(3)"#, "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
	]

	@Test("redispatch that cannot happen", arguments: RedispatchProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
