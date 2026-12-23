// Subscripts of several dimensions (`@a[1;2]`, `%h{'a';'b'}`) on plain,
// shaped and natively typed containers, and the methods they call on a class
// of the program, run as whole programs through the public API.
//
// Expected values come from running the language. Two forms the language
// refuses are wanted to work: a star in a dimension of an array with a shape,
// and a string as an index of one. Binding binds the variable, not a copy.

import RakuKit
import Testing

@Suite("Programs: several dimensions of a plain array")
struct PlainDimensionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a; @a[1;2] = 5; say @a.raku; say @a[1;2]; say @a[0;0].raku"#, "[Any, [Any, Any, 5]]\n5\nAny\n"),
		PrintedCase(#"my @a; @a[0;0] += 2; @a[0;0]++; @a[0;1] //= 7; say @a.raku"#, "[[3, 7],]\n"),
		PrintedCase(#"my @a; push @a[0;1], 3; @a[1;0].push(4); say @a.raku"#, "[[Any, [3]], [[4],]]\n"),
		PrintedCase(#"my @a = [[0, 0],]; (@a[0;0], @a[0;1]) = 1, 2; say @a.raku"#, "[[1, 2],]\n"),
		PrintedCase(#"my @a; @a[0;1][2] = 5; @a[0;0]<x> = 1; say @a.raku"#, "[[{:x(1)}, [Any, Any, 5]],]\n"),
		PrintedCase(#"my @a = [[0, 0],]; my $x = 1; @a[0;1] := $x; $x = 2; say @a[0;1]; @a[0;1] = 3; say $x"#, "2\n3\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; say "@a[0;1]"; say @a[1;0]:exists; say @a[1;5]:exists; say @a[0;1]:delete; say @a.raku"#, "2\nTrue\nFalse\n2\n[[1], [3, 4]]\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; say @a[0;1]:k; say @a[0;1]:v; say @a[0;1]:kv; say @a[0;1]:p"#, "(0 1)\n2\n((0 1) 2)\n(0 1) => 2\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; say (@a[0;5]:v).raku; say (@a[5;0]:k).raku; say @a[0;1]:!v"#, "()\n()\n2\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; say @a[*;0]; say @a[0;*]; say @a[*-1;0]; say @a[1;*-1]; say @a[0,1;1]"#, "(1 3)\n(1 2)\n(3)\n(4)\n(2 4)\n"),
		PrintedCase(#"my @a = [1, 2], [3, 4]; my $w = *; my $c = *-1; say @a[$w;0]; say @a[$c;$c]"#, "(1 3)\n(4)\n"),
	]

	@Test("each index goes one level down", arguments: PlainDimensionProgramTests.cases)
	func plain(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: several keys of a hash")
struct HashKeyDimensionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my %h; %h{'a';'b'} = 1; say %h.raku; say %h{'a';'b'}; say "%h{'a';'b'}""#, "{:a(${:b(1)})}\n(1)\n1\n"),
		PrintedCase(#"my %h = a => {b => 1}, c => {b => 2}; say %h{<a c>;'b'}; say %h{*;'b'}.sort"#, "(1 2)\n(1 2)\n"),
		PrintedCase(#"my %h = a => {b => 1}; say %h{'a';'b'}:exists; say %h{'a';'z'}:exists"#, "True\nFalse\n"),	]

	@Test("each key goes one level down", arguments: HashKeyDimensionProgramTests.cases)
	func keys(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

@Suite("Programs: several dimensions of an array with a shape")
struct ShapedDimensionProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(#"my @a[2;2]; @a[0;1] = 5; @a[0;1] += 2; @a[0;1]++; say @a[0;1]; say "@a[0;1]""#, "8\n8\n"),
		PrintedCase(#"my @a[2;2]; say (@a[0;0] = 3); say @a[0;0]; my $x := @a[1;1]; $x = 4; say @a[1;1]"#, "3\n3\n4\n"),
		PrintedCase(#"my @a[2;2]; my $x = 1; @a[0;1] := $x; $x = 2; say @a[0;1]; @a[0;1] = 3; say $x"#, "2\n3\n"),
		PrintedCase(#"my @a[2;2]; @a[0;0] := 1; try { @a[0;0] = 2 }; say $!.defined; say @a[0;0]"#, "True\n1\n"),
		PrintedCase(#"my @a[2;2]; @a[0;0] = Nil; say @a[0;0]:exists; @a[0;1] = Any; say @a[0;1]:exists; say @a[1;0]:exists"#, "True\nTrue\nFalse\n"),
		PrintedCase(#"my @a[2;2]; @a[0;1] = 5; say @a[0;1]:delete; say @a[0;1]:exists; say @a[1;0]:delete; say @a.shape"#, "5\nFalse\nNil\n(2 2)\n"),
		PrintedCase(#"my @a[2;2]; @a[0;1] = 5; say @a[0;1]:k; say @a[0;1]:v; say @a[0;1]:kv; say @a[0;1]:p; say @a[0;1]:!exists"#, "(0 1)\n5\n((0 1) 5)\n(0 1) => 5\nFalse\n"),
		PrintedCase(#"my @a[2;2]; say (@a[1;1]:k).raku; say (@a[1;1]:v).raku; say (@a[5;0]:kv).raku; say (@a[5;0]:p).raku"#, "()\n()\n()\n()\n"),
		PrintedCase(#"my @a[2;2]; @a[0;1] = 5; my $p = @a[0;1]:p; $p.value = 9; say @a[0;1]"#, "9\n"),
		PrintedCase(#"my @a[2;2]; try { @a[0;1]:exists:k }; say $!.defined; try { @a[0;1]:zork }; say $!.defined"#, "True\nTrue\n"),
		PrintedCase(#"my @a[2;2]; @a['0';'0'] = 42; say @a[0;0]; say @a['0';'0']; @a[1.5;0] = 7; say @a[1;0]"#, "42\n42\n7\n"),
		PrintedCase(#"my @arr[2;2] = <a b>, <c d>; say @arr[*;0]; say @arr[0;*]; say @arr[*;*]"#, "(a c)\n(a b)\n(a b c d)\n"),
		PrintedCase(#"my @a[2;3] = <a b c>, <d e f>; say @a[*-1;0]; say @a[0;*-1]; say @a[*;*-1]; say @a[1;0,2]"#, "(d)\n(c)\n(c f)\n(d f)\n"),
		PrintedCase(#"my @a[2;2] = <a b>, <c d>; my $w = *; my $c = *-1; say @a[$w;1]; say @a[$c;$c]"#, "(b d)\n(d)\n"),
		PrintedCase(#"my @a[2;2] = <a b>, <c d>; my &f = *[1;0]; say f(@a); say (*[0;1])(@a)"#, "c\nb\n"),
		PrintedCase(#"my @a[2;2] = <a b>, <c d>; say @a[*].raku; say @a[].shape"#, "(\"a\", \"b\", \"c\", \"d\")\n(2 2)\n"),
		PrintedCase(#"my @a[2;2]; @a[0;1;0] = 5; say @a[0;1].raku; say @a[0;1;0]:exists"#, "$[5]\nTrue\n"),
	]

	@Test("as many indices as the shape has pick one element", arguments: ShapedDimensionProgramTests.cases)
	func shaped(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let nativeCases: [PrintedCase] = [
		PrintedCase(#"my int @a[2;2]; @a[0;1] = 5; @a[0;1] += 2; @a[0;1]++; say @a[0;1]; say @a[1;1]:exists; say @a[2;0]:exists"#, "8\nTrue\nFalse\n"),
		PrintedCase(#"my int @a[2;2]; say @a[0;1]:k; say @a[0;1]:v; say @a[0;1]:kv; say @a[0;1]:p"#, "(0 1)\n0\n((0 1) 0)\n(0 1) => 0\n"),
		PrintedCase(#"my int @a[2;2] = (1, 2), (3, 4); say @a[*;0]; say @a[*-1;*-1]; say @a['0';'1']"#, "(1 3)\n(4)\n2\n"),
		PrintedCase(#"sub f($x is rw) { $x = 9 }; my int @a[2;2]; f(@a[1;0]); say @a[1;0]"#, "9\n"),
		PrintedCase(#"my int @a = 1, 2; say @a[1;0]; try { @a[0;0] = 1 }; say $!.^name"#, "2\nX::Assignment::RO\n"),
	]

	@Test("the indices of a native array with a shape", arguments: ShapedDimensionProgramTests.nativeCases)
	func native(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

private let logged = #"my @l; my %s; class M { method AT-POS(*@i) is raw { @l.push("AT({@i.join(',')})"); %s{@i.join(',')} }; method ASSIGN-POS(*@a) { @l.push("ASSIGN({@a.join(',')})"); 50 }; method BIND-POS(*@a) { @l.push("BIND({@a.join(',')})"); 60 }; method EXISTS-POS(*@i) { @l.push("EXISTS({@i.join(',')})"); True }; method DELETE-POS(*@i) { @l.push("DELETE({@i.join(',')})"); 8 } }; my $m = M.new; "#

private let rows = #"my @l; class R { has @.v = [1, 2], [3, 4]; method elems { @l.push("elems"); 2 }; method AT-POS($i) is raw { @l.push("AT($i)"); @!v[$i] } }; my $r = R.new; "#

private let single = #"my @l; class S { has @.v = [1, 2], [3, 4]; method AT-POS($i) is raw { @l.push("AT($i)"); @!v[$i] } }; my $s = S.new; "#

@Suite("Programs: what several dimensions call on a class")
struct DimensionCallProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(logged + #"$m[0;1]++; say %s{"0,1"}; say @l"#, "1\n[AT(0,1)]\n"),
		PrintedCase(logged + #"$m[0;1] += 5; $m[1;1] //= 6; say %s{"0,1"}; say %s{"1,1"}; say @l"#, "5\n6\n[AT(0,1) AT(1,1)]\n"),
		PrintedCase(logged + #"$m[0;1].push(3); say %s{"0,1"}.raku; say @l"#, "$[3]\n[AT(0,1)]\n"),
		PrintedCase(logged + #"my $z; ($m[0;1], $z) = 3, 4; say %s{"0,1"}; say @l"#, "3\n[AT(0,1)]\n"),
		PrintedCase(logged + #"my $x := $m[0;1]; $x = 2; say %s{"0,1"}; say @l"#, "2\n[AT(0,1)]\n"),
		PrintedCase(logged + #"say ($m[0;1] = 7); say @l"#, "50\n[ASSIGN(0,1,7)]\n"),
		PrintedCase(logged + #"say ($m[0;1] := 7); say @l"#, "60\n[BIND(0,1,7)]\n"),
		PrintedCase(logged + #"say $m[0;1]:exists; say $m[0;1]:!exists; say @l"#, "True\nFalse\n[EXISTS(0,1) EXISTS(0,1)]\n"),
		PrintedCase(logged + #"say $m[0;1]:delete; say @l"#, "8\n[DELETE(0,1)]\n"),
		PrintedCase(logged + #"%s{"0,1"} = 5; say $m[0;1]:k; say $m[0;1]:v; say $m[0;1]:kv; say $m[0;1]:p; say @l"#, "(0 1)\n5\n((0 1) 5)\n(0 1) => 5\n[EXISTS(0,1) EXISTS(0,1) AT(0,1) EXISTS(0,1) AT(0,1) EXISTS(0,1) AT(0,1)]\n"),
		PrintedCase(logged + #"$m[0;1;2]; $m[0;1;2;3] = 1; say @l"#, "[AT(0,1,2) ASSIGN(0,1,2,3,1)]\n"),
		PrintedCase(logged + #"my $i = -1; $m["0";1]; $m[1.7;1]; $m[$i;0]; say @l"#, "[AT(0,1) AT(1,1) AT(-1,0)]\n"),
		PrintedCase(rows + #"say $r[*;1]; say @l"#, "(2 4)\n[elems AT(0) AT(1)]\n"),
		PrintedCase(rows + #"say $r[*-1;1]; say @l"#, "(4)\n[elems AT(1)]\n"),
		PrintedCase(rows + #"say $r[1;0,1]; say @l"#, "(3 4)\n[AT(1)]\n"),
		PrintedCase(rows + #"my $w = *; my $c = *-1; say $r[$w;0]; say $r[$c;0]; say @l"#, "(1 3)\n(3)\n[elems AT(0) AT(1) elems AT(1)]\n"),
		PrintedCase(single + #"try { $s[1;0] }; say $!.^name; try { $s[1;0]++ }; say $!.^name"#, "X::AdHoc\nX::AdHoc\n"),
		PrintedCase(single + #"$s[1;0] = 9; say $s.v[1]; say @l"#, "[9 4]\n[AT(1)]\n"),
		PrintedCase(single + #"my $x = 7; $s[1;1] := $x; $x = 8; say $s.v[1]; say @l"#, "[3 8]\n[AT(1)]\n"),
		PrintedCase(single + #"say $s[1;0]:delete; say @l"#, "3\n[AT(1)]\n"),	]

	@Test("the class gets all the indices in one call", arguments: DimensionCallProgramTests.cases)
	func calls(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
