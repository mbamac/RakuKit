// The text of objects as whole programs (`.raku`, `.gist`, `.Str`, cycles,
// type objects in string context) and their identity (`===`, `eqv`, `.WHICH`).
// Numbers of objects differ between runs, so they are replaced by `N`.
//
// Expected values come from running the language.

import RakuKit
import Testing

@Suite("Programs: text and identity of objects")
struct ObjectTextProgramTests {
	static let rakuCases: [PrintedCase] = [
		// An attribute shows by its own sigil, whatever the parent calls `x`.
		PrintedCase(#"class P { has $.x = 5 }; class C is P { has @.x }; say C.new.raku, ' ', C.new(x => (1,2)).raku; class E is P { has %.x }; say E.new.raku; class D { has $!x = 9; has @.y }; say D.new.raku"#, "C.new(x => [], x => 5) C.new(x => [1, 2], x => $(1, 2))\nE.new(x => {}, x => 5)\nD.new(y => [])\n"),
		PrintedCase(#"class A { has int $.i = 3; has str $.s = 'q'; has num $.n = 1.5e0 }; say A.new.raku, ' ', A.new(:i(7)).gist"#, "A.new(i => 3, s => \"q\", n => 1.5e0) A.new(i => 7, s => \"q\", n => 1.5e0)\n"),
		PrintedCase(#"class B { has int @.a = 1, 2; has int $!p = 4 }; say B.new.raku"#, "B.new(a => array[int].new(1, 2))\n"),
		PrintedCase(#"class P { has $.p = 1; has $!pp = 2 }; class A is P { has $.a = 3; has $!b = 4; has $c = 5; has @.d; has %.e; has &.f; has $.g }; say A.new.raku; say A.new.gist"#, "A.new(a => 3, d => [], e => {}, f => Callable, g => Any, p => 1)\nA.new(a => 3, d => [], e => {}, f => Callable, g => Any, p => 1)\n"),
		PrintedCase(#"class G { has $.g = 1 }; class P1 is G { has $.p1 = 2 }; class P2 is G { has $.p2 = 3 }; class A is P1 is P2 { has $.a = 4 }; say A.new.raku"#, "A.new(a => 4, p1 => 2, p2 => 3, g => 1)\n"),
		PrintedCase(#"class A { }; say A.new.raku, ' ', A.new.gist, ' ', A.raku, ' ', A.gist"#, "A.new A.new A (A)\n"),
		PrintedCase(#"class P { has $.p = 1 }; class A is P { has $.p = 2 }; say A.new.raku"#, "A.new(p => 2, p => 1)\n"),
		PrintedCase(#"class A { has $.x }; say A.new(:x("a\nb")).raku; say A.new(:x(1..3)).raku; say A.new(:x(Nil)).raku; say A.new(:x(1.5)).raku; say A.new(:x(:a(1))).raku"#, "A.new(x => \"a\\nb\")\nA.new(x => 1..3)\nA.new(x => Any)\nA.new(x => 1.5)\nA.new(x => :a(1))\n"),
		PrintedCase(#"class A { has $.x }; say A.new(:x(A.new(:x(2)))).raku"#, "A.new(x => A.new(x => 2))\n"),
		PrintedCase(#"class A { has $.x }; say A.new(:x[1,2]).raku; say A.new(:x{:a(1)}).raku; say A.new(:x((1,2))).raku; say A.new(:x(set(1))).raku"#, "A.new(x => $[1, 2])\nA.new(x => ${:a(1)})\nA.new(x => $(1, 2))\nA.new(x => Set.new(1))\n"),
		PrintedCase(#"class A { has $.x }; say A.new(:x(<a b>)).raku; say A.new(:x(Order::Less)).raku; say A.new(:x(*)).raku; say A.new(:x(A)).raku"#, "A.new(x => $(\"a\", \"b\"))\nA.new(x => Order::Less)\nA.new(x => *)\nA.new(x => A)\n"),
		PrintedCase(#"my $o = class { has $.x }.new(:x(1)); say so $o.raku ~~ /^ '<anon|' \d+ '>.new(x => 1)' $/"#, "True\n"),
		PrintedCase(#"module M { our class C { has $.x } }; my $o = M::C.new(:x(1)); say $o.raku, ' ', $o.WHAT.gist, ' ', $o.WHAT.raku"#, "M::C.new(x => 1) (C) M::C\n"),
		PrintedCase(#"class A::B { has $.x }; say A::B.new(:x(1)).raku, ' ', A::B.gist, ' ', A::B.raku"#, "A::B.new(x => 1) (B) A::B\n"),
		PrintedCase(#"role R { has $.r = 1; has $!s = 3 }; class A does R { has $.x = 2 }; say A.new.raku"#, "A.new(x => 2, r => 1)\n"),
		PrintedCase(#"role Ro { has $.r = 1 }; class A { has $.x = 2 }; my $o = A.new but Ro; say $o.raku; say $o.^name, ' ', $o.WHAT.gist"#, "A+{Ro}.new(r => 1, x => 2)\nA+{Ro} (A+{Ro})\n"),
		PrintedCase(#"role R { has $.r = 1 }; say R.new.raku, ' ', R.new.^name"#, "R.new(r => 1) R\n"),
		PrintedCase(#"class A { has $.x }; say [A.new(:x(1)), A.new(:x(2))].gist"#, "[A.new(x => 1) A.new(x => 2)]\n"),
		PrintedCase(#"class A { has $.x }; my %h = a => A.new(:x(1)); say %h.gist; say %h.raku"#, "{a => A.new(x => 1)}\n{:a(A.new(x => 1))}\n"),
	]

	@Test("raku and gist of an object", arguments: ObjectTextProgramTests.rakuCases)
	func raku(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let notBuiltCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is built(False) = 1; has $!y is built = 2; has $.z is rw = 3 }; say A.new.raku"#, "A.new(y => 2, z => 3)\n"),
		PrintedCase(#"class A { has $.x is built(False); submethod BUILD(:$!x) { } }; say A.new(:x(1)) eqv A.new(:x(2))"#, "True\n"),
	]

	@Test("the text and equivalence of attributes marked with is built", arguments: ObjectTextProgramTests.notBuiltCases)
	func notBuilt(_ testCase: PrintedCase) {
		withKnownIssue("the trait is built with an argument is not supported") {
			try expectListProgram(testCase)
		}
	}

	static let cycleCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x is rw }; my $o = A.new; $o.x = $o; say $o.raku.subst(/\d+/, 'N', :g); say $o.gist.subst(/\d+/, 'N', :g)"#, "(my \\A_N = A.new(x => A_N))\n(my \\A_N = A.new(x => A_N))\n"),
		PrintedCase(#"class A { has $.x is rw }; my $a = A.new; my $b = A.new(:x($a)); $a.x = $b; say $a.raku.subst(/\d+/, 'N', :g)"#, "(my \\A_N = A.new(x => A.new(x => A_N)))\n"),
		PrintedCase(#"class A { has @.x }; my $a = A.new; $a.x.push($a); say $a.raku.subst(/\d+/, 'N', :g)"#, "(my \\A_N = A.new(x => [A_N]))\n"),
		PrintedCase(#"class A { has %.x }; my $a = A.new; $a.x<s> = $a; say $a.raku.subst(/\d+/, 'N', :g)"#, "(my \\A_N = A.new(x => {:s(A_N)}))\n"),
		// The same object twice side by side is no cycle.
		PrintedCase(#"class A { has $.x; has $.y }; my $i = A.new(:x(1)); say A.new(:x($i), :y($i)).raku"#, "A.new(x => A.new(x => 1, y => Any), y => A.new(x => 1, y => Any))\n"),
	]

	@Test("an object holding itself", arguments: ObjectTextProgramTests.cycleCases)
	func cycles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let ownCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x; method raku { "R" } }; my $o = A.new(:x(1)); say $o.raku, ' ', $o.gist, ' ', [$o].raku; class B { has $.b }; say B.new(:b($o)).raku"#, "R R [R]\nB.new(b => R)\n"),
		PrintedCase(#"class A { has $.x; method gist { "G" } }; my $o = A.new(:x(1)); say $o.raku; say $o.gist, ' ', [$o].gist, ' ', [$o].raku; say A.gist, A.raku"#, "A.new(x => 1)\nG [G] [A.new(x => 1)]\nGA\n"),
		PrintedCase(#"class A { has $.x; method Str { "S" } }; my $o = A.new(:x(1)); say $o.raku; say $o.gist; say "$o", ~$o, $o ~ "x", ' ', [$o].Str, ' ', $o eq "S""#, "A.new(x => 1)\nA.new(x => 1)\nSSSx S True\n"),
		PrintedCase(#"class A { has $.x; multi method gist(A:D:) { "G" ~ $!x } }; say A.new(:x(1)).gist, ' ', A.gist"#, "G1 (A)\n"),
		PrintedCase(#"class A { has $.x; method gist { callsame() ~ '!' } }; say A.new(:x(1)).gist, ' ', A.gist"#, "A.new(x => 1)! (A)!\n"),
		PrintedCase(#"class A { has $.x; method perl { "PERL" } }; my $o = A.new(:x(1)); say $o.raku, $o.gist"#, "PERLPERL\n"),
	]

	@Test("own raku, gist and Str", arguments: ObjectTextProgramTests.ownCases)
	func own(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let strCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x }; my $o = A.new(:x(1)); say so $o.Str ~~ /^ 'A<' \d+ '>' $/, ' ', so "$o" ~~ /^ 'A<' \d+ '>' $/"#, "True True\n"),
		PrintedCase(#"class A { has $.x }; my $o = A.new(:x(1)); say $o.Str eq $o.Str, ' ', $o.Str eq A.new(:x(1)).Str, ' ', $o.Str eq $o.clone.Str"#, "True False False\n"),
		PrintedCase(#"class A { has $.x }; my $o = A.new; say ?$o, $o.defined, $o.so, !$o"#, "TrueTrueTrueFalse\n"),
		PrintedCase(#"class A { has $.x; method Str { callsame() } }; say so A.new.Str ~~ /^ 'A<' \d+ '>' $/"#, "True\n"),
	]

	@Test("the string and truth of an object", arguments: ObjectTextProgramTests.strCases)
	func string(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let numericCases: [RaisedCase] = [
		RaisedCase(#"class A { }; +A.new"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { }; A.new + 1"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { }; A.new == A.new"#, "X::Multi::NoMatch", nil),
	]

	@Test("an object without Numeric is no number", arguments: ObjectTextProgramTests.numericCases)
	func numeric(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let intCases: [RaisedCase] = [
		RaisedCase(#"class A { }; A.new.Int"#, "X::Multi::NoMatch", nil)
	]

	@Test("an object has no Int", arguments: ObjectTextProgramTests.intCases)
	func noInt(_ testCase: RaisedCase) {
		withKnownIssue("Int called on an object without Numeric is not refused as a multi with no match") {
			try expectRaised(testCase)
		}
	}

	static let warningCases: [(source: String, printed: String, warning: String)] = [
		(#"class A { }; say "[{"" ~ A}]""#, "[]\n", "Use of uninitialized value of type A in string context."),
		(#"class A { }; say A + 1"#, "1\n", "Use of uninitialized value of type A in numeric context"),
		(#"our class Out { our class In { } }; say "" ~ Out::In, '.'"#, ".\n", "Use of uninitialized value of type Out::In in string context."),
	]

	@Test("a type object as a string or a number warns", arguments: ObjectTextProgramTests.warningCases.indices)
	func warnings(_ index: Int) throws {
		let testCase = ObjectTextProgramTests.warningCases[index]
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		#expect(host.errors.text.contains(testCase.warning), "\(testCase.source.debugDescription): \(host.errors.text.debugDescription)")
	}

	static let namedWarningCases: [(source: String, printed: String, warning: String)] = [
		(#"class A { }; my $x = A; say "a$x""#, "a\n", "Use of uninitialized value $x of type A in string context."),
		(#"class A { }; say [A].join(","), '.'"#, ".\n", "Use of uninitialized value element of type A in string context."),
		(#"class A { }; my A $x; say +$x"#, "0\n", "Use of uninitialized value $x of type A in numeric context"),
	]

	@Test("a warning names the variable that holds a type object", arguments: ObjectTextProgramTests.namedWarningCases.indices)
	func namedWarnings(_ index: Int) throws {
		let testCase = ObjectTextProgramTests.namedWarningCases[index]
		let host = try CollectedInterpreter()
		let result = host.run(testCase.source)
		#expect(result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))")
		#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)")
		withKnownIssue("a warning about a type object does not name the variable it came from") {
			#expect(host.errors.text.contains(testCase.warning), "\(testCase.source.debugDescription): \(host.errors.text.debugDescription)")
		}
	}

	static let identityCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.x }; my ($a, $b) = A.new(:x(1)), A.new(:x(1)); say $a === $b, ' ', $a === $a, ' ', $a ~~ $b, ' ', $a ~~ $a, ' ', $a =:= $b"#, "False True False True False\n"),
		PrintedCase(#"class A { has $.x }; my ($a, $b) = A.new(:x(1)), A.new(:x(1)); say $a eqv $b, ' ', $a eqv $a, ' ', $a eqv A.new(:x(2)), ' ', $a eq $b"#, "True True False False\n"),
		PrintedCase(#"class A { has $.x; has @.y }; say A.new(:x(1), :y(1,2)) eqv A.new(:x(1), :y(1,2)), ' ', A.new(:x(1), :y(1,2)) eqv A.new(:x(1), :y(1,3)), ' ', A.new(:x(1)) eqv A.new(:x(1.0))"#, "True False False\n"),
		// Private attributes are not part of the comparison.
		PrintedCase(#"class A { has $!z; submethod BUILD(:$!z) { } }; say A.new(:z(1)) eqv A.new(:z(2))"#, "True\n"),
		PrintedCase(#"class A { has $.x; method raku { "same" } }; say A.new(:x(1)) eqv A.new(:x(2))"#, "True\n"),
		PrintedCase(#"class A { has $.x }; class B is A { }; say A.new(:x(1)) eqv B.new(:x(1)), ' ', A eqv B, ' ', A eqv A, ' ', A.new eqv A"#, "False False True False\n"),
		PrintedCase(#"class P { has $.p }; class A is P { has $.x }; say A.new(:p(1), :x(1)) eqv A.new(:p(2), :x(1))"#, "False\n"),
		PrintedCase(#"class A { }; say A.new eqv A.new, ' ', A.new === A.new, ' ', A === A"#, "True False True\n"),
		PrintedCase(#"class A { }; my $a = A.new; say $a.WHICH.^name, ' ', A.WHICH.^name, ' ', $a.WHICH === $a.WHICH, ' ', $a.WHICH eq A.new.WHICH"#, "ObjAt ValueObjAt True False\n"),
		PrintedCase(#"class A { }; my $a = A.new; say so $a.WHICH.Str ~~ /^ 'A|' \d+ $/, ' ', so A.WHICH.Str ~~ /^ 'A|U' \d+ $/"#, "True True\n"),
		PrintedCase(#"class A { has $.x; method WHICH { ValueObjAt.new("A|$!x") } }; my ($a, $b) = A.new(:x(1)), A.new(:x(1)); say $a === $b, ' ', set($a, $b).elems, ' ', ($a, $b).unique.elems"#, "True 1 1\n"),
		PrintedCase(#"class A { has $.x; method WHICH { "A|$!x" } }; my ($a, $b) = A.new(:x(1)), A.new(:x(1)); say $a === $b, ' ', set($a, $b).elems"#, "True 1\n"),
		PrintedCase(#"class A { has $.x }; my ($a, $b) = A.new(:x(1)), A.new(:x(1)); say set($a, $b, $a).elems, ($a, $b, $a).unique.elems, bag($a, $a){$a}"#, "222\n"),
		PrintedCase(#"class A { has $.x }; my %h{Any}; my $k = A.new(:x(1)); %h{$k} = 1; say %h{$k}, ' ', %h{A.new(:x(1))}.raku, ' ', %h.elems"#, "1 Any 1\n"),
	]

	@Test("identity and equivalence", arguments: ObjectTextProgramTests.identityCases)
	func identity(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}
