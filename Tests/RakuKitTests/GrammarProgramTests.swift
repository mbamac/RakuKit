// Grammars as a host sees the result of the whole program: `parse` and
// `subparse` with `:rule` and `:actions`, `make` and `.made`, protoregexes
// with their candidates, the choice of the longest token (repetitions with
// bounds, `||`, built-in classes overridden by a regex or a method, ties),
// regexes from a derived grammar and from roles, and going back into a
// subrule without running its code again. The interpreter has its built-in
// library here; these programs use it (`~$/`, `.push`, `.made`).
//
// Expected values come from running the language; the programs are in
// `Tests/Vectors/regex-engine/cases-grammar.txt` and are printed there with
// `run-cases.raku`, each program in a process of its own (see that file).

import RakuKit
import Testing

/// Reads whatever the one matching accessor of a value gives.
private func shown(_ value: RakuValue) -> SimpleValueCase.Expected {
	if let int = value.int {
		return .int(int)
	}
	if let double = value.double {
		return .double(double)
	}
	if let string = value.string {
		return .string(string)
	}
	if let bool = value.bool {
		return .bool(bool)
	}
	return .none
}

private func expectValue(_ testCase: SimpleValueCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let value = try host.evaluate(testCase.source)
	#expect(shown(value) == testCase.expected, "\(testCase.testDescription)", sourceLocation: sourceLocation)
}

/// The protoregex of a grammar with four candidates, the shortest one declared
/// after a longer one.
private let symbols = #"grammar G { token TOP { <t> .* }; proto token t {*}; token t:sym<abc> { <sym> }; token t:sym<a> { <sym> }; token t:sym<bang> { $<sym>=['!'] }; token t:sym<===> { <sym> } }; "#

