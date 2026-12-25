// Recursion that goes through native code (a routine of the library or of the
// host calls Raku code, which calls it again). Without an end it is an ordinary
// error of the program, "Calls are nested too deep", which `CATCH` takes and
// the host receives; the interpreter works on after it.
//
// How deep a program gets before the error depends on the build, so no test
// names a depth: the recursions without an end have none, and the others stay
// far below any limit.
//
// Expected values come from running the language.

import Foundation
import RakuKit
import Testing

/// Whether the garbage collector is told to run before every allocation; a
/// recursion down to the limit would take hours then.
private let underGCStress: Bool = {
	guard let setting = ProcessInfo.processInfo.environment["RAKUKIT_GC_STRESS"] else {
		return false
	}
	return !setting.isEmpty && setting != "0"
}()

/// The first words of the message of the error.
private let tooDeep = "Calls are nested too deep"

/// What a block that catches the error prints.
private let catchAndPrint = #"CATCH { default { say "caught: ", .message.substr(0, 25) } }"#

/// One way from native code back into the program.
struct NativeRoute: Sendable, CustomTestStringConvertible {
	let name: String
	/// Declarations of a recursion without an end; `$$` marks the place in the
	/// code of each level where `catchingProgram` may put statements.
	let template: String
	/// The expression that starts the recursion.
	let start: String

	var testDescription: String {
		name
	}

	/// A block that declares the recursion and starts it, with no handler.
	func program() -> String {
		"{ " + template.replacingOccurrences(of: "$$", with: "") + "; " + start + " }"
	}

	/// The same block with a `CATCH` of its own; `atEachLevel` runs first in
	/// the code of each level.
	func catchingProgram(atEachLevel: String = "") -> String {
		"{ " + template.replacingOccurrences(of: "$$", with: atEachLevel) + "; " + start + "; " + catchAndPrint + " }"
	}
}

private let routeCases: [NativeRoute] = [
	NativeRoute(
		name: "the block of sort",
		template: "sub r($n) { $$ (2, 1).sort({ r($n + 1); $^a <=> $^b }) }",
		start: "r(0)"),
	NativeRoute(
		name: "the block of map with eager",
		template: "sub deepen($n) { $$ (1,).map({ deepen($n + 1) }).eager }",
		start: "deepen(0)"),
	NativeRoute(
		name: "a gist method under the gist of an array",
		template: "my class A { has $.n; method gist { $$ [A.new(n => $!n + 1)].gist } }",
		start: "say A.new(n => 0).gist"),
	NativeRoute(
		name: "a Str method under interpolation",
		template: #"my class B { has $.n; method Str { $$ "x{B.new(n => $!n + 1)}" } }"#,
		start: "say B.new(n => 0).Str"),
	NativeRoute(
		name: "nested gather and take",
		template: "sub g($n) { gather { $$ take $_ for g($n + 1) } }",
		start: "say g(0)[0]"),
]

/// A question native code answers by running code of the program, which asks
/// the same question again, without an end. The answer must never be given:
/// running out of room is an error, not a "no".
struct AnsweringRoute: Sendable, CustomTestStringConvertible {
	let name: String
	let declarations: String
	/// The expression whose answer the program would print.
	let question: String

	var testDescription: String {
		name
	}

	/// The program says whether the error was caught and prints no answer.
	var printedCase: PrintedCase {
		PrintedCase(
			"{ my $d = 0; \(declarations); say \(question); \(catchAndPrint) }; say \"after\"",
			"caught: \(tooDeep)\nafter\n")
	}
}

