// The adverbs of subscripts (`:exists`, `:delete`, `:k`, `:v`, `:kv`, `:p`
// and their negations) on hashes, arrays and objects that make the
// subscript themselves, and slices without an adverb, run as whole programs
// through the public API.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: subscript adverbs")
struct SubscriptAdverbProgramTests {
	static let hashCases: [PrintedCase] = [
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:exists; say %h<z>:exists; say %h<a>:!exists; say %h<z>:!exists", "True\nFalse\nFalse\nTrue\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a b z>:exists; say %h<a b z>:!exists", "(True True False)\n(False False True)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:exists(True); say %h<a>:exists(False); say %h<z>:exists(False)", "True\nFalse\nTrue\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:delete; say %h.keys.sort; say %h<a>:exists", "1\n(b c)\nFalse\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a b>:delete; say %h.keys.sort", "(1 2)\n(c)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<z>:delete.defined; say %h.elems", "False\n3\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a b c>:delete; say %h.elems", "(1 2 3)\n0\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:k; say %h<a>:v; say %h<a>:kv; say %h<a>:p", "a\n1\n(a 1)\na => 1\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a b>:k; say %h<a b>:v; say %h<a b>:kv; say %h<a b>:p", "(a b)\n(1 2)\n(a 1 b 2)\n(a => 1 b => 2)\n"),
		// A key that is not there is left out, unless the adverb is negated
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a z>:k; say %h<a z>:v; say %h<a z>:kv; say %h<a z>:p", "(a)\n(1)\n(a 1)\n(a => 1)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a z>:!k; say %h<a z>:!v; say %h<a z>:!kv; say %h<a z>:!p", "(a z)\n(1 (Any))\n(a 1 z (Any))\n(a => 1 z => (Any))\n"),
		// Adverbs combine
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a b>:delete:kv; say %h.keys.sort", "(a 1 b 2)\n(c)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:delete:k; say %h.keys.sort", "a\n(b c)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:delete:p; say %h.elems", "a => 1\n2\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:delete:v; say %h.elems", "1\n2\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<a>:exists:delete; say %h.elems", "True\n2\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h{'a','b'}:v; say %h{'a'}:exists; say %h{'q'}:exists", "(1 2)\nTrue\nFalse\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h{*}:k.sort; say %h{*}:v.sort", "(a b c)\n(1 2 3)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h<>:k.sort; say %h<>:v.sort", "(a b c)\n(1 2 3)\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; say %h{*}:p.sort", "(a => 1 b => 2 c => 3)\n"),
		// Adverbs that cannot go together or that nobody knows
		PrintedCase("my %h = a=>1,b=>2,c=>3; try { say %h<a>:k:v }; say $!.^name", "X::Adverb\n"),
		PrintedCase("my %h = a=>1,b=>2,c=>3; try { say %h<a>:foo }; say $!.^name", "X::Adverb\n"),
		// Nested, and in other statements
		PrintedCase(
			"my %h = a=>{b=>1}; say %h<a><b>:exists; say %h<a><c>:exists; say %h<x><b>:exists; say %h<a><b>:delete; say %h<a>.elems",
			"True\nFalse\nFalse\n1\n0\n"),
		PrintedCase("my %h = a=>1,b=>2; for %h<a b>:p -> $p { say $p.key ~ $p.value }", "a1\nb2\n"),
		PrintedCase("my %h = a=>1,b=>2; say %h<a b>:p.map({ .key }).sort", "(a b)\n"),
		PrintedCase("my %h = a=>1,b=>2; say (%h<a>:exists) && (%h<b>:exists)", "True\n"),
		PrintedCase("my %h = a=>1,b=>2; my $k = 'a'; say %h{$k}:exists; say %h{$k}:delete; say %h{$k}:exists", "True\n1\nFalse\n"),
		PrintedCase("my %h = a=>1,b=>2; if %h<a>:exists { say 'yes' } else { say 'no' }", "yes\n"),
		PrintedCase("my %h = a=>1,b=>2; say so %h<c>:exists", "False\n"),
	]

