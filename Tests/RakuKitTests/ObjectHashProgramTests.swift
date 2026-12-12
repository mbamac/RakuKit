// Hashes that keep their keys as the objects they are (`:{ ... }` and a
// declaration with a type in braces), run as whole programs through the
// public API: the keys stay of their kind, a number and its text are two
// keys, and the usual hash operations work on them.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit, in both front-ends.

import RakuKit
import Testing

@Suite("Programs: object hashes")
struct ObjectHashProgramTests {
	static let literalCases: [PrintedCase] = [
		PrintedCase("my $h = :{ 1 => 'int', '1' => 'str' }; say $h.elems; say $h{1}; say $h{'1'}; say $h.keys.map(*.^name).sort", "2\nint\nstr\n(Int Str)\n"),
		PrintedCase("my $h = :{ }; say $h.elems; say $h.^name", "0\nHash[Mu,Mu,Any]\n"),
		PrintedCase("my $h = :{ 1 => 2 }; say $h.^name; say $h.keyof", "Hash[Mu,Mu,Any]\n(Mu)\n"),
		PrintedCase("my %h = :{ 1 => 'a' }; say %h.keys.map(*.^name)", "(Str)\n"),
		PrintedCase("for :{ 1 => 'a', 2 => 'b' }.sort(*.key) { say .key.^name ~ ' ' ~ .value }", "Int a\nInt b\n"),
		PrintedCase("my $h = :{ 1 => 'a' }; for $h.kv -> $k, $v { say $k.^name; say $v }", "Int\na\n"),
		PrintedCase(
			"my $h = :{ 1 => 'a', 2 => 'b' }; say $h.pairs.sort(*.key).map({ .key.^name ~ '=>' ~ .value }); say $h.values.sort", "(Int=>a Int=>b)\n(a b)\n"),
		PrintedCase("my $h = :{ 1 => 'a' }; $h{3} = 'c'; say $h.elems; say $h{3}", "2\nc\n"),
		PrintedCase("my $h = :{ (1,2) => 'list' }; say $h.elems; say $h.keys[0].^name", "1\nList\n"),
		PrintedCase("my $h = :{ 1 => 'a', 'b' => 'c' }; say $h.keys.sort({ .Str }).map(*.^name)", "(Int Str)\n"),
		PrintedCase("my $h = :{ 1.5 => 'a' }; say $h{1.5}; say $h{'1.5'}.defined", "a\nFalse\n"),
	]

	@Test("the literal with a colon in front of the braces", arguments: ObjectHashProgramTests.literalCases)
	func literals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let declarationCases: [PrintedCase] = [
		PrintedCase("class Foo {}; my $f = Foo.new; my %h{Foo}; %h{$f} = 1; say %h{$f}; say %h{Foo.new}.defined; say %h.elems", "1\nFalse\n1\n"),
		PrintedCase("my %h{Any}; %h{1} = 'a'; %h{'1'} = 'b'; say %h.elems; say %h{1}; say %h{'1'}; say %h.keys.map(*.^name).sort", "2\na\nb\n(Int Str)\n"),
		PrintedCase("my %h{Any}; %h{1} = 'a'; say %h{1}:exists; say %h{2}:exists; say %h{1}:delete; say %h.elems", "True\nFalse\na\n0\n"),
		PrintedCase("my %h{Str}; say %h.elems; say %h.keyof", "0\n(Str)\n"),
		PrintedCase("my %a{Any}; my %b{Any}; %a{1} = 1; say %b.elems", "0\n"),
	]

	@Test("a hash declared with the type of its keys", arguments: ObjectHashProgramTests.declarationCases)
	func declarations(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}
}
