// Tests of the procedures of the host: how one is registered, what the
// program passes to it, what it may do with what it gets, how its answer and
// its errors reach the program, and where a program can use it.
//
// A procedure runs on the interpreter's thread, so these tests record what
// happens in it in `Notes`.

import Foundation
import RakuKit
import Testing

@Suite("Host procedures: registering")
struct HostRegistrationTests {
	@Test("a registered procedure is called like a routine and gives its result")
	func simpleProcedure() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-add") { arguments in
			.int((arguments.positional[0].int ?? 0) + (arguments.positional[1].int ?? 0))
		}
		#expect(try host.evaluate("host-add(2, 3)").int == 5)
		#expect(try host.evaluate("host-add(host-add(1, 2), 4)").int == 7)
		#expect(try host.evaluate("my $x = 10; host-add($x, $x)").int == 20)
	}

	@Test("the arguments arrive as handles that say their types")
	func positionalTypes() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-types") { arguments in
			.string(arguments.positional.map(\.typeName).joined(separator: ","))
		}
		let value = try host.evaluate("host-types(1, 'a', 2.5e0, True, 1.5, [1, 2])")
		#expect(value.string == "Int,Str,Num,Bool,Rat,Array")
		#expect(try host.evaluate("host-types()").string == "")
		#expect(host.evaluateReporting("my $h = {a => 1}; host-types($h)")?.string == "Hash")
	}

	@Test("the arguments passed by name arrive under their names")
	func namedArguments() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-named") { arguments in
			let parts = arguments.named.keys.sorted().map { "\($0)=\(brief(arguments.named[$0]!))" }
			return .string("\(arguments.positional.count)|" + parts.joined(separator: ","))
		}
		#expect(try host.evaluate("host-named(1, 2, :x(3), :flag, :name('n'))").string == "2|flag=True,name=n,x=3")
		#expect(try host.evaluate("host-named()").string == "0|")
		#expect(try host.evaluate("host-named(:only(7))").string == "0|only=7")
	}

	@Test("the arguments stay valid after the procedure has returned")
	func argumentsOutliveTheCall() throws {
		let host = try CollectedInterpreter()
		let notes = Notes()
		try host.interpreter.register("host-keep") { arguments in
			for argument in arguments.positional {
				notes.keep(argument)
			}
			return .nilValue
		}
		try host.evaluate("host-keep('kept', 99, [1, 2, 3])")
		// Garbage made in between must not take what the host holds.
		for round in 0..<50 {
			try host.evaluate("'garbage' ~ \(round)")
		}
		let kept = notes.values
		#expect(kept.count == 3)
		#expect(kept[0].string == "kept")
		#expect(kept[1].int == 99)
		#expect(try kept[2].count() == 3)
		#expect(try kept[2].element(at: 1).int == 2)
	}

	@Test("the procedure may be called many times, from a loop of the program")
	func calledInALoop() throws {
		let host = try CollectedInterpreter()
		let notes = Notes()
		try host.interpreter.register("host-add") { arguments in
			notes.add("call")
			return .int((arguments.positional[0].int ?? 0) + (arguments.positional[1].int ?? 0))
		}
		#expect(try host.evaluate("my $s = 0; for 1..100 { $s += host-add($_, 1) }; $s").int == 5150)
		#expect(notes.all.count == 100)
	}

	static let validNames = ["host_one", "host-two", "hôst", "x1", "host-x-y"]

	@Test("any identifier of the language is a name for a procedure", arguments: HostRegistrationTests.validNames)
	func validName(_ name: String) throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register(name) { _ in .string("called") }
		#expect(try host.evaluate("\(name)()").string == "called", "\(name)")
	}

	static let invalidNames = ["", "1abc", "has space", "a::b", "$x", "&x", "@x", "a-", "-a", "a--b", "a-1", "x.y", "a(b)"]

	@Test("a name that is not an identifier is refused", arguments: HostRegistrationTests.invalidNames)
	func invalidName(_ name: String) throws {
		let host = try CollectedInterpreter()
		let error = thrownError { try host.interpreter.register(name) { _ in .nilValue } }
		#expect(error?.typeName == "RakuKit::InvalidArgument", "\(name.debugDescription): \(String(describing: error))")
		#expect(error?.kind == .execution)
	}

	@Test("a name that a built-in routine has is taken")
	func builtInNameIsTaken() throws {
		let host = try CollectedInterpreter()
		for name in ["say", "print", "exit"] {
			let error = thrownError { try host.interpreter.register(name) { _ in .nilValue } }
			#expect(error?.typeName == "X::Redeclaration", "\(name): \(String(describing: error))")
		}
		// The built-in routine is the one that still runs.
		try host.evaluate("say 'still mine'")
		#expect(host.output.text == "still mine\n")
	}

	@Test("a name that a type has is taken")
	func typeNameIsTaken() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("class Widget { }")
		for name in ["Int", "Str", "Widget"] {
			let error = thrownError { try host.interpreter.register(name) { _ in .nilValue } }
			#expect(error?.typeName == "X::Redeclaration", "\(name): \(String(describing: error))")
		}
	}

	@Test("a name that a routine of the program has is taken")
	func programRoutineNameIsTaken() throws {
		let host = try CollectedInterpreter()
		try host.evaluate("sub mine { 'program' }")
		let error = thrownError { try host.interpreter.register("mine") { _ in .string("host") } }
		#expect(error?.typeName == "X::Redeclaration", "\(String(describing: error))")
		#expect(try host.evaluate("mine()").string == "program")
	}

	@Test("a name that was registered before is taken, and the first procedure stays")
	func secondRegistrationIsRefused() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-once") { _ in .string("first") }
		let error = thrownError { try host.interpreter.register("host-once") { _ in .string("second") } }
		#expect(error?.typeName == "X::Redeclaration", "\(String(describing: error))")
		#expect(try host.evaluate("host-once()").string == "first")
	}

	@Test("two interpreters register the same name independently")
	func registrationsAreIndependent() throws {
		let first = try CollectedInterpreter()
		let second = try CollectedInterpreter(sharingSlotWith: first)
		try first.interpreter.register("host-who") { _ in .string("first") }
		try second.interpreter.register("host-who") { _ in .string("second") }
		#expect(try first.evaluate("host-who()").string == "first")
		#expect(try second.evaluate("host-who()").string == "second")
	}
}

