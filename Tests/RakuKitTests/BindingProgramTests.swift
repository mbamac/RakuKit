// Binding `:=` as whole programs run through the public API: a list of
// variables bound like the parameters of a routine (`my ($a, $b) := …`), the
// variables that stay read-only, arity and type errors, a left side that
// cannot be bound, elements and slices of arrays and hashes, closures that
// see a variable bound again, and `splice` on an array with a bound element.
//
// Expected values come from running the language, not from the code under
// test. The exception is the slice with a comma list, `@a[0, 1] := (5, 6)`:
// the rule fixed on purpose is the one for any other iterable index, binding
// element by element (a line that ends with `// spec`).
//
// A program that uses `EVAL` starts with `use MONKEY-SEE-NO-EVAL`; it is the
// way to see an error that the language raises while it reads the text.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

private func evaluated(_ body: String, _ printed: String) -> PrintedCase {
	PrintedCase("use MONKEY-SEE-NO-EVAL; " + body, printed)
}

// MARK: A list of variables

@Suite("Programs: binding a signature of variables")
struct SignatureBindingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my ($a, $b) := (1, 2); say $a; say $b; say "$a $b"; say ($a, $b)"#, "1\n2\n1 2\n(1 2)\n"),
		// A variable bound in a signature is read-only, as a parameter is.
		PrintedCase(
			#"my ($a, $b) := (1, 2); try { $a = 5 }; say $!.^name; say $!.message; say $a"#,
			"X::AdHoc\nCannot assign to a readonly variable or a value\n1\n"),
		PrintedCase(#"my ($a, *@r) := (1, 2, 3); say $a; say @r; say @r.^name; say @r.elems"#, "1\n[2 3]\nArray\n2\n"),
		PrintedCase(#"my ($a, @r) := (1, (2, 3)); say $a; say @r; say @r.^name"#, "1\n(2 3)\nList\n"),
		PrintedCase(#"my ($a, %h) := (1, {x => 2}); say $a; say %h<x>; my ($b, :$n) := (1, n => 5); say $n"#, "1\n2\n5\n"),
		// A sub-signature takes a list apart.
		PrintedCase(#"my ($a, ($b, $c)) := (1, (2, 3)); say "$a $b $c""#, "1 2 3\n"),
		PrintedCase(#"my ($a, [$b, $c]) := (1, [2, 3]); say "$a $b $c""#, "1 2 3\n"),
		PrintedCase(#"my ($a, $b = 7) := (1,); say $a; say $b; my ($c, $d?) := (1,); say $d.^name"#, "1\n7\nMu\n"),
		PrintedCase(#"my (Int $a, Str $b) := (1, "x"); say "$a $b""#, "1 x\n"),
		PrintedCase(#"my ($a, |c) := (1, 2, 3); say c.raku"#, "\\(2, 3)\n"),
		PrintedCase(#"my (\a, \b) := (1, 2); say a + b"#, "3\n"),
		PrintedCase(#"my ($, $b) := (1, 2); say $b"#, "2\n"),
		// The value of the bind is the signature.
		PrintedCase(#"my $r = (my ($a, $b) := (1, 2)); say $r.^name; say $r.raku"#, "Signature\n:($a, $b)\n"),
		PrintedCase(#"my $x := 1, 2; say $x.^name; say $x"#, "List\n(1 2)\n"),
		PrintedCase(#"my $a := 5; try { $a = 6 }; say $!.^name; say $!.message; say $a"#, "X::AdHoc\nCannot assign to an immutable value\n5\n"),
		PrintedCase(#"my @a = 1,2,3; my @b := @a; @b.push(4); say @a; my @c := (1,2); say @c.^name"#, "[1 2 3 4]\nList\n"),
	]

	@Test("my (…) := binds the variables like the parameters of a routine", arguments: SignatureBindingProgramTests.cases)
	func signatures(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let aliasCases: [PrintedCase] = [
		// `is rw` makes the variable an alias of a container that is passed.
		PrintedCase(#"my ($x, $y) = 1, 2; my ($a is rw) := \($x); $a = 5; say $x"#, "5\n"),
	]

	@Test("my (… is rw) := binds an alias of the container that is passed", arguments: SignatureBindingProgramTests.aliasCases)
	func aliases(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let readOnlyBindCases: [PrintedCase] = [
		// The read-only bind is not implemented; the text is read as an error that says so.
		PrintedCase(
			#"use MONKEY-SEE-NO-EVAL; try EVAL 'my $y ::= 1'; say $! ~~ X::NYI; say $!.message.contains('::=') && $!.message.contains('not yet implemented')"#,
			"True\nTrue\n"),
	]

	@Test("::= is not implemented yet", arguments: SignatureBindingProgramTests.readOnlyBindCases)
	func readOnlyBind(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let errorCases: [PrintedCase] = [
		// The name in the message is the code around the bind: the block of the `try`, or the routine.
		PrintedCase(
			#"try { my (Int $a) := ("x",) }; say $!.^name; say $!.message"#,
			"X::TypeCheck::Binding::Parameter\nType check failed in binding to parameter '$a'; expected Int but got Str (\"x\")\n"),
		PrintedCase(
			#"try { my ($a, $b) := (1,) }; say $!.^name; say $!.message"#,
			"X::AdHoc\nToo few positionals passed to '<anon>'; expected 2 arguments but got 1\n"),
		PrintedCase(
			#"try { my ($a) := (1, 2) }; say $!.^name; say $!.message"#,
			"X::AdHoc\nToo many positionals passed to '<anon>'; expected 1 argument but got 2\n"),
		PrintedCase(
			#"try { my ($a, $b, *@c) := (1,) }; say $!.^name; say $!.message"#,
			"X::AdHoc\nToo few positionals passed to '<anon>'; expected at least 2 arguments but got only 1\n"),
		PrintedCase(
			#"sub g { my ($a, $b) := (1,); }; try g(); say $!.message"#,
			"Too few positionals passed to 'g'; expected 2 arguments but got 1\n"),
		// A variable bound in a signature cannot be bound again; that is found while the text is read.
		evaluated(
			#"try EVAL 'my ($a) := (1,); $a := 2'; say $! ~~ X::Bind::Rebind; say $! ~~ X::Comp; say $!.message"#,
			"True\nTrue\nCannot bind to '$a' because it was bound in a signature and variables\nbound in signatures cannot be rebound unless they were declared with the\n'is rw' or 'is copy' traits\n"),
		evaluated(#"try EVAL 'sub h($x) { $x := 1 }'; say $! ~~ X::Bind::Rebind"#, "True\n"),
	]

	@Test("a bind of a signature that does not fit, or of a variable that cannot be bound again, is an error", arguments: SignatureBindingProgramTests.errorCases)
	func errors(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: A left side that cannot be bound

@Suite("Programs: a left side that cannot be bound")
struct BindTargetProgramTests {
	static let cases: [PrintedCase] = [
		evaluated(#"try EVAL '0 := 1'; say $! ~~ X::Bind; say $!.message"#, "True\nCannot use bind operator with this left-hand side\n"),
		evaluated(#"try EVAL '"x" := 1'; say $! ~~ X::Bind; say $!.message"#, "True\nCannot use bind operator with this left-hand side\n"),
		evaluated(#"try EVAL 'sub f { 1 }; f() := 2'; say $! ~~ X::Bind"#, "True\n"),
		evaluated(#"try EVAL 'my $x; ($x + 1) := 2'; say $! ~~ X::Bind"#, "True\n"),
		// A list of variables without a declarator is not a signature to bind.
		evaluated(
			#"try EVAL 'my $x; my $y; ($x, $y) := (1, 2)'; say $! ~~ X::Bind; say $!.message"#,
			"True\nCannot use bind operator with this left-hand side\n"),
		evaluated(#"try EVAL 'my @a := 1'; say $!.^name; say $!.message"#, "X::TypeCheck::Binding\nType check failed in binding; expected Positional but got Int (1)\n"),
		evaluated(#"try EVAL 'my %h := 1'; say $!.^name; say $!.message"#, "X::TypeCheck::Binding\nType check failed in binding; expected Associative but got Int\n"),
		evaluated(
			#"try EVAL 'my Int $x := "str"'; say $!.^name; say $!.message"#,
			"X::TypeCheck::Binding\nType check failed in binding; expected Int but got Str (\"str\")\n"),
	]

	@Test("a left side that is no variable is an X::Bind while the text is read; a wrong type is an error when it runs", arguments: BindTargetProgramTests.cases)
	func targets(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let compileErrorCases: [ErrorCase] = [
		ErrorCase("0 := 1", "X::Bind", "Cannot use bind operator with this left-hand side"),
		ErrorCase("say 'before'; 0 := 1", "X::Bind", "Cannot use bind operator with this left-hand side"),
		ErrorCase("sub f { 1 }; f() := 2", "X::Bind", "Cannot use bind operator with this left-hand side"),
	]

	@Test("0 := 1 stops the program before it prints anything", arguments: BindTargetProgramTests.compileErrorCases)
	func compileErrors(_ errorCase: ErrorCase) throws {
		let host = try CollectedInterpreter()
		let result = host.run(errorCase.source)
		#expect(result.error?.typeName == errorCase.typeName, "\(String(describing: result.error))")
		#expect(result.error?.message.contains(errorCase.fragment) == true, "\(String(describing: result.error?.message))")
		#expect(result.printed == "", "\(result.printed.debugDescription)")
	}
}

// MARK: Elements and slices

@Suite("Programs: binding an element of an array or a hash")
struct ElementBindingProgramTests {
	static let cases: [PrintedCase] = [
		// The element and the variable are one container.
		PrintedCase(
			#"my @a = 1, 2, 3; my $x = 10; @a[1] := $x; $x = 20; say @a; @a[1] = 30; say $x; $x++; say @a"#,
			"[1 20 3]\n30\n[1 31 3]\n"),
		PrintedCase(#"my %h; my $y = 1; %h<k> := $y; $y = 2; say %h<k>; %h<k> = 9; say $y; say %h"#, "2\n9\n{k => 9}\n"),
		// A bind past the end fills the gap.
		PrintedCase(
			#"my @a = 1,2,3; my $x = 7; @a[5] := $x; say @a; say @a.elems; $x = 8; say @a[5]"#,
			"[1 2 3 (Any) (Any) 7]\n6\n8\n"),
		// Deleting the element cuts the tie and leaves a hole.
		PrintedCase(
			#"my @a = 'a','b','c'; my $v = 'z'; @a[1] := $v; @a[1]:delete; say @a.elems; $v = 'y'; say @a[1].^name; say $v"#,
			"3\nAny\ny\n"),
		// A value bound to an element cannot be assigned over.
		PrintedCase(#"my @a = 1; @a[0] := 1; try { @a[0] = 2 }; say $!.^name; say $!.message"#, "X::AdHoc\nCannot assign to an immutable value\n"),
		// The same array, not a copy.
		PrintedCase(
			#"my @a = 1,2; my $arr = [3, 4]; my @b := $arr; @b[0] = 9; say $arr; my %hh = a => 1; my $hr = {z => 1}; my %i := $hr; %i<z> = 2; say $hr"#,
			"[9 4]\n{z => 2}\n"),
		// A variable bound to a deep element keeps its tie when the subtree around it is replaced.
		PrintedCase(
			#"my $s = [1, [2, 3]]; my $ab := $s[1][1]; $s[1][1] = 7; say $ab; $s[1] = "foo"; say $ab; $ab := 45; say $s"#,
			"7\n7\n[1 foo]\n"),
		// A copy makes new containers, a bind to the array itself does not.
		PrintedCase(
			#"my @a = 1, 2, 3; my $v = 20; @a[1] := $v; my @n = @a; $v = 4; say @n; say @a; my @m := @a; @m[1] = 6; say $v"#,
			"[1 20 3]\n[1 4 3]\n6\n"),
	]

	@Test("an element bound to a variable shares its container", arguments: ElementBindingProgramTests.cases)
	func elements(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let sliceCases: [PrintedCase] = [
		// An array slice takes the values, a hash slice the containers.
		PrintedCase(
			#"my @a = 1,2,3,4; my ($x, $y) = 5, 6; @a[1..2] := ($x, $y); $x = 9; say @a; say $x"#,
			"[1 5 6 4]\n9\n"),
		PrintedCase(#"my @a = 1,2,3; my @i = 0, 1; @a[@i] := (7, 8); say @a"#, "[7 8 3]\n"),
		PrintedCase(#"my @a = 1,2,3; @a[0..2] := (7,); say @a"#, "[7 Nil Nil]\n"),
		PrintedCase(
			#"my %h = a => 1, b => 2; my ($x, $y) = 5, 6; %h<a b> := ($x, $y); $x = 9; say %h<a>; $y = 8; say %h<b>"#,
			"9\n8\n"),
		PrintedCase(
			#"my %h = a => 1, b => 2, c => 3; my @k = <a c>; my ($x, $y) = 5, 6; %h{@k} := ($x, $y); $y = 0; say %h<c>"#,
			"0\n"),
		PrintedCase(#"my @a = 1, 2, 3; my $r = (@a[1..2] := (7, 8)); say $r; say @a"#, "(7 8)\n[1 7 8]\n"),
		// A literal list of indexes binds element by element, as any other iterable index does.
		PrintedCase(#"my @a = 1, 2, 3; @a[0, 1] := (5, 6); say @a"#, "[5 6 3]\n"), // spec
		PrintedCase(#"my @a = 1, 2, 3; @a[2, 0] := (5, 6); say @a"#, "[6 2 5]\n"), // spec
		PrintedCase(#"my %h = a => 1, b => 2; %h<a b> := (5, 6); say %h<a>; say %h<b>"#, "5\n6\n"),
		// `**` takes no binding.
		PrintedCase(#"my @a = 1, 2; try { @a[**] := 1 }; say $!.^name; say @a"#, "X::Bind::Slice\n[1 2]\n"),
	]

	static let listValueCases: [PrintedCase] = [
		PrintedCase("my $y; $y := 3, 4; say $y.raku", "(3, 4)\n"),
		PrintedCase("my @b = 0,1,2; @b[1] := 7, 8; say @b.raku", "[0, (7, 8), 2]\n"),
		PrintedCase("my %h; %h<a> := 1, 2; say %h.raku", "{:a((1, 2))}\n"),
		PrintedCase("my ($x, $y); $y := $x = 3, 4; say $x; say $y.raku", "3\n(3, 4)\n"),
		PrintedCase("my ($a, $b); $a := $b := 3; say $a, $b", "33\n"),
		PrintedCase("my $a; sub f($x) { say $x.elems }; f($a := 1, 2)", "2\n"),
		PrintedCase("my $a; say (0, $a := 1, 2).raku", "(0, (1, 2))\n"),
		PrintedCase("my $a; $a := 1, 2 if 1; say $a.raku", "(1, 2)\n"),
		PrintedCase("my $a; $a := 1, 2 or die; say $a.raku", "(1, 2)\n"),
		PrintedCase("my $a; my $z = $a := 2, 3; say $z; say $a", "2\n2\n"),
		PrintedCase(#"my @a = 11..15; @a[1..*] := "a"...*; say @a.raku"#, "[11, \"a\", \"b\", \"c\", \"d\"]\n"),
	]

	@Test("the value of a binding is the whole list behind it", arguments: ElementBindingProgramTests.listValueCases)
	func listValues(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	@Test("a slice with an iterable index binds one element after the other", arguments: ElementBindingProgramTests.sliceCases)
	func slices(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let refusedCases: [PrintedCase] = [
		PrintedCase(
			#"my @a = 1, 2; my $x = 5; try { @a[*-1] := $x }; say $!.^name; say $!.message; say $! ~~ X::Bind; say $!.type.^name; say @a"#,
			"X::Bind::Slice\nCannot bind to Array slice\nFalse\nArray\n[1 2]\n"),
		// What decides is the kind of the index, not whether the element exists.
		PrintedCase(
			#"my @a = 1, 2; my $x = 5; try { @a[*-2] := $x }; say $!.^name; my @e; try { @e[*-1] := 42 }; say $!.^name; say @e.elems"#,
			"X::Bind::Slice\nX::Bind::Slice\n0\n"),
		PrintedCase(
			#"my @a = 1, 2; try { @a[*] := 1 }; say $!.^name; say $!.message; try { @a[{1}] := 1 }; say $!.^name"#,
			"X::Bind::Slice\nCannot bind to Array slice\nX::Bind::Slice\n"),
		PrintedCase(
			#"my %h = a => 1; try { %h{*} := 1 }; say $!.^name; say $!.message; say $!.type.^name; say $! ~~ X::Bind::Slice"#,
			"X::Bind::Slice\nCannot bind to Hash slice\nHash\nTrue\n"),
		// The empty slice is the narrower error.
		PrintedCase(
			#"my @a = 1, 2; try { @a[] := 1 }; say $!.^name; say $!.message; say $!.^mro.map(*.^name).join(' ')"#,
			"X::Bind::ZenSlice\nCannot bind to Array zen slice\nX::Bind::ZenSlice X::Bind::Slice Exception Any Mu\n"),
	]

	@Test("a slice whose index is a Callable or a Whatever cannot be bound", arguments: ElementBindingProgramTests.refusedCases)
	func refused(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

// MARK: Closures and splice

@Suite("Programs: closures and splice with bound variables")
struct BoundClosureProgramTests {
	static let cases: [PrintedCase] = [
		// A closure sees a variable bound again, not only a new value of the old container.
		PrintedCase(#"my $x = 1; my &c = { $x }; $x := 5; say c(); my $y = 7; $x := $y; $y = 8; say c()"#, "5\n8\n"),
		PrintedCase(
			#"my $x = 1; sub mk { -> { $x } }; my $c = mk(); $x := 5; say $c(); my $y = 9; $x := $y; say $c()"#,
			"5\n9\n"),
		// A variable bound to another one keeps the old container when the other one is bound anew.
		PrintedCase(#"my $x = 1; my $y := $x; $x := 3; say $y; say $x"#, "1\n3\n"),
		// `splice` moves elements without copying their containers.
		PrintedCase(
			#"my @a = 1, 2, 3; my $v = 20; @a[1] := $v; @a.splice(0, 1); $v = 99; say @a; @a[0] = 5; say $v"#,
			"[99 3]\n5\n"),
		PrintedCase(
			#"my @a = 1, 2, 3; my $v = 20; @a[1] := $v; @a.splice(1, 1, 8, 9); say @a; $v = 5; say @a"#,
			"[1 8 9 3]\n[1 8 9 3]\n"),
	]

	@Test("a closure sees a rebound variable and splice keeps the container that was bound", arguments: BoundClosureProgramTests.cases)
	func closures(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