	@Test("adverbs on a hash subscript", arguments: SubscriptAdverbProgramTests.hashCases)
	func hashes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let arrayCases: [PrintedCase] = [
		PrintedCase("my @a = <a b c>; say @a[1]:exists; say @a[5]:exists; say @a[1]:!exists; say @a[5]:!exists", "True\nFalse\nFalse\nTrue\n"),
		PrintedCase("my @a = <a b c>; say @a[0,5]:exists; say @a[0,5]:!exists", "(True False)\n(False True)\n"),
		PrintedCase("my @a = <a b c>; say @a[1]:delete; say @a.elems; say @a[1].defined; say @a[1]:exists", "b\n3\nFalse\nFalse\n"),
		// Deleting at the end makes the array shorter
		PrintedCase("my @a = <a b c>; say @a[2]:delete; say @a.elems", "c\n2\n"),
		PrintedCase("my @a = <a b c>; say @a[1,2]:delete; say @a.elems", "(b c)\n1\n"),
		PrintedCase("my @a = <a b c d e>; say @a[1,3]:delete; say @a[1,3]:exists; say @a.elems", "(b d)\n(False False)\n5\n"),
		PrintedCase("my @a = <a b c>; say @a[1]:k; say @a[1]:v; say @a[1]:kv; say @a[1]:p", "1\nb\n(1 b)\n1 => b\n"),
		PrintedCase("my @a = <a b c>; say @a[0,2]:k; say @a[0,2]:v; say @a[0,2]:kv; say @a[0,2]:p", "(0 2)\n(a c)\n(0 a 2 c)\n(0 => a 2 => c)\n"),
		PrintedCase("my @a = <a b c>; say @a[0,5]:!v; say @a[0,5]:v; say @a[0,5]:k; say @a[0,5]:!k", "(a (Any))\n(a)\n(0)\n(0 5)\n"),
		PrintedCase("my @a = <a b c>; say @a[0,5]:p; say @a[0,5]:!p; say @a[0,5]:kv; say @a[0,5]:!kv", "(0 => a)\n(0 => a 5 => (Any))\n(0 a)\n(0 a 5 (Any))\n"),
		PrintedCase("my @a = <a b c>; say @a[*]:k; say @a[*]:v; say @a[*]:kv; say @a[*]:p", "(0 1 2)\n(a b c)\n(0 a 1 b 2 c)\n(0 => a 1 => b 2 => c)\n"),
		PrintedCase("my @a = <a b c>; say @a[]:k; say @a[]:kv", "(0 1 2)\n(0 a 1 b 2 c)\n"),
		PrintedCase("my @a = <a b c>; say @a[0,2]:delete:k; say @a.elems", "(0 2)\n2\n"),
		PrintedCase("my @a = <a b c>; try { say @a[0]:k:v }; say $!.^name", "X::Adverb\n"),
		PrintedCase("my @a = <a b c>; say @a[1]:exists(True); say @a[1]:exists(False)", "True\nFalse\n"),
		PrintedCase("my @a = <a b c>; say @a[1..2]:k; say @a[1..2]:v; say @a[1..2]:exists; say @a[^2]:p", "(1 2)\n(b c)\n(True True)\n(0 => a 1 => b)\n"),
		PrintedCase("my %h = a=>1,b=>2; my @k = %h.keys.sort; say @k[0]:exists; say @k[2]:exists", "True\nFalse\n"),
	]

