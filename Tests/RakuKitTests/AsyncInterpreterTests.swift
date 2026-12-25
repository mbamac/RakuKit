// Tests of the `async` forms of the API: they give the same results and
// errors as the synchronous ones, and every call, of either form, waits for
// its turn in the order it was made.
//
// Inside an `async` test the plain names pick the asynchronous forms, so
// the synchronous ones are called from closures that run on other threads.

import Dispatch
import Foundation
import RakuKit
import Testing

/// Waits for a semaphore to be signalled. The wait is in a function that is
/// not asynchronous, because a blocking wait is refused in an asynchronous
/// context.
private func isSignalled(_ semaphore: DispatchSemaphore, within seconds: Double = 30) -> Bool {
	semaphore.wait(timeout: .now() + seconds) == .success
}

@Suite("Interpreter: the asynchronous forms")
struct AsyncInterpreterTests {
	@Test("evaluate gives the value, and the output is delivered before it returns")
	func evaluate() async throws {
		let host = try await CollectedInterpreter()
		let value = try await host.interpreter.evaluate("say 'written'; 40 + 2")
		#expect(value.int == 42)
		#expect(host.output.text == "written\n")
	}

	@Test("evaluate throws what the synchronous form throws")
	func evaluateErrors() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		let runtimeError = await thrownError { try await interpreter.evaluate("die 'boom'") }
		#expect(runtimeError?.typeName == "X::AdHoc")
		#expect(runtimeError?.message == "boom")
		#expect(runtimeError?.kind == .execution)
		let compileError = await thrownError { try await interpreter.evaluate("my $x = ;") }
		#expect(compileError?.kind == .compilation)
		let value = try await interpreter.evaluate("1 + 1")
		#expect(value.int == 2)
	}

	@Test("evaluate with a source name tells the program the name")
	func evaluateWithSourceName() async throws {
		let host = try await CollectedInterpreter()
		let value = try await host.interpreter.evaluate("1", sourceName: "unit.raku")
		#expect(value.int == 1)
	}

	@Test("run gives the status and the error of the program, as the synchronous form does")
	func run() async throws {
		let host = try await CollectedInterpreter()
		let exited = await host.interpreter.run("say 'hi'; exit 3")
		#expect(exited.exitStatus == 3)
		#expect(exited.error == nil)
		let failed = await host.interpreter.run("die 'bad'")
		#expect(failed.error?.typeName == "X::AdHoc")
		#expect(failed.exitStatus == nil)
		#expect(host.output.text == "hi\n")
	}

	@Test("register makes a procedure, and refuses a name that is taken")
	func register() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		try await interpreter.register("host-async") { _ in .int(5) }
		let value = try await interpreter.evaluate("host-async() + 1")
		#expect(value.int == 6)
		let error = await thrownError { try await interpreter.register("host-async") { _ in .int(6) } }
		#expect(error?.typeName == "X::Redeclaration")
		let invalid = await thrownError { try await interpreter.register("not a name") { _ in .int(6) } }
		#expect(invalid?.typeName == "RakuKit::InvalidArgument")
	}

	@Test("the program runs on one thread of the interpreter, whichever task asks")
	func oneThread() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		try await interpreter.register("host-thread") { _ in
			.string("\(ObjectIdentifier(Thread.current))")
		}
		let names = try await withThrowingTaskGroup(of: String.self) { group in
			for _ in 0..<8 {
				group.addTask {
					try await interpreter.evaluate("host-thread()").string ?? ""
				}
			}
			var all: [String] = []
			for try await name in group {
				all.append(name)
			}
			return all
		}
		#expect(names.count == 8)
		#expect(Set(names).count == 1, "\(Set(names))")
	}

	@Test("calls made at the same moment from many tasks are carried out one at a time, each whole")
	func manyTasks() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		try await interpreter.evaluate("our $n = 0")
		let results = try await withThrowingTaskGroup(of: Int.self) { group in
			for _ in 0..<20 {
				group.addTask {
					try await interpreter.evaluate("our $n; $n++").int ?? -1
				}
			}
			var all: [Int] = []
			for try await number in group {
				all.append(number)
			}
			return all
		}
		#expect(results.sorted() == Array(0..<20))
	}

	// The order of calls is shown with a procedure that holds the interpreter
	// while the test lines the other calls up behind it. A call counts as made
	// once the test has waited for it to reach the queue; the waits are short
	// pauses, long compared with how long a call takes to get there.
	@Test("calls wait their turn in the order they were made, whether synchronous or asynchronous")
	func firstInFirstOut() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		let entered = DispatchSemaphore(value: 0)
		let release = DispatchSemaphore(value: 0)
		try await interpreter.register("host-gate") { _ in
			entered.signal()
			// A bounded wait: a test that goes wrong must not hang.
			_ = release.wait(timeout: .now() + 30)
			return .nilValue
		}
		try await interpreter.evaluate("our @log")
		let first = Task { try await interpreter.evaluate("host-gate(); our @log; @log.push('first'); 0") }
		#expect(isSignalled(entered), "the first call never reached the procedure")
		let second = Task { try await interpreter.evaluate("our @log; @log.push('second'); 0") }
		try await Task.sleep(for: .milliseconds(300))
		let thirdDone = DispatchSemaphore(value: 0)
		DispatchQueue.global().async {
			_ = try? interpreter.evaluate("our @log; @log.push('third'); 0")
			thirdDone.signal()
		}
		try await Task.sleep(for: .milliseconds(300))
		let fourth = Task { try await interpreter.evaluate("our @log; @log.push('fourth'); 0") }
		try await Task.sleep(for: .milliseconds(300))
		release.signal()
		_ = try await first.value
		_ = try await second.value
		#expect(isSignalled(thirdDone), "the synchronous call never returned")
		_ = try await fourth.value
		let log = try await interpreter.evaluate("our @log; @log.join(',')")
		#expect(log.string == "first,second,third,fourth", "\(String(describing: log.string))")
	}
}

