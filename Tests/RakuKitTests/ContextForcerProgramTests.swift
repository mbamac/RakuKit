// The forms that force a context, run as whole programs through the public
// API: the numeric, string and boolean prefixes on arrays and hashes, a sigil
// in front of a variable (`@$x`, `%$h`, `$@a`), the item, list and hash
// contextualizers with parentheses, flattening with `|`, and the old forms
// that are errors.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: context forcers")
struct ContextForcerProgramTests {
	static let prefixCases: [PrintedCase] = [
		PrintedCase("my @a = <a b c>; say +@a; say ~@a; say ?@a; say !@a; say ?(); say +[]; say ~[]; say ?[1]", "3\na b c\nTrue\nFalse\nFalse\n0\n\nTrue\n"),
		PrintedCase("my %h = a => 1, b => 2; say +%h; say ?%h; say ?{}; say so %h", "2\nTrue\nFalse\nTrue\n"),
		PrintedCase("my @a = 1,2,3; say [+] +@a, 1; say (+@a) + 1; say 3 + @a; say @a + 1; say @a.Int; say @a.Numeric", "4\n4\n6\n4\n3\n3\n"),
		PrintedCase("my $x = 5; say $x.item; say $($x); say $x.Int; say +$x; say ~$x; say ?$x", "5\n5\n5\n5\n5\nTrue\n"),
	]

	@Test("the numeric, string and boolean contexts", arguments: ContextForcerProgramTests.prefixCases)
	func prefixes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let sigilCases: [PrintedCase] = [
		PrintedCase("my $x = [1,2]; say @$x; say @$x.elems; say @$x[1]; say $x.elems", "[1 2]\n2\n2\n2\n"),
		PrintedCase("my $h = {a => 1}; say %$h.keys; say %$h<a>; say %$h.elems; say %$h.^name", "(a)\n1\n1\nHash\n"),
		PrintedCase("my @a = 1,2; say $@a.elems; say $@a.^name; say (1, $@a).elems; say $(@a).elems", "2\nArray\n2\n2\n"),
		// An itemized array stays one element of a list
		PrintedCase("my @a = 1,2,3; say (1, @a, 4).elems; say (1, $@a, 4).flat.elems; say (1, @a, 4).flat.elems; say (1, @a.item, 4).flat.elems", "3\n3\n5\n3\n"),
	]

	@Test("a sigil in front of a variable", arguments: ContextForcerProgramTests.sigilCases)
	func sigils(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let parenthesesCases: [PrintedCase] = [
		PrintedCase("say @(1,2).elems; say @(<a b c>).elems; say %(a => 1).keys; say $(1,2).^name; say $(1,2).elems; say %(1,2).^name; say @(1,2,3).^name", "2\n3\n(a)\nList\n2\nHash\nList\n"),
		PrintedCase("my @a = 1,2; say @(@a).elems", "2\n"),
	]

	@Test("the contextualizers with parentheses", arguments: ContextForcerProgramTests.parenthesesCases)
	func parentheses(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let flattenCases: [PrintedCase] = [
		PrintedCase("sub f(|c) { c.elems }; my @a = 1,2,3; say f(|@a); say f(|(1,2,3), 4); say f(@a); say f(|@a, |@a)", "3\n4\n1\n6\n"),
		PrintedCase("sub f(|c) { c.raku }; say f(|(1, 2), a => 3); my %h = b => 4; say f(|%h)", "\\(1, 2, :a(3))\n\\(:b(4))\n"),
	]

	@Test("a vertical bar spreads a list into arguments", arguments: ContextForcerProgramTests.flattenCases)
	func flattening(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let interpolationCases: [PrintedCase] = [
		PrintedCase("my @a = 1,2,3; say \"@a[]\"; say \"@a[0]\"; say \"$@a[0]\"; say \"{@a}\"; say \"@a.elems()\"; say \"{+@a}\"", "1 2 3\n1\n1\n1 2 3\n3\n3\n"),
	]

	@Test("forms in strings", arguments: ContextForcerProgramTests.interpolationCases)
	func interpolation(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	// The braces of another language's reference are an error, in code and
	// in a string; a hash in braces after a sigil is not.
	static let obsoleteCases: [PrintedCase] = [
		PrintedCase("try { EVAL 'my $x = 1; ${$x}' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("try { EVAL 'my $x = [1]; @{$x}' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("try { EVAL 'my $x = 1; \"${$x}\"' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("try { EVAL 'my @x = 1; \"@{@x}\"' }; say $!.^name", "X::Obsolete\n"),
		PrintedCase("my %h = a => 1; say %{ a => 2 }<a>", "2\n"),
	]

	@Test("old reference forms are an error", arguments: ContextForcerProgramTests.obsoleteCases)
	func obsolete(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
