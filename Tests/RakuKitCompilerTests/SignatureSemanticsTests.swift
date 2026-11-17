// What compiled signatures do: optional and default parameters, parameters
// passed by name, parameters that collect the rest, arguments that are
// flattened, copies of parameters, blocks with a signature, `return` from a
// block nested in a routine, dynamic variables, variables of packages,
// variables of native types and elements that are bound. Everything that
// allocates runs in both heap modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/signatures.programs`, `arrows.programs`,
// `variables.programs` and `elements.programs`, and each row below is one of
// their programs or a variation of one with the value of its last statement
// in place of the output.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

// MARK: Optional and default parameters

@Suite("Compiled programs: optional and default parameters")
struct OptionalParameterSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f($x?) { $x.defined }; f()", false),
		ValueCase("sub f($x?) { $x.defined }; f(1)", true),
		ValueCase("sub f($x?) { $x.WHAT }; f()", .type("Any")),
		ValueCase("sub f(Int $x?) { $x.WHAT }; f()", .type("Int")),
		ValueCase("sub f(Str $x?) { $x.WHAT }; f()", .type("Str")),
		ValueCase("sub f(@a?) { @a }; f()", .array([])),
		ValueCase("sub f(@a?) { @a }; f([1, 2])", .array([1, 2])),
		ValueCase("sub f($x, $y?) { $y.defined ?? $x + $y !! $x }; f(1)", 1),
		ValueCase("sub f($x, $y?) { $y.defined ?? $x + $y !! $x }; f(1, 2)", 3),
		ValueCase("sub f($x = 1, $y?) { $x }; f()", 1),
		ValueCase("sub f($x? is copy) { $x = 5; $x }; f()", 5),
		// A block that is a value has the type Mu for what it left out.
		ValueCase("my $b = -> $x? { $x.WHAT }; $b()", .type("Mu")),
		ValueCase("my $b = -> Int $x? { $x.WHAT }; $b()", .type("Int")),
		// A default value is worked out at every call that needs it.
		ValueCase("my $n = 0; sub f($x = ++$n) { $x }; f(); f(); f(10); f()", 3),
		ValueCase("my $n = 0; sub f($x = ++$n) { $x }; f(); f(10); $n", 1),
		ValueCase("sub f($x, $y = $x * 2) { $y }; f(3)", 6),
		ValueCase("sub f($x, $y = $x * 2) { $y }; f(3, 5)", 5),
		ValueCase("sub f($x = 1, $y = $x + 1, $z = $y + 1) { $z }; f()", 3),
		ValueCase("sub f($x = 1, $y = $x + 1, $z = $y + 1) { $z }; f(5)", 7),
		ValueCase("my $z = 8; sub f($x = $z) { $x }; $z = 9; f()", 9),
		// An argument that is not defined is still an argument.
		ValueCase("sub f($x = 5) { $x.defined }; f(Any)", false),
		ValueCase("sub f($x = 5) { $x }; f(Nil)", .nilValue),
		ValueCase("sub f($x = 5) { $x }; f(0)", 0),
		ValueCase("sub f($x = 5) { $x.WHAT }; my $u; f($u)", .type("Any")),
		ValueCase("sub f($x is copy = 5) { $x = 6; $x }; f()", 6),
		ValueCase("sub f(:$y = 5) { $y }; f()", 5),
		ValueCase("sub f(:$y = 5) { $y }; f(:y(0))", 0),
		ValueCase("sub f(:$y = 1, :$z = $y + 1) { $z }; f(:y(5))", 6),
		ValueCase("sub f(@a = (1, 2)) { @a }; f()", .list([1, 2])),
	]

	@Test("a parameter that is left out takes its default, or the type object of its type", arguments: HeapMode.allCases, OptionalParameterSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f($x?) { $x = 5 }; my $v = 1; f($v)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub f($x = 5) { $x = 6 }; f()", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub f($x = die 'boom') { $x }; f()", "X::AdHoc", "boom"),
	]

	@Test("a parameter with a default is read-only unless it is a copy, and a default that fails fails the call", arguments: HeapMode.allCases, OptionalParameterSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("a default value that fails runs only when the argument is missing", arguments: HeapMode.allCases)
	func defaultThatFails(_ mode: HeapMode) throws {
		let run = try runProgram("sub f($x = die 'boom') { $x }; f(1)", mode)
		#expect(run.value == 1, "\(run.summary)")
	}

	static let compileErrors: [(String, String, String)] = [
		("sub f($x?, $y) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $y after optional parameters"),
		("sub f($x = 1, $y) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $y after optional parameters"),
		("sub f(*@a, $x) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $x after variadic parameters"),
		("sub f($a, :$y, $b) { }", "X::Parameter::WrongOrder", "Cannot put required parameter $b after named parameters"),
	]

	@Test("a parameter in the wrong place is an error found when compiling, and nothing runs", arguments: OptionalParameterSemanticsTests.compileErrors)
	func wrongOrder(_ source: String, _ typeName: String, _ message: String) throws {
		let run = try runProgram("say 'first'; " + source)
		let failure = try #require(run.failure, "\(source): \(run.summary)")
		#expect(failure.primary.typeName == typeName)
		#expect(failure.primary.message == message)
		#expect(run.says.isEmpty)
	}
}

