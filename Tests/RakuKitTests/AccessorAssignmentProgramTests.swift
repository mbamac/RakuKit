// Assigning through a method call: methods `is rw`, accessors, qualified
// accessors, `$.m`, `temp` and `let` on the result of a method, and a Proxy.
//
// Expected values come from running the language; a write to `$.m` of a method
// that gave a value is refused, whatever the form of the write.

import RakuKit
import Testing

@Suite("Programs: assigning through a method")
struct AccessorAssignmentProgramTests {
	static let containerCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v } }; my $a = A.new; $a.m = 5; $a.m++; $a.m += 2; say $a.v, " ", $a.m"#, "8 8\n"),
		PrintedCase(#"class A { has $.v = 1; method m is rw { return-rw $!v }; method n { return-rw $!v } }; my $a = A.new; $a.m = 5; my $x = $a.v; $a.n = 6; say $x, " ", $a.v"#, "5 6\n"),
		PrintedCase(#"class A { has $.v = 1; method m(--> Int) is rw { $!v } }; my $a = A.new; $a.m = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { has $.v = 1; method m is raw { $!v } }; my $a = A.new; $a.m = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v } }; my $a = A.new; $a."m"() = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { has @.v = 1, 2; method m($i) is rw { @!v[$i] } }; my $a = A.new; $a.m(1) = 5; $a.m(3) = 7; ($a.m: 0) = 4; say $a.v"#, "[4 5 (Any) 7]\n"),
		PrintedCase(#"class A { has $.v = 1; multi method m is rw { $!v }; multi method m(Int $x) is rw { $!v } }; my $a = A.new; $a.m = 5; $a.m(1) = 6; say $a.v"#, "6\n"),
		PrintedCase(#"class A { has $!v = 1; method m is rw { if True { $!v } else { my $ = 3 } } }; my $a = A.new; $a.m = 5; say $a.m"#, "5\n"),
		PrintedCase(#"class A { my $v = 1; method m is rw { $v }; method r { $v } }; A.m = 6; say A.r"#, "6\n"),
		PrintedCase(#"class A { has $.v = 1; submethod m is rw { $!v } }; my $a = A.new; $a.m = 5; say $a.v"#, "5\n"),
		PrintedCase(#"class A { has $.v is rw = 1; method v is rw { $!v } }; my $a = A.new; $a.v = 5; say $a.v"#, "5\n"),
		// An array takes the whole of an assignment.
		PrintedCase(#"class A { has @.v = 1, 2; method m { @!v } }; my $a = A.new; $a.m = 5, 6; say $a.v"#, "[5 6]\n"),
		PrintedCase(#"class A { has $.v = [1, 2] }; my $a = A.new; $a.v[0] = 9; $a.v.push(3); say $a.v; $a.v = 5; say $a.v"#, "[9 2 3]\n[5]\n"),
		PrintedCase(#"class A { has $.v is rw = 1 }; my $a = A.new; $a.v .= succ; my $x = $a.v; $a.v .= Str; say $x, " ", $a.v.raku"#, "2 \"2\"\n"),
		PrintedCase(#"class A { has Int $.v is rw = 1 }; my $a = A.new; $a.v = Nil; say $a.v.raku"#, "Int\n"),
		PrintedCase(#"class A { has $.v is rw = 1 }; my $a = A.new; ($a.v, my $b) = 7, 8; say $a.v, " ", $b"#, "7 8\n"),
		PrintedCase(#"class A { has $.v is rw = 1 }; my $a = A.new; my $r := $a.v; $r = 9; say $a.v"#, "9\n"),
		PrintedCase(#"class P { has $.x is rw = 1 }; class C is P { method x is rw { callsame } }; my $o = C.new; $o.x = 5; say $o.x, " ", $o.P::x"#, "5 5\n"),
	]

	@Test("a method that gives a container can be assigned to", arguments: AccessorAssignmentProgramTests.containerCases)
	func container(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let qualifiedCases: [PrintedCase] = [
		PrintedCase(#"class C { has $.x is rw }; my $o = C.new(x => 42); $o.C::x = 5; say $o.x"#, "5\n"),
		PrintedCase(#"class P { has $.x is rw; method px { $!x } }; class C is P { has $.x is rw; method cx { $!x } }; my $o = C.new(x => 42); $o.P::x = 5; say $o.px, " ", $o.cx, " ", $o.x, " ", $o.P::x"#, "5 42 42 5\n"),
		PrintedCase(#"class C { has $.x is rw; method t { self.C::x = 7; $!x } }; say C.new(x => 1).t"#, "7\n"),
	]

	@Test("a qualified accessor writes the attribute of that class", arguments: AccessorAssignmentProgramTests.qualifiedCases)
	func qualified(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let refusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.v = 1 }; my $a = A.new; $a.v += 2"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class A { has $.v = 1 }; my $a = A.new; $a.v .= succ"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class A { has $.v }; my $a = A.new; $a.v //= 2"#, "X::Assignment::RO", "Cannot modify an immutable 'Any' type object"),
		RaisedCase(#"class A { has $.v }; my $a = A.new; $a.v = 5"#, "X::Assignment::RO", "Cannot modify an immutable 'Any' type object"),
		RaisedCase(#"class A { has $.v = 1; method bb { self.v = 666 } }; A.new.bb"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class A { has $.v = 1; method bb { self.v += 2 } }; A.new.bb"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class C { has $.x }; my $o = C.new(x => 42); $o.C::x = 5"#, "X::Assignment::RO", "Cannot modify an immutable Int (42)"),
		RaisedCase(#"class A { method m { my $x = 5; $x } }; A.m = 6"#, "X::Assignment::RO", "Cannot modify an immutable Int (5)"),
		RaisedCase(#"class A { method m { Any } }; A.m = 6"#, "X::Assignment::RO", "Cannot modify an immutable 'Any' type object"),
		RaisedCase(#"class A { method m { Nil } }; A.m = 6"#, "X::Assignment::RO", "Cannot modify an immutable Nil value"),
		RaisedCase(#"class A { has $.v = 1; method m { return $!v } }; my $a = A.new; $a.m = 5"#, "X::Assignment::RO", nil),
		RaisedCase(#"class A { has $.v is rw = 1; method v2 { self.v } }; my $a = A.new; $a.v2 = 3"#, "X::Assignment::RO", nil),
		RaisedCase(#"class A { has $.v = 1 }; my $a = A.new; $a.v++"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { has $.v = 1 }; my $a = A.new; ++$a.v"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { has $.v = 1; method bb { self.v++ } }; A.new.bb"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { method m { 5 } }; A.m++"#, "X::Multi::NoMatch", nil),
		RaisedCase(#"class A { has Int $.v is rw = 1 }; my $a = A.new; $a.v = "x""#, "X::TypeCheck::Assignment", #"Type check failed in assignment to $!v; expected Int but got Str ("x")"#),
		RaisedCase(#"class A { has $.v is rw = 1 }; A.v = 4"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
		RaisedCase(#"class A { has $.v = 1 }; my $a = A.new; my $r := $a.v; $r = 9"#, "X::AdHoc", "Cannot assign to an immutable value"),
		RaisedCase(#"say 'x'; class A { has $.v = 1; method bb { $.v := 5 } }"#, "X::Bind", "Cannot use bind operator with this left-hand side"),
	]

	@Test("a method that gives a value cannot be assigned to", arguments: AccessorAssignmentProgramTests.refusedCases)
	func refused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let dotFailureCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.v = 1; method bb { $.v = 666 } }; A.new.bb"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { has $.v; method bb { $.v = 666 } }; A.new.bb"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { has $.v = 4; method bb { $.v += 2 } }; A.new.bb"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { has $.v; method bb { $.v //= 2 } }; A.new.bb"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		RaisedCase(#"class A { method m { 5 }; method t { $.m = 6 } }; A.t"#, "X::AdHoc", "Cannot assign to a readonly variable or a value"),
		// `@.m` is a list and keeps its own error.
		RaisedCase(#"class A { method m { 1 }; method t { @.m = 5 } }; A.t"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)"),
		RaisedCase(#"class A { has $.v = 1; method bb { $.v = 666 } }; A.bb"#, "X::AdHoc", "Cannot look up attributes in a A type object. Did you forget a '.new'?"),
	]

	@Test("a write to $.m of a value is refused", arguments: AccessorAssignmentProgramTests.dotFailureCases)
	func dotFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	// Each of these forms fails and leaves the attribute as it was.
	static let silentWriteCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v = 1; method bb { try { $.v++ }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method bb { try { ++$.v }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method bb { try { $.v .= succ }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method bb { try { my $r := $.v; $r = 7 }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method bb { try { ($.v) = 666 }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method bb { try { temp $.v = 5 }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { has $.v = 1; method f($x is rw) { $x = 7 }; method bb { try { self.f($.v) }; say $!.defined, " ", $!v } }; A.new.bb"#, "True 1\n"),
		PrintedCase(#"class A { method m { 5 }; method t { try { $.m++ }; say $!.defined } }; A.t"#, "True\n"),
	]

	@Test("no write to a read-only $.m is dropped in silence", arguments: AccessorAssignmentProgramTests.silentWriteCases)
	func silentWrites(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let dotContainerCases: [PrintedCase] = [
		PrintedCase(#"class A { has @.b = [1]; method bb { $.b = 666; say @!b } }; A.new.bb"#, "[666]\n"),
		PrintedCase(#"class A { has $.b = [1]; method bb { $.b = 666; say $!b } }; A.new.bb"#, "[666]\n"),
		PrintedCase(#"class A { has %.h = a => 1; method bb { %.h = b => 2; say %!h } }; A.new.bb"#, "{b => 2}\n"),
		PrintedCase(#"class A { has $.v is rw = 1; method bb { $.v++; $.v += 2; $.v .= succ; say $!v } }; A.new.bb"#, "5\n"),
		PrintedCase(#"class A { has $.v = 1; method m is rw { $!v }; method bb { $.m = 8; say $!v } }; A.new.bb"#, "8\n"),
		PrintedCase(#"class A { has $.b = 42; method bb { say $.b.VAR.^name } }; A.new.bb"#, "Scalar\n"),
	]

	@Test("what $.m gives can be written to when it is a container", arguments: AccessorAssignmentProgramTests.dotContainerCases)
	func dotContainers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let localizerCases: [PrintedCase] = [
		PrintedCase(#"class T { has $.a = 3; method l is rw { $!a } }; my $o = T.new; { temp $o.l = 8; say $o.a }; say $o.a"#, "8\n3\n"),
		PrintedCase(#"class T { has $.a = 3; method l is rw { return-rw $!a } }; my $o = T.new; { temp $o.l = 8; say $o.a }; say $o.a"#, "8\n3\n"),
		// Without an assignment the current value is the one that comes back.
		PrintedCase(#"class T { has $.a = 3; method l is rw { $!a } }; my $o = T.new; { temp $o.l; say $o.a; $o.l = 9 }; say $o.a"#, "3\n3\n"),
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; { temp $o.a = 8; say $o.a }; say $o.a"#, "8\n3\n"),
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; { temp $o.a += 4; say $o.a }; say $o.a"#, "7\n3\n"),
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; { temp $o."a"() = 8 }; say $o.a"#, "3\n"),
		PrintedCase(#"class T { has @.a = 1, 2 }; my $o = T.new; { temp $o.a = 5, 6; say $o.a.raku }; say $o.a"#, "[5, 6]\n[1 2]\n"),
		PrintedCase(#"class T { has $.a is rw = 3; method t { { temp $.a = 8; say $!a }; say $!a } }; T.new.t"#, "8\n3\n"),
		// The invocant is evaluated once.
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; my $n = 0; sub g { $n++; $o }; { temp g().a = 8 }; say $n, " ", $o.a"#, "1 3\n"),
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; sub f($ok) { let $o.a = 8; $ok ?? 1 !! Nil }; f(True); my $x = $o.a; $o.a = 3; f(False); say $x, " ", $o.a"#, "8 3\n"),
		PrintedCase(#"class T { has $.a is rw = 3 }; my $o = T.new; try { let $o.a = 8; die "x" }; say $o.a"#, "3\n"),
	]

	@Test("temp and let restore what a method gave", arguments: AccessorAssignmentProgramTests.localizerCases)
	func localizers(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let localizerFailureCases: [RaisedCase] = [
		RaisedCase(#"class T { has $.a = 3 }; my $o = T.new; temp $o.a = 8"#, "X::Localizer::NoContainer", "Can only use 'temp' on a container"),
		RaisedCase(#"class T { method m { 3 } }; my $o = T.new; temp $o.m = 8"#, "X::Localizer::NoContainer", "Can only use 'temp' on a container"),
	]

	@Test("temp needs a container", arguments: AccessorAssignmentProgramTests.localizerFailureCases)
	func localizerFailures(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}

	static let proxyCases: [PrintedCase] = [
		PrintedCase(#"class A { has $.v = 1; method p is rw { Proxy.new(FETCH => { $!v }, STORE => -> $, $n { $!v = $n * 2 }) } }; my $a = A.new; $a.p = 5; my $x = $a.p; $a.p++; $a.p += 1; say $x, " ", $a.v"#, "10 46\n"),
		PrintedCase(#"class A { has $.v = 1; method p { return-rw Proxy.new(FETCH => { $!v }, STORE => -> $, $n { $!v = $n * 2 }) } }; my $a = A.new; $a.p = 5; say $a.v"#, "10\n"),
		// `temp` puts the value back through STORE.
		PrintedCase(#"class A { has $.v = 1; method p is rw { Proxy.new(FETCH => { $!v }, STORE => -> $, $n { $!v = $n * 2 }) } }; my $a = A.new; { temp $a.p = 5; say $a.v }; say $a.v"#, "10\n2\n"),
	]

	@Test("a method that gives a Proxy", arguments: AccessorAssignmentProgramTests.proxyCases)
	func proxies(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	static let proxyRefusedCases: [RaisedCase] = [
		RaisedCase(#"class A { has $.v = 1; method p { Proxy.new(FETCH => { $!v }, STORE => -> $, $n { $!v = $n * 2 }) } }; my $a = A.new; $a.p = 5"#, "X::Assignment::RO", "Cannot modify an immutable Int (1)")
	]

	@Test("a Proxy from a method that is not rw is read", arguments: AccessorAssignmentProgramTests.proxyRefusedCases)
	func proxyRefused(_ testCase: RaisedCase) throws {
		try expectRaised(testCase)
	}
}