@Suite("Host procedures: where a program can use them")
struct HostProcedureReachTests {
	private func hostWithAdd() throws -> CollectedInterpreter {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-add") { arguments in
			.int((arguments.positional[0].int ?? 0) + (arguments.positional[1].int ?? 0))
		}
		return host
	}

	@Test("a procedure registered after earlier programs is seen by the programs that follow")
	func visibleToLaterUnits() throws {
		let host = try CollectedInterpreter()
		#expect(try host.evaluate("1 + 1").int == 2)
		try host.interpreter.register("host-late") { _ in .int(9) }
		#expect(try host.evaluate("host-late() + 1").int == 10)
		#expect(try host.evaluate("host-late() + 2").int == 11)
	}

	@Test("a text the program compiles itself sees the procedure")
	func visibleInEval() throws {
		let host = try hostWithAdd()
		#expect(try host.evaluate("EVAL 'host-add(1, 2)'").int == 3)
	}

	@Test("a block that runs at compile time sees the procedure")
	func visibleInBegin() throws {
		let host = try hostWithAdd()
		try host.evaluate("BEGIN { say host-add(2, 2) }; say 'main'")
		#expect(host.output.text == "4\nmain\n", "\(host.output.text.debugDescription)")
	}

	@Test("a sequence made by gather calls the procedure from its own task")
	func visibleInGather() throws {
		let host = try hostWithAdd()
		let value = try host.evaluate("my @a = gather { take host-add(1, 1); take host-add(2, 2) }; @a.join(',')")
		#expect(value.string == "2,4")
	}

	@Test("a routine of the program calls the procedure")
	func visibleInRoutines() throws {
		let host = try hostWithAdd()
		#expect(try host.evaluate("sub f { host-add(5, 6) }; f()").int == 11)
		#expect(try host.evaluate("class Adder { method go { host-add(7, 8) } }; Adder.new.go").int == 15)
	}

	@Test("a program run as a script calls the procedure too")
	func visibleInScripts() throws {
		let host = try hostWithAdd()
		let result = host.interpreter.run("say host-add(1, 2)")
		#expect(result.error == nil)
		#expect(host.output.text == "3\n")
	}
}

@Suite("Host procedures: what they answer")
struct HostProcedureAnswerTests {
	private func answer(_ value: RakuValue, in host: CollectedInterpreter) throws {
		try host.interpreter.register("host-answer") { _ in value }
	}