// MARK: Named parameters

@Suite("Compiled programs: parameters passed by name")
struct NamedParameterSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f(:$y) { $y }; f()", .type("Any")),
		ValueCase("sub f(:$y) { $y }; f(:y(1))", 1),
		ValueCase("sub f(:$y) { $y }; f(y => 2)", 2),
		ValueCase("sub f(:$y) { $y }; f(:y)", true),
		ValueCase("sub f(:$y) { $y }; f(:!y)", false),
		ValueCase("sub f(:$y) { $y }; my $y = 7; f(:$y)", 7),
		ValueCase("sub f(:$y) { $y.defined }; f(:y(Any))", false),
		ValueCase("sub f(:y($z)) { $z }; f(:y(3))", 3),
		ValueCase("sub f(:y(:$z)) { $z }; f(:y(1))", 1),
		ValueCase("sub f(:y(:$z)) { $z }; f(:z(2))", 2),
		ValueCase("sub f(Int :$y) { $y.WHAT }; f()", .type("Int")),
		ValueCase("sub f(:$y!) { $y }; f(:y(1))", 1),
		ValueCase("sub f(:$y!) { $y.defined }; f(:y(Any))", false),
		ValueCase("sub f(:$y is copy) { $y = 3; $y }; f(:y(1))", 3),
		// Order among the arguments is free, and positional ones may come between.
		ValueCase("sub f($x, :$y) { $x * 10 + $y }; f(1, :y(2))", 12),
		ValueCase("sub f($x, :$y) { $x * 10 + $y }; f(:y(2), 1)", 12),
		ValueCase("sub f($x, :$y, :$z) { $x * 100 + $y * 10 + $z }; f(:z(2), 3, :y(1))", 312),
		// The last of two arguments with one name wins.
		ValueCase("sub f(:$y) { $y }; f(:y(1), :y(2))", 2),
		ValueCase("sub f(:$y) { $y }; f(:y(1), y => 2, :y(3))", 3),
		ValueCase("sub f(:$y) { $y }; my %h = y => 9; f(|%h)", 9),
		ValueCase("sub f(:$y) { $y }; my %h = y => 9; f(:y(1), |%h)", 9),
		ValueCase("sub f(:$y) { $y }; my %h = y => 9; f(|%h, :y(1))", 1),
		ValueCase("sub f(:$y) { $y }; my $p = y => 1; f(|$p)", 1),
		ValueCase("sub f(:$y) { $y }; f(|(y => 4))", 4),
		// A pair in a variable, or written in quotes, is a positional argument.
		ValueCase("sub f($x) { $x }; my $p = y => 1; f($p)", .pair("y", 1)),
		ValueCase("sub f($x) { $x }; f('y' => 1)", .pair("y", 1)),
		ValueCase("sub f(*%h) { %h }; f(:a(1))", .hash(["a"], [1])),
		ValueCase("sub f(*%h) { %h }; f()", .hash([], [])),
		// `*%h` keeps the containers of its arguments.
		ValueCase("sub f(*%h) { %h<a> = 2 }; my $v = 1; f(:a($v)); $v", 2),
		ValueCase("sub f(*%h) { %h<a> = 2 }; my %g = a => 1; f(|%g); %g<a>", 2),
	]

	@Test("an argument passed by name goes to the parameter of that name, whatever its place", arguments: HeapMode.allCases, NamedParameterSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f(:y($z)) { $z }; f(:z(3))", "X::AdHoc", "Unexpected named argument 'z' passed"),
		RuntimeErrorCase("sub f(:$y) { $y }; f(:y(1), :z(2))", "X::AdHoc", "Unexpected named argument 'z' passed"),
		RuntimeErrorCase("sub f(:$y) { 1 }; f(:z(1), :w(2))", "X::AdHoc", "Unexpected named argument 'z' passed"),
		RuntimeErrorCase("sub f() { 1 }; f(:a(1))", "X::AdHoc", "Unexpected named argument 'a' passed"),
		RuntimeErrorCase("sub f(*@a) { 1 }; f(a => 1)", "X::AdHoc", "Unexpected named argument 'a' passed"),
		RuntimeErrorCase("sub f(:$a) { $a }; my %h = a => 1, k => 2; f(|%h)", "X::AdHoc", "Unexpected named argument 'k' passed"),
		RuntimeErrorCase("sub f(:$y!) { $y }; f(:z(1))", "X::AdHoc", "Required named parameter 'y' not passed"),
		// The number of positional arguments is checked before the named ones.
		RuntimeErrorCase("sub f(:$y!) { $y }; my $a = 1; f($a)", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("sub f($x) { $x }; f(y => 1)", "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RuntimeErrorCase("sub f(:$y) { $y }; my $p = y => 1; f($p)", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("sub f(Int :$y) { $y }; f(:y('a'))", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$y'; expected Int but got Str (\"a\")"),
		RuntimeErrorCase("sub f(:$y) { $y = 3 }; f()", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
	]

	@Test("an argument with no parameter, or a missing one that is required, is an error of the call", arguments: HeapMode.allCases, NamedParameterSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}

// MARK: Slurpy parameters

@Suite("Compiled programs: parameters that collect the rest")
struct SlurpyParameterSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f(*@a) { @a }; f()", .array([])),
		ValueCase("sub f(*@a) { @a }; f(1, 2, 3)", .array([1, 2, 3])),
		ValueCase("sub f(*@a) { @a }; f((1, 2), [3, 4], 5)", .array([1, 2, 3, 4, 5])),
		ValueCase("sub f(*@a) { @a }; f(1, (2, 3), ((4, 5), 6))", .array([1, 2, 3, 4, 5, 6])),
		ValueCase("sub f(*@a) { @a }; my @b = 1, 2; f(@b, 3)", .array([1, 2, 3])),
		// A scalar that holds a list is one argument.
		ValueCase("sub f(*@a) { @a }; my $l = (1, 2); f($l, 3)", .array([.list([1, 2]), 3])),
		ValueCase("sub f(*@a) { @a }; f(Empty)", .array([])),
		ValueCase("sub f(*@a) { @a }; f(())", .array([])),
		ValueCase("sub f(*@a) { @a }; f(Nil)", .array([.nilValue])),
		ValueCase("sub f(*@a) { @a }; f(Any)", .array([.type("Any")])),
		// The collected array is new, and so are the containers in it.
		ValueCase("sub f(*@a) { @a[0] = 9 }; my $x = 1; f($x); $x", 1),
		ValueCase("sub f(*@a) { @a[2] = 9; @a }; my @b = 1, 2; f(@b)", .array([1, 2, 9])),
		ValueCase("sub f(*@a) { @a[2] = 9; @a }; my @b = 1, 2; f(@b); @b", .array([1, 2])),
		ValueCase("sub f($x, *@a, :$n, *%h) { @a }; f(1, 2, 3, :n(4), :m(5))", .array([2, 3])),
		ValueCase("sub f($x, *@a, :$n, *%h) { %h }; f(1, 2, 3, :n(4), :m(5))", .hash(["m"], [5])),
		ValueCase("sub f($x, *@a, :$n, *%h) { $n }; f(1, 2, 3, :n(4), :m(5))", 4),
		ValueCase("sub f($x, *@a) { @a }; my @b = 1, 2, 3; f(@b)", .array([])),
		ValueCase("sub f($x, *@a) { @a }; my @b = 1, 2, 3; f(|@b)", .array([2, 3])),
		ValueCase("sub f($x?, *@a) { @a }; f()", .array([])),
		ValueCase("sub f($x?, *@a) { @a }; f(1, 2, 3)", .array([2, 3])),
		ValueCase("sub f(*@a, *%h) { @a }; f(1, 2, :a(3))", .array([1, 2])),
		ValueCase("sub f(*@a, *%h) { %h }; f(1, 2, :a(3))", .hash(["a"], [3])),
	]

	@Test("a parameter with a star collects what no other parameter took", arguments: HeapMode.allCases, SlurpyParameterSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let flattened: [ValueCase] = [
		ValueCase("sub f($a, $b) { $a - $b }; my @a = 5, 2; f(|@a)", 3),
		ValueCase("sub f($a, $b) { $a - $b }; my $l = (5, 2); f(|$l)", 3),
		ValueCase("sub f($a, $b) { $a - $b }; f(|(7, 2))", 5),
		ValueCase("sub f(*@a) { @a }; my @e; f(|@e)", .array([])),
		ValueCase("sub f(*@a) { @a }; my @e; f(1, |@e, 2)", .array([1, 2])),
		ValueCase("sub f(*@a) { @a }; f(|())", .array([])),
		ValueCase("sub f(*@a) { @a }; my @a = (1, 2), 3; f(|@a)", .array([.list([1, 2]), 3])),
		ValueCase("sub f($x) { $x }; my $s = 5; f(|$s)", 5),
		ValueCase("sub f(:$a, :$b) { $a * 10 + $b }; my %h = a => 1, b => 2; f(|%h)", 12),
		ValueCase("sub f(:$a) { $a }; my $h = {a => 1}; f(|$h)", 1),
		ValueCase("sub f(:$a) { $a }; my %h = a => 1; f(|%h, :a(2))", 2),
		ValueCase("sub f(:$a) { $a }; my %h = a => 1; f(:a(0), |%h)", 1),
	]

	@Test("an argument written with a bar gives its elements, or its entries as arguments by name", arguments: HeapMode.allCases, SlurpyParameterSemanticsTests.flattened)
	func flatten(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f($x, *@a) { $x }; my @e; f(|@e)", "X::AdHoc", "Too few positionals passed; expected at least 1 arguments but got only 0"),
		RuntimeErrorCase("sub f($a, $b, *@r) { 1 }; my $v = 1; f($v)", "X::AdHoc", "Too few positionals passed; expected at least 2 arguments but got only 1"),
		RuntimeErrorCase("sub f($x) { $x }; my @e; f(|@e)", "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
	]

	@Test("too few arguments for a signature that collects the rest say at least how many", arguments: HeapMode.allCases, SlurpyParameterSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}

// MARK: Copies and aliases

@Suite("Compiled programs: parameters that are copies and aliases")
struct ParameterCopySemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f($x is copy) { $x = 5; $x }; my $v = 1; f($v)", 5),
		ValueCase("sub f($x is copy) { $x = 5; $x }; my $v = 1; f($v); $v", 1),
		ValueCase("sub f($x is copy) { $x++; $x }; f(1)", 2),
		ValueCase("sub f($x is copy) { $x.WHAT }; f(Nil)", .type("Any")),
		ValueCase("sub f(@a is copy) { @a[0] = 9; @a }; my @b = 1, 2; f(@b)", .array([9, 2])),
		ValueCase("sub f(@a is copy) { @a[0] = 9 }; my @b = 1, 2; f(@b); @b", .array([1, 2])),
		ValueCase("sub f(%h is copy) { %h<z> = 3; %h }; my %g = a => 1; f(%g)", .hash(["a", "z"], [1, 3])),
		ValueCase("sub f(%h is copy) { %h<z> = 3 }; my %g = a => 1; f(%g); %g", .hash(["a"], [1])),
		ValueCase("sub f(@a) { @a[0] = 9 }; my @b = 1, 2; f(@b); @b", .array([9, 2])),
		ValueCase("sub f(%h) { %h<z> = 3 }; my %g = a => 1; f(%g); %g", .hash(["a", "z"], [1, 3])),
		ValueCase("sub f($x is copy) { $x := 5; $x }; f(1)", 5),
		ValueCase("my $c = -> $x is copy { $x++; $x }; $c(1)", 2),
		ValueCase("sub f(:$y is copy = 3) { $y++; $y }; f()", 4),
	]

	@Test("a parameter that is a copy can be written, and what it was given stays as it was", arguments: HeapMode.allCases, ParameterCopySemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f($x) { $x = 5 }; f(1)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub f($x) { $x += 1 }; my $v = 1; f($v)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("my $b = -> $x { $x = 5 }; $b(1)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("my @a = 1, 2, 3; for @a -> $x { $x = 0 }", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RuntimeErrorCase("sub f(Int $x is copy) { $x = 'a' }; f(1)", "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected Int but got Str (\"a\")"),
	]

	@Test("a parameter that is not a copy cannot be written", arguments: HeapMode.allCases, ParameterCopySemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	@Test("binding a parameter that is not a copy is an error found when compiling")
	func rebind() throws {
		let run = try runProgram("say 'first'; sub f($x) { $x := 5 }; f(1)")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Bind::Rebind")
		#expect(failure.primary.message.hasPrefix("Cannot bind to '$x' because it was bound in a signature and variables"))
		#expect(run.says.isEmpty)
	}
}

// MARK: Routines as values

@Suite("Compiled programs: a routine named with & is a value")
struct RoutineValueSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub g($x) { $x + 1 }; my $c = &g; $c(4)", 5),
		ValueCase("sub g { 'x' }; my $c = &g; $c()", "x"),
		ValueCase("sub g($x) { $x * 2 }; sub run(&f, $v) { f($v) }; run(&g, 3)", 6),
		ValueCase("sub g($x) { $x * 2 }; sub run($f, $v) { $f($v) }; run(&g, 3)", 6),
		ValueCase("sub g(:$n) { $n }; my $c = &g; $c(:n(7))", 7),
		ValueCase("sub g($a, :$n) { $a + $n }; my $c = &g; $c(1, :n(2))", 3),
		ValueCase("sub g($a, *@r, *%h) { $a }; my $c = &g; $c(1, 2, :k(3))", 1),
		ValueCase("sub g($x = 5) { $x }; my $c = &g; $c() + $c(1)", 6),
		ValueCase("sub g($x) { $x }; my $c = &g; my $d = $c; $d(8)", 8),
		ValueCase("sub g($x) { $x + 1 }; sub h($x) { $x * 10 }; my $c = &g; my $r = $c(1); $c = &h; $r + $c(1)", 12),
	]

	@Test("a routine passed as a value is called with the arguments of the call, positional and named", arguments: HeapMode.allCases, RoutineValueSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub g($x) { $x }; my $c = &g; $c()", "X::AdHoc", "Too few positionals passed; expected 1 argument but got 0"),
		RuntimeErrorCase("sub g(:$n) { $n }; my $c = &g; $c(:m(1))", "X::AdHoc", "Unexpected named argument 'm' passed"),
		RuntimeErrorCase("sub g(Int $x) { $x }; my $c = &g; my $s = 'a'; $c($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")"),
	]

	@Test("a routine called through a value is checked like any other call", arguments: HeapMode.allCases, RoutineValueSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}

// MARK: Parameters written through

@Suite("Compiled programs: parameters that are written through or bound as they are")
struct WriteThroughParameterSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f($x is rw) { $x = 5 }; my $v = 1; f($v); $v", 5),
		ValueCase("sub f($x is rw) { $x++ }; my $v = 1; f($v); f($v); $v", 3),
		ValueCase("sub f($x is rw) { $x }; my $v = 7; f($v)", 7),
		ValueCase("my $c = -> $x is rw { $x = 9 }; my $v = 1; $c($v); $v", 9),
		ValueCase("my @a = 1, 2; for @a -> $x is rw { $x *= 10 }; @a", .array([10, 20])),
		ValueCase("sub f($x is raw) { $x }; my $v = 1; f($v)", 1),
		ValueCase("sub f($x is raw) { $x = 5 }; my $v = 1; f($v); $v", 5),
		ValueCase("sub f($x is raw) { $x }; f(3)", 3),
		ValueCase("sub f($x is rw) { $x = 5 }; my $a = 1; my $b = 2; f($a); f($b); $a + $b", 10),
	]

	@Test("a parameter that is rw or raw is the variable of the caller, and writing to it is writing there", arguments: HeapMode.allCases, WriteThroughParameterSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("a trait written after the default value is an error found when compiling, and nothing runs", arguments: [
		"sub f($x = 1 is copy) { }", "sub f(:$y = 1 is copy) { }",
	])
	func afterDefault(_ source: String) throws {
		let run = try runProgram("say 'first'; " + source)
		let failure = try #require(run.failure, "\(source): \(run.summary)")
		#expect(failure.primary.typeName == "X::Parameter::AfterDefault")
		#expect(failure.primary.message.hasPrefix("The trait 'is copy' came after the default value. Did you mean: ...is"), "\(failure.primary.message)")
		#expect(run.says.isEmpty)
	}
}

// MARK: Names that stand for roles

@Suite("Compiled programs: names of roles as the type of a parameter")
struct RoleParameterSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("sub f(Numeric $x) { 'n' }; f(1) ~ f(1.5) ~ f(1e0)", "nnn"),
		ValueCase("sub f(Real $x) { 'r' }; f(1) ~ f(1.5) ~ f(1e0)", "rrr"),
		ValueCase("sub f(Stringy $x) { 's' }; f('a')", "s"),
		ValueCase("sub f(Positional $x) { 'p' }; f([1]) ~ f((1, 2))", "pp"),
		ValueCase("sub f(Associative $x) { 'a' }; my %h; f(%h) ~ f({a => 1})", "aa"),
		ValueCase("sub f(Callable $x) { 'c' }; sub g { 1 }; f({ 1 }) ~ f(&g) ~ f(-> $x { $x })", "ccc"),
		ValueCase("multi f(Numeric $x) { 'n' }; multi f(Stringy $x) { 's' }; f(1) ~ f('a') ~ f(2.5)", "nsn"),
		ValueCase("multi f(Int $x) { 'int' }; multi f(Numeric $x) { 'numeric' }; f(1) ~ f(1.5)", "intnumeric"),
		ValueCase("multi f(Numeric $x) { 'numeric' }; multi f(Any $x) { 'any' }; f(1) ~ f('a')", "numericany"),
		// A return with a pair gives the pair.
		ValueCase("sub f { return :a(5) }; f()", .pair("a", 5)),
		ValueCase("sub f { return a => 1 }; f()", .pair("a", 1)),
		ValueCase("sub f { return :a }; f()", .pair("a", true)),
		ValueCase("sub f { return 1, a => 2 }; f()", .list([1, .pair("a", 2)])),
		ValueCase("sub f(:$a) { $a }; f(a => 1)", 1),
	]

	@Test("a name of a role takes the types it stands for", arguments: HeapMode.allCases, RoleParameterSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f(Numeric $x) { 'n' }; my $s = 'a'; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Numeric but got Str (\"a\")"),
		RuntimeErrorCase("sub f(Real $x) { 'r' }; my $s = 'a'; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Real but got Str (\"a\")"),
		RuntimeErrorCase("sub f(Stringy $x) { 's' }; my $s = 1; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Stringy but got Int (1)"),
		RuntimeErrorCase("sub f(Positional $x) { 'p' }; my $s = 1; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Positional but got Int (1)"),
		RuntimeErrorCase("sub f(Associative $x) { 'a' }; my $s = 1; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Associative but got Int"),
		RuntimeErrorCase("sub f(Callable $x) { 'c' }; my $s = 1; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Callable but got Int (1)"),
	]

	@Test("a value of another type is refused with the name of the role in the message", arguments: HeapMode.allCases, RoleParameterSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}
}