@Suite("Grammars: parse, subparse and rules")
struct GrammarParseTests {
	static let cases: [SimpleValueCase] = [
		// `parse` takes the whole text and gives `Nil` when the rule does not match it
		SimpleValueCase("grammar G { token TOP { a+ } }; ~G.parse('aaa')", .string("aaa")),
		SimpleValueCase("grammar G { token TOP { a+ } }; G.parse('aab').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a+ } }; G.parse('b').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a } }; G.parse('b') ~~ Nil", .bool(true)),
		SimpleValueCase("grammar G { token TOP { a } }; my $r = G.parse('b'); $r.defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a } }; G.parse('a') ~~ Match", .bool(true)),
		SimpleValueCase("grammar G { token TOP { a } }; G.parse('a').^name", .string("G")),
		SimpleValueCase("grammar G { token TOP { a } }; G.parse('a').from", .int(0)),
		// `subparse` takes as much as the rule matches; a failure is a false match
		SimpleValueCase("grammar G { token TOP { a+ } }; ~G.subparse('aab')", .string("aa")),
		SimpleValueCase("grammar G { token TOP { a+ } }; ?G.subparse('b')", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a+ } }; G.subparse('aab').to", .int(2)),
		// `:rule` names the rule that matches instead of TOP
		SimpleValueCase("grammar G { token TOP { a }; token other { b } }; ~G.parse('b', :rule<other>)", .string("b")),
		SimpleValueCase("grammar G { token TOP { a }; token other { b } }; G.parse('b').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a }; token other { b } }; ~G.subparse('bb', :rule<other>)", .string("b")),
		// The captures of the subrules
		SimpleValueCase("grammar G { token TOP { <x> <y> }; token x { a }; token y { b } }; ~G.parse('ab')<y>", .string("b")),
		SimpleValueCase("grammar G { token TOP { <x> <y> }; token x { a }; token y { b } }; ~G.parse('ab')<x>", .string("a")),
		SimpleValueCase("grammar G { token TOP { <x>+ }; token x { a } }; G.parse('aaa')<x>.elems", .int(3)),
	]

	@Test("parse, subparse and :rule give what the language gives", arguments: GrammarParseTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: token, rule and regex")
struct GrammarRuleKindTests {
	static let cases: [SimpleValueCase] = [
		// A token does not take the spaces of its pattern as significant, a rule does
		SimpleValueCase("grammar G { token TOP { a b } }; G.parse('a b').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { a b } }; ~G.parse('ab')", .string("ab")),
		SimpleValueCase("grammar G { rule TOP { a b } }; ~G.parse('a  b')", .string("a  b")),
		SimpleValueCase("grammar G { rule TOP { a b } }; G.parse('ab').defined", .bool(false)),
		SimpleValueCase("grammar G { rule TOP { <x> <x> }; token x { a } }; ~G.parse('a a')", .string("a a")),
		// A regex backtracks, a token does not
		SimpleValueCase("grammar G { regex TOP { a* a } }; G.parse('aaa').defined", .bool(true)),
		SimpleValueCase("grammar G { token TOP { a* a } }; G.parse('aaa').defined", .bool(false)),
		// `<- name>` is the negated class of a rule
		SimpleValueCase("grammar G { token TOP { ^ <- a-or-b>+ $ }; token a-or-b { <[ab]> } }; G.parse('ccc').defined", .bool(true)),
		SimpleValueCase("grammar G { token TOP { ^ <- a-or-b>+ $ }; token a-or-b { <[ab]> } }; G.parse('cac').defined", .bool(false)),
		// A character class captured under a name
		SimpleValueCase("grammar G { token TOP { <unum=:No+:Nl> } }; ~G.parse('½')<unum>", .string("½")),
		SimpleValueCase("grammar G { token TOP { <unum=:No+:Nl> } }; G.parse('1').defined", .bool(false)),
	]

	@Test("a token, a rule and a regex match as their kind says", arguments: GrammarRuleKindTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: derived grammars, methods and arguments of subrules")
struct GrammarInheritanceTests {
	static let cases: [SimpleValueCase] = [
		// A rule of a derived grammar replaces the rule of the parent that TOP calls
		SimpleValueCase("grammar A { token TOP { <x> }; token x { a } }; grammar B is A { token x { b } }; ~B.parse('b')", .string("b")),
		SimpleValueCase("grammar A { token TOP { <x> }; token x { a } }; grammar B is A { token x { b } }; B.parse('a').defined", .bool(false)),
		SimpleValueCase("grammar A { token TOP { <x> }; token x { a } }; grammar B is A { token x { b } }; ~A.parse('a')", .string("a")),
		SimpleValueCase("grammar A { token TOP { <x> }; token x { a } }; grammar B is A { token y { b } }; ~B.parse('a')", .string("a")),
		// A method that returns a match is called as a subrule
		SimpleValueCase("grammar G { token TOP { <foo> }; token literal { foo }; method foo { self.literal } }; ~G.parse('foo')", .string("foo")),
		// Arguments of a subrule: named ones override those of a hash that is flattened before them
		SimpleValueCase(
			"my %args; %args<arg1> = 123; %args<arg2> = 456; my @seen; grammar G { token TOP { <foo(|%args, :arg1<678>)> }; token literal { foo }; method foo(*%args) { @seen.push(%args<arg1>); @seen.push(%args<arg2>); self.literal } }; G.parse('foo'); @seen.join(',')",
			.string("678,456")),
		SimpleValueCase(
			"my @seen; grammar G { token TOP { <foo(2, 3)> }; token literal { foo }; method foo($p, $q) { @seen.push($p + $q); self.literal } }; G.parse('foo'); @seen.join(',')",
			.string("5")),
		// A rule of the grammar with the name of a built-in rule takes its place
		SimpleValueCase("grammar G { token TOP { <alpha>+ }; token alpha { x } }; G.parse('xx').defined", .bool(true)),
		SimpleValueCase("grammar G { token TOP { <alpha>+ }; token alpha { x } }; G.parse('ab').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { <alpha>+ }; method alpha { self.x }; token x { x } }; G.parse('xx').defined", .bool(true)),
		SimpleValueCase("grammar G { token alpha { <[0..9]> }; token TOP { <alpha>+ } }; ~G.parse('12')", .string("12")),
		SimpleValueCase("grammar G { token alpha { <[0..9]> }; token TOP { <alpha>+ } }; G.parse('ab').defined", .bool(false)),
		// Without a rule of its own the built-in rule is called
		SimpleValueCase("grammar G { token TOP { <digit>+ } }; ~G.parse('12')", .string("12")),
		SimpleValueCase("grammar G { token TOP { <ws> a } }; ~G.parse(' a')", .string(" a")),
	]

	@Test("derived grammars, methods and arguments give what the language gives", arguments: GrammarInheritanceTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: actions, make and .made")
struct GrammarActionTests {
	static let cases: [SimpleValueCase] = [
		// The method with the name of a rule runs after the rule matched, the inner rules before the outer
		SimpleValueCase(
			"my @log; grammar G { token TOP { <x> <y> }; token x { a }; token y { b } }; class A { method x($/) { @log.push('x') }; method y($/) { @log.push('y') }; method TOP($/) { @log.push('TOP') } }; G.parse('ab', :actions(A.new)); @log.join(',')",
			.string("x,y,TOP")),
		SimpleValueCase(
			"my @log; grammar G { token TOP { <outer> }; token outer { <inner> }; token inner { a } }; class A { method TOP($/) { @log.push('TOP') }; method outer($/) { @log.push('outer') }; method inner($/) { @log.push('inner') } }; G.parse('a', :actions(A.new)); @log.join(',')",
			.string("inner,outer,TOP")),
		// A rule without a method in the actions is passed over
		SimpleValueCase(
			"my @log; grammar G { token TOP { <x> <y> }; token x { a }; token y { b } }; class A { method x($/) { @log.push(~$/) } }; G.parse('ab', :actions(A.new)); @log.join(',')",
			.string("a")),
		SimpleValueCase(
			"my @log; grammar G { token TOP { <x> <y> }; token x { a }; token y { b } }; class A { method y($/) { @log.push(~$/) } }; G.subparse('abc', :actions(A.new)); @log.join(',')",
			.string("b")),
		// A rule that matches several times runs its method every time
		SimpleValueCase(
			"my @log; grammar G { token TOP { <x>+ }; token x { a } }; class A { method x($/) { @log.push(~$/) } }; G.parse('aaa', :actions(A.new)); @log.join(',')",
			.string("a,a,a")),
		// No match, no action
		SimpleValueCase(
			"my @log; grammar G { token TOP { a } }; class A { method TOP($/) { @log.push('TOP') } }; G.parse('b', :actions(A.new)); @log.elems",
			.int(0)),
		// A rule that matched and was given up when the regex backtracked has run its method as well
		SimpleValueCase(
			"my @log; grammar G { regex TOP { <x>+ x }; token x { x } }; class A { method x($/) { @log.push('x') }; method TOP($/) { @log.push('TOP') } }; G.parse('xxx', :actions(A.new)); @log.join(',')",
			.string("x,x,x,TOP")),
		// `make` sets what `.made` and `.ast` give; the value of an inner rule is read from its match
		SimpleValueCase(
			"grammar G { token TOP { <x> }; token x { a } }; class A { method x($/) { make ~$/ ~ '?' }; method TOP($/) { make $<x>.made ~ '!' } }; G.parse('a', :actions(A.new)).made",
			.string("a?!")),
		SimpleValueCase(
			"grammar G { token TOP { <x> }; token x { a } }; class A { method x($/) { make ~$/ ~ '?' }; method TOP($/) { make $<x>.made ~ '!' } }; G.parse('a', :actions(A.new)).ast",
			.string("a?!")),
		SimpleValueCase(
			"grammar G { token TOP { <x> }; token x { a } }; class A { method x($/) { make 42 }; method TOP($/) { make $<x>.made + 1 } }; G.parse('a', :actions(A.new)).made",
			.int(43)),
		SimpleValueCase(
			"grammar G { token TOP { <x> }; token x { a } }; class A { method x($/) { make 42 } }; G.parse('a', :actions(A.new)).made.defined",
			.bool(false)),
		SimpleValueCase(
			"grammar G { token TOP { <x> }; token x { a } }; class A { method x($/) { make 42 } }; G.parse('a', :actions(A.new))<x>.made",
			.int(42)),
		SimpleValueCase(
			"grammar G { token TOP { <x>+ }; token x { <[ab]> } }; class A { method x($/) { make ~$/ ~ '.' }; method TOP($/) { my $s = ''; for $<x> -> $m { $s ~= $m.made }; make $s } }; G.parse('abab', :actions(A.new)).made",
			.string("a.b.a.b.")),
		SimpleValueCase("grammar G { token TOP { a } }; G.parse('a').made.defined", .bool(false)),
		// `make` outside a rule works on the match of the last regex
		SimpleValueCase("'abc' ~~ /b/; make 'x'; $/.made", .string("x")),
	]

	@Test("actions and make give what the language gives", arguments: GrammarActionTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: protoregexes")
struct ProtoregexTests {
	static let cases: [SimpleValueCase] = [
		// The candidate whose symbol is the longest prefix of the text
		SimpleValueCase(symbols + "~G.parse('abcdef')<t>", .string("abc")),
		SimpleValueCase(symbols + "~G.parse('adef')<t>", .string("a")),
		SimpleValueCase(symbols + "~G.parse('=== x')<t>", .string("===")),
		SimpleValueCase(symbols + "~G.parse('!x')<t>", .string("!")),
		SimpleValueCase(symbols + "G.parse('xxx').defined", .bool(false)),
		SimpleValueCase(symbols + "G.parse('xxx', :rule<t>).defined", .bool(false)),
		// The body can say the same with `<...>`
		SimpleValueCase("grammar G { token TOP { <t> .* }; proto token t { <...> }; token t:sym<a> { <sym> } }; ~G.parse('ab')<t>", .string("a")),
		// The order of the candidates does not matter when their prefixes differ
		SimpleValueCase("grammar G { token TOP { <t> .* }; proto token t {*}; token t:sym<a> { <sym> }; token t:sym<ab> { <sym> } }; ~G.parse('abc')<t>", .string("ab")),
		SimpleValueCase("grammar G { token TOP { <t> .* }; proto token t {*}; token t:sym<ab> { <sym> }; token t:sym<a> { <sym> } }; ~G.parse('abc')<t>", .string("ab")),
		SimpleValueCase("grammar G { token TOP { <t> .* }; proto token t {*}; token t:sym<a> { <sym> }; token t:sym<ab> { <sym> } }; ~G.parse('ax')<t>", .string("a")),
		SimpleValueCase("grammar G { proto token TOP {*}; token TOP:sym<dots> { . . . . }; token TOP:sym<num> { a \\d ** 1..4 } }; ~G.parse('a1234')", .string("a1234")),
		// The candidate that matched is not given up for the next one, as it is with `|`
		SimpleValueCase("grammar G { token TOP { <t> 'bc' }; proto token t {*}; token t:sym<one> { a b }; token t:sym<two> { a } }; G.parse('abc').defined", .bool(false)),
		SimpleValueCase("grammar G { regex TOP { <t> 'bc' }; proto regex t {*}; regex t:sym<one> { a b }; regex t:sym<two> { a } }; G.parse('abc').defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { [ a b | a ] 'bc' } }; G.parse('abc').defined", .bool(false)),
		SimpleValueCase("grammar G { regex TOP { [ a b | a ] 'bc' } }; G.parse('abc').defined", .bool(true)),
		// Every way to match the chosen candidate is tried, and no other candidate
		SimpleValueCase(
			"my @l; grammar G { regex TOP { <t> x }; proto regex t {*}; regex t:sym<a> { a+ { @l.push('a') } }; regex t:sym<w> { \\w\\w { @l.push('w') } } }; G.parse('aaa'); @l.join(',')",
			.string("a,a,a")),
		SimpleValueCase(
			"my @l; grammar G { regex TOP { <t> x }; proto regex t {*}; regex t:sym<w> { \\w\\w { @l.push('w') } }; regex t:sym<a> { a+ { @l.push('a') } } }; G.parse('aaa'); @l.join(',')",
			.string("a,a,a")),
	]

	@Test("a protoregex chooses its candidate as the language does", arguments: ProtoregexTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}

	// `<sym>` in a candidate is a capture: the match of the protoregex keeps
	// it as `sym` (how the expected values are reproduced: header of
	// cases-grammar.txt).
	static let symbolCases: [SimpleValueCase] = [
		SimpleValueCase(symbols + "~G.parse('abcdef')<t><sym>", .string("abc")),
		SimpleValueCase(symbols + "~G.parse('adef')<t><sym>", .string("a")),
		SimpleValueCase("grammar G { token TOP { <t> .* }; proto token t {*}; token t:sym<a> { <sym> } }; G.parse('abc')<t><sym>.defined", .bool(true)),
	]

	@Test("<sym> is a capture of the candidate", arguments: ProtoregexTests.symbolCases)
	func symbolCapture(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: ties among the candidates of a protoregex and the branches of an alternation")
struct LongestTokenTieTests {
	static let cases: [SimpleValueCase] = [
		// With the same prefix the candidate or branch declared first wins
		SimpleValueCase("grammar G { token TOP { <t> }; proto token t {*}; token t:sym<x> { a $<x>=[b] }; token t:sym<y> { a $<y>=[b] } }; G.parse('ab')<t><x>.defined", .bool(true)),
		SimpleValueCase("grammar G { token TOP { <t> }; proto token t {*}; token t:sym<y> { a $<y>=[b] }; token t:sym<x> { a $<x>=[b] } }; G.parse('ab')<t><x>.defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { [ a $<x>=[b] | a $<y>=[b] ] } }; G.parse('ab')<x>.defined", .bool(true)),
		SimpleValueCase("grammar G { token TOP { <t> }; proto token t {*}; token t:sym<x> { a [ $<x>=[b] | c ] }; token t:sym<y> { a $<y>=[b] } }; G.parse('ab')<t><y>.defined", .bool(false)),
		SimpleValueCase("grammar G { token TOP { <t> }; proto token t {*}; token t:sym<y> { a $<y>=[b] }; token t:sym<x> { a [ $<x>=[b] | c ] } }; G.parse('ab')<t><y>.defined", .bool(true)),
		// A longer prefix wins over an earlier declaration
		SimpleValueCase("grammar G { token TOP { <t> }; proto token t {*}; token t:sym<x> { a }; token t:sym<y> { a $<y>=[b] } }; G.parse('ab')<t><y>.defined", .bool(true)),
	]

	@Test("a tie is decided as the language decides it", arguments: LongestTokenTieTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: regexes from derived grammars and from roles")
struct GrammarRoleTests {
	static let base = "grammar A { token TOP { <t> .* }; proto token t {*}; token t:sym<a> { <sym> } }; "

	static let cases: [SimpleValueCase] = [
		// A candidate of a derived grammar joins those of the parent, and only for the derived grammar
		SimpleValueCase(base + "grammar B is A { token t:sym<ab> { <sym> } }; ~B.parse('abc')<t>", .string("ab")),
		SimpleValueCase(base + "grammar B is A { token t:sym<ab> { <sym> } }; ~A.parse('abc')<t>", .string("a")),
		// The same for a candidate that comes from a role
		SimpleValueCase(base + "role R { token t:sym<ab> { <sym> } }; grammar B is A does R { }; ~B.parse('abc')<t>", .string("ab")),
		// A parametric role: the parameter is part of the candidate
		SimpleValueCase(base + "role R[$x] { token t:sym<more> { ab $x } }; grammar B is A does R['c'] { }; ~B.parse('abcd')<t>", .string("abc")),
		SimpleValueCase(base + "role R[$x] { token t:sym<more> { ab $x } }; grammar B is A does R['c'] { }; ~A.parse('abcd')<t>", .string("a")),
		SimpleValueCase(base + "role R[$p, $q] { token t:sym<more> { ab $p $q } }; grammar B is A does R['c', 'd'] { }; ~B.parse('abcd')<t>", .string("abcd")),
		// Two grammars that use the same role with different arguments do not share the candidate
		SimpleValueCase(
			base + "role R[$x] { token t:sym<more> { ab $x } }; grammar B is A does R['c'] { }; grammar C is A does R['d'] { }; ~C.parse('abcd')<t>",
			.string("a")),
	]

	@Test("candidates of derived grammars and roles are chosen as the language chooses them", arguments: GrammarRoleTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Longest token: repetitions, sequential alternation and built-in classes")
struct LongestTokenProgramTests {
	static let cases: [SimpleValueCase] = [
		// A repetition with bounds counts as many turns as it can take
		SimpleValueCase(
			"grammar G { regex N { \\d ** 1..3 }; regex FOO { 'foo(' <N> ',' <N> ')' }; regex JUNK { . }; regex TOP { [ <FOO> | <JUNK> ]+ } }; G.parse('foo(371,776)')<FOO>.elems",
			.int(1)),
		SimpleValueCase(
			"grammar G { regex N { \\d ** 1..3 }; regex FOO { 'foo(' <N> ',' <N> ')' }; regex JUNK { . }; regex TOP { [ <FOO> | <JUNK> ]+ } }; ~G.parse('foo(371,776)')<FOO>[0]<N>[1]",
			.string("776")),
		SimpleValueCase(#"~('a1234' ~~ / . . . . | a \d ** 1..4 /)"#, .string("a1234")),
		SimpleValueCase(#"~('a1234' ~~ / . . . . | a \d ** 0..4 /)"#, .string("a1234")),
		SimpleValueCase(#"~('a123' ~~ / . . . | a \d ** 3 /)"#, .string("a123")),
		SimpleValueCase(#"~('a123b' ~~ / . . . . | a \d ** 2..* b /)"#, .string("a123b")),
		SimpleValueCase(#"~('a1,2,3' ~~ / . . . . . | a \d ** 1..4 % ',' /)"#, .string("a1,2,3")),
		SimpleValueCase(#"~('a1,2,3b' ~~ / . . . . . . | a \d ** 2..* % ',' b /)"#, .string("a1,2,3b")),
		SimpleValueCase(#"~('a12345' ~~ / a \d \d \d \d | a [ x | \d ** 1..3 ] { } .* /)"#, .string("a1234")),
		SimpleValueCase(#"~('a1,23456' ~~ / a \d ',' \d \d \d \d | a [ \d ** 1..3 ] ** 2..* % ',' { } .* /)"#, .string("a1,2345")),
		SimpleValueCase(#"~('aab' ~~ / a | a ** 2 b /)"#, .string("aab")),
		SimpleValueCase(#"~('aab' ~~ / a | a ** 2..3 b /)"#, .string("aab")),
		SimpleValueCase(#"~('aaab' ~~ / a ** 2 | a ** 1..4 b /)"#, .string("aaab")),
		// Of a sequential alternation only the first option counts, and the branch is tried even when it does not match
		SimpleValueCase("~('yz' ~~ / w | [ x || y ] z /)", .string("yz")),
		SimpleValueCase("~('xz' ~~ / w | [ x || y ] z /)", .string("xz")),
		SimpleValueCase("~('wz' ~~ / w | [ x || y ] z /)", .string("w")),
		SimpleValueCase("~('abc' ~~ / ab | [ a || ab ] c /)", .string("ab")),
		SimpleValueCase("~('abc' ~~ / a | [ ab || a ] c /)", .string("abc")),
		SimpleValueCase("~('xzz' ~~ / xz | [ x || y ] zz /)", .string("xz")),
		SimpleValueCase("~('yyz' ~~ / w | [ x || y ] ** 2 z /)", .string("yyz")),
		SimpleValueCase("~('yz' ~~ / w | [ x || q || y ] z /)", .string("yz")),
		SimpleValueCase("grammar G { token opt { x || y }; token TOP { w | <opt> z } }; ~G.parse('yz')", .string("yz")),
		SimpleValueCase("grammar G { proto token TOP {*}; token TOP:sym<w> { w }; token TOP:sym<xy> { [ x || y ] z } }; ~G.parse('yz')", .string("yz")),
		// A built-in class is one character of a known class
		SimpleValueCase("~('n~' ~~ / <alnum> | <alnum> . /)", .string("n~")),
		SimpleValueCase("~('n~' ~~ / <alnum> . | <alnum> /)", .string("n~")),
		SimpleValueCase("~('n~' ~~ / <.alnum> | <.alnum> . /)", .string("n~")),
		SimpleValueCase("~('n~' ~~ / <+alnum> | <+alnum> . /)", .string("n~")),
		SimpleValueCase("~('_~' ~~ / <alnum> | <alnum> . /)", .string("_~")),
		SimpleValueCase("~('nn~' ~~ / <alnum> | <alnum>+ . /)", .string("nn~")),
		SimpleValueCase("~('1,' ~~ / <digit> | <digit> . /)", .string("1,")),
		SimpleValueCase("~('N,' ~~ / <upper> | <upper> . /)", .string("N,")),
		SimpleValueCase("~('f,' ~~ / <xdigit> | <xdigit> . /)", .string("f,")),
		SimpleValueCase("~('a1' ~~ / <alnum> | <digit> . /)", .string("a")),
		SimpleValueCase("grammar G { token N { <digit> <digit> }; token TOP { <digit> | <N> } }; ~G.parse('12')", .string("12")),
		SimpleValueCase("grammar G { token TOP { ^ [ <alnum> | <alnum> .+ ] $ } }; ~G.parse('n~')", .string("n~")),
		SimpleValueCase("grammar G { proto token TOP {*}; token TOP:sym<one> { <alnum> }; token TOP:sym<more> { <alnum> .+ } }; ~G.parse('n~')", .string("n~")),
		// A built-in class overridden by a regex counts with its own prefix, by a method it counts for nothing
		SimpleValueCase("grammar G { token digit { <[a..z]> }; token TOP { a | <digit> b } }; ~G.parse('ab')", .string("ab")),
		SimpleValueCase("grammar G { token digit { {} <[a..z]> }; token TOP { a | <digit> b } }; ~G.parse('xb')", .string("xb")),
		SimpleValueCase("grammar G { token digit-char { <[0..9]> }; method digit() { self.digit-char }; token TOP { a | <digit> b } }; ~G.parse('1b')", .string("1b")),
		SimpleValueCase("grammar G { token digit-char { <[0..9]> }; method digit() { self.digit-char }; token TOP { a | <digit> b } }; ~G.parse('a')", .string("a")),
	]

	@Test("the longest token is chosen as the language chooses it", arguments: LongestTokenProgramTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Regexes: going back into a subrule")
struct SubruleResumeTests {
	static let cases: [SimpleValueCase] = [
		// Backtracking into a subrule gives the next way to match it, and its code does not run again
		SimpleValueCase("my $c = 0; grammar G { regex TOP { <x> a }; regex x { a+ { $c++ } } }; G.parse('aaa'); $c", .int(2)),
		SimpleValueCase("my @log; grammar G { regex TOP { <x> b }; regex x { [a|ab] { @log.push('x') } } }; G.parse('abb'); @log.join(',')", .string("x")),
		SimpleValueCase("my $c = 0; grammar G { regex TOP { <x> <y> }; regex x { a+ { $c++ } }; regex y { a b } }; G.parse('aaab'); $c", .int(2)),
		SimpleValueCase("my $c = 0; grammar G { regex TOP { <x> <x> <x> d }; regex x { [ a | ab ] { $c++ } } }; G.parse('aabd'); $c", .int(3)),
		// The ends of the text the subrule took are given back one by one
		SimpleValueCase("grammar G { regex TOP { <x> a }; regex x { a+ } }; ~G.parse('aaa')<x>", .string("aa")),
		SimpleValueCase("grammar G { regex TOP { <x> <x> }; regex x { a+ } }; G.parse('aaa')<x>.join(',')", .string("aa,a")),
		SimpleValueCase("grammar G { regex TOP { <x> <y> }; regex x { <z> a? }; regex y { a b }; regex z { a+ } }; ~G.parse('aaab')<x>", .string("aa")),
		SimpleValueCase("grammar G { regex TOP { <x> <y> }; regex x { <z> a? }; regex y { a b }; regex z { a+ } }; ~G.parse('aaab')<x><z>", .string("aa")),
		SimpleValueCase("grammar G { regex TOP { <x> c }; regex x { a+ b? } }; ~G.parse('aabc')<x>", .string("aab")),
		// A token does not go back into the subrule, nor does a colon
		SimpleValueCase("grammar G { token TOP { <x> a }; regex x { a+ } }; G.parse('aaa').defined", .bool(false)),
		SimpleValueCase("grammar G { regex TOP { <x>: a }; regex x { a+ } }; G.parse('aaa').defined", .bool(false)),
	]

	@Test("a subrule is resumed as the language resumes it", arguments: SubruleResumeTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}

@Suite("Grammars: code in rules and rules with signatures")
struct GrammarCodeTests {
	static let cases: [SimpleValueCase] = [
		// A block in a rule sees the match made so far and the position it has come to
		SimpleValueCase("my @s; grammar G { token TOP { <x> { @s.push(~$/) } b }; token x { a } }; G.parse('ab'); @s.join(',')", .string("a")),
		SimpleValueCase("my @s; grammar G { token TOP { a { @s.push($/.pos) } b { @s.push($/.pos) } } }; G.parse('ab'); @s.join(',')", .string("1,2")),
		SimpleValueCase("my @s; grammar G { token TOP { a { @s.push($¢.pos) } b { @s.push($¢.pos) } } }; G.parse('ab'); @s.join(',')", .string("1,2")),
		SimpleValueCase("my @s; grammar G { token TOP { <x> { @s.push(~$<x>) } }; token x { a } }; G.parse('a'); @s.join(',')", .string("a")),
		// `make` in a block sets the made value of the match of the rule
		SimpleValueCase("grammar G { token TOP { <x> { make 'T' ~ $<x>.made } }; token x { a { make 'X:' ~ $/ } } }; G.parse('a').made", .string("TX:a")),
		SimpleValueCase("grammar G { token TOP { <x> { make 'T' ~ $<x>.made } }; token x { a { make 'X:' ~ $/ } } }; G.parse('a')<x>.made", .string("X:a")),
		// The limits of a quantifier that comes from code see the position they are at
		SimpleValueCase("my @l; grammar G { token TOP { a ** { @l.push(~$/.pos); 1 } b } }; G.parse('ab'); @l.join(',')", .string("0")),
		SimpleValueCase("my @l; grammar G { token TOP { a ** { @l.push(~$/.pos); 1 } b ** { @l.push(~$/.pos); 1 } } }; G.parse('ab'); @l.join(',')", .string("0,1")),
		// `self` in a block is the grammar; an assertion of code runs
		SimpleValueCase("my @s; grammar G { token TOP { a { @s.push(self.^name) } } }; G.parse('a'); @s.join(',')", .string("G")),
		SimpleValueCase("my @s; grammar G { token TOP { <?{ @s.push('check'); True }> a } }; G.parse('a'); @s.join(',')", .string("check")),
		// A rule can have parameters, and a subrule is called with arguments in parentheses or after a colon
		SimpleValueCase("my @s; grammar G { token TOP { <y(3, :k<v>)> }; token y($a, :$k) { b { @s.push(\"$a $k\") } } }; G.parse('b'); @s.join(',')", .string("3 v")),
		SimpleValueCase("my @s; grammar G { token TOP { <z: 'q', 5> }; token z($s, $i) { c { @s.push(\"$s $i\") } } }; G.parse('c'); @s.join(',')", .string("q 5")),
		SimpleValueCase("grammar G { token TOP { <z: 'q', 5> }; token z($s, $i) { c } }; ~G.parse('c')", .string("c")),
		SimpleValueCase("grammar G { token TOP { <z(2)> }; token z($n) { a ** { $n } } }; ~G.parse('aa')", .string("aa")),
		SimpleValueCase("grammar G { token TOP { <z(2)> }; token z($n) { a ** { $n } } }; G.parse('aaa').defined", .bool(false)),
	]

	@Test("code and signatures in rules give what the language gives", arguments: GrammarCodeTests.cases)
	func value(_ testCase: SimpleValueCase) throws {
		try expectValue(testCase)
	}
}