// `$d` counts the levels, so that each level goes down only once: an error
// wrongly taken for an answer then ends the program at once instead of
// doubling the work at every level.
private let answeringCases: [AnsweringRoute] = [
	AnsweringRoute(
		name: "eqv of objects through their raku method",
		declarations: #"my class A { has $.n; method raku { if $!n == $d { $d++; A.new(n => $!n + 1) eqv A.new(n => $!n + 1) }; "" } }"#,
		question: "A.new(n => 0) eqv A.new(n => 0)"),
	AnsweringRoute(
		name: "eqv of sequences computed on demand",
		declarations: "sub mk($n) { (1,).map({ if $d == $n { $d++; mk($n + 1) eqv mk($n + 1) }; 1 }) }",
		question: "mk(0) eqv mk(0)"),
	AnsweringRoute(
		name: "eqv of cached lists computed on demand",
		declarations: "sub mk($n) { (1,).map({ if $d == $n { $d++; mk($n + 1) eqv mk($n + 1) }; 1 }).cache }",
		question: "mk(0) eqv mk(0)"),
	AnsweringRoute(
		name: "a match against a number through a Numeric method",
		declarations: "my $five = 5; my class N { has $.n; method Numeric { if $!n == $d { $d++; N.new(n => $!n + 1) ~~ $five }; 5 } }",
		question: "N.new(n => 0) ~~ $five"),
	AnsweringRoute(
		name: "a match of a sequence against a number",
		declarations: "my $one = 1; sub mk($n) { (1,).map({ if $d == $n { $d++; mk($n + 1) ~~ $one }; 1 }) }",
		question: "mk(0) ~~ $one"),
	AnsweringRoute(
		name: "a match of a sequence against a range of numbers",
		declarations: "my $range = 0..10; sub mk($n) { (1,).map({ if $d == $n { $d++; mk($n + 1) ~~ $range }; 1 }) }",
		question: "mk(0) ~~ $range"),
	AnsweringRoute(
		name: "a match of a range of objects against a range of numbers",
		declarations: "my $range = 1..10; my class M { has $.n; method Numeric { if $!n == $d { $d++; my $m = M.new(n => $!n + 1); ($m..$m) ~~ $range }; 5 } }; my $m = M.new(n => 0)",
		question: "($m..$m) ~~ $range"),
	AnsweringRoute(
		name: "a signature condition",
		declarations: "sub check($n) { ($n,) ~~ :($k where { $d++; check($k + 1); True }) }",
		question: "check(0)"),
	AnsweringRoute(
		name: "a signature and a Capture method",
		declarations: #"my class K { has $.n; method Capture { K.new(n => $!n + 1) ~~ :($a?); \() } }"#,
		question: "K.new(n => 0) ~~ :($a?)"),
	AnsweringRoute(
		name: "a sub-signature and a Capture method",
		declarations: #"my class L { has $.n; method Capture { (L.new(n => $!n + 1),) ~~ :($ ($a?)); \() } }"#,
		question: "(L.new(n => 0),) ~~ :($ ($a?))"),
	AnsweringRoute(
		name: "a signature and a sequence computed on demand",
		declarations: "sub mk($n) { (1,).map({ if $d == $n { $d++; mk($n + 1) ~~ :($a) }; 1 }) }",
		question: "mk(0) ~~ :($a)"),
	AnsweringRoute(
		name: "eqv with a CATCH at each level that does not take the error",
		declarations: #"my class A { has $.n; method raku { if $!n == $d { $d++; A.new(n => $!n + 1) eqv A.new(n => $!n + 1) }; CATCH { when X::NYI { say "wrong" } }; "" } }"#,
		question: "A.new(n => 0) eqv A.new(n => 0)"),
	AnsweringRoute(
		name: "sort with a CATCH at each level that does not take the error",
		declarations: #"sub r($n) { (2, 1).sort({ r($n + 1); $^a <=> $^b }); CATCH { when X::NYI { say "wrong" } } }"#,
		question: "r(0)"),
	AnsweringRoute(
		name: "sort with a CATCH at each level that rethrows",
		declarations: "sub r($n) { (2, 1).sort({ r($n + 1); $^a <=> $^b }); CATCH { default { .rethrow } } }",
		question: "r(0)"),
]

@Suite("Programs: recursion through native code", .serialized, .timeLimit(.minutes(5)))
struct NativeRecursionProgramTests {
	@Test("CATCH takes the error and the program goes on", .enabled(if: !underGCStress), arguments: routeCases)
	func caught(_ route: NativeRoute) throws {
		try expectListProgram(PrintedCase(
			route.catchingProgram() + #"; say "after""#,
			"caught: \(tooDeep)\nafter\n"))
	}