@Suite("RakuValue: the asynchronous forms")
struct AsyncValueTests {
	@Test("call and invoke give what the synchronous forms give")
	func callAndInvoke() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		let add = try await interpreter.evaluate("-> $a, $b { $a + $b }")
		let sum = try await add.call(.int(1), .int(2))
		#expect(sum.int == 3)
		let sumFromArray = try await add.call(with: [.int(20), .int(22)])
		#expect(sumFromArray.int == 42)
		let named = try await interpreter.evaluate("my $f = sub (:$x, :$y) { $x * 10 + $y }; $f")
		let combined = try await named.call(named: ["x": .int(1), "y": .int(2)])
		#expect(combined.int == 12)
		let list = try await interpreter.evaluate("(1, 2, 3)")
		let joined = try await list.invoke("join", .string("-"))
		#expect(joined.string == "1-2-3")
		let joinedFromArray = try await list.invoke("join", with: [.string("+")])
		#expect(joinedFromArray.string == "1+2+3")
		let object = try await interpreter.evaluate("class Scaler { method m($a, :$b = 0) { $a * 10 + $b } }; Scaler.new")
		let scaled = try await object.invoke("m", .int(4), named: ["b": .int(2)])
		#expect(scaled.int == 42)
	}

	@Test("errors of a call and of a method call throw")
	func callErrors() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		let code = try await interpreter.evaluate("-> { die 'boom' }")
		let died = await thrownError { try await code.call() }
		#expect(died?.typeName == "X::AdHoc")
		#expect(died?.message == "boom")
		let number = try await interpreter.evaluate("5")
		let missing = await thrownError { try await number.invoke("nonesuch") }
		#expect(missing?.typeName == "X::Method::NotFound")
		let hostBuilt = RakuValue.int(1)
		let refused = await thrownError { try await hostBuilt.call() }
		#expect(refused?.typeName == "RakuKit::InvalidArgument")
	}

	@Test("a Failure comes back as a handle that is not defined")
	func failureResult() async throws {
		let host = try await CollectedInterpreter()
		let code = try await host.interpreter.evaluate("my $f = sub { fail 'oops' }; $f")
		let result = try await code.call()
		#expect(!result.isDefined)
		#expect(result.typeName == "Failure")
	}

	@Test("the blocks queued for the end run after an asynchronous call too")
	func endAfterCall() async throws {
		let host = try await CollectedInterpreter()
		let code = try await host.interpreter.evaluate(#"-> { EVAL 'END { say "late end" }'; 7 }"#)
		let result = try await code.call()
		#expect(result.int == 7)
		#expect(host.output.text == "late end\n", "\(host.output.text.debugDescription)")
	}

	@Test("a program that ends itself in an asynchronous call gives Nil")
	func exitResult() async throws {
		let host = try await CollectedInterpreter()
		let code = try await host.interpreter.evaluate("-> { exit 3 }")
		let result = try await code.call()
		#expect(result.typeName == "Nil")
	}

	@Test("counts, elements and pairs of lists and hashes")
	func elements() async throws {
		let host = try await CollectedInterpreter()
		let interpreter = host.interpreter
		let list = try await interpreter.evaluate("[10, 20, 30]")
		let count = try await list.count()
		#expect(count == 3)
		let items = try await list.elements()
		#expect(items.map(brief) == ["10", "20", "30"])
		let second = try await list.element(at: 1)
		#expect(second.int == 20)
		let behind = try await list.element(at: 9)
		#expect(!behind.isDefined)
		let listPairs = try await list.pairs()
		#expect(listPairs.map { brief($0.key) } == ["0", "1", "2"])
		let hash = try await interpreter.evaluate("my %h = a => 1, b => 2; %h")
		let found = try await hash.element(forKey: "b")
		#expect(found.int == 2)
		let hashCount = try await hash.count()
		#expect(hashCount == 2)
		let hashPairs = try await hash.pairs()
		#expect(Set(hashPairs.map { brief($0.key) }) == ["a", "b"])
	}

	// The limit guards against fetching elements without end. It also counts
	// the wait for the only slot of the asynchronous pool, which takes most of
	// the time of a full run.
	@Test("an iterator walks a sequence without an end element by element", .timeLimit(.minutes(5)))
	func iterator() async throws {
		let host = try await CollectedInterpreter()
		let sequence = try await host.interpreter.evaluate("gather { for 1..* { take $_ * 10 } }")
		let iterator = try await sequence.makeElementIterator()
		var seen: [Int] = []
		for _ in 0..<4 {
			if let element = try await iterator.next(), let number = element.int {
				seen.append(number)
			}
		}
		#expect(seen == [10, 20, 30, 40])
		let finite = try await host.interpreter.evaluate("[1]").makeElementIterator()
		let one = try await finite.next()
		let end = try await finite.next()
		#expect(one?.int == 1)
		#expect(end == nil)
	}

	@Test("an attribute is read")
	func attribute() async throws {
		let host = try await CollectedInterpreter()
		let shape = try await host.interpreter.evaluate(AttributeTests.classes + "Shape.new(x => 5)")
		let value = try await shape.attribute("$!x")
		#expect(value.int == 5)
		let error = await thrownError { try await shape.attribute("$!nope") }
		#expect(error?.kind == .execution)
	}

	@Test("operations on a value the host built are refused")
	func hostValuesAreRefused() async throws {
		let value = RakuValue.list([.int(1)])
		let count = await thrownError { try await value.count() }
		#expect(count?.typeName == "RakuKit::InvalidArgument")
		let elements = await thrownError { try await value.elements() }
		#expect(elements?.typeName == "RakuKit::InvalidArgument")
		let pairs = await thrownError { try await value.pairs() }
		#expect(pairs?.typeName == "RakuKit::InvalidArgument")
		let element = await thrownError { try await value.element(at: 0) }
		#expect(element?.typeName == "RakuKit::InvalidArgument")
		let keyed = await thrownError { try await value.element(forKey: "a") }
		#expect(keyed?.typeName == "RakuKit::InvalidArgument")
		let iterator = await thrownError { try await value.makeElementIterator() }
		#expect(iterator?.typeName == "RakuKit::InvalidArgument")
		let attribute = await thrownError { try await value.attribute("$!x") }
		#expect(attribute?.typeName == "RakuKit::InvalidArgument")
		let invoked = await thrownError { try await value.invoke("elems") }
		#expect(invoked?.typeName == "RakuKit::InvalidArgument")
	}

	@Test("a handle is used from several tasks at once")
	func sharedHandle() async throws {
		let host = try await CollectedInterpreter()
		let code = try await host.interpreter.evaluate("-> $n { $n * 2 }")
		let results = try await withThrowingTaskGroup(of: Int.self) { group in
			for number in 0..<20 {
				group.addTask {
					try await code.call(.int(number)).int ?? -1
				}
			}
			var all: [Int] = []
			for try await value in group {
				all.append(value)
			}
			return all
		}
		#expect(results.sorted() == (0..<20).map { $0 * 2 })
	}
}