	@Test("adverbs on an array subscript", arguments: SubscriptAdverbProgramTests.arrayCases)
	func arrays(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// An object that has methods for the subscript takes part in the adverbs.
	static let objectCases: [PrintedCase] = [
		PrintedCase("class C { method EXISTS-KEY($k) { $k eq 'x' } }; say C.new<x>:exists; say C.new<y>:exists", "True\nFalse\n"),
		PrintedCase(
			"class C { has %!h = a => 1; method AT-KEY($k) { %!h{$k} }; method EXISTS-KEY($k) { %!h{$k}:exists }; method DELETE-KEY($k) { %!h{$k}:delete }; method keys { %!h.keys } }; my $c = C.new; say $c<a>; say $c<a>:exists; say $c<a>:delete; say $c<a>:exists",
			"1\nTrue\n1\nFalse\n"),
		PrintedCase(
			"class C { has @!a = 1,2,3; method AT-POS($i) { @!a[$i] }; method EXISTS-POS($i) { $i < @!a.elems }; method DELETE-POS($i) { @!a[$i]:delete } }; my $c = C.new; say $c[1]; say $c[1]:exists; say $c[7]:exists; say $c[1]:delete",
			"2\nTrue\nFalse\n2\n"),
		PrintedCase(
			"class C { has %!h; method AT-KEY($k) { %!h{$k} }; method ASSIGN-KEY($k, $v) { %!h{$k} = $v * 2 } }; my $c = C.new; $c<a> = 5; say $c<a>",
			"10\n"),
	]

	@Test("the methods of a class make its subscripts", arguments: SubscriptAdverbProgramTests.objectCases)
	func objects(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// A slice without an adverb: the elements in the order of the indexes,
	// the missing ones as undefined values.
	static let sliceCases: [PrintedCase] = [
		PrintedCase(
			"my @a = <a b c d e>; say @a[0,1]; say @a[1..2]; say @a[^3]; say @a[*]; say @a[]; say @a[2..*]; say @a[*-1]; say @a[*-1, *-2]; say @a[0..*-2]",
			"(a b)\n(b c)\n(a b c)\n(a b c d e)\n[a b c d e]\n(c d e)\ne\n(e d)\n(a b c d)\n"),
		PrintedCase("my @a = <a b c d e>; say @a[0,10]; say @a[3..6]; say @a[(1,3)]; say @a[(1..2)]; say @a[1,(2,3)]", "(a (Any))\n(d e (Any) (Any))\n(b d)\n(b c)\n(b (c d))\n"),
		PrintedCase("my @a = <a b c d e>; my $l = (1,2); say @a[$l]; say @a[$l.flat]; say @a['1']; say @a[1.5]", "c\n(b c)\nb\nb\n"),
		PrintedCase("my @a = 1..5; say @a[0,1].^name; say @a[0].^name; say @a[0,].^name; say @a[(0,)].^name", "List\nInt\nList\nList\n"),
		PrintedCase("say (1..10)[2]; say (1..10)[2,3]; say (1..10)[^3]; say (1..*)[^3]; say (1..*)[2..4]", "3\n(3 4)\n(1 2 3)\n(1 2 3)\n(3 4 5)\n"),
		PrintedCase("my %h = a => 1, b => 2, c => 3; say %h<a b>; say %h{'a', 'b'}; say %h{<a b>}; say %h<a z>; say %h{*}.sort; say %h<>.sort; say %h{'a'}", "(1 2)\n(1 2)\n(1 2)\n(1 (Any))\n(1 2 3)\n(a => 1 b => 2 c => 3)\n1\n"),
	]

	@Test("slices read several elements", arguments: SubscriptAdverbProgramTests.sliceCases)
	func slices(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let sliceAssignmentCases: [PrintedCase] = [
		PrintedCase("my @a = 1..5; @a[0,1] = 9, 8; say @a; @a[0,1] = @a[1,0]; say @a; @a[0,1] = flat @a[1,0]; say @a", "[9 8 3 4 5]\n[8 9 3 4 5]\n[9 8 3 4 5]\n"),
		// Swapping through a slice must not end the program
		PrintedCase("my @a = 1..5; @a[0,1] = flat @a[1,0]; say @a", "[2 1 3 4 5]\n"),
		PrintedCase("my @a = 1..5; @a[1..2] = <x y>; say @a; @a[7,8] = 1, 2; say @a.elems", "[1 x y 4 5]\n9\n"),
		PrintedCase("my @a = 1..5; @a[0,1] = 7; say @a", "[7 (Any) 3 4 5]\n"),
		PrintedCase("my @a = 1..5; for @a[0,1] { $_ *= 10 }; say @a", "[10 20 3 4 5]\n"),
		PrintedCase("my @a = 1..5; (@a[0], @a[1]) = (@a[1], @a[0]); say @a", "[2 1 3 4 5]\n"),
		PrintedCase("my @a = 1..5; my ($x, $y) = @a[3,4]; say \"$x $y\"", "4 5\n"),
		PrintedCase("my %h = a => 1, b => 2, c => 3; %h<a b> = 7, 8; say %h<a b>; %h<a b> = 5; say %h<a b>", "(7 8)\n(5 (Any))\n"),
	]

	@Test("assigning to a slice", arguments: SubscriptAdverbProgramTests.sliceAssignmentCases)
	func sliceAssignments(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
