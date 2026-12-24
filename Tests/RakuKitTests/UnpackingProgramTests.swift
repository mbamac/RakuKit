// Sub-signatures: unpacking of an array, a hash, a pair and an object by its
// public attributes, nesting, slurpy parameters inside, arrows and `for`,
// too many and too few elements, and a sub-signature after `*@` and `|c`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: unpacking a list")
struct UnpackingListProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(($a, $b)) { say "$a $b" }; f([1, 2]); f((3, 4)); f((5, 6).Seq)"#, "1 2\n3 4\n5 6\n"),
		PrintedCase(#"sub f([$a, $b]) { say "$a $b" }; f([1, 2]); f((3, 4))"#, "1 2\n3 4\n"),
		PrintedCase(#"sub f([$a, *@r]) { say $a; say @r.raku }; f([1, (2, 3), [4, 5]])"#, "1\n[(2, 3), [4, 5]]\n"),
		PrintedCase(#"sub f([$a, **@r]) { say @r.raku }; f([1, (2, 3), [4, 5]])"#, "[(2, 3), [4, 5]]\n"),
		PrintedCase(#"sub f(@a [$x, *@r]) { say @a.raku; say $x; say @r.raku }; f([1, 2, 3])"#, "[1, 2, 3]\n1\n[2, 3]\n"),
		PrintedCase(#"sub f(@a ($x, *@r)) { say $x; say @r.raku }; f([1, 2, 3])"#, "1\n[2, 3]\n"),
		PrintedCase(#"sub f([$a, +b]) { say b.raku }; f([1, (2, 3)])"#, "($(2, 3),)\n"),
		PrintedCase(#"sub f([|c]) { say c.raku }; f([1, 2])"#, "\\(1, 2)\n"),
		PrintedCase(#"sub f(()) { say "ok" }; f(())"#, "ok\n"),
	]

	@Test("the elements of a list are bound to the sub-signature", arguments: UnpackingListProgramTests.cases)
	func list(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nestedCases: [PrintedCase] = [
		PrintedCase(#"sub f([[$a, $b], $c]) { say "$a $b $c" }; f([[1, 2], 3])"#, "1 2 3\n"),
		PrintedCase(#"sub f([($a, $b), $c]) { say "$a $b $c" }; f([[1, 2], 3])"#, "1 2 3\n"),
		PrintedCase(#"my ($a, ($b, $c)) := (1, (2, 3)); say "$a $b $c""#, "1 2 3\n"),
		PrintedCase(#"my ($a, [$b, $c]) := (1, (2, 3)); say "$a $b $c""#, "1 2 3\n"),
	]

	@Test("sub-signatures nest", arguments: UnpackingListProgramTests.nestedCases)
	func nested(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let pairElementCases: [PrintedCase] = [
		PrintedCase(#"sub f([$a, :$b]) { say "$a $b" }; f([1, (b => 2)])"#, "1 2\n"),
		PrintedCase(#"sub f([$a, *@r, *%h]) { say $a; say @r.raku; say %h.raku }; f([1, (b => 2), 3])"#, "1\n[3]\n{:b(2)}\n"),
		PrintedCase(#"sub f([|c]) { say c.raku }; f([1, 'b' => 2])"#, "\\(1, :b(2))\n"),
		PrintedCase(#"sub f($a, $b) { say $b.raku }; f(|(1, (b => 2)))"#, ":b(2)\n"),
	]

	@Test("a pair that is an element of an unpacked list is a named argument", arguments: UnpackingListProgramTests.pairElementCases)
	func pairElement(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let defaultCases: [PrintedCase] = [
		PrintedCase(#"sub f([$a, $b = $a * 2]) { say "$a $b" }; f([3])"#, "3 6\n"),
		PrintedCase(#"sub f([$a = 1, $b = 2]) { say "$a $b" }; f([])"#, "1 2\n"),
		PrintedCase(#"sub f([$a, $b] = [7, 8]) { say "$a $b" }; f()"#, "7 8\n"),
		PrintedCase(#"sub f([$a?]?) { say $a.raku }; f()"#, "Any\n"),
		PrintedCase(#"sub f(($a?)?) { say $a.raku }; f()"#, "Any\n"),
		PrintedCase(#"sub f($x, [$a = $x]) { say $a }; f(5, [])"#, "5\n"),
		PrintedCase(#"sub f([$a, $b], $c = $a + $b) { say $c }; f([1, 2])"#, "3\n"),
	]

	@Test("defaults inside and around a sub-signature", arguments: UnpackingListProgramTests.defaultCases)
	func defaults(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let orderCases: [PrintedCase] = [
		PrintedCase(#"sub f($z where { print "w "; True } ($a where { print "a "; True })) { say "ok" }; f([1])"#, "w a ok\n"),
		PrintedCase(#"sub f($z ($a where { print "a "; True }) where { print "w "; True }) { say "ok" }; f([1])"#, "w a ok\n"),
	]

	@Test("where is asked before the sub-signature, whatever the order of writing", arguments: UnpackingListProgramTests.orderCases)
	func order(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: unpacking a hash, a pair and an object")
struct UnpackingNamedProgramTests {
	static let hashCases: [PrintedCase] = [
		PrintedCase(#"sub f((:$x)) { say $x }; f({x => 1})"#, "1\n"),
		PrintedCase(#"sub f((:$x, *%r)) { say $x; say %r.raku }; f({x => 1, y => 2})"#, "1\n{:y(2)}\n"),
		PrintedCase(#"sub f(%h (:$x, *%r)) { say %h.raku; say $x; say %r.raku }; f({x => 1, y => 2})"#, "{:x(1), :y(2)}\n1\n{:y(2)}\n"),
		PrintedCase(#"sub f((:$x)) { say $x.raku }; f(%()); f(Map.new((x => 1)))"#, "Any\n1\n"),
		PrintedCase(#"sub f(($a, *%r)) { say $a; say %r.raku }; f([1])"#, "1\n{}\n"),
		PrintedCase(#"sub f((:$x = 4)) { say $x }; f({})"#, "4\n"),
		PrintedCase(#"sub f(%h [:$a]) { say $a }; f({a => 1})"#, "1\n"),
	]

	@Test("the entries of a hash are named arguments of the sub-signature", arguments: UnpackingNamedProgramTests.hashCases)
	func hash(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let pairCases: [PrintedCase] = [
		PrintedCase(#"sub f((:$key, :$value)) { say "$key $value" }; f(1 => 2)"#, "1 2\n"),
		PrintedCase(#"sub f((:$key, :$value, :$antipair)) { say $antipair.raku }; f(1 => 2)"#, "Any\n"),
		PrintedCase(#"sub f($p (:$key, :$value)) { say $p.raku; say $key }; f((a => 1))"#, ":a(1)\na\n"),
		PrintedCase(#"my (:$key, :$value) := (a => 1); say "$key $value""#, "a 1\n"),
	]

	@Test("a pair is unpacked by key and value", arguments: UnpackingNamedProgramTests.pairCases)
	func pair(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let objectCases: [PrintedCase] = [
		PrintedCase(#"class P { has $.x = 1; has $.y = 2; has $!z = 3 }; sub f((:$x, :$y)) { say "$x $y" }; f(P.new)"#, "1 2\n"),
		PrintedCase(#"class P { has $.x = 1; has $.y = 2; has $!z = 3 }; sub f((*%r)) { say %r.sort.List.raku }; f(P.new)"#, "(:x(1), :y(2))\n"),
		PrintedCase(#"class P { has $.x = 1; has $.y = 2 }; sub f((:x($n), :y(:$yy))) { say "$n $yy" }; f(P.new)"#, "1 2\n"),
		PrintedCase(#"class A { has $.x = 1; has $.y = 2 }; class B is A { has $.v = 9 }; sub f((:$x, :$y, :$v)) { say "$x $y $v" }; f(B.new)"#, "1 2 9\n"),
		PrintedCase(#"class O { has $.x; method x { 'meth' } }; sub f((:$x)) { say $x }; f(O.new(x => 1))"#, "meth\n"),
		PrintedCase(#"class O { method Capture { \(1, 2, :k) } }; sub f(($a, $b, :$k)) { say "$a $b $k" }; f(O.new)"#, "1 2 True\n"),
		PrintedCase(#"sub f((:$numerator, :$denominator)) { say "$numerator $denominator" }; f(1/3)"#, "1 3\n"),
		PrintedCase(#"class O { has $.p = 1 }; sub f((:$p is copy)) { $p = 5; say $p }; f(O.new)"#, "5\n"),
		PrintedCase(#"class O { has $.p is rw = 1 }; my $o = O.new; sub f((:$p is raw)) { $p = 5 }; f($o); say $o.p"#, "5\n"),
	]

	@Test("an object is unpacked by its public attributes", arguments: UnpackingNamedProgramTests.objectCases)
	func object(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: unpacking in arrows and for")
struct UnpackingArrowProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"for [1, 2], [3, 4] -> ($x, $y) { say "$x $y" }"#, "1 2\n3 4\n"),
		PrintedCase(#"for [1, 2], [3, 4] -> [$x, $y] { say "$x $y" }"#, "1 2\n3 4\n"),
		PrintedCase(#"for (1, 2), (3, 4) -> $a [$x, $y] { say $a.raku; say "$x $y" }"#, "$(1, 2)\n1 2\n$(3, 4)\n3 4\n"),
		PrintedCase(#"for (1, 2), (3, 4) -> @x [$a, $b] { say @x.raku; say "$a $b" }"#, "(1, 2)\n1 2\n(3, 4)\n3 4\n"),
		PrintedCase(#"for {a => 1, b => 2}.sort -> (:$key, :$value) { say "$key$value" }"#, "a1\nb2\n"),
		PrintedCase(#"for (a => 1), (b => 2) -> (:key($k), :value($v)) { say "$k$v" }"#, "a1\nb2\n"),
		PrintedCase(#"for ([1, 2], 3), ([4, 5], 6) -> ([$a, $b], $c) { say "$a$b$c" }"#, "123\n456\n"),
		PrintedCase(#"say ([1, 2], [3, 4]).map(-> [$a, $b] { $a + $b }).List"#, "(3 7)\n"),
		PrintedCase(#"(-> $x ($a, $b) { say "$a $b" })([1, 2])"#, "1 2\n"),
	]

	@Test("an arrow and a for loop unpack their argument", arguments: UnpackingArrowProgramTests.cases)
	func arrow(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: unpacking behind slurpy parameters and captures")
struct UnpackingSlurpyProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(*@a ($x, $y?)) { say @a.raku; say $x; say $y.raku }; f(1)"#, "[1]\n1\nAny\n"),
		PrintedCase(#"sub f(*@ ($?)) { say "ok" }; f(); f(1)"#, "ok\nok\n"),
		PrintedCase(#"sub f(*%h (:$a, *%r)) { say $a; say %r.raku }; f(a => 1, b => 2)"#, "1\n{:b(2)}\n"),
		PrintedCase(#"sub f(|c ($a, $b)) { say "$a $b"; say c.raku }; f(1, 2)"#, "1 2\n\\(1, 2)\n"),
		PrintedCase(#"sub f(|c ($a, :$b)) { say "$a $b" }; f(1, b => 2)"#, "1 2\n"),
		PrintedCase(#"sub f(| ($a, $b)) { say "$a $b" }; f(1, 2)"#, "1 2\n"),
	]

	@Test("a sub-signature takes apart what a slurpy parameter or a capture collected", arguments: UnpackingSlurpyProgramTests.cases)
	func slurpy(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(*@ ($?)) { }; f(1, 2)"#, "X::AdHoc", "Too many positionals passed to 'f'; expected 0 or 1 arguments but got 2 in sub-signature"),
		RaisedCase(#"sub f(*%h (:$a)) { }; f(a => 1, b => 2)"#, "X::AdHoc", "Unexpected named argument 'b' passed in sub-signature or parameter %h"),
		RaisedCase(#"sub f(|c ($a)) { }; f(1, 2)"#, "X::AdHoc", "Too many positionals passed to 'f'; expected 1 argument but got 2 in sub-signature or parameter c"),
		RaisedCase(#"sub f(|c (Int $a)) { }; my $v = 'x'; f($v)"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$a'; expected Int but got Str (\"x\")"),
	]

	@Test("a sub-signature after a slurpy parameter or a capture refuses what does not fit", arguments: UnpackingSlurpyProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: containers through a sub-signature")
struct UnpackingContainerProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a = 1, 2; sub f([$x is rw, $y]) { $x = 5 }; f(@a); say @a"#, "[5 2]\n"),
		PrintedCase(#"my @a = 1, 2; sub f([\x, \y]) { x = 5 }; f(@a); say @a"#, "[5 2]\n"),
		PrintedCase(#"my @a = 1, 2; sub f([$x is raw, $y]) { $x = 5 }; f(@a); say @a"#, "[5 2]\n"),
		PrintedCase(#"my @a = 1, 2; sub f([$x is copy, $y]) { $x = 5; say $x }; f(@a); say @a"#, "5\n[1 2]\n"),
		PrintedCase(#"my $v = 1; sub f([$x is rw]) { $x = 5 }; f(($v,)); say $v"#, "5\n"),
		PrintedCase(#"my %h = x => 1; sub f((:$x is raw)) { $x = 5 }; f(%h); say %h.raku"#, "{:x(5)}\n"),
		PrintedCase(#"my @a = 1, 2, 3; sub f([$x, *@r]) { @r[0] = 9; say @r.raku }; f(@a); say @a"#, "[9, 3]\n[1 2 3]\n"),
		PrintedCase(#"my @a = 1, 2, 3; sub f([$x, *@r is raw]) { @r[0] = 9 }; f(@a); say @a"#, "[1 9 3]\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; for @a -> [$x is rw, $y] { $x = 0 }; say @a.raku"#, "[[0, 2], [0, 4]]\n"),
	]

	@Test("an element with a container goes through with it", arguments: UnpackingContainerProgramTests.cases)
	func containers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"my @a = 1, 2; sub f([$x, $y]) { $x = 5 }; f(@a)"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"sub f([$x is rw]) { $x = 5 }; f((1,))"#, "X::Parameter::RW", "Parameter '$x' expects a writable container (variable) as an argument,\nbut got '1' (Int) as a value without a container."),
	]

	@Test("an element without a container is not writable", arguments: UnpackingContainerProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: unpacking that does not fit")
struct UnpackingRefusalProgramTests {
	static let countCases: [RaisedCase] = [
		RaisedCase(#"sub f([$a, $b]) { }; f([1])"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 1 in sub-signature"),
		RaisedCase(#"sub f([$a, $b]) { }; f([1, 2, 3])"#, "X::AdHoc", "Too many positionals passed to 'f'; expected 2 arguments but got 3 in sub-signature"),
		RaisedCase(#"sub f([$a, $b?]) { }; f([1, 2, 3])"#, "X::AdHoc", "Too many positionals passed to 'f'; expected 1 or 2 arguments but got 3 in sub-signature"),
		RaisedCase(#"sub f([$a, *@b]) { }; f([])"#, "X::AdHoc", "Too few positionals passed to 'f'; expected at least 1 argument but got only 0 in sub-signature"),
		RaisedCase(#"sub f(($a, $b)) { }; f(1..2)"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 0 in sub-signature"),
		RaisedCase(#"sub f([$a, $b]?) { }; f()"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 0 in sub-signature"),
		RaisedCase(#"sub f(@x ($a, $b)) { }; f([1])"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 1 in sub-signature or parameter @x"),
		RaisedCase(#"sub f(:$n [$a, $b]) { }; f(n => [1])"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 1 in sub-signature or parameter $n"),
		RaisedCase(#"sub f([[$a, $b], $c]) { }; f([[1], 2])"#, "X::AdHoc", "Too few positionals passed to 'f'; expected 2 arguments but got 1 in sub-signature in sub-signature"),
		RaisedCase(#"(-> [$a, $b] { })([1])"#, "X::AdHoc", "Too few positionals passed to '<anon>'; expected 2 arguments but got 1 in sub-signature"),
		RaisedCase(#"class O { method m([$a, $b]) { } }; O.new.m([1])"#, "X::AdHoc", "Too few positionals passed to 'm'; expected 2 arguments but got 1 in sub-signature"),
		RaisedCase(#"for [1, 2], [3] -> [$a, $b] { say $a + $b }"#, "X::AdHoc", "Too few positionals passed to '<anon>'; expected 2 arguments but got 1 in sub-signature", printed: "3\n"),
		RaisedCase(#"my ($a, $b) := (1, 2, 3)"#, "X::AdHoc", "Too many positionals passed to '<unit>'; expected 2 arguments but got 3"),
		RaisedCase(#"my ($a, $b) := (1,)"#, "X::AdHoc", "Too few positionals passed to '<unit>'; expected 2 arguments but got 1"),
	]

	@Test("too many and too few elements", arguments: UnpackingRefusalProgramTests.countCases)
	func count(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let namedCases: [RaisedCase] = [
		RaisedCase(#"sub f((:$x)) { }; f({x => 1, y => 2})"#, "X::AdHoc", "Unexpected named argument 'y' passed in sub-signature"),
		RaisedCase(#"sub f((:$x!)) { }; f({y => 1})"#, "X::AdHoc", "Required named argument 'x' not passed in sub-signature"),
		RaisedCase(#"sub f([$a, *@r]) { }; f([1, (b => 2)])"#, "X::AdHoc", "Unexpected named argument 'b' passed in sub-signature"),
		RaisedCase(#"class P { has $.x = 1; has $.y = 2 }; sub f((:$x)) { }; f(P.new)"#, "X::AdHoc", "Unexpected named argument 'y' passed in sub-signature"),
		RaisedCase(#"class P { has $.x = 1; has $.y = 2; has $!z = 3 }; sub f((:$z)) { }; f(P.new)"#, "X::AdHoc", "2  unexpected named arguments passed (x,y) in sub-signature"),
		RaisedCase(#"class P { has $.x = 1 }; sub f(P $o (:$y)) { }; f(P.new)"#, "X::AdHoc", "Unexpected named argument 'x' passed in sub-signature or parameter $o"),
	]

	@Test("a named entry that nothing takes, or that is missing", arguments: UnpackingRefusalProgramTests.namedCases)
	func named(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let sourceCases: [RaisedCase] = [
		RaisedCase(#"sub f(($a)) { }; f(5)"#, "X::Cannot::Capture", "Cannot unpack or Capture `5`.\nTo create a Capture, add parentheses: \\(...)\nIf unpacking in a signature, perhaps you needlessly used parentheses? -> ($x) {} vs. -> $x {}\nor missed `:` in signature unpacking? -> &c:(Int) {}"),
		RaisedCase(#"sub f(($a)) { }; f("xy")"#, "X::Cannot::Capture", "Cannot unpack or Capture `xy`.\nTo create a Capture, add parentheses: \\(...)\nIf unpacking in a signature, perhaps you needlessly used parentheses? -> ($x) {} vs. -> $x {}\nor missed `:` in signature unpacking? -> &c:(Int) {}"),
		RaisedCase(#"my ($a) := 5"#, "X::Cannot::Capture", nil),
		RaisedCase(#"class P { has $.x }; sub f((:$x)) { }; f(P)"#, "X::AdHoc", "Cannot look up attributes in a P type object. Did you forget a '.new'?"),
		RaisedCase(#"sub f([$a]) { }; f({x => 1})"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '<anon>'; expected Positional but got Hash ({:x(1)}). You have to pass an\nexplicitly typed array, not one that just might happen to contain\nelements of the correct type."),
		RaisedCase(#"say 'x'; sub f([$a]) { }; f(5)"#, "X::TypeCheck::Argument", "Calling f(Int) will never work with declared signature (@ (Any $a))"),
	]

	@Test("a value that cannot be unpacked", arguments: UnpackingRefusalProgramTests.sourceCases)
	func source(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let elementCases: [RaisedCase] = [
		RaisedCase(#"sub f([Int $a]) { }; f(['x'])"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$a'; expected Int but got Str (\"x\")"),
		RaisedCase(#"sub f([Int:D $a]) { }; f([Int])"#, "X::Parameter::InvalidConcreteness", "Parameter '$a' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?"),
		RaisedCase(#"sub f([$a where 5]) { }; f([6])"#, "X::TypeCheck::Binding::Parameter", "Constraint type check failed in binding to parameter '$a'; expected anonymous constraint to be met but got Int (6)"),
	]

	@Test("an element of the wrong type", arguments: UnpackingRefusalProgramTests.elementCases)
	func element(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
