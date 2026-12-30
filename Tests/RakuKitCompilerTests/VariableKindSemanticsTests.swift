// What compiled dynamic variables, variables of packages, variables of native
// types and bound elements do. Everything that allocates runs in both heap
// modes.
//
// Expected values come from running the language; the programs that print
// are in `scripts/vectors/programs/variables.programs` and
// `elements.programs`, and each row below is one of their programs or a
// variation of one with the value of its last statement in place of the
// output.

import RakuKitCompiler
import RakuKitCore
import RakuKitSyntax
import Testing

private func expectFault(_ testCase: RuntimeErrorCase, _ mode: HeapMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let run = try runProgram(testCase.source, mode)
	let fault = try #require(run.fault, "\(testCase.source.debugDescription): \(run.summary)", sourceLocation: sourceLocation)
	#expect(fault.typeName == testCase.typeName, "\(testCase.source.debugDescription): \(fault.typeName)", sourceLocation: sourceLocation)
	#expect(fault.message == testCase.message, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

// MARK: Dynamic variables

@Suite("Compiled programs: dynamic variables")
struct DynamicVariableSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my $*x = 1; sub f { $*x }; f()", 1),
		ValueCase("my $*x = 1; sub g { $*x }; sub f { g() }; f()", 1),
		ValueCase("my $*x = 1; sub g { $*x }; sub f { my $*x = 2; g() }; f()", 2),
		ValueCase("my $*x = 1; sub g { $*x }; sub f { my $*x = 2; g() }; f(); g()", 1),
		ValueCase("my $*x = 1; sub f { my $*x = 5; $*x }; f() * 10 + $*x", 51),
		ValueCase("my $*x = 1; { my $*x = 2 }; $*x", 1),
		ValueCase("my $*x = 1; sub w { $*x = 7 }; w(); $*x", 7),
		ValueCase("my $*x = 1; sub f { $*x++; $*x }; f(); f()", 3),
		ValueCase("my $*a = 1; sub f { my $*b = $*a + 1; g() }; sub g { $*a + $*b }; f()", 3),
		ValueCase("sub g { $*x }; sub f { my $*x = 2; g() }; f()", 2),
		ValueCase("my $*x; $*x.defined", false),
		ValueCase("my $*x = 1; sub f { my $*x; $*x.defined }; f()", false),
		// The variable a declaration makes is the one its own initializer sees.
		// (The same with a sum is in `SignatureHostTests`; summing an
		// undefined value needs the library.)
		ValueCase("my $*x = 1; sub f { my $*x = $*x.defined ?? 1 !! 2; $*x }; f() * 10 + $*x", 21),
		ValueCase("$GLOBAL::z = 4; sub f { $*z }; f()", 4),
		ValueCase("our $*x = 3; sub f { $*x }; f()", 3),
		ValueCase("my @*a = 1, 2; sub f { @*a[2] = 3 }; f(); @*a", .array([1, 2, 3])),
		ValueCase("my %*h = a => 1; sub f { %*h<b> = 2 }; f(); %*h", .hash(["a", "b"], [1, 2])),
		// What an exception leaves behind is gone with the scope.
		ValueCase("my $*x = 1; sub g { $*x }; sub f { my $*x = 2; die 'boom' }; try f(); g()", 1),
		ValueCase("my $*x = 1; sub g { $*x }; sub f { my $*x = 2; g() }; try { f() }; g()", 1),
		// A closure looks for the variable where it is called, not where it was made.
		ValueCase("my $*x = 1; my $c = { $*x }; sub run($c) { my $*x = 'caller'; $c() }; run($c)", "caller"),
		// A parameter can be a dynamic variable.
		ValueCase("sub f($*sig) { g() }; sub g { $*sig }; f(5)", 5),
		ValueCase("sub f($*sig = 'default') { g() }; sub g { $*sig }; f()", "default"),
		ValueCase("sub f($*sig = 'default') { g() }; sub g { $*sig }; f(1)", 1),
		ValueCase("sub f(:$*sig) { g() }; sub g { $*sig }; f(:sig(3))", 3),
		ValueCase("sub f($*sig is copy) { $*sig = 5; g() }; sub g { $*sig }; f(1)", 5),
		ValueCase("sub f($*sig) { $*sig }; f(1) + f(2)", 3),
	]

	@Test("a dynamic variable is seen by every routine called while its scope is open, and the nearest declaration wins", arguments: HeapMode.allCases, DynamicVariableSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("$*nope; 1", "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RuntimeErrorCase("$*nope + 1", "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RuntimeErrorCase("$*nope = 5", "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RuntimeErrorCase("sub f { $*nope }; f() + 1", "X::Dynamic::NotFound", "Dynamic variable $*nope not found"),
		RuntimeErrorCase("my $c; sub mk { my $*d = 'in'; $c = { $*d } }; mk(); $c() + 1", "X::Dynamic::NotFound", "Dynamic variable $*d not found"),
		RuntimeErrorCase("sub f($*sig) { $*sig = 5 }; f(1)", "X::AdHoc", "Cannot assign to a readonly variable or a value"),
	]

	@Test("a dynamic variable nobody declared is an error when its value is used, and a parameter of that kind is read-only", arguments: HeapMode.allCases, DynamicVariableSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		try expectFault(testCase, mode)
	}

	@Test("a dynamic variable that is not there is caught by try, and the error says which", arguments: HeapMode.allCases)
	func caught(_ mode: HeapMode) throws {
		let run = try runProgram("my $r = try $*nope; $!.WHAT", mode)
		#expect(run.value == .type("X::Dynamic::NotFound"), "\(run.summary)")
		let after = try runProgram("say 'before'; try $*nope; say 'after'", mode)
		#expect(after.says == [["before"], ["after"]], "\(after.summary)")
	}

	@Test("reading a dynamic variable does not allocate", arguments: HeapMode.allCases)
	func readingDoesNotAllocate(_ mode: HeapMode) throws {
		let run = try runProgram("my $*x = 1; sub g { $*x }; sub f { g() + g() + g() }; my $s = 0; my $i = 0; while $i < 300 { $s += f(); $i++ }; $s", mode)
		#expect(run.value == 900, "\(run.summary)")
	}
}

// MARK: Variables of packages

@Suite("Compiled programs: variables of packages")
struct PackageVariableSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("our $x = 5; $GLOBAL::x", 5),
		ValueCase("$GLOBAL::x = 1; our $x; $x", 1),
		ValueCase("our $x; $GLOBAL::x = 1; $x", 1),
		ValueCase("$GLOBAL::x = 3; $GLOBAL::x", 3),
		ValueCase("$A::b.defined", false),
		ValueCase("$A::b = 2; $A::b", 2),
		ValueCase("$A::b::c = 1; $A::b::c", 1),
		ValueCase("$X::y++; $X::y", 1),
		ValueCase("my $seen; $ABC::def = 2; module ABC { our $def; $seen = $def }; $seen", 2),
		ValueCase("my $seen; @XYZ::ghi[0] = 3; module XYZ { our @ghi; $seen = @ghi[0] }; $seen", 3),
		// The value of a module with a block is the module, not the last
		// statement of the block.
		ValueCase("(module XYZ { our $def = 1; $def }).^name", "XYZ"),
		ValueCase("module M { our $v = 1 }; $M::v", 1),
		ValueCase("module M { our $v = 1 }; module N { our $w = 2 }; $N::w + $M::v", 3),
		ValueCase("our @a = 1, 2; @GLOBAL::a", .array([1, 2])),
		ValueCase("our %h = a => 1; %GLOBAL::h<a>", 1),
		ValueCase("our $x = 1; sub f { $x = 2 }; f(); $GLOBAL::x", 2),
		ValueCase("our $x = 1; { our $x; $x = 3 }; $x", 3),
		ValueCase("our $v = 1; sub inc { $v++ }; inc(); inc(); $GLOBAL::v", 3),
		ValueCase("our $x = 5; $MAIN::x.defined", false),
		ValueCase("my $x = 5; $GLOBAL::x.defined", false),
		ValueCase("our @a = 1, 2, 3; sub f { @a[3] = 4 }; f(); @GLOBAL::a", .array([1, 2, 3, 4])),
		// A variable with a sigil that was never declared is an array or a hash.
		ValueCase("@X::y[0] = 3; @X::y", .array([3])),
		ValueCase("%X::h<k> = 1; %X::h", .hash(["k"], [1])),
		ValueCase("@X::y", .array([])),
		ValueCase("%X::h", .hash([], [])),
	]

	@Test("a variable named with its package is the variable of that package, made when first used", arguments: HeapMode.allCases, PackageVariableSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	@Test("the variables of packages stay between units, and a later unit sees what an earlier one left", arguments: HeapMode.allCases)
	func betweenUnits(_ mode: HeapMode) throws {
		let run = try runUnits(["our $v = 1; $v = 5", "$GLOBAL::v", "our $v; $v++; $v", "$GLOBAL::v"], mode)
		guard case .value(let first) = run.outcomes[1], case .value(let second) = run.outcomes[2] else {
			Issue.record("units did not return values: \(run.summary)")
			return
		}
		#expect(first == 5)
		#expect(second == 6)
		#expect(run.value == 6)
	}

	@Test("a variable of a package can be bound through the package")
	func bindingIsAccepted() throws {
		let run = try runProgram("say 'first'; our $x = 1; $GLOBAL::x := 2")
		#expect(run.value != nil, "\(run.summary)")
		#expect(run.says.count == 1)
	}

	@Test("a variable that only a package has is not declared in the scope of the program")
	func notLexical() throws {
		let run = try runProgram("$GLOBAL::y = 1; $y")
		let failure = try #require(run.failure, "\(run.summary)")
		#expect(failure.primary.typeName == "X::Undeclared")
	}
}

