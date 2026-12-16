// Natively typed variables, parameters and attributes with a size (`int8` …
// `uint64`, `num32`, `byte`): what a store keeps, where the value wraps
// around, what the types are called and what they are not, and the methods
// that cut a number down to one of them.
//
// Expected values come from running the language, not from the code under
// test; each program is a line of a snippet list run one process per line
// with a time limit. Where the programs here differ from what that run
// printed, the case says so in a comment.

import RakuKit
import Testing

@Suite("Programs: native types with a size")
struct NativeSizedTypeProgramTests {
	static let wrapCases: [PrintedCase] = [
		// The step wraps around at both ends of each width.
		PrintedCase("my int8 $x = 127; $x++; say $x", "-128\n"),
		PrintedCase("my int8 $x = -128; $x--; say $x", "127\n"),
		PrintedCase("my uint8 $x = 255; $x++; say $x", "0\n"),
		PrintedCase("my uint8 $x = 0; $x--; say $x", "255\n"),
		PrintedCase("my int16 $x = 32767; $x++; say $x", "-32768\n"),
		PrintedCase("my uint16 $x = 65535; $x++; say $x", "0\n"),
		PrintedCase("my int32 $x = 2147483647; $x++; say $x", "-2147483648\n"),
		PrintedCase("my uint32 $x = 4294967295; $x++; say $x", "0\n"),
		// A later store wraps around.
		PrintedCase("my int8 $x; $x = 131; say $x", "-125\n"),
		PrintedCase("my int8 $x; $x = -129; say $x", "127\n"),
		PrintedCase("my uint8 $x; $x = -1; say $x", "255\n"),
		PrintedCase("my uint8 $x; $x = 256; say $x", "0\n"),
		PrintedCase("my int16 $x; $x = 32768; say $x", "-32768\n"),
		PrintedCase("my uint16 $x; $x = 65537; say $x", "1\n"),
		PrintedCase("my int32 $x; $x = 2147483648; say $x", "-2147483648\n"),
		PrintedCase("my uint32 $x; $x = 4294967297; say $x", "1\n"),
		PrintedCase("my byte $x; $x = 300; say $x", "44\n"),
		PrintedCase("my uint $x; $x = -1; say $x", "18446744073709551615\n"),
		// An expression that is computed wraps around when it is stored; the arithmetic on the value read does not.
		PrintedCase("my int8 $x = 2**8 - 1; say $x", "-1\n"),
		PrintedCase("my int8 $x = 127; say $x + 1", "128\n"),
		PrintedCase("my uint8 $x = 5; $x += 300; say $x", "49\n"),
		PrintedCase("my uint8 $x = 5; $x *= 100; say $x", "244\n"),
		PrintedCase("my int8 $x = 100; $x += 100; say $x", "-56\n"),
		PrintedCase("my uint8 $x = 5; $x = $x - 10; say $x", "251\n"),
		PrintedCase("my int8 $x = -128; say -$x", "128\n"),
		PrintedCase("my uint8 $x = 200; my uint8 $y = 100; my $z = $x + $y; say $z", "300\n"),
		// What is read from the variable is an ordinary Int.
		PrintedCase("my int8 $x = 5; my $y = $x; say $y.WHAT", "(Int)\n"),
		PrintedCase("my int8 $x = 5; say $x.WHAT; say $x.Str; say $x.raku", "(Int)\n5\n5\n"),
		PrintedCase("my uint8 $x = 5; say ($x == 5); say $x.is-prime; say $x ~~ Int", "True\nTrue\nTrue\n"),
	]