	@Test("a number, a text, a truth value and a floating-point number")
	func simpleAnswers() throws {
		let cases: [(RakuValue, String)] = [
			(.int(7), "7"), (.string("héllo"), "héllo"), (.bool(true), "True"), (.bool(false), "False"), (.double(1.5), "1.5"),
		]
		for (given, expected) in cases {
			let host = try CollectedInterpreter()
			try answer(given, in: host)
			let value = try host.evaluate("host-answer()")
			#expect(brief(value) == expected, "\(expected)")
			#expect(value.typeName == given.typeName, "\(expected)")
		}
	}

	@Test("Nil is not defined")
	func nilAnswer() throws {
		let host = try CollectedInterpreter()
		try answer(.nilValue, in: host)
		let value = try host.evaluate("host-answer()")
		#expect(!value.isDefined)
		#expect(value.typeName == "Nil")
		#expect(try host.evaluate("host-answer().defined").bool == false)
	}

	@Test("an Int of any size")
	func bigIntAnswer() throws {
		let host = try CollectedInterpreter()
		try answer(try #require(RakuValue.int(decimal: "123456789012345678901234567890")), in: host)
		let value = try host.evaluate("host-answer()")
		#expect(value.decimalString == "123456789012345678901234567890")
		#expect(try host.evaluate("host-answer() + 1").decimalString == "123456789012345678901234567891")
	}

	@Test("a list the program reads like any other")
	func listAnswer() throws {
		let host = try CollectedInterpreter()
		try answer(.list([.int(1), .string("two"), .bool(false)]), in: host)
		let value = try host.evaluate("host-answer()")
		#expect(value.typeName == "List")
		#expect(try value.elements().map(brief) == ["1", "two", "False"])
		#expect(try host.evaluate("host-answer().elems").int == 3)
		#expect(try host.evaluate("host-answer()[1]").string == "two")
	}

	@Test("a hash the program reads like any other")
	func hashAnswer() throws {
		let host = try CollectedInterpreter()
		try answer(.hash(["a": .int(1), "b": .string("x")]), in: host)
		let value = try host.evaluate("host-answer()")
		#expect(value.typeName == "Hash")
		#expect(try value.count() == 2)
		#expect(try value.element(forKey: "a").int == 1)
		#expect(try value.element(forKey: "b").string == "x")
		#expect(host.evaluateReporting("my $h = host-answer(); $h<b>")?.string == "x")
	}

	@Test("lists and hashes nested in each other")
	func nestedAnswer() throws {
		let host = try CollectedInterpreter()
		try answer(.list([.int(1), .list([.string("a"), .string("b")]), .hash(["k": .int(9)])]), in: host)
		#expect(host.evaluateReporting("my $n = host-answer(); $n[1][0]")?.string == "a")
		#expect(host.evaluateReporting("my $n = host-answer(); $n[1][1]")?.string == "b")
		#expect(host.evaluateReporting("my $n = host-answer(); $n[2]<k>")?.int == 9)
		#expect(host.evaluateReporting("my $n = host-answer(); $n[2]<k> + $n[0]")?.int == 10)
	}

	@Test("text of the host is composed when it reaches the program")
	func textAnswerIsComposed() throws {
		let host = try CollectedInterpreter()
		try answer(.string("e\u{0301}"), in: host)
		#expect(try host.evaluate("host-answer() eq 'é'").bool == true)
		let hashHost = try CollectedInterpreter(sharingSlotWith: host)
		try answer(.hash(["e\u{0301}": .int(1)]), in: hashHost)
		#expect(try hashHost.evaluate("my $h = host-answer(); $h{'é'}").int == 1)
	}

	@Test("a handle the procedure was given can be its answer")
	func handleAsAnswer() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-identity") { arguments in arguments.positional[0] }
		#expect(try host.evaluate("host-identity('x')").string == "x")
		#expect(try host.evaluate("host-identity([1, 2, 3]).elems").int == 3)
		#expect(try host.evaluate("host-identity(42) + 1").int == 43)
	}

	@Test("a handle from an earlier program can be the answer")
	func earlierHandleAsAnswer() throws {
		let host = try CollectedInterpreter()
		let kept = try host.evaluate("[5, 6]")
		try answer(kept, in: host)
		#expect(try host.evaluate("host-answer().elems").int == 2)
		#expect(try host.evaluate("host-answer()[1]").int == 6)
	}

	@Test("a simple value of another interpreter is copied into the answer")
	func foreignSimpleAnswer() throws {
		let host = try CollectedInterpreter()
		let other = try CollectedInterpreter(sharingSlotWith: host)
		try answer(try other.evaluate("41"), in: host)
		#expect(try host.evaluate("host-answer() + 1").int == 42)
	}

