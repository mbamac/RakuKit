// `.raku` of values, `eqv` of pairs and hashes, the `Buf` and `Blob` types and
// the fields of two exceptions, as programs of the whole interpreter.
//
// Expected values come from running the language, not from the code under
// test: programs kept outside the repository print each of them. Where the interpreter differs from the language, the case says so.

import RakuKit
import Testing

/// Runs a program and expects exactly the text it writes, and nothing on the
/// error output.
private func expectPrinted(_ testCase: OutputCase) throws {
	let host = try CollectedInterpreter()
	try host.evaluate(testCase.source)
	#expect(host.output.text == testCase.output, "\(testCase.testDescription)")
	#expect(host.errors.text.isEmpty, "\(testCase.testDescription): \(host.errors.text.debugDescription)")
}

@Suite("Programs: .raku of values")
struct RakuFormProgramTests {
	static let cases: [OutputCase] = [
		OutputCase("say True.raku; say 5.raku; say 1.5e0.raku; say Nil.raku; say Int.raku; say Any.raku", "Bool::True\n5\n1.5e0\nNil\nInt\nAny\n"),
		OutputCase("say (1,2).raku; say (1,).raku; say ().raku; say [1,2].raku; say [].raku; say [1,[2,3]].raku", "(1, 2)\n(1,)\n()\n[1, 2]\n[]\n[1, [2, 3]]\n"),
		// A hash: the value of an entry is itemized, the keys are sorted as text.
		OutputCase("say {a=>1}.raku; say {}.raku", "{:a(1)}\n{}\n"),
		OutputCase("say {a=>[1,2]}.raku; say {a=>(1,2)}.raku; say {a=>{b=>1}}.raku", "{:a($[1, 2])}\n{:a($(1, 2))}\n{:a(${:b(1)})}\n"),
		OutputCase("say {a=>[]}.raku; say {a=>()}.raku", "{:a($[])}\n{:a($( ))}\n"),
		OutputCase("say {a=>True}.raku", "{:a(Bool::True)}\n"),
		OutputCase(#"say %(zeta=>1,alpha=>2,mid=>3,b=>4,A=>5,"x y"=>6).raku"#, #"{:A(5), :alpha(2), :b(4), :mid(3), "x y" => 6, :zeta(1)}"# + "\n"),
		OutputCase("say {1=>2,10=>3,9=>4}.raku", #"{"1" => 2, "10" => 3, "9" => 4}"# + "\n"),
		OutputCase("my %h = a => 1; say %h.raku; my @a = 1,2; say @a.raku", "{:a(1)}\n[1, 2]\n"),
		// A pair: the value is not itemized, a Bool value gives the short form.
		OutputCase(#"say (:a(1)).raku; say ("a b"=>1).raku; say (1=>2).raku"#, ":a(1)\n" + #""a b" => 1"# + "\n1 => 2\n"),
		OutputCase("say (a=>[1,2]).raku; say (a=>True).raku; say (:!a).raku; say (True=>1).raku", ":a([1, 2])\n:a\n:!a\n:True(1)\n"),
		OutputCase(#"say ("x y"=>True).raku; say (a=>(b=>True)).raku; say [:a].raku"#, #""x y" => Bool::True"# + "\n:a(:b)\n[:a]\n"),
		OutputCase("say (a=>Any).raku; say (a=>Nil).raku", ":a(Any)\n:a(Nil)\n"),
		OutputCase("my $p = (a => 1); say $p.raku", ":a(1)\n"),
		OutputCase("say 1180591620717411303424.raku; say (-3).raku; say 0e0.raku; say False.raku", "1180591620717411303424\n-3\n0e0\nBool::False\n"),
	]

	@Test("raku gives the program text of a value", arguments: RakuFormProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}

private let tokenGrammar = "my grammar G { token TOP { <a> <b>? }; token a { a }; token b { b } }; "

@Suite("Programs: .raku of a match")
struct MatchRakuFormProgramTests {
	static let cases: [OutputCase] = [
		OutputCase("say ('abc' ~~ /b/).raku; say ('abc' ~~ /z/).raku", #"Match.new(:orig("abc"), :from(1), :pos(2))"# + "\nNil\n"),
		OutputCase("say ('abc' ~~ /(b)(c)/).raku", #"Match.new(:orig("abc"), :from(1), :pos(3), :list((Match.new(:orig("abc"), :from(1), :pos(2)), Match.new(:orig("abc"), :from(2), :pos(3)))))"# + "\n"),
		OutputCase("say ('abc' ~~ /$<x>=b/).raku", #"Match.new(:orig("abc"), :from(1), :pos(2), :hash(Map.new((:x(Match.new(:orig("abc"), :from(1), :pos(2)))))))"# + "\n"),
		OutputCase("say ('abc' ~~ /$<x>=[b] (c)/).raku", #"Match.new(:orig("abc"), :from(1), :pos(3), :list((Match.new(:orig("abc"), :from(2), :pos(3)),)), :hash(Map.new((:x(Match.new(:orig("abc"), :from(1), :pos(2)))))))"# + "\n"),
		OutputCase("say ('abab' ~~ /(ab)+/).raku", #"Match.new(:orig("abab"), :from(0), :pos(4), :list(([Match.new(:orig("abab"), :from(0), :pos(2)), Match.new(:orig("abab"), :from(2), :pos(4))],)))"# + "\n"),
		// A group that did not match stands in front of one that did.
		OutputCase("say ('b' ~~ /(a)?(b)/).raku; say ('b' ~~ /(a)*(b)/).raku", #"Match.new(:orig("b"), :from(0), :pos(1), :list((Mu, Match.new(:orig("b"), :from(0), :pos(1)))))"# + "\n" + #"Match.new(:orig("b"), :from(0), :pos(1), :list(([], Match.new(:orig("b"), :from(0), :pos(1)))))"# + "\n"),
		OutputCase("say ('abc' ~~ /b { make 42 }/).raku; say ('abc' ~~ /b { make 'x' }/).raku", #"Match.new(:orig("abc"), :from(1), :pos(2), :made(42))"# + "\n" + #"Match.new(:orig("abc"), :from(1), :pos(2), :made("x"))"# + "\n"),
		OutputCase(#"say ('a"b\\c' ~~ /b/).raku; say ("a\nb" ~~ /b/).raku"#, #"Match.new(:orig("a\"b\\c"), :from(2), :pos(3))"# + "\n" + #"Match.new(:orig("a\nb"), :from(2), :pos(3))"# + "\n"),
		// The class of the object is shown as Match, also in a grammar.
		OutputCase(tokenGrammar + "say G.parse('ab').raku; say G.parse('b').raku", #"Match.new(:orig("ab"), :from(0), :pos(2), :hash(Map.new((:a(Match.new(:orig("ab"), :from(0), :pos(1))),:b(Match.new(:orig("ab"), :from(1), :pos(2)))))))"# + "\nNil\n"),
		OutputCase("my grammar G { token TOP { <a>+ }; token a { a } }; say G.parse('aa').raku", #"Match.new(:orig("aa"), :from(0), :pos(2), :hash(Map.new((:a([Match.new(:orig("aa"), :from(0), :pos(1)), Match.new(:orig("aa"), :from(1), :pos(2))])))))"# + "\n"),
	]

	@Test("raku gives the constructor of a match with its captures", arguments: MatchRakuFormProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the remainder with Inf and NaN")
struct InfiniteRemainderProgramTests {
	static let cases: [OutputCase] = [
		OutputCase("say Inf % 2; say NaN % 2; say Inf % 2e0; say -Inf % 2e0; say Inf % Inf", "NaN\nNaN\nNaN\nNaN\nNaN\n"),
		OutputCase("say 5 % Inf; say 5e0 % Inf; say -5e0 % Inf; say 5e0 % -Inf; say 0e0 % Inf; say 5e0 % NaN", "NaN\nNaN\nNaN\nNaN\nNaN\nNaN\n"),
		OutputCase("my $x = Inf; say $x % 2; my $y = 7; $y %= Inf; say $y.raku; say 5.5 % Inf; say (2**70) % Inf", "NaN\nNaN\nNaN\nNaN\n"),
	]

	@Test("% with an infinity or NaN gives NaN", arguments: InfiniteRemainderProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: eqv of pairs, hashes, lists and buffers")
struct EqvProgramTests {
	static let cases: [OutputCase] = [
		OutputCase("say (a=>1) eqv (a=>1); say (a=>1) eqv (b=>1); say (a=>1) eqv (a=>2)", "True\nFalse\nFalse\n"),
		OutputCase("say {a=>1} eqv {a=>1}; say {a=>1} eqv {a=>1,b=>2}; say {a=>1} eqv {b=>1}", "True\nFalse\nFalse\n"),
		// The order of the keys does not matter; the type of a value does.
		OutputCase("say {a=>1,b=>2} eqv {b=>2,a=>1}; say {a=>1} eqv {a=>1.0}", "True\nFalse\n"),
		OutputCase("say (1,2) eqv [1,2]; say [1,[2]] eqv [1,[2]]", "False\nTrue\n"),
		OutputCase("say Buf.new(42) eqv Buf.new(42); say Buf.new(42) eqv Buf.new(43); say Buf.new(1,2) eqv Buf.new(1)", "True\nFalse\nFalse\n"),
		OutputCase("say Buf.new(1,2) eqv Buf.new(1,2)", "True\n"),
	]

	@Test("eqv compares pairs, hashes and buffers", arguments: EqvProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: Buf and Blob")
struct BufProgramTests {
	static let cases: [OutputCase] = [
		OutputCase("say Buf.new(42).raku; say Buf.new.raku; say Blob.new(1).raku", "Buf.new(42)\nBuf.new()\nBlob.new(1)\n"),
		// Lists are flattened, a byte is taken modulo 256.
		OutputCase("say Buf.new((1,2),3).raku; say Buf.new(-1,300).raku", "Buf.new(1,2,3)\nBuf.new(255,44)\n"),
		OutputCase("say Buf.new(1,2).elems; my $b = Buf.new(1,2,3); say $b[1]; say $b.raku", "2\n2\nBuf.new(1,2,3)\n"),
		// The gist is hexadecimal, in capitals.
		OutputCase("say Buf.new(10,255).gist; say Buf.new.gist; say Blob.new(1,2).gist", "Buf:0x<0A FF>\nBuf:0x<>\nBlob:0x<01 02>\n"),
		OutputCase("say Buf.new(1,2).WHAT.raku; say Blob.new(1).WHAT.raku", "Buf\nBlob\n"),
		// eq and ne compare the bytes.
		OutputCase("say Buf.new(42) eq Buf.new(42); say Buf.new(1) eq Buf.new(2)", "True\nFalse\n"),
		OutputCase("say Buf.new(1) ne Buf.new(2); say Buf.new(1,2) ne Buf.new(1,2)", "True\nFalse\n"),
		OutputCase("try Buf.new(42).Str; say $!.^name; say $!.method.raku; say $!.object.raku", "X::Buf::AsStr\n\"Str\"\nBuf.new(42)\n"),
		OutputCase("try ~Buf.new(42); say $!.^name", "X::Buf::AsStr\n"),
		OutputCase(#"try { Buf.new(1) eq "a" }; say $!.^name"#, "X::Buf::AsStr\n"),
		OutputCase(#"try Buf.new("a"); say $!.^name"#, "X::TypeCheck\n"),
		OutputCase("try Buf.new(1.5,2); say $!.^name", "X::TypeCheck\n"),
		OutputCase("{ CATCH { default { say .^name, ' ', .method.raku } }; Buf.new(42).Str }", "X::Buf::AsStr \"Str\"\n"),
		// The message names the method `Str` and tells to decode.
		OutputCase("try Buf.new(42).Str; say $!.message", "Stringification of a Buf is not done with 'Str'. The 'decode' method\nshould be used to convert a Buf to a Str.\n"),
		// A buffer is a kind of list here; the language says it is not.
		OutputCase("say Buf ~~ List", "True\n"),
	]

	@Test("a Buf is built, shown and compared by its bytes", arguments: BufProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: the fields of X::Str::Numeric and X::Numeric::DivideByZero")
struct ExceptionFieldProgramTests {
	static let cases: [OutputCase] = [
		OutputCase(#"try +"12abc"; say $!.source.raku, " ", $!.pos, " ", $!.reason.raku"#, #""12abc" 2 "trailing characters after number""# + "\n"),
		OutputCase(#"try +"abc"; say $!.source.raku, " ", $!.pos, " ", $!.reason.raku"#, #""abc" 0 "base-10 number must begin with valid digits or '.'""# + "\n"),
		OutputCase(#"try +"1 2"; say $!.source.raku, " ", $!.pos, " ", $!.reason.raku"#, #""1 2" 1 "trailing characters after number""# + "\n"),
		OutputCase(#"{ CATCH { default { say .^name, " ", .source.raku, " ", .pos, " ", .reason.raku } }; say +"12abc" }"#, #"X::Str::Numeric "12abc" 2 "trailing characters after number""# + "\n"),
		OutputCase(#"my $z = 0; try 7 div $z; say $!.using.raku, " ", $!.numerator"#, #""div" 7"# + "\n"),
		OutputCase(#"my $z = 0; try 7 % $z; say $!.using.raku, " ", $!.numerator"#, #""\%" 7"# + "\n"),
		// `mod` reports the operator `div`.
		OutputCase(#"my $z = 0; try 7 mod $z; say $!.using.raku, " ", $!.numerator"#, #""div" 7"# + "\n"),
		OutputCase(#"my $z = 0; { CATCH { default { say .^name, " ", .using.raku, " ", .numerator } }; say 7 div $z }"#, #"X::Numeric::DivideByZero "div" 7"# + "\n"),
		// A dividend of type Num: the operator is known; the numerator is left out.
		OutputCase(#"my $z = 0; try 7.5e0 / $z; say $!.^name, " ", $!.using.raku"#, #"X::Numeric::DivideByZero "/""# + "\n"),
		OutputCase(#"try (1/0).Int; say $!.details.raku"#, #""when calling .Int on Rational""# + "\n"),
	]

	@Test("a caught exception carries its fields", arguments: ExceptionFieldProgramTests.cases)
	func printed(_ testCase: OutputCase) throws {
		try expectPrinted(testCase)
	}
}
