// Traits and declarations as whole programs run through the public
// API: `is dynamic` on a variable, `is raw` on a routine, `is Map` on a hash,
// and an attribute declared with `has $x`, without a twigil.
//
// Expected values come from running the language, not from the code under
// test. Not pinned on purpose: a `$CALLER::` lookup of a variable that is not
// dynamic (the reference gives `Nil` where it could die), and the warning
// about `is rw` on a private attribute.

import RakuKit
import Testing

private func expectPrinted(_ testCase: PrintedCase, sourceLocation: SourceLocation = #_sourceLocation) throws {
	let host = try CollectedInterpreter()
	let result = host.run(testCase.source)
	#expect(
		result.error == nil, "\(testCase.source.debugDescription): \(String(describing: result.error))",
		sourceLocation: sourceLocation)
	#expect(result.printed == testCase.printed, "\(testCase.source.debugDescription)", sourceLocation: sourceLocation)
}

@Suite("Programs: is dynamic")
struct DynamicTraitProgramTests {
	static let cases: [PrintedCase] = [
		// The caller's variable is reachable through `$CALLER::`, to read and to write.
		PrintedCase(#"my $x is dynamic = 5; sub f { $CALLER::x }; say f(); sub g { $CALLER::x = 9 }; g(); say $x"#, "5\n9\n"),
		PrintedCase(#"my $x is dynamic = 3; sub f { sub inner { $DYNAMIC::x }; inner() }; say f()"#, "3\n"),
	]

	@Test("a variable declared `is dynamic` is found by the lookup through the callers", arguments: DynamicTraitProgramTests.cases)
	func dynamicVariables(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let deferredCases: [PrintedCase] = [
		PrintedCase(
			#"my $x is dynamic = 5; say $x.VAR.dynamic; my $y is dynamic; say $y.VAR.dynamic; my $z = 1; say $z.VAR.dynamic"#,
			"True\nTrue\nFalse\n"),
	]

	@Test(
		"the flag of a dynamic variable is told by its container",
		.disabled(".VAR is not implemented yet, so the flag of a container cannot be read"),
		arguments: DynamicTraitProgramTests.deferredCases)
	func dynamicFlag(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: is raw")
struct RawTraitProgramTests {
	static let cases: [PrintedCase] = [
		// A routine that is `raw` returns its container, so its call is an lvalue.
		PrintedCase(#"my $v = 1; sub f is raw { $v }; f() = 7; say $v"#, "7\n"),
		PrintedCase(#"my $v = 1; sub f is raw { $v }; my $r := f(); $r = 4; say $v"#, "4\n"),
		// Without it the value is handed over without its container.
		PrintedCase(#"my $v = 1; sub g { $v }; try { g() = 8 }; say $!.^name; say $v"#, "X::Assignment::RO\n1\n"),
	]

	@Test("a routine declared `is raw` returns the container, not the value", arguments: RawTraitProgramTests.cases)
	func rawRoutines(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: is Map")
struct MapTraitProgramTests {
	static let cases: [PrintedCase] = [
		PrintedCase(
			#"my %h is Map = a => 1, b => 2; say %h.^name; say %h.WHAT; say %h.keys.sort.join(','); say %h.elems"#,
			"Map\n(Map)\na,b\n2\n"),
	]

	@Test("a hash declared `is Map` is a Map", arguments: MapTraitProgramTests.cases)
	func maps(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}

	static let immutableCases: [PrintedCase] = [
		PrintedCase(
			#"my %h is Map = a => 1; say %h.^name; say %h<a>; try { %h<a> = 2 }; say $!.^name; try { %h<b> = 2 }; say $!.^name; say %h"#,
			"Map\n1\nX::AdHoc\nX::AdHoc\nMap.new((a => 1))\n"),
		PrintedCase(#"my %h is Map = a => 1; try { %h<a> = 2 }; say $!.message"#, "Cannot change key 'a' in an immutable Map\n"),
	]

	@Test(
		"the elements of a Map are not assignable",
		.disabled("the elements of a hash declared `is Map` can still be changed: the key lookup on the path of every %h<k> has no check yet"),
		arguments: MapTraitProgramTests.immutableCases)
	func immutableMaps(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}

@Suite("Programs: an attribute without a twigil")
struct BareAttributeProgramTests {
	static let cases: [PrintedCase] = [
		// `has $x` is a private attribute named without its twigil in the body of the class.
		PrintedCase(
			#"class C { has $x = 5; method get { $x }; method set($v) { $x = $v } }; my $c = C.new; $c.set(8); say $c.get; try { $c.x }; say $!.^name"#,
			"8\nX::Method::NotFound\n"),
		// A private attribute is not a named argument of `new`.
		PrintedCase(#"class C { has $x; method get { $x } }; say C.new(x => 3).get; say C.new.get.^name"#, "(Any)\nAny\n"),
		PrintedCase(#"class C { has $x; has $y = 4; method both { "{$x.^name} $y" } }; say C.new.both; say C.new(y => 9).both"#, "Any 4\nAny 4\n"),
		PrintedCase(#"class C { has $x = 1; has $y = $x + 1; method s { "$x $y" } }; say C.new.s"#, "1 2\n"),
		PrintedCase(#"class C { has $x; method set($v) { $x = $v; self }; method get { $x } }; say C.new.set(4).get"#, "4\n"),
		PrintedCase(#"class C { has $x = 2; method m { $!x } }; say C.new.m"#, "2\n"),
		PrintedCase(#"class C { has $x = 1; method inc { $x++; $x } }; my $c = C.new; $c.inc; say $c.inc"#, "3\n"),
		PrintedCase(#"class C { has @l; method add($v) { @l.push($v); self }; method all { @l } }; say C.new.add(1).add(2).all"#, "[1 2]\n"),
		PrintedCase(#"class C { has %h; method put($k, $v) { %h{$k} = $v; self }; method all { %h } }; say C.new.put('a', 1).all"#, "{a => 1}\n"),
		PrintedCase(#"class C { has Int $x = 5; method set($v) { $x = $v } }; my $c = C.new; try { $c.set("s") }; say $!.^name"#, "X::TypeCheck::Assignment\n"),
		// Next to a public attribute: only the public one has an accessor.
		PrintedCase(
			#"class C { has $.p = 3; has $q = 4; method sum { $!p + $q } }; my $c = C.new; say $c.p; say $c.sum; say $c.can('q').elems"#,
			"3\n7\n0\n"),
	]

	@Test("has $x declares an attribute that the body of the class names without a twigil", arguments: BareAttributeProgramTests.cases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectPrinted(testCase)
	}
}
