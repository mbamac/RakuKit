// Structures nested very deep and program text nested very deep. Native code
// that walks them, and the compiler, either do their work or end with an
// ordinary error of the program; the process goes on. Running out of room is
// never an answer: a comparison of equal structures does not say "no".
//
// Expected values come from running the language.

import Foundation
import RakuKit
import Testing

/// Whether the garbage collector is told to run before every allocation; the
/// deep cases would take hours then.
private let underGCStress: Bool = {
	guard let setting = ProcessInfo.processInfo.environment["RAKUKIT_GC_STRESS"] else {
		return false
	}
	return !setting.isEmpty && setting != "0"
}()

/// The first words of the message of the error of a walk that is too deep.
private let tooDeep = "Calls are nested too deep"

/// The message of the error of a program text that is too deep.
private let textTooDeep = "The program text is nested too deep"

private let catchAndPrint = #"CATCH { default { say "caught: ", .message.substr(0, 25) } }"#

// MARK: - Structures

/// A structure nested `$n` times around a value at the bottom.
enum Shape: String, Sendable {
	case array, list, hash, pair, junction

	/// Statements that build the structure in the variable `name`.
	func build(_ name: String, bottom: Int = 1) -> String {
		let v = "$" + name
		switch self {
		case .array:
			return "my \(v) = \(bottom); \(v) = [\(v)] for ^$n; "
		case .list:
			return "my \(v) = (\(bottom),); \(v) = (\(v)<>,) for ^$n; "
		case .hash:
			return "my \(v) = {x => \(bottom)}; \(v) = {x => \(v)} for ^$n; "
		case .pair:
			// Without `<>` the pair would hold the variable, itself.
			return "my \(v) = \(bottom); \(v) = (x => \(v)<>) for ^$n; "
		case .junction:
			return "my \(v) = any(\(bottom)); \(v) = any(\(v)<>) for ^$n; "
		}
	}
}

/// An operation on one structure `$A` or two equal ones, `$A` and `$B`, with
/// the expression that is `True` when the operation gave the right answer.
struct DeepOperation: Sendable, CustomTestStringConvertible {
	let shape: Shape
	let name: String
	let isRight: String

	init(_ shape: Shape, _ name: String, _ isRight: String) {
		self.shape = shape
		self.name = name
		self.isRight = isRight
	}

	var testDescription: String {
		"\(shape.rawValue): \(name)"
	}

	var declarations: String {
		shape.build("A") + (isRight.contains("$B") ? shape.build("B") : "")
	}
}

