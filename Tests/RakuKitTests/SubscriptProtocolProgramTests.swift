// The methods behind `[]` and `{}` (`AT-KEY`, `EXISTS-POS` and their kin), on
// built-in containers, on a variable that holds nothing yet and on classes of
// the program, run as whole programs through the public API. A class records
// which of its methods were called.
//
// Expected values come from running the language.

import RakuKit
import Testing

private let positionalClass = #"my @l; class P does Positional { has @.v = 10, 20, 30; method AT-POS($i) is raw { @l.push("AT($i)"); @!v[$i] }; method EXISTS-POS($i) { @l.push("EXISTS($i)"); @!v[$i]:exists }; method ASSIGN-POS($i, $x) { @l.push("ASSIGN($i)"); @!v[$i] = $x }; method BIND-POS($i, \x) { @l.push("BIND($i)"); @!v[$i] := x }; method DELETE-POS($i) { @l.push("DELETE($i)"); @!v[$i]:delete }; method elems { @l.push("elems"); @!v.elems } }; my $p = P.new; "#

private let associativeClass = #"my @l; class A does Associative { has %.h = a => 1, b => 2; method AT-KEY($k) is raw { @l.push("AT($k)"); %!h{$k} }; method EXISTS-KEY($k) { @l.push("EXISTS($k)"); %!h{$k}:exists }; method ASSIGN-KEY($k, $v) { @l.push("ASSIGN($k)"); %!h{$k} = $v }; method BIND-KEY($k, \v) { @l.push("BIND($k)"); %!h{$k} := v }; method DELETE-KEY($k) { @l.push("DELETE($k)"); %!h{$k}:delete }; method keys { @l.push("keys"); %!h.keys.sort } }; my $a = A.new; "#

private let matrixClass = #"my @l; class M { method AT-POS(*@i) { @l.push("AT({@i.join(',')})"); 7 }; method ASSIGN-POS(*@a) { @l.push("ASSIGN({@a.join(',')})"); 5 }; method BIND-POS(*@a) { @l.push("BIND({@a.join(',')})"); 5 }; method EXISTS-POS(*@i) { @l.push("EXISTS({@i.join(',')})"); True }; method DELETE-POS(*@i) { @l.push("DELETE({@i.join(',')})"); 8 } }; my $m = M.new; "#

