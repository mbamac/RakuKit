// Forms of the second round of types that are not about native types or
// sets: the order of versions, `chop` and `codes`, what a conversion of an
// infinity gives, the literal that does not fit a declared type, the steps
// on an undefined `Num`, a hash made from an object that is a hash of pairs,
// `flat` over a hash, `item`, `Pair.ACCEPTS` on a set, `constant` with a
// bag, the binding of a typed hash, terms declared by a symbol and the
// symbols of operators in doubled brackets.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit.

import RakuKit
import Testing

@Suite("Programs: versions, strings and numbers of the second round of types")
struct TypesStageProgramTests {
	static let versionCases: [PrintedCase] = [
		PrintedCase("say v1.2 == v1.2.0; say v1.2 != v1.2.0; say v1.2.3 == v1.2.3; say v1.2.3 == v1.2.4; say v1.2.3 < v1.10; say v1.10 > v1.9; say Version.new('1.2.3') == v1.2.3", "True\nFalse\nTrue\nFalse\nTrue\nTrue\nTrue\n"),
		PrintedCase("say v1.2+ == v1.2; say v1.* == v1.5; say v1.a < v1.0; say v1.2 <= v1.2; say v1.3 >= v1.2.9; say v2 > v1.9", "False\nFalse\nTrue\nTrue\nTrue\nTrue\n"),
		// A version and a number have no common order.
		PrintedCase("try say v1 < 3; say $!.^name", "X::Multi::NoMatch\n"),
	]