	@Test("a compound value of another interpreter is an error of the program")
	func foreignCompoundAnswer() throws {
		let host = try CollectedInterpreter()
		let other = try CollectedInterpreter(sharingSlotWith: host)
		try answer(try other.evaluate("[1, 2, 3]"), in: host)
		let error = try raisedError(host.interpreter, "host-answer()")
		#expect(error.typeName == "X::AdHoc", "\(error)")
		#expect(error.message.contains("another interpreter"), "\(error.message)")
		#expect(try host.evaluate("1 + 1").int == 2)
	}
}

@Suite("Host procedures: errors")
struct HostProcedureErrorTests {
	@Test("a RakuError the host throws comes back to the program as an exception of the same class")
	func knownClass() throws {
		let host = try CollectedInterpreter()
		let known = try raisedError(host.interpreter, "die 'plain text'")
		try host.interpreter.register("host-fail") { _ in throw known }
		let error = try raisedError(host.interpreter, "host-fail()")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "plain text")
		#expect(error.kind == .execution)
	}

	@Test("an exception of a class the interpreter has keeps its class")
	func otherKnownClass() throws {
		let host = try CollectedInterpreter()
		let divide = try raisedError(host.interpreter, "7 % 0; 1")
		try host.interpreter.register("host-divide") { _ in throw divide }
		let error = try raisedError(host.interpreter, "host-divide()")
		#expect(error.typeName == divide.typeName, "\(error)")
	}

	@Test("a RakuError of no class of the interpreter becomes an X::AdHoc with its message")
	func unknownClass() throws {
		let host = try CollectedInterpreter()
		let misuse = try #require(thrownError { try RakuValue.int(1).call() })
		#expect(misuse.typeName == "RakuKit::InvalidArgument")
		try host.interpreter.register("host-misuse") { _ in throw misuse }
		let error = try raisedError(host.interpreter, "host-misuse()")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == misuse.message)
	}

	@Test("any other error becomes an X::AdHoc that describes it")
	func plainError() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-problem") { _ in throw HostProblem(code: 17) }
		let error = try raisedError(host.interpreter, "host-problem()")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message.contains("HostProblem"), "\(error.message)")
		#expect(error.message.contains("17"), "\(error.message)")
	}

	@Test("an error that describes itself gives that description")
	func describedError() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-described") { _ in throw DescribedHostProblem() }
		let error = try raisedError(host.interpreter, "host-described()")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "described failure")
	}

	@Test("the program catches the error where it called the procedure")
	func caught() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-described") { _ in throw DescribedHostProblem() }
		try host.evaluate("try { host-described() }; say $!.^name; say $!.message; say 'after'")
		#expect(host.output.text == "X::AdHoc\ndescribed failure\nafter\n", "\(host.output.text.debugDescription)")
	}

	@Test("a CATCH block of the program takes the error")
	func caughtByCatch() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-described") { _ in throw DescribedHostProblem() }
		try host.evaluate("{ host-described(); CATCH { when X::AdHoc { say 'caught ' ~ $_.message } } }; say 'next'")
		#expect(host.output.text == "caught described failure\nnext\n", "\(host.output.text.debugDescription)")
	}

	@Test("the interpreter is as good as before after an error of the host")
	func usableAfterwards() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-problem") { _ in throw HostProblem(code: 1) }
		for _ in 0..<5 {
			_ = try raisedError(host.interpreter, "host-problem()")
		}
		#expect(try host.evaluate("1 + 1").int == 2)
	}

	@Test("a program that does not catch the error ends with it, after its end blocks")
	func uncaught() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-described") { _ in throw DescribedHostProblem() }
		let error = try raisedError(host.interpreter, "END { say 'end' }; say 'before'; host-described(); say 'not reached'")
		#expect(error.message == "described failure")
		#expect(host.output.text == "before\nend\n", "\(host.output.text.debugDescription)")
	}
}

