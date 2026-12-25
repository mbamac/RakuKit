// Classes derived from `Str` as whole programs: `new(:value)` with the
// construction plan, the types of results of string methods, comparisons,
// overridden methods the built-in code calls, native parameters and text.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: subclasses of Str")
struct StringParentProgramTests {
	static let constructionCases: [PrintedCase] = [
		// Of two parents with values of their own the first one decides.
		PrintedCase(#"class S is Str is Int { }; my $s = S.new(value => 'xy'); say $s.chars, ' ', $s.^name"#, "2 S\n"),
		// The only parent of this kind whose `new` runs the construction plan.
		PrintedCase(#"class X is Str { has $.a = 7; method up { self.uc ~ $!a } }; say X.new(:value<abc>).Str, ' ', X.new(:value<abc>, :a(1)).a, ' [', X.new.Str, '] ', X.new(:value(42)).Str; say X.new(:value<abc>).up, ' ', X.new.a"#, "abc 1 [] 42\nABC7 7\n"),
		PrintedCase(#"class X is Str { submethod BUILD(:$value) { say $value.raku } }; say X.new(:value<abc>).Str"#, "\"abc\"\nabc\n"),
		PrintedCase(#"class X is Str { submethod TWEAK(:$value) { say self ~ '|' ~ $value } }; X.new(:value<abc>)"#, "abc|abc\n"),
		PrintedCase(#"class X is Str { has $.a is required }; try X.new(:value<q>); say $!.^name; say X.new(:value<q>, :a(2)).a"#, "X::Attribute::Required\n2\n"),
		PrintedCase(#"class X is Str { method new($v) { self.bless(:value($v)) } }; say X.new("abc").^name, ' ', X.new("abc"), ' ', X.new("a") ~ "b""#, "X abc ab\n"),
		PrintedCase(#"class X is Str { method new($v) { nextwith(:value($v)) } }; say X.new("abc")"#, "abc\n"),
		PrintedCase(#"class A is Str { has $.x = 3 }; class B is A { has $.y = 4 }; my $b = B.new(:value<q>, :x(1)); say $b.x, $b.y, ' ', $b ~ "z", ' ', $b.^mro.map(*.^name).join(',')"#, "14 qz B,A,Str,Cool,Any,Mu\n"),
		PrintedCase(#"class X is Str { has $.x is rw }; my $o = X.new(:value<abc>, :x(1)); my $c = $o.clone(:x(2)); say $c, ' ', $c.x, $o.x, ' ', $c.^name"#, "abc 21 X\n"),
		PrintedCase(#"class X is Str { }; say X("abc").^name, ' ', X.new(:value<q>) ~~ Str"#, "X True\n"),
	]

	@Test("constructing a string subclass", arguments: StringParentProgramTests.constructionCases)
	func construction(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let failureCases: [RaisedCase] = [
		RaisedCase(#"class X is Str { }; X.new("abc")"#, "X::Constructor::Positional", "Default constructor for 'X' only takes named arguments"),
		RaisedCase(#"class X is Str { }; X(5)"#, "X::AdHoc", "This type cannot unbox to a native string: P6opaque, Int"),
		RaisedCase(#"class X is Str { }; my X $x = "abc""#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected X but got Str (\"abc\")"),
		RaisedCase(#"class X is Str { }; my X $x .= new(:value<abc>); $x ~= "d""#, "X::TypeCheck::Assignment", "Type check failed in assignment to $x; expected X but got Str (\"abcd\")"),
		RaisedCase(#"class X is Str { }; sub f(X $x) { 1 }; f("a")"#, "X::TypeCheck::Binding::Parameter", "Type check failed in binding to parameter '$x'; expected X but got Str (\"a\")"),
	]

	@Test("what does not fit a string subclass", arguments: StringParentProgramTests.failureCases)
	func failure(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let resultCases: [PrintedCase] = [
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); say $x.uc.^name, $x.lc.^name, $x.tc.^name, $x.flip.^name, $x.chop.^name, $x.succ.^name, $x.substr(1).^name, $x.Str.^name, $x.Stringy.^name, (~$x).^name"#, "XXXXXXXXXX\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<a,b,c>); say $x.subst(',', ';').^name, $x.fc.^name, ' ', $x.split(',').map(*.^name).join('|'), ' ', $x.comb.head.^name, $x.words.head.^name, $x.lines.head.^name"#, "XX X|X|X XXX\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); say ($x ~ "").^name, ' ', "a$x".^name, ' ', ($x x 2).^name, ' ', sprintf("%s", $x).^name, ' ', ($x,).join.^name, ' ', $x.raku.^name"#, "Str Str Str Str Str Str\n"),
		PrintedCase(#"class X is Str { has $.a }; my $x = X.new(:value<abc>, :a(1)); say $x.lc.a.raku, $x.uc.a.raku"#, "AnyAny\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); say $x.raku, ' ', $x.gist, ' ', $x.chars, ' ', $x.index('b'), ' ', $x.contains('b'), ' ', $x.ord"#, "\"abc\" abc 3 1 True 97\n"),
	]

	@Test("the types of results of string methods", arguments: StringParentProgramTests.resultCases)
	func results(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let missingMethodCases: [PrintedCase] = [
		PrintedCase(#"class X is Str { }; say X.new(:value<abc>).trim.^name"#, "X\n"),
		PrintedCase(#"class X is Str { }; say X.new(:value<abc>).trans('a' => 'b').^name"#, "X\n"),
		PrintedCase(#"class X is Str { }; say X.new(:value<abc>).indent(2).^name"#, "X\n"),
		PrintedCase(#"class X is Str { }; say X.new(:value<abc>).samecase('A').^name"#, "X\n"),
	]

	@Test("results of methods that are not there yet", arguments: StringParentProgramTests.missingMethodCases)
	func missingMethods(_ testCase: PrintedCase) {
		withKnownIssue("the methods trim, trans, indent and samecase are not supported") {
			try expectListProgram(testCase)
		}
	}

	static let interpolationCases: [PrintedCase] = [
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); say "$x".^name"#, "X\n"),
		PrintedCase(#"class X is Str { method Str { "S" }; method Stringy { "Y" } }; my $x = X.new(:value<abc>); say "a$x", ' ', "$x""#, "aY Y\n"),
	]

	@Test("interpolating a string subclass", arguments: StringParentProgramTests.interpolationCases)
	func interpolation(_ testCase: PrintedCase) {
		withKnownIssue("interpolation does not keep a string subclass or ask its Stringy") {
			try expectListProgram(testCase)
		}
	}

	static let comparisonCases: [PrintedCase] = [
		PrintedCase(#"class X is Str { has $.a }; my $x = X.new(:value<abc>, :a(1)); say $x eq "abc", ' ', $x eqv "abc", ' ', $x === "abc", ' ', $x eqv X.new(:value<abc>, :a(2)), ' ', $x === X.new(:value<abc>); say "abc" ~~ $x, ' ', $x ~~ "abc", ' ', $x ~~ Str, ' ', "abc" ~~ X"#, "True False False True True\nTrue True True False\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); say $x.WHICH.Str, ' ', $x.WHICH.^name"#, "X|abc ValueObjAt\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<42>); say +$x, ' ', $x + 1, ' ', $x.Int, ' ', $x == 42, ' ', ?$x, ' ', ?X.new"#, "42 43 42 True True False\n"),
		PrintedCase(#"class X is Str { }; my %h; %h{X.new(:value<k>)} = 1; say %h<k>, ' ', %h.keys.head.^name, ' ', set(X.new(:value<k>)){"k"}"#, "1 Str False\n"),
		PrintedCase(#"class X is Str { }; say (X.new(:value<b>), "a", X.new(:value<c>)).sort.join, ' ', X.new(:value<a>) cmp "b", ' ', so X.new(:value<abc>) ~~ /b/"#, "abc Less True\n"),
		PrintedCase(#"class X is Str { }; my $x = X.new(:value<abc>); sub f(Str $s) { $s.^name }; sub g(str $s) { $s }; sub h(Str() $s) { $s.^name }; my Str $v = $x; my str $n = $x; say f($x), ' ', g($x), ' ', h($x), ' ', $v.^name, ' ', $n"#, "X abc X X abc\n"),
	]

	@Test("comparisons, identity and parameters", arguments: StringParentProgramTests.comparisonCases)
	func comparisons(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let overrideCases: [PrintedCase] = [
		PrintedCase(#"class X is Str { method Str { "S" } }; my $x = X.new(:value<abc>); say "$x", ' ', ~$x, ' ', $x ~ "!", ' ', $x eq "abc", ' ', $x.uc, ' ', $x.chars, ' ', $x.gist, ' ', ($x,).join, ' ', ($x x 2)"#, "abc S abc! True ABC 3 abc abc abcabc\n"),
		PrintedCase(#"class X is Str { method Str { "S" } }; my $x = X.new(:value<abc>); print $x, "|"; put $x; say $x; $x.put; $x.print; say ''"#, "S|S\nabc\nS\nS\n"),
		PrintedCase(#"class X is Str { method Str { "S" }; method Stringy { "Y" } }; my $x = X.new(:value<abc>); say ~$x, ' ', $x ~ 1"#, "S abc1\n"),
		PrintedCase(#"class X is Str { method uc { "own" }; method chars { 99 } }; my $x = X.new(:value<abc>); say $x.uc, ' ', uc($x), ' ', chars($x), ' ', $x.chars"#, "own own 3 99\n"),
		PrintedCase(#"class X is Str { method gist { "G" } }; my $x = X.new(:value<abc>); say $x.gist, ' ', [$x].gist, ' ', [$x].raku"#, "G [G] [\"abc\"]\n"),
		PrintedCase(#"class X is Str { method raku { "R" } }; my $x = X.new(:value<abc>); say $x.raku, ' ', [$x].raku"#, "R [R]\n"),
		PrintedCase(#"class X is Str { method Numeric { 7 } }; my $x = X.new(:value<3>); say +$x, ' ', $x + 1, ' ', $x == 3, ' ', $x.Int, ' ', $x * 2"#, "7 8 False 7 14\n"),
		PrintedCase(#"class X is Str { method Bool { False } }; my $x = X.new(:value<3>); say ?$x, ' ', !$x, ' ', ($x ?? 'T' !! 'F')"#, "False True F\n"),
		PrintedCase(#"class X is Str { method Str { "S" } }; class Y is Str { method Str { callsame() ~ '!' } }; say Y.new(:value<q>).Str"#, "q!\n"),
	]

	@Test("overridden methods of a string subclass", arguments: StringParentProgramTests.overrideCases)
	func overrides(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