	@Test("versions compare by their parts, not as numbers", arguments: TypesStageProgramTests.versionCases)
	func versions(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let stringCases: [PrintedCase] = [
		PrintedCase("say 'abc'.chop; say 'abc'.chop(2); say 'abc'.chop(5); say 'abc'.chop(-1); say chop('abc'); say 123.chop; say ''.chop", "ab\na\n\nabc\nab\n12\n\n"),
		PrintedCase("say 5.chop; say \"abc\".chop(0); say \"\".chop(3); say \"ab\".chop(2).chars", "\nabc\n\n0\n"),
		// The code points are counted after normalization.
		PrintedCase("say \"\\x[0043,0323]\".codes; say \"foo\\r\\nbar\".codes; say \"abc\".codes", "2\n8\n3\n"),
		PrintedCase("say \"a\\x[0301]\".codes; say \"a\\x[0301]\".chars; say \"\\c[WINKING FACE]\".codes", "1\n1\n1\n"),
	]

	@Test("chop cuts characters off the end, and codes counts code points", arguments: TypesStageProgramTests.stringCases)
	func strings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let infinityCases: [PrintedCase] = [
		PrintedCase("my $f = Inf.Int; say $f.WHAT; say $f.exception.^name; say $f.exception.target; say $f.exception.source; $f.handled", "(Failure)\nX::Numeric::CannotConvert\n(Int)\nInf\n"),
		PrintedCase("my $f = NaN.Int; say $f.WHAT; say $f.exception.source; $f.handled", "(Failure)\nNaN\n"),
		PrintedCase("my $f = (-Inf).Int; say $f.exception.source; $f.handled", "-Inf\n"),
		PrintedCase("say (10**20).Int; say Inf.Int.WHAT; say (-Inf).Int.WHAT; say NaN.Int.exception.target", "100000000000000000000\n(Failure)\n(Failure)\n(Int)\n"),
	]

	@Test("the integer of an infinity or a NaN is a failure, not an error", arguments: TypesStageProgramTests.infinityCases)
	func infinities(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let literalTypeCases: [PrintedCase] = [
		PrintedCase("try EVAL 'my Int $x = Inf'; say $!.^name; say $!.vartype; say $!.value", "X::Syntax::Number::LiteralType\n(Int)\nInf\n"),
		PrintedCase("try EVAL 'my Int $x = NaN'; say $!.^name; say $!.value", "X::Syntax::Number::LiteralType\nNaN\n"),
		PrintedCase("try EVAL 'my Int $x = 1.5'; say $!.^name; say $!.value", "X::Syntax::Number::LiteralType\n1.5\n"),
	]

	@Test("a literal that cannot be of the declared type is told with the type and the value", arguments: TypesStageProgramTests.literalTypeCases)
	func literalType(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let numCases: [PrintedCase] = [
		PrintedCase("my Num $v; ++$v; say $v; my Num $w; $w--; say $w; my Num $z; $z--; say $z.raku", "1\n-1\n-1e0\n"),
		PrintedCase("my Num $w; say $w++; say $w", "0\n1\n"),
		PrintedCase("try Num.new(class {}); say $!.^name", "X::Method::NotFound\n"),
		PrintedCase("say ceiling(my num $ = 4.2e0).raku", "5e0\n"),
		PrintedCase("say (5e0 ** -1e20).WHAT; say (5e0 ** -1e20).exception.^name", "(Failure)\nX::Numeric::Underflow\n"),
		PrintedCase("say Num.new(3).raku; say Num.new(\"4.5\").raku; say Num.new.raku", "3e0\n4.5e0\n0e0\n"),
	]

	@Test("Num of the library: steps on a type object, new, ceiling of a native and an underflow", arguments: TypesStageProgramTests.numCases)
	func nums(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let hashCases: [PrintedCase] = [
		PrintedCase("my %h = bag <a b b>; say %h.sort", "(a => 1 b => 2)\n"),
		PrintedCase("my $b = bag <a b b>; my %h = $b; say %h.sort", "(a => 1 b => 2)\n"),
		PrintedCase("my %h = (bag(<a>), 5); say %h", "{a => 5}\n"),
		PrintedCase("my %x = a => 1; say %x.flat.raku; say flat(%x).raku; say (<p q>, %x).flat.raku", "(:a(1),).Seq\n(:a(1),).Seq\n(\"p\", \"q\", :a(1)).Seq\n"),
		PrintedCase("say 5.item.VAR.^name; class C {}; say C.new.item.VAR.^name; say Int.item.VAR.^name", "Scalar\nScalar\nScalar\n"),
		PrintedCase("my $p = :3a; say $p.ACCEPTS(<a a a z>.Bag); say (:a ~~ <a z>.Set)", "True\nFalse\n"),
		PrintedCase("constant %c = bag(<a a b>); say %c.WHAT; say %c<a>", "(Bag)\n2\n"),
	]

	@Test("an object that holds pairs is a hash when it is assigned to one, flattened and kept as it is", arguments: TypesStageProgramTests.hashCases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let bindingCases: [PrintedCase] = [
		PrintedCase("my Int %h := Hash[Int,Any].new; say 1", "1\n"),
		PrintedCase("my Int %h; say %h.WHAT; my Int @a; say @a.WHAT", "(Hash[Int])\n(Array[Int])\n"),
		PrintedCase("try { my Int %h := {}; }; say $!.^name; say $!.message.lines[0]", "X::TypeCheck::Binding\nType check failed in binding; expected Associative[Int] but got Hash. You have to pass an explicitly\n"),
		PrintedCase("try { my Int @a := [1]; }; say $!.^name", "X::TypeCheck::Binding\n"),
		PrintedCase("my Int %h := Hash[Int].new; say %h.elems", "0\n"),
	]

	@Test("a typed hash or array bound to a container needs a container of that type", arguments: TypesStageProgramTests.bindingCases)
	func bindings(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let symbolCases: [PrintedCase] = [
		PrintedCase("sub term:<zz> { 3 }; say zz", "3\n"),
		PrintedCase("my \\term:<e²ˣ> = 5; say e²ˣ; say (e²ˣ-1)/(e²ˣ+1)", "5\n0.666667\n"),
		PrintedCase("say &infix:<<(&)>>(set(1,2), set(2)); say &infix:«+»(1,2); say infix:<<+>>(1, 2)", "Set(2)\n3\n3\n"),
	]

	@Test("a term or an operator named by a symbol is found by the whole symbol", arguments: TypesStageProgramTests.symbolCases)
	func symbols(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("a term in a loop is the value of its own pass and a closure keeps the value it saw")
	func termInLoop() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			my @seen;
			my @subs;
			for 1..3 -> $n {
				my \\term:<tm> = $n * 10;
				@seen.push(tm);
				@subs.push({ tm + 1 });
			}
			(|@seen, |@subs.map({ $_() })).join(',')
			""")
		#expect(value.string == "10,20,30,11,21,31")
	}

	@Test("an unknown qualified name in the middle of a conditional gobbles the second part")
	func gobbledConditional() throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "say 1 ?? Nope::Real !! 2")
		#expect(error.typeName == "X::Syntax::ConditionalOperator::SecondPartGobbled", "\(error.typeName)")
	}

	@Test("the exception class for a complex number that is not real is there")
	func numericRealClass() throws {
		try expectStageOutput(PrintedCase("say X::Numeric::Real ~~ X::Numeric::CannotConvert; say X::Numeric::Real.^name", "True\nX::Numeric::Real\n"))
		try expectStageOutput(PrintedCase("say (1 ?? X::Numeric::Real !! 2).^name", "X::Numeric::Real\n"))
	}
}

@Suite("Programs: a subscript of several dimensions")
struct MultiDimensionSubscriptProgramTests {
	static let setUp = "my @a = [1, 2], [3, 4]; "

	static let readCases: [PrintedCase] = [
		PrintedCase(setUp + "say @a[1;0]; say @a[0;1]; my $i = 1; say @a[$i;$i-1]; say @a[1;]", "3\n2\n3\n[3 4]\n"),
		PrintedCase(setUp + "say @a[0,1;1]; say @a[*;0]; say @a[0..1;1]; say @a[1;*-1]", "(2 4)\n(1 3)\n(2 4)\n(4)\n"),
		PrintedCase("my @b = [1, 2], [3, 4]; say @b[5;0].raku; say @b[0,5;0].raku", "Any\n(1, Any)\n"),
		PrintedCase("my @m = [[1, 2], [3, 4]]; say @m[0;1;0]; say @m[0;*;0]", "2\n(1 2)\n"),
		PrintedCase("my @f; say @f[0,1;1].raku; say @f.elems", "(Any, Any)\n0\n"),
		PrintedCase("my $m = [[1, 2], [3, 4]]; say $m[1;0]; say $m.[1;1]", "3\n4\n"),
		PrintedCase(setUp + "say \"@a[1;0]\"", "3\n"),
	]

	@Test("dimensions are read like subscripts one inside the other, or picked one by one", arguments: MultiDimensionSubscriptProgramTests.readCases)
	func reading(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let writeCases: [PrintedCase] = [
		PrintedCase("my @a; @a[0;1] = 5; @a[2;1;0] = 7; say @a.raku", "[[Any, 5], Any, [Any, [7]]]\n"),
		PrintedCase("my @b = [1, 2], [3, 4]; @b[1;0]++; say @b.raku; my $x := @b[1;1]; $x = 9; say @b.raku", "[[1, 2], [4, 4]]\n[[1, 2], [4, 9]]\n"),
		PrintedCase("my @b = [1, 2], [3, 4]; @b[0,1;1] = 'p'; say @b.raku", "[[1, \"p\"], [3, Any]]\n"),
		PrintedCase("my @b = [1, 2], [3, 4]; sub f { 1 }; @b[f();0] = 'w'; say @b.raku", "[[1, 2], [\"w\", 4]]\n"),
		// The surplus of the list is dropped.
		PrintedCase("my @m = [[1, 2], [3, 4]], [[5, 6], [7, 8]]; @m[0;*;1] = <a b c d>; say @m.raku", "[[[1, \"a\"], [3, \"b\"]], [[5, 6], [7, 8]]]\n"),
	]

	@Test("an assignment to dimensions reaches the elements, also those that picked several or came from a call", arguments: MultiDimensionSubscriptProgramTests.writeCases)
	func writing(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}

@Suite("Programs: the trait is DEPRECATED")
struct DeprecatedTraitProgramTests {
	static let reportCases: [PrintedCase] = [
		PrintedCase("sub a is DEPRECATED { 1 }; say a(); say &a ~~ Callable", "1\nTrue\n"),
		PrintedCase("sub a is DEPRECATED { 1 }; a(); say Deprecation.report.lines[4]", "Please use something else instead.\n"),
		PrintedCase("sub a is DEPRECATED(\"'fnorkle'\") { 1 }; a(); my @l = Deprecation.report.lines; say @l[0]; say @l[2]; say @l[4]; say @l[5].chars; say @l[1].chars", "Saw 1 occurrence of deprecated code.\nSub a (from GLOBAL) seen at:\nPlease use 'fnorkle' instead.\n80\n80\n"),
		// Two calls from one place are one occurrence; the report is given once.
		PrintedCase("sub a is DEPRECATED(\"'x'\") { 1 }; a(); a(); my @l = Deprecation.report.lines; say @l[0]; say @l.elems", "Saw 1 occurrence of deprecated code.\n6\n"),
		PrintedCase("sub a is DEPRECATED(\"'x'\") { 1 }; a(); my $r = Deprecation.report; say $r.WHAT; say Deprecation.report.WHAT", "(Str)\nNil\n"),
		PrintedCase("sub a is DEPRECATED(\"'x'\") { 1 }; sub b is DEPRECATED(\"'y'\") { 2 }; a(); b(); my @l = Deprecation.report.lines; say @l[0]; say @l.elems", "Saw 2 occurrences of deprecated code.\n10\n"),
		// A method and an attribute accessor are told as methods of their class.
		PrintedCase("class C { method foo is DEPRECATED(\"'bar'\") { 42 } }; say C.new.foo; my @l = Deprecation.report.lines; say @l[2]; say @l[4]", "42\nMethod foo (from C) seen at:\nPlease use 'bar' instead.\n"),
		PrintedCase("class C { has $.foo is DEPRECATED('bar'); }; my $c = C.new(foo => 3); $c.foo; my @l = Deprecation.report.lines; say @l[2]; say @l[4]", "Method foo (from C) seen at:\nPlease use bar instead.\n"),
		// An argument that is an expression is worked out once, when the program is read.
		PrintedCase("sub a() is DEPRECATED((sub { \"a\" })()) { 5 }; say a(); say Deprecation.report.lines[4]", "5\nPlease use a instead.\n"),
		PrintedCase("sub a() is DEPRECATED('x') is hidden-from-backtrace { 42 }; say a()", "42\n"),
		PrintedCase("sub a is DEPRECATED { 1 }; say a(); say a()", "1\n1\n"),
	]

	@Test("a call of a deprecated routine is noted and the report names the routine and what to use", arguments: DeprecatedTraitProgramTests.reportCases)
	func reports(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("at the end of the program the report and the request to contact the author go to the error output")
	func endReport() throws {
		let host = try CollectedInterpreter()
		_ = try host.evaluate("sub a is DEPRECATED('b') { 1 }; say a()")
		#expect(host.output.text == "1\n")
		let text = host.errors.text
		#expect(text.contains("Saw 1 occurrence of deprecated code."), "\(text.debugDescription)")
		#expect(text.contains("Sub a (from GLOBAL) seen at:"), "\(text.debugDescription)")
		#expect(text.contains("Please use b instead."), "\(text.debugDescription)")
		#expect(text.contains("Please contact the author to have these occurrences of deprecated code\nadapted, so that this message will disappear!"), "\(text.debugDescription)")
	}

	@Test("a program that calls nothing deprecated prints no report")
	func noReport() throws {
		let host = try CollectedInterpreter()
		_ = try host.evaluate("sub a is DEPRECATED { 1 }; say 2")
		#expect(host.errors.text.isEmpty, "\(host.errors.text.debugDescription)")
	}
}