@Suite("Host procedures: using the handles they are given")
struct HostProcedureNestedTests {
	@Test("a procedure calls a block of the program, and the program waits for the answer")
	func callsABlock() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-apply") { arguments in
			try arguments.positional[0].call(with: Array(arguments.positional.dropFirst()))
		}
		#expect(try host.evaluate("host-apply(-> $n { $n + 1 }, 20)").int == 21)
		#expect(try host.evaluate("host-apply(-> $a, $b { $a * $b }, 6, 7)").int == 42)
		#expect(try host.evaluate("host-apply(-> { 'none' })").string == "none")
		try host.evaluate("host-apply(-> $s { say 'in the block: ' ~ $s }, 'hi')")
		#expect(host.output.text == "in the block: hi\n")
	}

	@Test("the block it calls may call the procedure again")
	func callsNest() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-apply") { arguments in
			try arguments.positional[0].call(with: Array(arguments.positional.dropFirst()))
		}
		let value = try host.evaluate("host-apply(-> $n { host-apply(-> $m { $m + 1 }, $n) }, 5)")
		#expect(value.int == 6)
		let deep = try host.evaluate("sub down($n) { $n == 0 ?? 0 !! host-apply(-> $k { 1 + down($k) }, $n - 1) }; down(20)")
		#expect(deep.int == 20)
	}

	@Test("a procedure calls a method of a value and passes arguments by name")
	func callsAMethod() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-length") { arguments in
			try arguments.positional[0].invoke("chars")
		}
		try host.interpreter.register("host-scale") { arguments in
			try arguments.positional[0].invoke("m", .int(4), named: ["b": .int(2)])
		}
		#expect(try host.evaluate("host-length('hello')").int == 5)
		#expect(try host.evaluate("class Scaler { method m($a, :$b = 0) { $a * 10 + $b } }; host-scale(Scaler.new)").int == 42)
	}

	@Test("a procedure reads the elements of a list and a hash it is given")
	func readsElements() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-inspect") { arguments in
			let list = arguments.positional[0]
			let count = try list.count()
			let items = try list.elements().map(brief)
			let second = try list.element(at: 1)
			return .string("\(count):\(items.joined(separator: ",")):\(brief(second))")
		}
		try host.interpreter.register("host-inspect-hash") { arguments in
			let hash = arguments.positional[0]
			let found = try hash.element(forKey: "k")
			let missing = try hash.element(forKey: "nope")
			let pairs = try hash.pairs()
			return .string("\(brief(found)):\(missing.isDefined):\(pairs.count)")
		}
		#expect(host.evaluateReporting("host-inspect([4, 5, 6])")?.string == "3:4,5,6:5")
		#expect(host.evaluateReporting("my $h = {k => 'v', other => 1}; host-inspect-hash($h)")?.string == "v:false:2")
	}

	@Test("a procedure walks a sequence without an end as far as it likes", .timeLimit(.minutes(1)))
	func walksASequence() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-take") { arguments in
			let iterator = try arguments.positional[0].makeElementIterator()
			var taken: [String] = []
			for _ in 0..<4 {
				if let element = try iterator.next() {
					taken.append(brief(element))
				}
			}
			return .string(taken.joined(separator: ","))
		}
		let value = try host.evaluate("my $s = gather { for 1..* { take $_ * 2 } }; host-take($s)")
		#expect(value.string == "2,4,6,8")
	}

	@Test("a procedure reads an attribute of an object it is given")
	func readsAnAttribute() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-secret") { arguments in
			try arguments.positional[0].attribute("$!secret")
		}
		#expect(try host.evaluate("class Box { has $!secret = 'inside' }; host-secret(Box.new)").string == "inside")
	}

	@Test("an error of the block comes out of the call, and the procedure may throw it on")
	func blockErrorPropagates() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-apply") { arguments in
			try arguments.positional[0].call()
		}
		let error = try raisedError(host.interpreter, "host-apply(-> { die 'inner' }); 1")
		#expect(error.typeName == "X::AdHoc")
		#expect(error.message == "inner")
	}

	@Test("a procedure that catches the error of the block lets the program go on")
	func blockErrorCaught() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-try") { arguments in
			do {
				_ = try arguments.positional[0].call()
				return .string("no error")
			} catch let error as RakuError {
				return .string("caught \(error.typeName): \(error.message)")
			}
		}
		let value = try host.evaluate("my $r = host-try(-> { die 'inner' }); say 'after'; $r")
		#expect(value.string == "caught X::AdHoc: inner")
		#expect(host.output.text == "after\n")
		#expect(try host.evaluate("host-try(-> { 1 })").string == "no error")
	}

	@Test("a block that fails gives the procedure a Failure, not an exception")
	func blockFailure() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-kind") { arguments in
			let result = try arguments.positional[0].call()
			return .string("\(result.typeName):\(result.isDefined)")
		}
		#expect(try host.evaluate("my $f = sub { fail 'x' }; host-kind($f)").string == "Failure:false")
	}

	@Test("a handle kept by a procedure can be used after the program has ended")
	func keptHandleIsUsableLater() throws {
		let host = try CollectedInterpreter()
		let notes = Notes()
		try host.interpreter.register("host-store") { arguments in
			notes.keep(arguments.positional[0])
			return .nilValue
		}
		try host.evaluate("host-store(-> $n { $n * 3 })")
		let stored = try #require(notes.values.first)
		#expect(try stored.call(.int(14)).int == 42)
		#expect(try stored.call(.int(2)).int == 6)
	}

	@Test("the program ends itself in a call the procedure made: the program ends as soon as the procedure returns")
	func exitInNestedCall() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-swallow") { arguments in
			// The procedure ignores what happened; the program ends anyway.
			_ = try? arguments.positional[0].call()
			return .nilValue
		}
		let result = host.interpreter.run("END { say 'end' }; host-swallow(-> { say 'in'; exit 3 }); say 'after'")
		#expect(result.exitStatus == 3)
		#expect(result.error == nil, "\(String(describing: result.error))")
		#expect(host.output.text == "in\nend\n", "\(host.output.text.debugDescription)")
	}

	@Test("the procedure is told the program is ending, and nothing more of the program runs in its later calls")
	func laterCallsAfterExit() throws {
		let host = try CollectedInterpreter()
		let notes = Notes()
		try host.interpreter.register("host-twice") { arguments in
			for _ in 0..<2 {
				do {
					_ = try arguments.positional[0].call()
					notes.add("returned")
				} catch let error as RakuError {
					notes.add(error.typeName)
				}
			}
			return .nilValue
		}
		let result = host.interpreter.run("END { say 'end' }; host-twice(-> { say 'in'; exit 5 }); say 'after'")
		#expect(result.exitStatus == 5)
		// The call that ended the program and the one after it say so alike.
		#expect(notes.all == ["RakuKit::Exit", "RakuKit::Exit"], "\(notes.all)")
		#expect(host.output.text == "in\nend\n", "\(host.output.text.debugDescription)")
	}

	@Test("an exit in a nested call that the procedure passes on ends the program too")
	func exitPassedOn() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-apply") { arguments in
			try arguments.positional[0].call()
		}
		let result = host.interpreter.run("END { say 'end' }; host-apply(-> { exit 4 }); say 'after'")
		#expect(result.exitStatus == 4)
		#expect(host.output.text == "end\n", "\(host.output.text.debugDescription)")
	}

	@Test("a count asked inside a procedure for a program that exits is RakuKit::Exit")
	func exitInANestedCount() throws {
		let host = try CollectedInterpreter()
		let notes = Notes()
		try host.interpreter.register("host-count") { arguments in
			do {
				_ = try arguments.positional[0].count()
			} catch let error as RakuError {
				notes.add(error.typeName)
			}
			return .nilValue
		}
		let result = host.interpreter.run("class Sudden { method elems { exit 2 } }; host-count(Sudden.new); say 'after'")
		#expect(notes.all == ["RakuKit::Exit"], "\(notes.all)")
		#expect(result.exitStatus == 2)
		#expect(!host.output.text.contains("after"))
	}

	@Test("the same procedure serves two programs, one after the other, each ending its own way")
	func procedureServesManyPrograms() throws {
		let host = try CollectedInterpreter()
		try host.interpreter.register("host-apply") { arguments in
			try arguments.positional[0].call()
		}
		let first = host.interpreter.run("host-apply(-> { exit 1 })")
		#expect(first.exitStatus == 1)
		let second = host.interpreter.run("say host-apply(-> { 42 })")
		#expect(second.exitStatus == nil)
		#expect(second.error == nil)
		#expect(host.output.text == "42\n")
	}
}

@Suite("Host procedures: values of another interpreter")
struct HostProcedureForeignTests {
	@Test("a foreign array passed to a call from inside a procedure is refused")
	func foreignArgumentInANestedCall() throws {
		let host = try CollectedInterpreter()
		let other = try CollectedInterpreter(sharingSlotWith: host)
		let foreign = try other.evaluate("[1, 2]")
		let notes = Notes()
		try host.interpreter.register("host-apply") { arguments in
			do {
				_ = try arguments.positional[0].call(foreign)
			} catch let error as RakuError {
				notes.add(error.typeName)
			}
			return .nilValue
		}
		try host.evaluate("host-apply(-> $x { 1 })")
		#expect(notes.all == ["RakuKit::InvalidArgument"], "\(notes.all)")
	}
}