@Suite("Programs: subscripts of a positional class")
struct PositionalProtocolProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(positionalClass + #"say $p[0]; say $p["1"]; say $p[1.7]; say @l"#, "10\n20\n20\n[AT(0) AT(1) AT(1)]\n"),
		PrintedCase(positionalClass + #"say $p[*-1]; say @l"#, "30\n[elems AT(2)]\n"),
		PrintedCase(positionalClass + #"say $p[0,2].raku; say $p[1..5].raku; say @l"#, "(10, 30)\n(20, 30, Any, Any, Any)\n[AT(0) AT(2) AT(1) AT(2) AT(3) AT(4) AT(5)]\n"),
		PrintedCase(positionalClass + #"say $p[0,(1,2)].raku"#, "(10, (20, 30))\n"),
		PrintedCase(positionalClass + #"say $p[0..*].raku; say @l"#, "(10,)\n[AT(0)]\n"),
		PrintedCase(positionalClass + #"say $p[*].elems; say $p[].^name; say @l.elems"#, "1\nP\n0\n"),
		PrintedCase(positionalClass + #"$p[0] = 5; say $p.v[0]; say @l"#, "5\n[ASSIGN(0)]\n"),
		PrintedCase(positionalClass + #"$p[0] += 5; $p[1]++; say $p.v; say @l"#, "[15 21 30]\n[AT(0) AT(1)]\n"),
		PrintedCase(positionalClass + #"$p[0,1] = 5, 6; say $p.v; say @l"#, "[5 6 30]\n[AT(0) AT(1)]\n"),
		PrintedCase(positionalClass + #"my $x = 5; $p[0] := $x; $x = 6; say $p.v[0]; say @l"#, "6\n[BIND(0)]\n"),
		PrintedCase(positionalClass + #"say $p[0]:exists; say $p[0]:!exists; say $p[0,9]:exists; say @l"#, "True\nFalse\n(True False)\n[EXISTS(0) EXISTS(0) EXISTS(0) EXISTS(9)]\n"),
		PrintedCase(positionalClass + #"say $p[0]:delete; say @l"#, "10\n[DELETE(0)]\n"),
		PrintedCase(positionalClass + #"say $p[0,1]:delete; say @l"#, "(10 20)\n[elems DELETE(0) DELETE(1)]\n"),
		PrintedCase(positionalClass + #"say $p[0]:exists:delete; say @l"#, "True\n[EXISTS(0) DELETE(0)]\n"),
		PrintedCase(positionalClass + #"say $p[0]:k; say $p[0]:v; say $p[0]:kv; say $p[0]:p; say @l"#, "0\n10\n(0 10)\n0 => 10\n[EXISTS(0) EXISTS(0) AT(0) EXISTS(0) AT(0) EXISTS(0) AT(0)]\n"),
		PrintedCase(positionalClass + #"say ($p[9]:p).raku"#, "()\n"),
		PrintedCase(positionalClass + #"my @a := $p; say @a[1]; @a[1] = 9; say @a[1]; say @l"#, "20\n9\n[AT(1) ASSIGN(1) AT(1)]\n"),
		PrintedCase(positionalClass + #"my @a is P; say @a[0]; say @l"#, "10\n[AT(0)]\n"),
		PrintedCase(positionalClass + #"my @a := $p; try { @a = 1, 2 }; say $!.^name"#, "X::Assignment::RO\n"),
		PrintedCase(positionalClass + #"my $n = 0; $n++ for $p[*]; say $n"#, "1\n"),
		PrintedCase(positionalClass + #"try { $p[Inf] }; say $!.^name; try { $p["abc"] }; say $!.^name"#, "X::Numeric::CannotConvert\nX::Str::Numeric\n"),
	]

	@Test("each form of a subscript calls the methods of the class", arguments: PositionalProtocolProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: subscripts of an associative class")
struct AssociativeProtocolProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(associativeClass + #"say $a<a>; say $a{"b"}; say @l"#, "1\n2\n[AT(a) AT(b)]\n"),
		PrintedCase(associativeClass + #"say $a<a b>; say @l"#, "(1 2)\n[AT(a) AT(b)]\n"),
		PrintedCase(associativeClass + #"say $a{*}; say @l"#, "(1 2)\n[keys AT(a) AT(b)]\n"),
		PrintedCase(associativeClass + #"$a<a> = 5; say $a.h<a>; say @l"#, "5\n[ASSIGN(a)]\n"),
		PrintedCase(associativeClass + #"$a<a b> = 5, 6; say $a.h<a b>; say @l"#, "(5 6)\n[ASSIGN(a) ASSIGN(b)]\n"),
		PrintedCase(associativeClass + #"$a<a>++; say $a.h<a>; say @l"#, "2\n[AT(a)]\n"),
		PrintedCase(associativeClass + #"$a<x> //= 3; say $a.h<x>; say @l"#, "3\n[AT(x)]\n"),
		PrintedCase(associativeClass + #"$a<x><y> = 1; say $a.h<x><y>; say @l"#, "1\n[AT(x)]\n"),
		PrintedCase(associativeClass + #"$a<x>[2] = 1; say $a.h<x>.raku; say @l"#, "$[Any, Any, 1]\n[AT(x)]\n"),
		PrintedCase(associativeClass + #"$a<x>.push(1); say $a.h<x>.raku; say @l"#, "$[1]\n[AT(x)]\n"),
		PrintedCase(associativeClass + #"my $v = 5; $a<a> := $v; $v = 6; say $a.h<a>; say @l"#, "6\n[BIND(a)]\n"),
		PrintedCase(associativeClass + #"$a<a b> := (5, 6); say @l"#, "[BIND(a) BIND(b)]\n"),
		PrintedCase(associativeClass + #"say $a<a x>:exists; say @l"#, "(True False)\n[EXISTS(a) EXISTS(x)]\n"),
		PrintedCase(associativeClass + #"say $a<a>:delete; say $a.h.keys.sort; say @l"#, "1\n(b)\n[DELETE(a)]\n"),
		PrintedCase(associativeClass + #"say $a<a b>:delete; say @l"#, "(1 2)\n[DELETE(a) DELETE(b)]\n"),
		PrintedCase(associativeClass + #"say $a<a>:p; say ($a<x>:p).raku; say @l"#, "a => 1\n()\n[EXISTS(a) AT(a) EXISTS(x)]\n"),
		PrintedCase(associativeClass + #"say $a<a>:k; say $a<a>:kv; say $a<a>:v; say @l"#, "a\n(a 1)\n1\n[EXISTS(a) EXISTS(a) AT(a) EXISTS(a) AT(a)]\n"),
		PrintedCase(associativeClass + #"say $a<a>:exists:delete; say @l"#, "True\n[EXISTS(a) DELETE(a)]\n"),
		PrintedCase(associativeClass + #"my %h := $a; %h<z> = 9; say %h<z>; say @l"#, "9\n[ASSIGN(z) AT(z)]\n"),
		PrintedCase(associativeClass + #"my %h is A; say %h<a>; say @l"#, "1\n[AT(a)]\n"),
		PrintedCase(associativeClass + #"say $a{}.^name; say @l.elems"#, "A\n0\n"),
	]

	@Test("each form of a subscript calls the methods of the class", arguments: AssociativeProtocolProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: subscripts of several dimensions on a class")
struct DimensionProtocolProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(matrixClass + #"say $m[0;1]; say $m[0;1;2]; say @l"#, "7\n7\n[AT(0,1) AT(0,1,2)]\n"),
		PrintedCase(matrixClass + #"$m[0;1] = 5; say @l"#, "[ASSIGN(0,1,5)]\n"),
		PrintedCase(matrixClass + #"my $x = 5; $m[0;1] := $x; say @l"#, "[BIND(0,1,5)]\n"),
		PrintedCase(matrixClass + #"say $m[0;1]:exists; say @l"#, "True\n[EXISTS(0,1)]\n"),
		PrintedCase(matrixClass + #"say $m[0;1]:delete; say @l"#, "8\n[DELETE(0,1)]\n"),
		PrintedCase(positionalClass + #"try { $p[0;1] }; say $!.^name"#, "X::AdHoc\n"),
	]

	// The syntax tree does not keep the dimensions apart from nested
	// subscripts yet, so the class sees one call for each index.
	@Test(
		"indexes of several dimensions go to one call",
		.disabled("the dimensions of a subscript are not kept in the syntax tree yet"),
		arguments: DimensionProtocolProgramTests.cases
	)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: subscripts of a class without the methods")
struct MissingSubscriptMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"class N { }; my $n = N.new; say $n[0] === $n; say $n[*-1] === $n; say $n[0;0] === $n"#, "True\nTrue\nTrue\n"),
		PrintedCase(#"class N { }; my $f = N.new[1]; say $f.^name; say $f.exception.^name; say $f.exception.message; $f.so"#, "Failure\nX::OutOfRange\nIndex out of range. Is: 1, should be in 0..0\n"),
		PrintedCase(#"class N { }; my $n = N.new; say $n[0]:exists; say $n[1]:exists; my $t = N; say $t[0]:exists"#, "True\nFalse\nFalse\n"),
		PrintedCase(#"class N { }; my $f = N.new[0]:delete; say $f.exception.message; $f.so"#, "Can not remove elements from a N\n"),
		PrintedCase(#"class N { }; try { N.new[0] = 1 }; say $!.^name; try { N.new[1] = 1 }; say $!.^name"#, "X::Assignment::RO\nX::OutOfRange\n"),
		PrintedCase(#"class N { }; try { N.new[0] := 1 }; say $!.^name"#, "X::Bind\n"),
		PrintedCase(#"class N { }; my $f = N.new<a>; say $f.^name; say $f.exception.message; $f.so"#, "Failure\nType N does not support associative indexing.\n"),
		PrintedCase(#"class N does Associative { }; my $f = N.new<a>; say $f.exception.message; $f.so"#, "Associative indexing implementation missing from type N\n"),
		PrintedCase(#"class N { }; try { N.new<a> = 1 }; say $!.^name; say $!.message"#, "X::AdHoc\nType N does not support associative indexing.\n"),
		PrintedCase(#"class N { }; say N.new<a>:exists; my $f = N.new<a>:delete; say $f.exception.message; $f.so"#, "False\nCan not remove values from a N\n"),
		PrintedCase(#"class N { }; try { N.new<a> := 1 }; say $!.^name"#, "X::Bind\n"),
		PrintedCase(#"class N { }; try { my @a := N.new }; say $!.^name; try { my %h := N.new }; say $!.^name"#, "X::TypeCheck::Binding\nX::TypeCheck::Binding\n"),
		PrintedCase(#"class K { method AT-POS($i) { $i * 2 } }; say K.new[3]; say K.new[1,2]; try { K.new[3] = 1 }; say $!.^name"#, "6\n(2 4)\nX::Assignment::RO\n"),
		PrintedCase(#"class K { method AT-KEY($k) { "v$k" } }; say K.new<x>; say K.new<x>:exists; try { K.new<x> = 1 }; say $!.^name"#, "vx\nFalse\nX::Assignment::RO\n"),
		PrintedCase(#"class R { has @.a = 1, 2; method AT-POS($i) is raw { @!a[$i] } }; my $r = R.new; $r[0] = 5; say $r.a"#, "[5 2]\n"),
		PrintedCase(#"say 5[0]; say 5[1].^name; try { 5[0] = 1 }; say $!.^name"#, "5\nFailure\nX::Assignment::RO\n"),
	]

	@Test("what Any answers stands in for a missing method", arguments: MissingSubscriptMethodProgramTests.cases)
	func missing(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: the subscript methods of hashes and arrays")
struct BuiltinSubscriptMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my %h = a => 1; say %h.AT-KEY("a"); say %h.EXISTS-KEY("a"); say %h.AT-KEY("zz").raku; say %h.elems"#, "1\nTrue\nAny\n1\n"),
		PrintedCase(#"my %h; %h.ASSIGN-KEY("a", 2); say %h.raku; say %h.DELETE-KEY("a"); say %h.raku"#, "{:a(2)}\n2\n{}\n"),
		PrintedCase(#"my %h; my $v = 5; %h.BIND-KEY("a", $v); $v = 6; say %h<a>"#, "6\n"),
		PrintedCase(#"my %h = a => 1; %h.AT-KEY("a") = 9; say %h<a>"#, "9\n"),
		PrintedCase(#"my %h = "a b" => 1; say %h.AT-KEY(<a b>).raku"#, "1\n"),
		PrintedCase(#"my $m = Map.new((a => 1)); say $m.AT-KEY("a"); say $m.EXISTS-KEY("b"); try { $m.ASSIGN-KEY("a", 5) }; say $!.^name"#, "1\nFalse\nX::AdHoc\n"),
		PrintedCase(#"my $m = Map.new((a => 1)); try { $m.BIND-KEY("a", 5) }; say $!.^name; say $!.message; my $f = $m.DELETE-KEY("a"); say $f.exception.message; $f.so"#, "X::Bind\nCannot bind to Map\nCan not remove values from a Map\n"),
		PrintedCase(#"my %i is default(7); say %i.DELETE-KEY("a")"#, "7\n"),
		PrintedCase(#"my @a = 1, 2, 3; say @a.AT-POS(1); say @a.EXISTS-POS(2); say @a.EXISTS-POS(3); say @a.EXISTS-POS(-1)"#, "2\nTrue\nFalse\nFalse\n"),
		PrintedCase(#"my @a = 1, 2; @a.ASSIGN-POS(3, 4); say @a.raku; say @a.DELETE-POS(0); say @a.raku"#, "[1, 2, Any, 4]\n1\n[Any, 2, Any, 4]\n"),
		PrintedCase(#"my @a = 1, 2; my $v = 5; @a.BIND-POS(0, $v); $v = 6; say @a[0]"#, "6\n"),
		PrintedCase(#"my @a = 1, 2; try { @a.AT-POS(-1) }; say $!.^name; try { @a.ASSIGN-POS(-1, 5) }; say $!.^name"#, "X::OutOfRange\nX::OutOfRange\n"),
		PrintedCase(#"my @a = 1, 2; say @a.DELETE-POS(9).raku; my Int @i; say @i.DELETE-POS(9).raku"#, "Any\nInt\n"),
		PrintedCase(#"my @b = [1, 2], [3]; say @b.AT-POS(0, 1); say @b.EXISTS-POS(1, 1); @b.ASSIGN-POS(0, 1, 9); say @b.raku"#, "2\nFalse\n[[1, 9], [3]]\n"),
		PrintedCase(#"my $l = (1, 2); say $l.AT-POS(1); say $l.EXISTS-POS(2); try { $l.ASSIGN-POS(0, 5) }; say $!.^name"#, "2\nFalse\nX::Assignment::RO\n"),
		PrintedCase(#"say 5.EXISTS-POS(0); say 5.EXISTS-POS(1); say Any.EXISTS-POS(0)"#, "True\nFalse\nFalse\n"),
	]

	@Test("the methods do what the subscripts do", arguments: BuiltinSubscriptMethodProgramTests.cases)
	func methods(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: subscript methods on a variable that holds nothing yet")
struct UnsetVariableSubscriptMethodProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my $a; $a.ASSIGN-KEY("a", 1); say $a.raku"#, "${:a(1)}\n"),
		PrintedCase(#"my $a; $a.ASSIGN-POS(2, 1); say $a.raku"#, "$[Any, Any, 1]\n"),
		PrintedCase(#"my $a; say $a.AT-KEY("a").raku; say $a.raku; say $a.EXISTS-KEY("a"); say $a.raku"#, "Any\nAny\nFalse\nAny\n"),
		PrintedCase(#"my $a; say $a.DELETE-KEY("a").raku; say $a.raku"#, "Nil\nAny\n"),
		PrintedCase(#"my $x; my $y = 1; say $x.BIND-POS(0, $y); say $x.^name; say $x.raku; $y = 2; say $x[0]"#, "1\nArray\n$[1]\n2\n"),
		PrintedCase(#"my $x; my $y = 1; say $x.BIND-KEY("a", $y); say $x.^name; say $x<a>:exists; $y = 2; say $x<a>"#, "1\nHash\nTrue\n2\n"),
	]

	@Test("writing makes the container, reading leaves the variable as it was", arguments: UnsetVariableSubscriptMethodProgramTests.cases)
	func unset(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