	@Test("a native integer of a size wraps around at the ends of its width", arguments: NativeSizedTypeProgramTests.wrapCases)
	func wrapping(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let sixtyFourBitCases: [PrintedCase] = [
		PrintedCase("my int64 $x; $x = 9223372036854775807; say $x", "9223372036854775807\n"),
		PrintedCase("my uint64 $x; $x = 18446744073709551615; say $x", "18446744073709551615\n"),
		// Above 2**63 the value is a long Int.
		PrintedCase("my uint64 $x = 9223372036854775808; say $x; $x++; say $x", "9223372036854775808\n9223372036854775809\n"),
		PrintedCase("my uint64 $x = 9223372036854775807; $x++; say $x", "9223372036854775808\n"),
		PrintedCase("my uint64 $x = 9223372036854775808; $x--; say $x", "9223372036854775807\n"),
		PrintedCase("my uint64 $x = 18446744073709551615; $x--; say $x", "18446744073709551614\n"),
		PrintedCase("my uint64 $x = 18446744073709551615; say $x + 1", "18446744073709551616\n"),
		// A store beyond 64 bits is refused, with or without a sign.
		PrintedCase("my int $x; try $x = 2**64; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my int8 $x; try $x = 2**64; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my uint64 $x; try $x = 2**64; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my uint64 $x; try $x = -2**63 - 1; say $!.^name", "X::AdHoc\n"),
	]

	@Test("the 64-bit types keep the values that do not fit a signed word, and refuse those that do not fit 64 bits", arguments: NativeSizedTypeProgramTests.sixtyFourBitCases)
	func sixtyFourBits(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let singlePrecisionCases: [PrintedCase] = [
		PrintedCase("my num32 $x = 0.1e0; say $x", "0.10000000149011612\n"),
		PrintedCase("my num32 $x = 1e40; say $x", "Inf\n"),
		PrintedCase("my num32 $x = 3e0; $x = $x / 7e0; say $x", "0.4285714328289032\n"),
		PrintedCase("my num64 $x = 0.1e0; say $x", "0.1\n"),
		PrintedCase("my num32 $x = 1e0; $x++; say $x", "2\n"),
		// A step that the width cannot show leaves the number as it was.
		PrintedCase("my num32 $x = 16777216e0; $x++; say $x", "16777216\n"),
	]

	@Test("a num32 variable keeps what a single-precision number can", arguments: NativeSizedTypeProgramTests.singlePrecisionCases)
	func singlePrecision(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let parameterCases: [PrintedCase] = [
		PrintedCase("sub f(int8 $x) { $x }; say f(200)", "-56\n"),
		PrintedCase("sub f(uint8 $x) { $x }; say f(-1)", "255\n"),
		PrintedCase("sub f(int16 $x) { $x }; say f(40000)", "-25536\n"),
		PrintedCase("sub f(uint16 $x) { $x }; say f(-1)", "65535\n"),
		PrintedCase("sub f(int32 $x) { $x }; say f(3000000000)", "-1294967296\n"),
		PrintedCase("sub f(uint32 $x) { $x }; say f(-1)", "4294967295\n"),
		PrintedCase("sub f(uint64 $x) { $x }; say f(18446744073709551615)", "18446744073709551615\n"),
		PrintedCase("sub f(num32 $x) { $x }; say f(0.1e0)", "0.10000000149011612\n"),
		PrintedCase("sub f(uint8 :$x) { $x }; say f(:x(-1))", "255\n"),
		// A copy of the argument is a variable of the same type, so it wraps around too.
		PrintedCase("sub f(int8 $x is copy) { $x++; $x }; say f(127)", "-128\n"),
		PrintedCase("sub g(uint8 $x is copy) { $x--; $x }; say g(0)", "255\n"),
		PrintedCase("sub f(int8 $x, int16 $y) { $x + $y }; say f(200, 40000)", "-25592\n"),
		// A default is cut down like an argument.
		PrintedCase("sub f(uint8 :$x = 300) { $x }; say f()", "44\n"),
		PrintedCase("sub f(uint8 $x = 300) { $x }; say f()", "44\n"),
		// A value that is no integer, or a type object, is refused.
		PrintedCase("sub f(int8 $x) { $x }; try f(1.5); say $!.^name", "X::AdHoc\n"),
		PrintedCase("sub f(uint8 $x) { $x }; try f(Int); say $!.^name", "X::AdHoc\n"),
		// An allomorph gives the number beside the text.
		PrintedCase("sub f(int $x) { $x }; say f(val('42'))", "42\n"),
		PrintedCase("sub f(num $x) { $x }; say f(val('4e2')) == 400", "True\n"),
		PrintedCase("sub h(int8 $x) { $x }; say h(val('300'))", "44\n"),
		PrintedCase("my int $x = val('42'); say $x", "42\n"),
		// The type of the number must fit the kind of the parameter.
		PrintedCase("sub f(int $x) { $x }; try f(val('4e2')); say $!.^name", "X::AdHoc\n"),
		PrintedCase("sub f(num $x) { $x }; try f(val('42')); say $!.^name", "X::AdHoc\n"),
	]

	@Test("a parameter of a native type with a size is cut down at the start of the routine", arguments: NativeSizedTypeProgramTests.parameterCases)
	func parameters(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let attributeCases: [PrintedCase] = [
		PrintedCase("class A { has int8 $.x }; say A.new(x => 200).x", "-56\n"),
		PrintedCase("class A { has uint8 $.x is rw }; my $a = A.new(x => 1); $a.x = 256; say $a.x", "0\n"),
		PrintedCase("class A { has uint8 $.x = 0 }; my $a = A.new; say $a.x", "0\n"),
		PrintedCase("class A { has int8 $.x is rw }; my $a = A.new; $a.x = 130; $a.x++; say $a.x", "-125\n"),
		PrintedCase("class A { has uint8 $.x is rw = 255 }; my $a = A.new; $a.x++; say $a.x", "0\n"),
		// An attribute of a role has the width too.
		PrintedCase("role R { has uint16 $.x }; class C does R {}; say C.new(x => 65537).x", "1\n"),
		PrintedCase("role R { has int8 $.x }; class C does R {}; say C.new(x => 128).x", "-128\n"),
		// A 64-bit attribute keeps the largest value as it is: the
		// specification tests need the unsigned value.
		PrintedCase("class A { has uint64 $.x }; say A.new(x => 18446744073709551615).x", "18446744073709551615\n"),
	]

	@Test("an attribute of a native type with a size has the width, also when it comes from a role", arguments: NativeSizedTypeProgramTests.attributeCases)
	func attributes(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let nameCases: [PrintedCase] = [
		PrintedCase("say int8.^name; say uint16.^name; say num32.^name; say byte.^name; say uint.^name", "int8\nuint16\nnum32\nbyte\nuint\n"),
		PrintedCase("say int64.^name; say num64.^name; say int ~~ Int; say num ~~ Num; say str ~~ Str", "int64\nnum64\nTrue\nTrue\nTrue\n"),
		PrintedCase("say int8.WHAT; say int8 ~~ Int; say 5 ~~ int8; say int8.defined", "(int8)\nTrue\nFalse\nFalse\n"),
		PrintedCase("say int8.Range; say uint8.Range; say int16.Range; say uint32.Range; say int32.Range", "-128..127\n0..255\n-32768..32767\n0..4294967295\n-2147483648..2147483647\n"),
		PrintedCase("say uint64.Range", "0..18446744073709551615\n"),
		PrintedCase("try int8.new; say $!.^name", "X::AdHoc\n"),
		PrintedCase("my uint8 $x = 5; say $x.WHAT; say $x.^name", "(Int)\nInt\n"),
	]

	@Test("the native types are types of their own that no value has", arguments: NativeSizedTypeProgramTests.nameCases)
	func names(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let coercerCases: [PrintedCase] = [
		PrintedCase("say 300.int8; say 300.uint8; say (-1).uint8; say 70000.int16; say 3000000000.int32; say (-1).uint32", "44\n44\n255\n4464\n-1294967296\n4294967295\n"),
		PrintedCase("say (-1).uint64; say 128.int8; say 255.byte; say 3.7.int8; say \"300\".int8", "18446744073709551615\n-128\n255\n3\n44\n"),
		PrintedCase("say 300.int16; say 70000.uint16; say 3000000000.uint32; say 5.int; say 5.int64; say (-5).uint", "300\n4464\n3000000000\n5\n5\n18446744073709551611\n"),
	]

	@Test("the methods named after the integer types cut a number down to the width", arguments: NativeSizedTypeProgramTests.coercerCases)
	func coercers(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let literalCases: [PrintedCase] = [
		// A literal that does not fit the declared width is refused when the
		// program is read, as the specification tests expect.
		PrintedCase("try EVAL 'my uint8 $x = 256'; say $! ~~ X::OutOfRange; say $! ~~ X::Comp", "True\nTrue\n"),
		PrintedCase("try EVAL 'my int8 $x = -129'; say $! ~~ X::OutOfRange", "True\n"),
		PrintedCase("try EVAL 'my int8 $x = 128'; say $! ~~ X::OutOfRange", "True\n"),
		PrintedCase("say EVAL 'my int8 $x = 127; $x'", "127\n"),
		PrintedCase("say EVAL 'my uint8 $x = 255; $x'", "255\n"),
		PrintedCase("say EVAL 'my int8 $x = -128; $x'", "-128\n"),
	]

	@Test("a literal outside the width in the declaration of a variable is a compile-time error", arguments: NativeSizedTypeProgramTests.literalCases)
	func literals(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	static let nilCases: [PrintedCase] = [
		// The one native type that has a value for "no number" takes Nil as
		// that, as the specification tests expect.
		PrintedCase("my num $a = Nil; say $a", "NaN\n"),
		PrintedCase("my int $a = 1; try $a = Nil; say so $!", "True\n"),
		PrintedCase("my int $a = 1; try $a = Nil; say $!.^name", "X::AdHoc\n"),
	]

	@Test("Nil is NaN for a num variable and an error for an int variable", arguments: NativeSizedTypeProgramTests.nilCases)
	func nilStore(_ testCase: PrintedCase) throws {
		try expectStageOutput(testCase)
	}

	@Test("the width stays with the variable after many stores")
	func manyStores() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("""
			my uint8 $x = 0;
			my uint64 $big = 9223372036854775800;
			for 1..1000 { $x++; $big++ }
			"$x $big"
			""")
		// 1000 mod 256 = 232; 9223372036854775800 + 1000.
		#expect(value.string == "232 9223372036854776800")
	}
}