// MARK: The number and type of arguments

@Suite("Compiled programs: the number and type of the arguments of a call")
struct ArgumentCountSemanticsTests {
	static let runtimeErrors: [RuntimeErrorCase] = [
		RuntimeErrorCase("sub f($x, $y?) { }; my $v = 1; f($v, $v, $v)", "X::AdHoc", "Too many positionals passed; expected 1 or 2 arguments but got 3"),
		RuntimeErrorCase("sub f($x, $y?) { }; my @e; f(|@e)", "X::AdHoc", "Too few positionals passed; expected 1 or 2 arguments but got 0"),
		RuntimeErrorCase("sub f($x, $y?, $z?) { }; my $v = 1; f($v, $v, $v, $v)", "X::AdHoc", "Too many positionals passed; expected 1 to 3 arguments but got 4"),
		RuntimeErrorCase("sub f($x = 1) { }; my $v = 1; f($v, $v)", "X::AdHoc", "Too many positionals passed; expected 0 or 1 arguments but got 2"),
		// A parameter with a default stops the check made when compiling.
		RuntimeErrorCase("sub f($x, $y = 5) { }; f(1, 2, 3)", "X::AdHoc", "Too many positionals passed; expected 1 or 2 arguments but got 3"),
		RuntimeErrorCase("sub f(:$y) { }; my $v = 1; f($v)", "X::AdHoc", "Too many positionals passed; expected 0 arguments but got 1"),
		RuntimeErrorCase("sub f($x, :$y) { }; my $v = 1; f($v, $v)", "X::AdHoc", "Too many positionals passed; expected 1 argument but got 2"),
		RuntimeErrorCase("sub f(Int $x) { $x }; my $s = 'a'; f($s)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Str (\"a\")"),
		RuntimeErrorCase("sub f(Int $x) { $x }; f(Any)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected Int but got Any (Any)"),
		RuntimeErrorCase("sub f(Int $x, Str $y) { }; my $b = 2; f(1, $b)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$y'; expected Str but got Int (2)"),
		RuntimeErrorCase("sub f(&c) { c() }; f(5)", "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '&c'; expected Callable but got Int (5)"),
	]

