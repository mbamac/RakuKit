// Typed arrays and hashes (`my Int @a`, `Array[Int]`, `my Int %h`), run as
// whole programs through the public API: the name of the type, the refusal of
// a value of another type by every way of writing, binding of an element, a
// type object in a variable and the compatibility of the types.
//
// Expected values come from running the language. Where the language dies
// with an unrelated error (binding a value of another type, writing into an
// undefined `Array[Int]` or `Hash[Int]` scalar), the values are those the
// typed container gives elsewhere.

import RakuKit
import Testing

@Suite("Programs: declaring a typed array")
struct TypedArrayDeclarationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int @a; say @a.^name; say @a.of.^name; say @a[0].^name; say @a.default.^name"#, "Array[Int]\nInt\nInt\nInt\n"),
		PrintedCase(#"my @a of Int = 1; say @a.raku"#, "Array[Int].new(1)\n"),
		PrintedCase(#"say Array[Int].new(1, 2).raku; say Array[Int] === Array[Int]; say Array[Int].new(1) ~~ Array"#, "Array[Int].new(1, 2)\nTrue\nTrue\n"),
		PrintedCase(#"my Array[Int] @a; say @a.^name; my Array of Int @b; say @b.^name"#, "Array[Array[Int]]\nArray[Array[Int]]\n"),
		PrintedCase(#"my Int @a; @a[2] = 1; say @a.raku; say @a"#, "Array[Int].new(Int, Int, 1)\n[(Int) (Int) 1]\n"),
		PrintedCase(#"my Mu @m; say @m.^name; say @m[0].^name; my Any @y; say @y.^name; my @p; say @p.of.^name"#, "Array\nMu\nArray[Any]\nMu\n"),
		PrintedCase(#"my Int:D @a = 1; say @a.^name; say @a[5].^name; try { @a[0] = Nil }; say $!.^name; say @a"#, "Array[Int:D]\nInt\nX::TypeCheck::Assignment\n[1]\n"),
		PrintedCase(#"subset P of Int where * > 0; my P @a = 1; say @a.^name; say @a[3].^name; try { @a.push(-1) }; say $!.^name; say @a"#, "Array[P]\nP\nX::TypeCheck::Assignment\n[1]\n"),
		PrintedCase(#"my Int() @a; @a.push("3"); say @a.^name; say @a[0].^name"#, "Array[Int(Any)]\nInt\n"),
		PrintedCase(#"our Int @a = 1; say @a.^name; try { @a.push("x") }; say $!.^name"#, "Array[Int]\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"module M { our Int @b = 2 }; say @M::b; say @M::b.^name"#, "[2]\nArray[Int]\n"),
		PrintedCase(#"class C { has Int @.a }; my $c = C.new(a => (1, 2)); say $c.a.^name; say $c.a; try { $c.a.push("x") }; say $!.^name"#, "Array[Int]\n[1 2]\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"my Int @a .= new(1, 2, 3); say @a.^name; say @a"#, "Array[Int]\n[1 2 3]\n"),
		PrintedCase(#"my Int %h .= new; say %h.^name; my @p .= push(3); say @p"#, "Hash[Int]\n[3]\n"),
	]

	@Test("a typed array knows the type of its elements", arguments: TypedArrayDeclarationProgramTests.cases)
	func declared(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a value of another type in a typed array")
struct TypedArrayRefusalProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int @a = 1, 2; try { @a = 3, "x" }; say $!.^name; say $!.message; say @a"#, "X::TypeCheck::Assignment\nType check failed in assignment to @a; expected Int but got Str (\"x\")\n[1 2]\n"),
		PrintedCase(#"my Int @a = 1; try { @a[0] = "x" }; say $!.^name; say $!.got; say $!.expected.^name; try { @a[3] = "x" }; say @a.elems"#, "X::TypeCheck::Assignment\nx\nInt\n1\n"),
		PrintedCase(#"subset S of Int where * < 3; my S @a = 2; try { @a[0]++ }; say $!.^name; try { @a[0] += 5 }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\nX::TypeCheck::Assignment\n[2]\n"),
		PrintedCase(#"my Int @a = 1; try { $_ = "x" for @a }; say $!.^name; try { @a.ASSIGN-POS(0, "x") }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\nX::TypeCheck::Assignment\n[1]\n"),
		PrintedCase(#"my Int @a = 1, 2; try { @a[0,1] = 9, "x" }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\n[9 2]\n"),
		PrintedCase(#"my Int @a = 1; try { @a.push(2, "x") }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(#"my Int @a = 1; try { @a.append((2, "x")) }; say $!.^name; say @a"#, "X::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(#"my Int @a = 1; try { @a.unshift(2, "x") }; say $!.^name; say @a; try { @a.prepend(2, "x") }; say @a"#, "X::TypeCheck::Assignment\n[1]\n[1]\n"),
		PrintedCase(#"my Int @a = 1; try { @a.splice(0, 1, "x") }; say $!.^name; say $!.action; say $!.got.^name; say @a"#, "X::TypeCheck::Splice\nsplice\nStr\n[1]\n"),
		PrintedCase(#"try { Array[Int].new(1, "x") }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"my @s = 1, "x"; try { my Int @a = @s }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"my Int @a; try { @a.push((1, 2)) }; say $!.^name; @a.append((1, 2)); say @a"#, "X::TypeCheck::Assignment\n[1 2]\n"),
		PrintedCase(#"my Int @a = 1; @a[0] = Nil; say @a; @a.push(Nil); @a.push(Int); say @a"#, "[(Int)]\n[(Int) (Int) (Int)]\n"),
		PrintedCase(#"my Int @a; try { @a.push(Any) }; say $!.^name; say @a.elems"#, "X::TypeCheck::Assignment\n0\n"),
		PrintedCase(#"my Int @a = 1, 2, 3; say @a[1]:delete; say @a[1]; say @a[9]:delete; say @a.elems"#, "2\n(Int)\n(Int)\n3\n"),
		PrintedCase(#"my Int @a = 1..Inf; say @a[2]; say @a.is-lazy"#, "3\nTrue\n"),
		PrintedCase(#"my Array of Int @x; @x[0].push: 3; say @x; try { @x[0].push: "foo" }; say $!.^name; try { @x.push: 8 }; say $!.^name"#, "[[3]]\nX::TypeCheck::Assignment\nX::TypeCheck::Assignment\n"),
	]

	@Test("every way of writing refuses a value of another type", arguments: TypedArrayRefusalProgramTests.cases)
	func refused(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: binding an element of a typed container")
struct TypedElementBindingProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int $x = 1; my Int @a; @a[0] := $x; $x = 5; say @a[0]; @a[0] = 7; say $x"#, "5\n7\n"),
		PrintedCase(#"my $y = 6; my Int @a; @a[2] := $y; $y = "str"; say @a[2]; @a[2] = "z"; say $y"#, "str\nz\n"),
		PrintedCase(#"my Int @a = 1; try { @a[0] := "foo" }; say $!.^name; say $!.symbol; say @a"#, "X::TypeCheck::Binding::Parameter\nvalue\n[1]\n"),
		PrintedCase(#"my Int @a = 1; my Str $s = "s"; try { @a[0] := $s }; say $!.^name; try { @a[0] := Nil }; say $!.^name; my $u; try { @a[0] := $u }; say $!.^name; say @a"#, "X::TypeCheck::Binding::Parameter\nX::TypeCheck::Binding::Parameter\nX::TypeCheck::Binding::Parameter\n[1]\n"),
		PrintedCase(#"my Int @a; try { @a.BIND-POS(0, "x") }; say $!.^name; say @a.elems"#, "X::TypeCheck::Binding::Parameter\n0\n"),
		PrintedCase(#"my Int @a; @a[0] := 5; say @a; try { @a[0] = 6 }; say $!.defined; say @a"#, "[5]\nTrue\n[5]\n"),
		PrintedCase(#"my Int @a; @a[0] := Int; say @a"#, "[(Int)]\n"),
		PrintedCase(#"my Int %h; try { %h<a> := "b" }; say $!.^name; say $!.symbol; say %h.elems"#, "X::TypeCheck::Binding::Parameter\nvalue\n0\n"),
		PrintedCase(#"my Int %h; my Int $x = 1; %h<a> := $x; $x = 2; say %h<a>; try { %h.BIND-KEY("b", "c") }; say $!.^name"#, "2\nX::TypeCheck::Binding::Parameter\n"),
		PrintedCase(#"try { Hash[Int,Any].new("a", "b") }; say $!.defined"#, "True\n"),
	]

	@Test("binding checks the type of the value", arguments: TypedElementBindingProgramTests.cases)
	func binding(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: a type object of a typed container in a variable")
struct TypedContainerVivificationProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Array[Int] $u; $u.push(1); say $u.^name; say $u"#, "Array[Int]\n[1]\n"),
		PrintedCase(#"my Array[Int] $u; $u.append(1, 2); say $u.^name; say $u"#, "Array[Int]\n[1 2]\n"),
		PrintedCase(#"my Array[Int] $u; try { $u.push("x") }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		PrintedCase(#"my Array[Int] $u; $u.unshift(1); say $u.^name; say $u"#, "Array[Int]\n[1]\n"),
		PrintedCase(#"my Array[Int] $u; $u[0] = 1; say $u.^name; say $u"#, "Array[Int]\n[1]\n"),
		PrintedCase(#"my Hash[Int] $u; $u<a> = 1; say $u.^name; say $u<a>"#, "Hash[Int]\n1\n"),
		PrintedCase(#"try { my Array[Int] $u = [1] }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
	]

	@Test("writing into the variable creates the typed container", arguments: TypedContainerVivificationProgramTests.cases)
	func vivified(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: what a typed array matches")
struct TypedArrayCompatibilityProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int @a; say @a ~~ Array; say @a ~~ Positional; say @a ~~ Positional[Int]; say @a ~~ Positional[Cool]; say @a ~~ Positional[Numeric]; say @a ~~ Array[Cool]; say @a ~~ Array[Numeric]"#, "True\nTrue\nTrue\nTrue\nTrue\nFalse\nFalse\n"),
		PrintedCase(#"my @a; say @a ~~ Positional[Int]; say @a ~~ Positional[Mu]; say [1] ~~ Positional[Int]; say (1, 2) ~~ Array"#, "False\nFalse\nFalse\nFalse\n"),
		PrintedCase(#"subset P of Int where * > 0; my P @a; say @a ~~ Positional[Int]; say @a ~~ Array[Int]"#, "True\nFalse\n"),
		PrintedCase(#"subset Q of Int; my Int @a; say @a ~~ Positional[Q]; my Array[Int] @b; say @b ~~ Positional[Positional]"#, "True\nTrue\n"),
		PrintedCase(#"sub f(Int @x) { @x.^name }; my Int @x = 1; say f(@x); my @y of Int; say f(@y)"#, "Array[Int]\nArray[Int]\n"),
		PrintedCase(#"sub f(Cool @x) { @x.elems }; my Int @x = 1; say f(@x)"#, "1\n"),
		// The copy is held to the type the parameter declares
		PrintedCase(#"sub f(Int @a is copy) { @a.^name }; my Int @x = 1; say f(@x)"#, "Array[Int]\n"),
		PrintedCase(#"sub f() returns Positional of Int { my Int @a = 1; @a }; say f()"#, "[1]\n"),
		PrintedCase(#"sub f() returns Positional of Int { [1] }; try { f() }; say $!.^name"#, "X::TypeCheck::Return\n"),
		PrintedCase(#"sub f(--> Array[Int]) { Array[Int].new(1) }; say f(); sub g() returns Array of Str { my @a = "a"; @a }; try { g() }; say $!.^name"#, "[1]\nX::TypeCheck::Return\n"),
		PrintedCase(#"sub f() returns Positional of Numeric { Array[Int].new(1) }; say f()"#, "[1]\n"),
	]

	@Test("an Array of a type matches the positional of a wider type and no other array", arguments: TypedArrayCompatibilityProgramTests.cases)
	func compatibility(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let attributeCases: [PrintedCase] = [
		PrintedCase(#"class C { has Array[Numeric] $.a }; say C.new(a => Array[Numeric].new(1)).a.^name; try { C.new(a => Array[Int].new(1)) }; say $!.^name"#, "Array[Numeric]\nX::TypeCheck::Assignment\n"),
		PrintedCase(#"class D { has Positional[Numeric] $.a }; say D.new(a => Array[Int].new(1)).a"#, "[1]\n"),
		PrintedCase(#"constant @x = Array[Numeric].new(1); say @x.^name; constant X = Array[Numeric].new(2); say X.^name"#, "Array[Numeric]\nArray[Numeric]\n"),
	]

	@Test("a parameterized array is the type of an attribute and of a constant", arguments: TypedArrayCompatibilityProgramTests.attributeCases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: typed hashes")
struct TypedHashRefusalProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my Int %h; say %h.^name; say %h<a>.^name; try { %h<a> = "x" }; say $!.^name; say %h.elems"#, "Hash[Int]\nInt\nX::TypeCheck::Assignment\n0\n"),
		PrintedCase(#"my %h{Int}; say %h.^name; say %h.keyof.^name; %h{3} = "a"; say %h{3}"#, "Hash[Any,Int]\nInt\na\n"),
		PrintedCase(#"say Hash[Int].new("a", 1).raku"#, "(my Int % = :a(1))\n"),
	]

	@Test("a typed hash refuses a value of another type", arguments: TypedHashRefusalProgramTests.cases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: typed arrays as parameters")
struct TypedArrayParameterProgramTests {
	static let cases: [PrintedCase] = [
		// A parameter `Int @x` asks for an array declared with the type,
		// whatever the elements are
		PrintedCase(#"sub f(Int @x) { 1 }; my $a = [1, 2]; try { f($a) }; say $!.^name; my @y = 1; my $b = @y; try { f($b) }; say $!.^name"#, "X::TypeCheck::Binding::Parameter\nX::TypeCheck::Binding::Parameter\n"),
		// So does `int @x`
		PrintedCase(#"sub f(int @x) { 1 }; my $a = Array[Int].new(1); try { f($a) }; say $!.^name; my $b = array[int8].new(1); try { f($b) }; say $!.^name"#, "X::TypeCheck::Binding::Parameter\nX::TypeCheck::Binding::Parameter\n"),
		// `multi` chooses by the type of the elements
		PrintedCase(#"multi f(Int @a) { "int" }; multi f(Str @a) { "str" }; multi f(@a) { "any" }; my Int @i; my Str @s; my @p; say f(@i), f(@s), f(@p)"#, "intstrany\n"),
		// An optional typed parameter without an argument is an empty array of
		// the type
		PrintedCase(#"sub f(Int @a?) { @a.^name ~ " " ~ @a.elems }; say f()"#, "Array[Int] 0\n"),
	]

	@Test("the declared type of the elements decides", arguments: TypedArrayParameterProgramTests.cases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: typed arrays, forms that are not right yet")
struct TypedArrayKnownGapProgramTests {
	static let cases: [PrintedCase] = [
		// A typed hash of a package cannot be declared
		PrintedCase(#"our Int %h = a => 1; say %h.^name; say %h<a>"#, "Hash[Int]\n1\n"),
		// A method `AT-POS` of a subclass of Array is not asked by a subscript
		// of an array declared `is` that class
		PrintedCase(#"my @l; class A is Array { method AT-POS(|c) { @l.push("AT" ~ c.raku); callsame } }; my @a is A = [1, 2], [3, 4]; say @a[1;0]; say @l"#, "3\n[AT\\(1, 0) AT\\(1)]\n"),
	]

	@Test("known gaps", arguments: TypedArrayKnownGapProgramTests.cases)
	func knownGap(_ testCase: PrintedCase) {
		withKnownIssue {
			try expectListProgram(testCase)
		}
	}
}