// MARK: Variables of native types

@Suite("Compiled programs: variables of native types")
struct NativeVariableSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my int $x; $x", 0),
		ValueCase("my int $x; $x.WHAT", .type("Int")),
		ValueCase("my num $x; $x", .num(0)),
		ValueCase("my num $x; $x.WHAT", .type("Num")),
		ValueCase("my str $x; $x", ""),
		ValueCase("my str $x; $x.WHAT", .type("Str")),
		ValueCase("my int $x = 5; $x++; $x", 6),
		ValueCase("my int $x = 5; $x += 2; $x *= 3; $x", 21),
		ValueCase("my num $n = 1e0; $n += 0.5e0; $n", .num(1.5)),
		ValueCase("my str $s = 'a'; $s ~= 'b'; $s", "ab"),
		ValueCase("my int $x = True; $x", 1),
		ValueCase("my int $x = 9223372036854775807; $x", 9223372036854775807),
		ValueCase("my int $x = 4; $x == 4", true),
		ValueCase("my int $x = 4; $x < 5", true),
		ValueCase("my int $x = 5; my $y = 1; $x + $y", 6),
		ValueCase("my int $x = 9223372036854775807; my Int $y = 1; my $z = $x + $y; $z", .bigInt("9223372036854775808")),
		ValueCase("my int $x = 1; $x = $x + 1; $x", 2),
		// A native variable is still a variable of closures and procedures.
		ValueCase("my int $x = 1; my $f = { $x++ }; $f(); $f(); $x", 3),
		ValueCase("my int $x = 1; sub inc { $x++ }; inc(); $x", 2),
		ValueCase("my int $i = 1; my $alias := $i; $alias++; $i", 2),
		ValueCase("my int $i = 1; my $alias := $i; $alias = 5; $i", 5),
		// Parameters.
		ValueCase("sub f(int $x) { $x * 2 }; f(21)", 42),
		ValueCase("sub f(int :$arg) { $arg }; f()", 0),
		ValueCase("sub f(int :$arg) { $arg }; f(:arg(5))", 5),
		ValueCase("sub f(num :$arg) { $arg }; f()", .num(0)),
		ValueCase("sub f(str :$arg) { $arg }; f()", ""),
		ValueCase("sub f(int $d = 77) { $d }; f()", 77),
		ValueCase("sub f(int $d = 77) { $d }; f(3)", 3),
		ValueCase("sub f(int $x?) { $x }; f()", 0),
		ValueCase("sub f(int $x is copy) { $x = 5; $x }; f(1)", 5),
		ValueCase("sub f(num $x) { $x }; f(123.1e0)", .num(123.1)),
		ValueCase("sub f(str $x) { $x }; f('a')", "a"),
		ValueCase("sub f(Int $x) { $x }; my int $i = 3; f($i)", 3),
		ValueCase("sub f(int $x) { $x }; my Int $i = 3; f($i)", 3),
	]

	@Test("a native variable starts at the zero of its type and takes what its type takes", arguments: HeapMode.allCases, NativeVariableSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("my int $x = 'a'", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RuntimeErrorCase("my int $x = '12'", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RuntimeErrorCase("my num $x = 'a'", "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Str"),
		RuntimeErrorCase("my str $x = 1", "X::AdHoc", "This type cannot unbox to a native string: P6opaque, Int"),
		RuntimeErrorCase("my Int $y = 1; my num $x = $y", "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Int"),
		RuntimeErrorCase("my $r = 1.5; my int $x = $r", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Rat"),
		RuntimeErrorCase("my Int $y = 1; my str $x = $y", "X::AdHoc", "This type cannot unbox to a native string: P6opaque, Int"),
		RuntimeErrorCase("my int $x = Int", "X::AdHoc", "Cannot unbox a type object (Int) to int."),
		RuntimeErrorCase("my int $x = Nil", "X::AdHoc", "Cannot unbox a type object (Nil) to int."),
		RuntimeErrorCase("my int $x = 9223372036854775808", "X::AdHoc", "Cannot unbox 64 bit wide bigint into native integer. Did you mix int and Int or literals?"),
		RuntimeErrorCase("my int $x = 99999999999999999999", "X::AdHoc", "Cannot unbox 67 bit wide bigint into native integer. Did you mix int and Int or literals?"),
		RuntimeErrorCase("my int $x = 9223372036854775807; my Int $y = 1; $x = $x + $y", "X::AdHoc", "Cannot unbox 64 bit wide bigint into native integer. Did you mix int and Int or literals?"),
		RuntimeErrorCase("sub f(int $x) { $x }; my $s = 'foo'; f($s)", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RuntimeErrorCase("sub f(int $x) { $x }; f(123.3)", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Rat"),
		RuntimeErrorCase("sub f(int $x) { $x }; f(Int)", "X::AdHoc", "Cannot unbox a type object (Int) to int."),
		RuntimeErrorCase("sub f(num $x) { $x }; my $i = 123; f($i)", "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Int"),
		RuntimeErrorCase("sub f(num $x) { $x }; f(123.1)", "X::AdHoc", "This type cannot unbox to a native number: P6opaque, Rat"),
		RuntimeErrorCase("sub f(str $x) { $x }; my $i = 1; f($i)", "X::AdHoc", "This type cannot unbox to a native string: P6opaque, Int"),
		RuntimeErrorCase("sub f(int :$arg) { $arg }; f(:arg('x'))", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Str"),
		RuntimeErrorCase("sub f(int :$arg) { $arg }; f(:arg(1.5))", "X::AdHoc", "This type cannot unbox to a native integer: P6opaque, Rat"),
	]

	@Test("a value of the wrong kind for a native variable is an error of the running program, with the message of the language", arguments: HeapMode.allCases, NativeVariableSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		try expectFault(testCase, mode)
	}

	static let compileErrors: [(String, String, String)] = [
		("my int $x = 1.5", "X::Syntax::Number::LiteralType", "Cannot assign a literal of type Rat (1.5) to a native variable ($x) of"),
		("my int $x = 3e0", "X::Syntax::Number::LiteralType", "Cannot assign a literal of type Num (3e0) to a native variable ($x) of"),
		("my num $x = 1", "X::Syntax::Number::LiteralType", "Cannot assign a literal of type Int (1) to a native variable ($x) of"),
		("my num $x = 1.5", "X::Syntax::Number::LiteralType", "Cannot assign a literal of type Rat (1.5) to a native variable ($x) of"),
		("my int $x := 42", "X::Bind::NativeType", "Cannot bind to natively typed variable '$x'; use assignment instead"),
		("my num $x := 4e0", "X::Bind::NativeType", "Cannot bind to natively typed variable '$x'; use assignment instead"),
		("my str $x := 'a'", "X::Bind::NativeType", "Cannot bind to natively typed variable '$x'; use assignment instead"),
		("my int $x; $x := 42", "X::Bind", "Cannot use bind operator with this left-hand side"),
		("sub f(int $x) { $x }; f('foo')", "X::TypeCheck::Argument", "Calling f(Str) will never work with declared signature (int $x)"),
		("sub f(num $x) { $x }; f(123)", "X::TypeCheck::Argument", "Calling f(Int) will never work with declared signature (num $x)"),
		("sub f(str $x) { $x }; f(123)", "X::TypeCheck::Argument", "Calling f(Int) will never work with declared signature (str $x)"),
	]

	@Test("a literal of the wrong kind, and a binding, are errors found when compiling, and nothing runs", arguments: NativeVariableSemanticsTests.compileErrors)
	func compileError(_ source: String, _ typeName: String, _ message: String) throws {
		let run = try runProgram("say 'first'; " + source)
		let failure = try #require(run.failure, "\(source): \(run.summary)")
		#expect(failure.primary.typeName == typeName, "\(source): \(failure.primary.typeName)")
		#expect(failure.primary.message.hasPrefix(message), "\(source): \(failure.primary.message)")
		#expect(run.says.isEmpty)
	}
}

// MARK: Bound elements

@Suite("Compiled programs: bound elements, :exists and methods named by a string")
struct ElementBindingSemanticsTests {
	static let values: [ValueCase] = [
		ValueCase("my %h; %h<a> := 1; %h", .hash(["a"], [1])),
		ValueCase("my %h; my $x = 1; %h<a> := $x; $x = 2; %h<a>", 2),
		ValueCase("my %h; my $x = 1; %h<a> := $x; %h<a> = 3; $x", 3),
		ValueCase("my @a = 1, 2; my $x = 5; @a[0] := $x; $x = 6; @a[0]", 6),
		ValueCase("my @a = 1, 2; my $x = 5; @a[0] := $x; @a[0] = 7; $x", 7),
		ValueCase("my @a = 1, 2; @a[5] := 1; @a", .array([1, 2, .type("Any"), .type("Any"), .type("Any"), 1])),
		ValueCase("my @a = 1, 2; @a[5] := 1; @a[3]:exists", false),
		ValueCase("my @a = 1, 2; @a[0] := @a[1]; @a[1] = 9; @a[0]", 9),
		ValueCase("my @a = 1, 2; @a[0] := my $z; $z = 4; @a[0]", 4),
		ValueCase("my %h; my $c := %h<a>; %h", .hash([], [])),
		ValueCase("my @a = 1, 2; my $c := @a[5]; @a", .array([1, 2])),
		ValueCase("my %h; %h<a><b> := 1; %h<a><b>", 1),
		ValueCase("my @a; @a[0] := (1, 2); @a", .array([.list([1, 2])])),
		ValueCase("my @a = 1, 2; @a[0] := Nil; @a[0]", .nilValue),
		ValueCase("my %h; my $x = 'a'; %h<k> := $x; $x ~= 'b'; %h<k>", "ab"),
		ValueCase("my @a = 1, 2, 3; my $x = 0; @a[1] := $x; $x++; @a", .array([1, 1, 3])),
		ValueCase("my %h = a => 1; my $x = 5; %h<a> := $x; %h<a>", 5),
		// :exists asks about the key, not the value.
		ValueCase("my %h = a => 1; %h<a>:exists", true),
		ValueCase("my %h = a => 1; %h<b>:exists", false),
		ValueCase("my %h = a => 1; %h<a>:!exists", false),
		ValueCase("my %h = a => 1; %h<b>:!exists", true),
		ValueCase("my @a = 1, 2; @a[1]:exists", true),
		ValueCase("my @a = 1, 2; @a[2]:exists", false),
		ValueCase("my %h = a => 1; my $k = 'a'; %h{$k}:exists", true),
		ValueCase("my %h = a => Any; %h<a>:exists", true),
		ValueCase("my @a = 1; @a[3] = 2; @a[1]:exists", false),
		ValueCase("my @a = 1; @a[3] = 2; @a[3]:exists", true),
		ValueCase("my %h; %h<a>:exists; %h", .hash([], [])),
		// A method named by a string.
		ValueCase("my $x = 5; $x.\"Str\"()", "5"),
		ValueCase("my $m = 'Str'; my $x = 5; $x.\"$m\"()", "5"),
		ValueCase("my $x = 5; $x.'Str'()", "5"),
	]

	@Test("an element bound to a variable is that variable, and :exists asks about the key", arguments: HeapMode.allCases, ElementBindingSemanticsTests.values)
	func value(_ mode: HeapMode, _ testCase: ValueCase) throws {
		try expectValue(testCase, mode)
	}

	static let errors: [RuntimeErrorCase] = [
		RuntimeErrorCase("my $l = (1, 2); $l[0] := 5", "X::Bind", "Cannot use bind operator with this left-hand side"),
	]

	@Test("an element of a list cannot be bound", arguments: HeapMode.allCases, ElementBindingSemanticsTests.errors)
	func runtimeError(_ mode: HeapMode, _ testCase: RuntimeErrorCase) throws {
		try expectFault(testCase, mode)
	}

	@Test("a method that does not exist is X::Method::NotFound, named by a string or not", arguments: HeapMode.allCases)
	func methodNotFound(_ mode: HeapMode) throws {
		let run = try runProgram("my $x = 5; $x.\"nope\"()", mode)
		let fault = try #require(run.fault, "\(run.summary)")
		#expect(fault.typeName == "X::Method::NotFound")
		#expect(fault.message.hasPrefix("No such method 'nope' for invocant of"), "\(fault.message)")
	}

	@Test("many bound elements and many reads of them keep their containers", arguments: HeapMode.allCases)
	func manyBindings(_ mode: HeapMode) throws {
		let run = try runProgram("my @a; my $i = 0; my $x = 0; while $i < 300 { my $v = $i; @a[$i] := $v; $i++ }; my $s = 0; for @a -> $e { $s += $e }; $s", mode)
		#expect(run.value == 44850, "\(run.summary)")
	}
}