	@Test("without CATCH the host receives the error", .enabled(if: !underGCStress), arguments: routeCases)
	func reachesTheHost(_ route: NativeRoute) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, route.program())
		#expect(error.message.hasPrefix(tooDeep), "\(error.typeName): \(error.message.prefix(200))")
		#expect(error.kind == .execution)
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// MARK: Questions that native code answers

	@Test("running out of room is an error, never an answer of the comparison", .enabled(if: !underGCStress), arguments: answeringCases)
	func errorNotAnswer(_ route: AnsweringRoute) throws {
		try expectListProgram(route.printedCase)
	}

	// MARK: Arguments passed by name

	/// A junction called with an argument by name calls its routine from
	/// native code.
	@Test("a recursion through a called junction with a named argument ends with the error", .enabled(if: !underGCStress))
	func junctionWithNamedArgument() throws {
		try expectListProgram(PrintedCase(
			"{ sub r($n, :$k!) { my $j = any(&r); so $j($n + 1, :k($k + 1)) }; r(0, :k(0)); \(catchAndPrint) }; say \"after\"",
			"caught: \(tooDeep)\nafter\n"))
	}

	@Test("a recursion through a host procedure that passes a named argument ends with the error", .enabled(if: !underGCStress))
	func hostCallWithNamedArgument() throws {
		let host = try CollectedInterpreter()
		try registerNamedStep(host)
		let program = "{ sub r($n, :$k!) { host-next(&r, $n + 1, $k) }; r(0, :k(0)); \(catchAndPrint) }"
		let result = host.run(program)
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed == "caught: \(tooDeep)\n")
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// MARK: Procedures of the host

	@Test("a recursion through a host procedure ends with an error that CATCH takes", .enabled(if: !underGCStress))
	func hostProcedureCaught() throws {
		let host = try CollectedInterpreter()
		try registerStep(host)
		let result = host.run("{ sub r($n) { host-down(&r, $n + 1) }; r(0); \(catchAndPrint) }")
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed == "caught: \(tooDeep)\n")
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("a recursion through a host procedure without CATCH gives the host the error", .enabled(if: !underGCStress))
	func hostProcedureUncaught() throws {
		let host = try CollectedInterpreter()
		try registerStep(host)
		let error = try raisedError(host.interpreter, "{ sub r($n) { host-down(&r, $n + 1) }; r(0) }")
		#expect(error.message.hasPrefix(tooDeep), "\(error.typeName): \(error.message.prefix(200))")
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// MARK: LEAVE

	@Test("LEAVE runs on every level that was entered, the deepest ones too", .enabled(if: !underGCStress), arguments: routeCases)
	func leaveRunsOnEveryLevel(_ route: NativeRoute) throws {
		let program = "my $in = 0; my $out = 0; "
			+ route.catchingProgram(atEachLevel: "$in++; LEAVE $out++;")
			+ "; say $in == $out; say $in > 100"
		try expectListProgram(PrintedCase(program, "caught: \(tooDeep)\nTrue\nTrue\n"))
	}

	// MARK: The interpreter after the error

	@Test("the interpreter computes after the error and gives the same error again", .enabled(if: !underGCStress), arguments: routeCases)
	func usableAfterTheError(_ route: NativeRoute) throws {
		let host = try CollectedInterpreter()
		for round in 1...2 {
			let error = try raisedError(host.interpreter, route.program())
			#expect(error.message.hasPrefix(tooDeep), "round \(round): \(error.typeName): \(error.message.prefix(200))")
			#expect(try host.evaluate("my $s = 0; for 1..100 { $s += $_ }; $s").int == 5050, "round \(round)")
			#expect(try host.evaluate("(3, 1, 2).sort({ $^a <=> $^b }).map(* * 2).join(',')").string == "2,4,6", "round \(round)")
		}
	}

	@Test("after the error in a gather the sequence can be asked again and new ones work", .enabled(if: !underGCStress))
	func gatherAfterTheError() throws {
		let host = try CollectedInterpreter()
		let first = host.run(#"{ sub g($n) { gather { take $_ for g($n + 1) } }; my $s = g(0); try $s[0]; say "one"; try $s[0]; say "two"; say gather { take 1; take 2 }.join(",") }"#)
		#expect(first.error == nil, "\(String(describing: first.error).prefix(300))")
		#expect(first.printed == "one\ntwo\n1,2\n")
		let value = try host.evaluate("my $t = gather { take $_ * 10 for 1..3 }; $t.join(' ')")
		#expect(value.string == "10 20 30")
	}

	@Test("a gather that gave a value before the error leaves the interpreter usable", .enabled(if: !underGCStress))
	func gatherWithAValueBeforeTheError() throws {
		let host = try CollectedInterpreter()
		let result = host.run(#"{ sub g($n) { gather { take $_ for g($n + 1) } }; my $p = gather { take 10; take g(0)[0] }; say $p[0]; try $p[1]; say "alive" }"#)
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed == "10\nalive\n")
		#expect(try host.evaluate("gather { take 'a'; take 'b' }.join").string == "ab")
	}

	// MARK: Recursions with an end

	static let thousandLevelCases: [PrintedCase] = [
		PrintedCase(
			"my $d = 0; sub r($n) { $d = $n; return (1, 2) if $n == 1000; (2, 1).sort({ r($n + 1) if $d == $n; $^a <=> $^b }) }; my @res = r(0); say @res.elems, ' ', $d",
			"2 1000\n"),
		PrintedCase(
			"sub deepen($n) { $n == 1000 ?? (0,) !! (1,).map({ deepen($n + 1)[0] + 1 }).eager }; say deepen(0)[0]",
			"1000\n"),
		PrintedCase(
			#"my class A { has $.n; method gist { $!n == 1000 ?? "end" !! [A.new(n => $!n + 1)].gist } }; say A.new(n => 0).gist.chars"#,
			"2003\n"),
		PrintedCase(
			#"my class B { has $.n; method Str { $!n == 1000 ?? "" !! "x{B.new(n => $!n + 1)}" } }; say B.new(n => 0).Str.chars"#,
			"1000\n"),
		PrintedCase(
			"sub g($n) { $n == 1000 ?? (7,) !! gather { take $_ + 1 for g($n + 1) } }; say g(0)[0]",
			"1007\n"),
		PrintedCase(
			"my $seen = 0; sub r($n, :$k!) { $seen = $k; return True if $n == 1000; my $j = any(&r); so $j($n + 1, :k($k + 1)) }; say r(0, :k(0)), ' ', $seen",
			"True 1000\n"),
	]

	@Test("a thousand levels through native code give the result", arguments: NativeRecursionProgramTests.thousandLevelCases)
	func thousandLevels(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("a thousand levels through a host procedure give the result")
	func thousandLevelsThroughTheHost() throws {
		let host = try CollectedInterpreter()
		try registerStep(host)
		try registerNamedStep(host)
		#expect(try host.evaluate("{ sub r($n) { $n == 1000 ?? $n !! host-down(&r, $n + 1) }; r(0) }").int == 1000)
		#expect(try host.evaluate("{ sub r($n, :$k!) { $n == 1000 ?? $k !! host-next(&r, $n + 1, $k) }; r(0, :k(0)) }").int == 1000)
	}

	@Test("a recursion of a hundred thousand levels without native code still runs", .enabled(if: !underGCStress))
	func plainRecursion() throws {
		let host = try CollectedInterpreter()
		let value = try host.evaluate("sub f($n) { $n == 0 ?? 0 !! 1 + f($n - 1) }; f(100_000)")
		#expect(value.int == 100_000)
	}

	// MARK: Helpers

	/// `host-down(&routine, n)` calls the routine with `n`.
	private func registerStep(_ host: CollectedInterpreter) throws {
		try host.interpreter.register("host-down") { arguments in
			try arguments.positional[0].call(arguments.positional[1])
		}
	}

	/// `host-next(&routine, n, k)` calls the routine with `n` and `k` + 1
	/// under the name `k`.
	private func registerNamedStep(_ host: CollectedInterpreter) throws {
		try host.interpreter.register("host-next") { arguments in
			let next = (arguments.positional[2].int ?? 0) + 1
			return try arguments.positional[0].call(arguments.positional[1], named: ["k": .int(next)])
		}
	}
}