	@Test("a call that cannot be checked when compiling fails when it runs, with the message of the language", arguments: HeapMode.allCases, ArgumentCountSemanticsTests.runtimeErrors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		let run = try runProgram(testCase.source, mode)
		let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)")
		#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)")
		#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)")
	}

	// What can be seen when compiling is found then, wherever the call stands:
	// in a branch that never runs, in a routine nothing calls, in a `try`.
	static let compileErrors: [CompileErrorCase] = [
		CompileErrorCase("1;\nsub f($x) { }; f(1, 2)", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x) { }; f(1, 2) if 0", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x) { }; try { f(1, 2) }", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x) { }; sub g { f(1, 2) }", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x, $y?) { }; f(1, 2, 3)", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x, $y = 5) { }; f()", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x, *@r) { }; f()", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f(:$y!) { }; f()", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f($x, :$y!) { }; f(1)", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f(Int $x) { }; f('a')", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f(Int $x) { }; f(1.5)", "X::TypeCheck::Argument", line: 2),
		CompileErrorCase("1;\nsub f(Int $x) { }; my @a; f(@a)", "X::TypeCheck::Argument", line: 2),
	]

	@Test("a call whose literal arguments can never work is an error found when compiling", arguments: ArgumentCountSemanticsTests.compileErrors)
	func compileError(_ testCase: CompileErrorCase) throws {
		let run = try runProgram("say 'first'; " + testCase.source)
		let failure = try #require(run.failure, "\(testCase.testDescription): \(run.summary)")
		#expect(failure.primary.typeName == testCase.typeName, "\(testCase.testDescription): \(failure.primary.typeName)")
		#expect(run.says.isEmpty, "\(testCase.testDescription)")
	}

	@Test("a call with an argument whose type is not known is checked when it runs")
	func variableIsNotChecked() throws {
		for mode in HeapMode.allCases {
			let run = try runProgram("sub f($x) { $x }; my $v = 1; say 'reached'; f($v, $v)", mode)
			#expect(run.says == [["reached"]])
			#expect(run.fault?.typeName == "X::AdHoc")
		}
	}

	@Test("a named argument stops the check made when compiling")
	func namedStopsTheCheck() throws {
		let run = try runProgram("sub f($x) { $x }; say 'reached'; f(1, :a(2))")
		#expect(run.says == [["reached"]], "\(run.summary)")
		#expect(run.fault?.message == "Unexpected named argument 'a' passed")
	}

	static let messages: [(String, String)] = [
		("sub foo($x) { $x }; foo(1, 2)", "Calling foo(Int, Int) will never work with declared signature ($x)"),
		("sub foo($x, $y) { $x }; foo(1)", "Calling foo(Int) will never work with declared signature ($x, $y)"),
		("sub foo($x, $y?) { $x }; foo(1, 2, 3)", "Calling foo(Int, Int, Int) will never work with declared signature ($x, $y?)"),
		("sub foo($x, $y = 5) { $x }; foo()", "Calling foo() will never work with declared signature ($x, $y = 5)"),
		("sub foo($x, *@r) { $x }; foo()", "Calling foo() will never work with declared signature ($x, *@r)"),
		("sub foo(:$y!) { $y }; foo()", "Calling foo() will never work with declared signature (:$y!)"),
		("sub foo($x, :$y!) { $x }; foo(1)", "Calling foo(Int) will never work with declared signature ($x, :$y!)"),
		("sub foo(Int $x) { $x }; foo('a')", "Calling foo(Str) will never work with declared signature (Int $x)"),
		("sub foo(Int $x) { $x }; foo(Nil)", "Calling foo(Nil) will never work with declared signature (Int $x)"),
		("sub foo(Int $x) { $x }; my @a; foo(@a)", "Calling foo(Positional) will never work with declared signature (Int $x)"),
	]

	@Test("the message names the call, the types of the literals and the signature", arguments: ArgumentCountSemanticsTests.messages)
	func message(_ source: String, _ message: String) throws {
		let run = try runProgram(source)
		#expect(run.failure?.primary.message == message, "\(source): \(run.summary)")
	}
}
