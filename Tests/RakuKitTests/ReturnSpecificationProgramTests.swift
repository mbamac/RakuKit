// What a signature says after `-->`: a constant, `Nil`, a type, a coercion, a
// subset, a smiley, a variable, arrows, and `return` with a value where the
// constant is already given. Also the `parameters` pragma.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: a constant as the return value")
struct ReturnSpecificationConstantProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(--> 5) { 3 }; say f()"#, "5\n"),
		PrintedCase(#"sub f(--> 5) { return }; say f()"#, "5\n"),
		PrintedCase(#"sub f(--> 5) { return if True; 3 }; say f()"#, "5\n"),
		PrintedCase(#"sub f(--> "x") { }; say f().raku"#, "\"x\"\n"),
		PrintedCase(#"sub f(--> 1.5) { }; say f().raku"#, "1.5\n"),
		PrintedCase(#"sub f(--> 1e3) { }; say f().raku"#, "1000e0\n"),
		PrintedCase(#"sub f(--> ½) { }; say f().raku"#, "0.5\n"),
		PrintedCase(#"sub f(--> <1+2i>) { }; say f().raku"#, "<1+2i>\n"),
		PrintedCase(#"sub f(--> True) { }; say f().raku"#, "Bool::True\n"),
		PrintedCase(#"sub f(--> pi) { }; say f().raku"#, "3.141592653589793e0\n"),
		PrintedCase(#"sub f(--> Inf) { }; say f(); sub g(--> NaN) { }; say g()"#, "Inf\nNaN\n"),
		PrintedCase(#"sub f(--> Empty) { 3 }; say f().raku"#, "Empty\n"),
		PrintedCase(#"constant K = 7; sub f(--> K) { 3 }; say f()"#, "7\n"),
		PrintedCase(#"constant K = (1, 2); sub f(--> K) { 3 }; say f().raku"#, "(1, 2)\n"),
		PrintedCase(#"class C { method m(--> 5) { 3 } }; say C.m"#, "5\n"),
		PrintedCase(#"multi m(--> 5) { }; multi m(Int $a --> 6) { }; say m(), " ", m(1)"#, "5 6\n"),
	]

	@Test("the constant is the value of the call", arguments: ReturnSpecificationConstantProgramTests.cases)
	func constant(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sinkCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> 5) { print "last " }; say f()"#, "last 5\n"),
		PrintedCase(#"sub f(--> 5) { (1..3).map({ print "m$_ "; $_ }) }; say f()"#, "m1 m2 m3 5\n"),
		PrintedCase(#"sub f(--> 5) { gather { print "g "; take 1 } }; say f()"#, "g 5\n"),
		PrintedCase(#"class S { method sink { print "sunk " } }; sub f(--> 5) { S.new }; say f()"#, "sunk 5\n"),
		PrintedCase(#"sub f(--> 5) { LEAVE print "leave "; 3 }; say f()"#, "leave 5\n"),
		PrintedCase(#"sub f(--> 5) { my $r = Failure.new("x"); $r }; say f()"#, "5\n"),
	]

	@Test("the body runs to its end and its last statement is sunk", arguments: ReturnSpecificationConstantProgramTests.sinkCases)
	func sink(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let sunkFailureCases: [RaisedCase] = [
		RaisedCase(#"sub f(--> 5) { Failure.new("x") }; f()"#, "X::AdHoc", "x"),
		RaisedCase(#"sub f(--> 5) { die "x" }; f()"#, "X::AdHoc", "x"),
	]

	@Test("an unused Failure as the last statement throws", arguments: ReturnSpecificationConstantProgramTests.sunkFailureCases)
	func sunkFailure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let escapeCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> 5) { fail "x" }; my $r = f(); say $r.defined; say $r.exception.message"#, "False\nx\n"),
		PrintedCase(#"sub f(--> 5) { &return(3) }; say f()"#, "3\n"),
		PrintedCase(#"sub f(--> 5) { my &g = -> { return 3 }; g() }; say f()"#, "3\n"),
		PrintedCase(#"sub f(--> 5) { EVAL 'return 3' }; say f()"#, "3\n"),
		PrintedCase(#"sub f(--> 5) { sub g { return 3 }; g() }; say f()"#, "5\n"),
		PrintedCase(#"sub f(--> 5) { CATCH { default { print "caught " } }; die "x" }; say f().raku"#, "caught Nil\n"),
	]

	@Test("fail and a return from elsewhere get past the constant", arguments: ReturnSpecificationConstantProgramTests.escapeCases)
	func escape(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nilCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> Nil) { 7 }; say f().raku"#, "Nil\n"),
		PrintedCase(#"sub f(--> Nil) { return if 1; 7 }; say f().raku"#, "Nil\n"),
		PrintedCase(#"sub f(--> Nil) { 7 }; my $x = f(); say $x.raku"#, "Any\n"),
		PrintedCase(#"sub f() returns Nil { 3 }; say f().raku"#, "Nil\n"),
	]

	@Test("Nil as the constant throws the value of the body away", arguments: ReturnSpecificationConstantProgramTests.nilCases)
	func nilConstant(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static let noArguments5 = "No return arguments allowed when return value 5 is already specified in the signature"

	static let returnValueCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(--> 5) { return 3 }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> 5) { return 5 }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> 5) { return Nil }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> 5) { return () }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> 5) { return |() }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> 5) { return 3 if True; 4 }"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; (-> --> 5 { return 3 })"#, "X::Comp::AdHoc", noArguments5),
		RaisedCase(#"say 'x'; sub f(--> "x") { return 1 }"#, "X::Comp::AdHoc", "No return arguments allowed when return value \"x\" is already specified in the signature"),
		RaisedCase(#"say 'x'; sub f(--> Nil) { return 1 }"#, "X::Comp::AdHoc", "No return arguments allowed when return value Nil is already specified in the signature"),
	]

	@Test("return with a value beside a constant does not compile", arguments: ReturnSpecificationConstantProgramTests.returnValueCases)
	func returnWithValue(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	private static let malformed = "Malformed return value"
	private static let onlyAtEnd = "Malformed return value (return constraints only allowed at the end of the signature)"

	static let malformedCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(--> -3) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> <42>) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> <a b>) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> (1,2)) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> [1,2]) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f($a --> ) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> Int --> Str) { }"#, "X::Syntax::Malformed", malformed),
		RaisedCase(#"say 'x'; sub f(--> 1+2) { }"#, "X::Syntax::Malformed", onlyAtEnd),
		RaisedCase(#"say 'x'; sub f(--> Int, $a) { }"#, "X::Syntax::Malformed", onlyAtEnd),
		RaisedCase(#"say 'x'; sub f($a --> Int $b) { }"#, "X::Syntax::Malformed", onlyAtEnd),
		RaisedCase(#"say 'x'; sub f() returns 5 { }"#, "X::Syntax::Malformed", "Malformed trait"),
		RaisedCase(#"say 'x'; sub f(--> c) { }"#, "X::Undeclared", "Type 'c' is not declared"),
	]

	@Test("what cannot stand after the arrow", arguments: ReturnSpecificationConstantProgramTests.malformedCases)
	func malformedValue(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let variableCases: [PrintedCase] = [
		PrintedCase(#"my sub f(--> $result) { $result = 7; 8 }; say f()"#, "7\n"),
		PrintedCase(#"my $result = 9; my sub f(--> $result) { $result = 8; 19 }; say f(); say $result"#, "8\n9\n"),
	]

	@Test("a variable after the arrow is declared and its value is returned", arguments: ReturnSpecificationConstantProgramTests.variableCases)
	func variable(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a type as the return value")
struct ReturnSpecificationTypeProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"sub f(--> Int) { my $x = 5; $x }; say f()"#, "5\n"),
		PrintedCase(#"sub f(--> Int:D) { }; say f().raku"#, "Nil\n"),
		PrintedCase(#"sub f(--> Int) { return }; say f().raku"#, "Nil\n"),
		PrintedCase(#"sub f(--> Int:D) { fail "x" }; say f().defined"#, "False\n"),
		PrintedCase(#"sub f(--> Int:U) { Int }; say f().raku"#, "Int\n"),
		PrintedCase(#"sub f(--> List) { return 1, 2 }; say f().raku"#, "(1, 2)\n"),
		PrintedCase(#"sub f(--> Junction) { 1|2 }; say f().raku"#, "any(1, 2)\n"),
		PrintedCase(#"sub f(--> Array[Int]) { Array[Int].new(1, 2) }; say f().raku"#, "Array[Int].new(1, 2)\n"),
		PrintedCase(#"sub f(--> int) { 5 }; say f(); sub g(--> str) { 'x' }; say g()"#, "5\nx\n"),
		PrintedCase(#"say (-> $a --> Int { $a })(4)"#, "4\n"),
		PrintedCase(#"for 1, 2 -> $a --> Int { say $a }"#, "1\n2\n"),
	]

	@Test("a value of the type, Nil and a Failure pass", arguments: ReturnSpecificationTypeProgramTests.cases)
	func accepted(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(--> Int) { 'x' }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"x\")"),
		RaisedCase(#"sub f(--> Int) { return 'x' }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"x\")"),
		RaisedCase(#"sub f(--> Int:D) { Int }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int:D but got Int (Int)"),
		RaisedCase(#"sub f(--> Int:U) { 5 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int:U but got Int (5)"),
		RaisedCase(#"sub f(--> Str) { () }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got List (())"),
		RaisedCase(#"sub f(--> Str) { Empty }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got Slip (Empty)"),
		RaisedCase(#"sub f(--> Num) { 1 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Num but got Int (1)"),
		RaisedCase(#"sub f(--> Int) { 1|2 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Junction (any(1, 2))"),
		RaisedCase(#"sub f(--> Array[Int]) { [1,2] }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Array[Int] but got Array ([1, 2]). You have to pass an\nexplicitly typed array, not one that just might happen to contain\nelements of the correct type."),
		RaisedCase(#"sub f(--> int) { 'x' }; f()"#, "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RaisedCase(#"class C { method m(--> Int) { 'x' } }; C.m"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"x\")"),
		RaisedCase(#"(-> $a --> Int { $a })('x')"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int but got Str (\"x\")"),
		RaisedCase(#"say (1, 2).map(-> $a --> Str { $a }).eager"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got Int (1)"),
		RaisedCase(#"my @r = do for 1, 2 -> $a --> Str { $a }"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got Int (1)"),
		RaisedCase(#"if 1 -> $a --> Str { $a }"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got Int (1)"),
		RaisedCase(#"say do given 1 -> $a --> Str { $a }"#, "X::TypeCheck::Return", "Type check failed for return value; expected Str but got Int (1)"),
	]

	@Test("a value of another type is refused", arguments: ReturnSpecificationTypeProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let traitCases: [PrintedCase] = [
		PrintedCase(#"sub f($a) returns Int { $a }; say &f.returns.raku"#, "Int\n"),
		PrintedCase(#"sub f($a) of Int { $a }; say &f.returns.raku"#, "Int\n"),
		PrintedCase(#"my Int sub f($a) { $a }; say &f.returns.raku"#, "Int\n"),
	]

	@Test("returns, of and a leading type say the same as the arrow", arguments: ReturnSpecificationTypeProgramTests.traitCases)
	func traits(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let declarationCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; sub f(--> Int) returns Str { }"#, "X::Redeclaration", "Redeclaration of return type for 'f' (previous return type was Int)."),
		RaisedCase(#"say 'x'; my Int sub f(--> Str) { }"#, "X::Redeclaration", "Redeclaration of return type for 'f' (previous return type was Int)."),
		RaisedCase(#"say 'x'; sub f(--> Foo) { }"#, "X::Undeclared", "Type 'Foo' is not declared"),
		RaisedCase(#"say 'x'; sub f(--> Int:foo) { }"#, "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("a return type that cannot be declared", arguments: ReturnSpecificationTypeProgramTests.declarationCases)
	func declaration(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let subsetCases: [PrintedCase] = [
		PrintedCase(#"subset P of Int where * > 0; sub f(--> P) { 3 }; say f()"#, "3\n"),
		PrintedCase(#"subset P of Int where * > 0; sub f(--> P) { Nil }; say f().raku"#, "Nil\n"),
		PrintedCase(#"subset P of Int where * > 0; sub f(--> P) { fail "x" }; say f().defined"#, "False\n"),
		PrintedCase(#"subset P of Int where * > 0; sub f(--> P) { P }; say f().raku"#, "P\n"),
	]

	@Test("a subset lets through what meets its condition", arguments: ReturnSpecificationTypeProgramTests.subsetCases)
	func subset(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let subsetRefusedCases: [RaisedCase] = [
		RaisedCase(#"subset P of Int where * > 0; sub f(--> P) { -3 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected P but got Int (-3)"),
		RaisedCase(#"subset P of Int where * > 0; sub f(--> P:D) { Int }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected P:D but got Int (Int)"),
		RaisedCase(#"sub f(--> UInt) { -1 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected UInt but got Int (-1)"),
		RaisedCase(#"subset P where * eq 'a'; sub f(--> P) { 'b' }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected P but got Str (\"b\")"),
		RaisedCase(#"subset P of Int where { die "boom" }; sub f(--> P) { 1 }; f()"#, "X::AdHoc", "boom"),
	]

	@Test("a subset asks its condition about the value", arguments: ReturnSpecificationTypeProgramTests.subsetRefusedCases)
	func subsetRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let coercionCases: [PrintedCase] = [
		PrintedCase(#"sub f(--> Int()) { '5' }; say f().raku"#, "5\n"),
		PrintedCase(#"sub f(--> Int()) { return '5' }; say f().raku"#, "5\n"),
		PrintedCase(#"sub f(--> Int()) { 'x' }; say f().defined"#, "False\n"),
		PrintedCase(#"sub f(--> Int()) { Nil }; say f().raku"#, "Nil\n"),
		PrintedCase(#"sub f(--> Int(Str)) { '5' }; say f().raku; sub g(--> Int(Str)) { 5 }; say g().raku"#, "5\n5\n"),
		PrintedCase(#"sub f(--> Str()) { 5 }; say f().raku"#, "\"5\"\n"),
		PrintedCase(#"class C { has $.v; method COERCE($v) { self.new(:$v) } }; sub f(--> C()) { 5 }; say f().v"#, "5\n"),
		PrintedCase(#"class C { method Int { 42 } }; sub f(--> Int()) { C.new }; say f()"#, "42\n"),
		PrintedCase(#"say (-> $a --> Int() { $a })('5').raku"#, "5\n"),
	]

	@Test("a coercion type converts the result", arguments: ReturnSpecificationTypeProgramTests.coercionCases)
	func coercion(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let coercionRefusedCases: [RaisedCase] = [
		RaisedCase(#"sub f(--> Int(Str)) { 5.5 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int(Str) but got Rat (5.5)"),
		RaisedCase(#"sub f(--> Int()) { Str }; f()"#, "X::AdHoc", "Cannot create an Int from a 'Str' type object"),
		RaisedCase(#"subset P of Int where * > 0; sub f(--> P()) { '-5' }; f()"#, "X::Coerce::Impossible", "Impossible coercion from 'Str' into 'P': method Int returned an instance of Int"),
		RaisedCase(#"class C { }; sub f(--> C()) { 5 }; f()"#, "X::Coerce::Impossible", "Impossible coercion from 'Int' into 'C': no acceptable coercion method found"),
	]

	@Test("a coercion type that cannot convert the result", arguments: ReturnSpecificationTypeProgramTests.coercionRefusedCases)
	func coercionRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}

@Suite("Programs: the parameters pragma")
struct ReturnSpecificationPragmaProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"use parameters :_; sub f(Int $a) { $a }; say f(Int).raku; say f(42)"#, "Int\n42\n"),
		PrintedCase(#"use parameters :U; sub f(Int $a) { $a }; say f(Int).raku"#, "Int\n"),
		PrintedCase(#"use parameters :D; sub f(Int $a) { $a }; say f(42)"#, "42\n"),
		PrintedCase(#"use parameters :D; sub f($a --> Int) { $a }; say f(42)"#, "42\n"),
		PrintedCase(#"use parameters :D; sub f(Int:U $a) { $a }; say f(Int).raku"#, "Int\n"),
		PrintedCase(#"use parameters :D; sub f($a) { $a }; say f(Int).raku"#, "Int\n"),
		PrintedCase(#"use parameters :D; my Int $v; say $v.raku"#, "Int\n"),
		PrintedCase(#"{ use parameters :D; sub g(Int $a) { } }; sub f(Int $a) { $a }; say f(Int).raku"#, "Int\n"),
		PrintedCase(#"use parameters :D; use parameters :_; sub f(Int $a) { $a }; say f(Int).raku"#, "Int\n"),
		PrintedCase(#"use parameters :D; EVAL 'sub f(Int $a) { $a }; say f(Int).raku'"#, "Int\n"),
	]

	@Test("the pragma changes only parameters and return types in its scope that have a written type", arguments: ReturnSpecificationPragmaProgramTests.cases)
	func scope(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	private static let notObject = "Parameter '$a' of routine 'f' must be an object instance of type 'Int',\nnot a type object of type 'Int'. Did you forget a '.new'?"

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"use parameters :D; sub f(Int $a) { }; my &g = &f; g(Int)"#, "X::Parameter::InvalidConcreteness", notObject),
		RaisedCase(#"use parameters :D; { sub f(Int $a) { }; my &g = &f; g(Int) }"#, "X::Parameter::InvalidConcreteness", notObject),
		RaisedCase(#"use parameters :U; sub f(Int $a) { }; my &g = &f; g(42)"#, "X::Parameter::InvalidConcreteness", "Parameter '$a' of routine 'f' must be a type object of type 'Int', not\nan object instance of type 'Int'. Did you forget a 'multi'?"),
		RaisedCase(#"use parameters :D; sub f(--> Int) { Int }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int:D but got Int (Int)"),
		RaisedCase(#"use parameters :U; sub f(--> Int) { 42 }; f()"#, "X::TypeCheck::Return", "Type check failed for return value; expected Int:U but got Int (42)"),
	]

	@Test("the pragma refuses a value of the other definedness", arguments: ReturnSpecificationPragmaProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let wrongCases: [RaisedCase] = [
		RaisedCase(#"say 'x'; use parameters;"#, "X::Pragma::MustOneOf", "'parameters' pragma expects one parameter out of :D, :U or :_."),
		RaisedCase(#"say 'x'; no parameters;"#, "X::Pragma::CannotWhat", "'no parameters' is not an option."),
		RaisedCase(#"say 'x'; use parameters "bar";"#, "X::Pragma::UnknownArg", "Unknown argument '\"bar\"' specified with the 'parameters' pragma."),
		RaisedCase(#"say 'x'; use parameters :U, :D;"#, "X::Pragma::OnlyOne", "The 'parameters' pragma only takes one argument."),
		RaisedCase(#"say 'x'; use parameters :foo;"#, "X::InvalidTypeSmiley", "Invalid type smiley ':foo' used, only ':D', ':U' and ':_' are allowed"),
		RaisedCase(#"say 'x'; use parameters :!D;"#, "X::InvalidTypeSmiley", "Invalid type smiley ':D' used, only ':D', ':U' and ':_' are allowed"),
	]

	@Test("a wrong use of the pragma does not compile", arguments: ReturnSpecificationPragmaProgramTests.wrongCases)
	func wrong(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