private let operationCases: [DeepOperation] = [
	DeepOperation(.array, "gist", #"$A.gist eq '[' x $n ~ '1' ~ ']' x $n"#),
	DeepOperation(.hash, "gist", #"$A.gist eq '{x => ' x ($n + 1) ~ '1' ~ '}' x ($n + 1)"#),
	DeepOperation(.pair, "gist", #"$A.gist eq 'x => ' x $n ~ '1'"#),
	DeepOperation(.junction, "gist", #"$A.gist eq 'any(' x ($n + 1) ~ '1' ~ ')' x ($n + 1)"#),
	DeepOperation(.array, "raku", #"$A.raku eq '$' ~ '[' x $n ~ '1]' ~ ',]' x ($n - 1)"#),
	DeepOperation(.list, "raku", #"$A.raku eq '$' ~ '(' x ($n + 1) ~ '1,)' ~ ',)' x $n"#),
	DeepOperation(.hash, "raku", #"$A.raku eq '$' ~ '{:x(' ~ '${:x(' x $n ~ '1' ~ ')}' x ($n + 1)"#),
	DeepOperation(.pair, "raku", #"$A.raku eq ':x(' x $n ~ '1' ~ ')' x $n"#),
	DeepOperation(.array, "interpolation", #""$A" eq '1'"#),
	DeepOperation(.hash, "interpolation", #""$A" eq "x\t" x ($n + 1) ~ '1'"#),
	DeepOperation(.array, "join", #"$A.join(',') eq '1'"#),
	DeepOperation(.array, "eqv", "so $A eqv $B"),
	DeepOperation(.list, "eqv", "so $A eqv $B"),
	DeepOperation(.hash, "eqv", "so $A eqv $B"),
	DeepOperation(.pair, "eqv", "so $A eqv $B"),
	DeepOperation(.junction, "eqv", "so $A eqv $B"),
	DeepOperation(.array, "cmp", "~($A cmp $B) eq 'Same'"),
	DeepOperation(.pair, "cmp", "~($A cmp $B) eq 'Same'"),
	DeepOperation(.array, "smartmatch", "so $A ~~ $B"),
	DeepOperation(.list, "smartmatch", "so $A ~~ $B"),
	DeepOperation(.pair, "===", "$A === $B"),
	DeepOperation(.list, "flat", "$A.flat.elems == 1"),
	DeepOperation(.array, "sort", "($A, $B).sort.elems == 2"),
]

/// Two cycles of one kind, `A` and `B`: comparing them has no end, their text
/// does.
private func twoCycles(_ sigil: String, declaration: String, shown: String) -> PrintedCase {
	let a = sigil + "A"
	let b = sigil + "B"
	let build = declaration.replacingOccurrences(of: "NAME", with: a) + declaration.replacingOccurrences(of: "NAME", with: b)
	let compare = "{ say \(a) eqv \(b); \(catchAndPrint) }; { say \(a) cmp \(b); \(catchAndPrint) }; "
	let show = #"say NAME.gist.subst(/_\d+/, "_N", :g); say NAME.raku.subst(/_\d+/, "_N", :g)"#
		.replacingOccurrences(of: "NAME", with: a)
	return PrintedCase(build + compare + show, "caught: \(tooDeep)\ncaught: \(tooDeep)\n" + shown)
}

private let cycleCases: [PrintedCase] = [
	twoCycles(
		"@", declaration: "my NAME = 1; NAME[1] = NAME; ",
		shown: "(\\Array_N = [1 Array_N])\n((my @Array_N) = [1, @Array_N])\n"),
	twoCycles(
		"%", declaration: "my NAME = x => 1; NAME<y> = NAME; ",
		shown: "(\\Hash_N = {x => 1, y => Hash_N})\n((my %Hash_N) = {:x(1), :y(%Hash_N)})\n"),
]

@Suite("Programs: structures nested very deep", .serialized, .enabled(if: !underGCStress), .timeLimit(.minutes(5)))
struct DeepStructureTests {
	@Test("an operation on a structure 200000 deep answers rightly or fails with an error", arguments: operationCases)
	func answerOrError(_ operation: DeepOperation) throws {
		let program = "{ my $n = 200_000; \(operation.declarations)say \(operation.isRight); \(catchAndPrint) }; say 'alive'"
		let host = try CollectedInterpreter()
		let result = host.run(program)
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(
			result.printed == "True\nalive\n" || result.printed == "caught: \(tooDeep)\nalive\n",
			"printed \(result.printed.prefix(300).debugDescription)")
	}

	@Test("is-deeply of equal structures passes or fails with an error, never says not ok", arguments: [Shape.array, Shape.hash])
	func isDeeply(_ shape: Shape) throws {
		let program = "use Test; { my $n = 200_000; \(shape.build("A"))\(shape.build("B"))is-deeply $A, $B; \(catchAndPrint) }; say 'alive'"
		let host = try CollectedInterpreter()
		let result = host.run(program)
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		let printed = result.printed
		#expect(!printed.contains("not ok"), "\(printed.prefix(300).debugDescription)")
		#expect(printed.contains("ok 1") || printed.contains("caught: \(tooDeep)\n"), "\(printed.prefix(300).debugDescription)")
		#expect(printed.hasSuffix("alive\n"), "\(printed.prefix(300).debugDescription)")
	}

	@Test("die with a deep structure and no CATCH gives the host an error", arguments: [Shape.array, Shape.pair])
	func dieWithDeepValue(_ shape: Shape) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, "{ my $n = 200_000; \(shape.build("A"))die $A }")
		#expect(error.kind == .execution, "\(error.typeName): \(error.message.prefix(200))")
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// MARK: Structures that hold themselves

	@Test("comparing two cycles is an error that CATCH takes, and their text still works", arguments: cycleCases)
	func cycles(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}
}

// MARK: - Structures of an ordinary depth

private let thousandCases: [PrintedCase] = operationCases.map { operation in
	PrintedCase("my $n = 1000; \(operation.declarations)say \(operation.isRight)", "True\n")
}

/// Two structures that differ at the bottom only.
private func differing(_ shape: Shape, _ question: String, _ answer: String) -> PrintedCase {
	PrintedCase("my $n = 1000; \(shape.build("A"))\(shape.build("B", bottom: 2))say \(question)", answer + "\n")
}

private let differingCases: [PrintedCase] = [
	differing(.array, "so $A eqv $B", "False"),
	differing(.list, "so $A eqv $B", "False"),
	differing(.hash, "so $A eqv $B", "False"),
	differing(.pair, "so $A eqv $B", "False"),
	differing(.junction, "so $A eqv $B", "False"),
	differing(.array, "$A cmp $B", "Less"),
	differing(.pair, "$A cmp $B", "Less"),
	differing(.array, "so $A ~~ $B", "False"),
	differing(.pair, "$A === $B", "False"),
]

@Suite("Programs: structures a thousand deep")
struct ThousandDeepStructureTests {
	@Test("equal structures a thousand deep give the right result", arguments: thousandCases)
	func equal(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("a difference at the bottom is found", arguments: differingCases)
	func different(_ testCase: PrintedCase) throws {
		try expectListProgram(testCase)
	}

	@Test("flat gives every element of a list a thousand deep, and is-deeply passes")
	func flatAndIsDeeply() throws {
		try expectListProgram(PrintedCase(
			"my $l = (0,); $l = ($l<>, $_) for 1..1000; say $l.flat.elems",
			"1001\n"))
		let host = try CollectedInterpreter()
		let result = host.run("use Test; my $n = 1000; \(Shape.hash.build("A"))\(Shape.hash.build("B"))is-deeply $A, $B")
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed.hasPrefix("ok 1"), "\(result.printed.prefix(300).debugDescription)")
	}
}

// MARK: - Program text

/// A program text, nested or chained `depth` times.
struct DeepSource: Sendable, CustomTestStringConvertible {
	let name: String
	let source: String

	init(_ name: String, _ source: String) {
		self.name = name
		self.source = source
	}

	/// `open` and `close` `depth` times around `middle`.
	init(_ name: String, before: String = "", _ open: String, _ middle: String, _ close: String, depth: Int, after: String = "") {
		self.init(name, before + String(repeating: open, count: depth) + middle + String(repeating: close, count: depth) + after)
	}

	var testDescription: String {
		name
	}
}

private let deepSourceCases: [DeepSource] = [
	DeepSource("parentheses", "(", "1", ")", depth: 50_000),
	// An element in front of each bracket: a row of nothing but opening
	// brackets takes time that grows with the square of its length.
	DeepSource("array composers", before: "my $a = ", "[1, ", "1", "]", depth: 50_000),
	DeepSource("blocks", "{", "", "}", depth: 50_000),
	DeepSource("calls", before: "sub f($x) { $x }; ", "f(", "1", ")", depth: 50_000),
	DeepSource("prefix operators", "- ", "1", "", depth: 50_000),
	DeepSource("blocks in strings", "\"{", "1", "}\"", depth: 20_000),
	DeepSource("regex groups", before: "'a' ~~ /", "[", "a", "]", depth: 50_000, after: "/"),
	DeepSource("regex captures", before: "'a' ~~ /", "(", "a", ")", depth: 50_000, after: "/"),
	DeepSource("a chain of concatenations", "1 ~ ", "1", "", depth: 50_000),
	DeepSource("a chain of &&", "1 && ", "1", "", depth: 50_000),
	DeepSource("a chain of method calls", before: "1", ".abs", "", "", depth: 100_000),
	DeepSource("a chain of subscripts", before: "my $a; $a", "[0]", "", "", depth: 100_000),
]

@Suite("Programs: program text nested very deep", .serialized, .enabled(if: !underGCStress), .timeLimit(.minutes(5)))
struct DeepSourceTests {
	@Test("EVAL of it is an error that CATCH takes, and the program goes on", arguments: deepSourceCases)
	func evalCaught(_ deep: DeepSource) throws {
		let host = try CollectedInterpreter()
		let source = deep.source
		try host.interpreter.register("host-source") { _ in .string(source) }
		let result = host.run("use MONKEY; { EVAL host-source(); CATCH { default { say .^name, ': ', .message.substr(0, 35) } } }; say 'alive'")
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed == "X::Comp::AdHoc: \(textTooDeep)\nalive\n", "printed \(result.printed.prefix(300).debugDescription)")
	}

	// One case each of an expression, a chain and a regex: the other texts
	// reach the same limits.
	@Test(
		"evaluate gives the host the error, and the interpreter works on",
		arguments: deepSourceCases.filter { ["parentheses", "regex groups", "a chain of concatenations"].contains($0.name) })
	func evaluateRefused(_ deep: DeepSource) throws {
		let host = try CollectedInterpreter()
		let error = try raisedError(host.interpreter, deep.source)
		#expect(error.typeName == "X::Comp::AdHoc", "\(error.typeName): \(error.message.prefix(200))")
		#expect(error.message.hasPrefix(textTooDeep), "\(error.message.prefix(200))")
		#expect(error.kind == .compilation)
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// Between the height that always compiles and the one that is always
	// refused: whatever walks the tree without asking for room has to fit
	// into what the parser lets through.
	@Test("a text of any depth gives its result or the error", arguments: [6_000, 10_000, 14_000, 18_000, 24_000, 40_000, 58_000])
	func textOfAnyDepth(_ count: Int) throws {
		let host = try CollectedInterpreter()
		for (open, middle, close) in [
			("", "1", ".abs"), ("", "1", " && 1"), ("", "my $a; $a", "[0]"), ("(", "1", ")"), ("{", "1", "}"), ("if 1 { ", "1", " }"),
			("abs(", "1", ")"), ("", "my $x; \\$x", "[0]"),
		] {
			do {
				_ = try host.evaluate(String(repeating: open, count: count) + middle + String(repeating: close, count: count))
			} catch let error as RakuError {
				#expect(error.message.hasPrefix(textTooDeep), "\(open)\(middle)\(close): \(error.message.prefix(200))")
			}
		}
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// Texts the parser reads in a loop and makes a tall tree of.
	@Test("a flat text that makes a tall tree gives its result or the error", arguments: [3_000, 8_000, 15_000, 30_000, 200_000])
	func flatTextTallTree(_ count: Int) throws {
		let host = try CollectedInterpreter()
		for source in [
			"my $x = 1; \"" + String(repeating: "$", count: count) + "x\"",
			"my $a; [=] " + String(repeating: "$a, ", count: count) + "1; ~$a",
		] {
			do {
				#expect(try host.evaluate(source).string == "1")
			} catch let error as RakuError {
				#expect(count > 3_000)
				#expect(error.message.hasPrefix(textTooDeep), "\(error.message.prefix(200))")
			}
		}
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("types and signatures inside each other give their result or the error", arguments: [300, 2_500, 9_500, 16_000])
	func nestedTypes(_ count: Int) throws {
		let host = try CollectedInterpreter()
		for source in [
			"my $x of " + String(repeating: "Array of ", count: count) + "Int; 1",
			"my " + String(repeating: "Array[", count: count) + "Int" + String(repeating: "]", count: count) + " $x; 1",
			"sub f(" + String(repeating: "[", count: count) + "$x" + String(repeating: "]", count: count) + ") { }; 1",
			String(repeating: "\\", count: count) + "1; 1",
		] {
			do {
				#expect(try host.evaluate(source).int == 1)
			} catch let error as RakuError {
				#expect(count > 300)
				#expect(error.message.hasPrefix(textTooDeep), "\(error.message.prefix(200))")
			}
		}
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	// Fewer levels: the time grows with the square of the depth.
	@Test("routines inside each other give their result or the error", arguments: [1_000, 2_500, 3_500])
	func nestedRoutines(_ count: Int) throws {
		let host = try CollectedInterpreter()
		do {
			_ = try host.evaluate(String(repeating: "sub f { ", count: count) + "1" + String(repeating: " }", count: count))
		} catch let error as RakuError {
			#expect(count > 1_000)
			#expect(error.message.hasPrefix(textTooDeep), "\(error.message.prefix(200))")
		}
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("blocks one after the other are not refused")
	func manyBlocks() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("my $n = 0; " + String(repeating: "if 1 { $n = $n + 1 }; ", count: 20_000) + "$n").int == 20_000)
	}

	// The interpolations of one text are neighbours, not levels.
	@Test("a text with very many interpolations is not refused")
	func manyInterpolations() throws {
		let host = try CollectedInterpreter()
		let count = 70_000
		let source = "my $x = [7]; \"" + String(repeating: "$x[0]", count: count) + "\".chars"
		do {
			#expect(try host.evaluate(source).int == count)
		} catch let error as RakuError {
			// So many parts may need more registers than a block has.
			#expect(!error.message.hasPrefix(textTooDeep), "\(error.message.prefix(200))")
		}
	}

	@Test("EVAL that runs out of room under eqv is an error, not an answer")
	func evalUnderEqv() throws {
		let program = #"""
			use MONKEY;
			# Once a level has returned, the rest does not go down again: an
			# error taken for an answer would double the work on every level.
			my $back = False;
			class Deep { method raku { EVAL('sub ($c) { $c eqv $c.new }')(Deep.new) unless $back; $back = True; 'x' } }
			{ say 'answer ', Deep.new eqv Deep.new; CATCH { default { say 'caught' } } }
			say 'alive'
			"""#
		let host = try CollectedInterpreter()
		let result = host.run(program)
		#expect(result.error == nil, "\(String(describing: result.error).prefix(300))")
		#expect(result.printed == "caught\nalive\n", "printed \(result.printed.prefix(300).debugDescription)")
	}

	@Test("chains of five thousand operations compile and give their result")
	func longChains() throws {
		let host = try CollectedInterpreter()
		let count = 5_000
		#expect(try host.evaluate("(" + String(repeating: "1 ~ ", count: count) + "1).chars").int == count + 1)
		// Fewer: compiling a chain of `+` takes time that grows with the
		// square of its length.
		#expect(try host.evaluate(String(repeating: "1 + ", count: 1_000) + "1").int == 1_001)
		#expect(try host.evaluate(String(repeating: "1 && ", count: count) + "1").int == 1)
		#expect(try host.evaluate("1" + String(repeating: ".abs", count: count)).int == 1)
		#expect(try host.evaluate("my $a; $a" + String(repeating: "[0]", count: count) + ".defined").bool == false)
	}
}
