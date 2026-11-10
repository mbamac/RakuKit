// Tests of the interpreter's thread: a program runs on a stack of its own
// whatever the caller's stack is, and calls from many threads are carried out
// one at a time.

import Foundation
import RakuKit
import Testing

/// Runs a body on a new thread with a stack of the given size and waits for
/// it to finish.
private func runOnThread(stackSize: Int, _ body: @escaping @Sendable () -> Void) {
	let done = DispatchSemaphore(value: 0)
	let thread = Thread {
		body()
		done.signal()
	}
	thread.stackSize = stackSize
	thread.start()
	done.wait()
}

/// `(((…7…)))`: parentheses nested to a depth.
private func nestedParentheses(_ depth: Int) -> String {
	String(repeating: "(", count: depth) + "7" + String(repeating: ")", count: depth)
}

/// `1 + (1 + (1 + … 1 …))`: additions nested to a depth; the value is
/// `depth + 1`.
private func nestedSums(_ depth: Int) -> String {
	String(repeating: "1 + (", count: depth) + "1" + String(repeating: ")", count: depth)
}

@Suite("Interpreter thread: the stack")
struct InterpreterStackTests {
	// The depths below are chosen so that the work does not fit on the small
	// caller stack, and does fit in the stack of the interpreter's thread,
	// in the build with the largest frames (debug). Both parts of the
	// assumption are estimates: the parser and the code generator recurse
	// once or twice per level, using from about a hundred bytes (release) to
	// some tens of kilobytes (debug) a level. At 512 KiB the limit on the
	// caller's stack is reached within the first thousand levels in every
	// build; the interpreter's 256 MiB stack leaves room for several
	// thousand levels at even the largest frame sizes. If a build ever
	// changes these by an order of magnitude, the depths need adjusting,
	// not the interpreter.
	static let callerStack = 512 << 10
	static let parenthesesDepth = 3000
	static let sumDepth = 1000

	@Test("deeply nested parentheses are evaluated from a thread whose own stack is far too small for them")
	func nestedParenthesesOnASmallStack() throws {
		let interpreter = try Interpreter()
		let result = ThreadResultBox<Int>()
		let failure = ThreadResultBox<String>()
		let source = nestedParentheses(InterpreterStackTests.parenthesesDepth)
		runOnThread(stackSize: InterpreterStackTests.callerStack) {
			do {
				result.value = try interpreter.evaluate(source).int
			} catch {
				failure.value = "\(error)"
			}
		}
		#expect(failure.value == nil, "\(failure.value ?? "")")
		#expect(result.value == 7)
	}

	@Test("deeply nested additions are evaluated from a thread whose own stack is far too small for them")
	func nestedSumsOnASmallStack() throws {
		let interpreter = try Interpreter()
		let result = ThreadResultBox<Int>()
		let failure = ThreadResultBox<String>()
		let source = nestedSums(InterpreterStackTests.sumDepth)
		runOnThread(stackSize: InterpreterStackTests.callerStack) {
			do {
				result.value = try interpreter.evaluate(source).int
			} catch {
				failure.value = "\(error)"
			}
		}
		#expect(failure.value == nil, "\(failure.value ?? "")")
		#expect(result.value == InterpreterStackTests.sumDepth + 1)
	}

	@Test("the same deep program gives the same result from the main thread of the test")
	func sameResultFromAnyThread() throws {
		let interpreter = try Interpreter()
		let value = try interpreter.evaluate(nestedParentheses(InterpreterStackTests.parenthesesDepth))
		#expect(value.int == 7)
	}

	@Test("output of a deep program called from a small stack reaches the handler")
	func outputFromASmallStack() throws {
		let host = try CollectedInterpreter()
		let interpreter = host.interpreter
		let source = "say " + nestedParentheses(InterpreterStackTests.parenthesesDepth)
		let failure = ThreadResultBox<String>()
		runOnThread(stackSize: InterpreterStackTests.callerStack) {
			do {
				try interpreter.evaluate(source)
			} catch {
				failure.value = "\(error)"
			}
		}
		#expect(failure.value == nil, "\(failure.value ?? "")")
		#expect(host.output.text == "7\n")
	}
}

@Suite("Interpreter thread: calls from several threads")
struct InterpreterConcurrencyTests {
	static let threadCount = 8
	static let callsPerThread = 25

	@Test("calls made at the same moment from many threads are carried out one at a time")
	func callsAreSerialized() throws {
		let host = try CollectedInterpreter()
		let interpreter = host.interpreter
		try host.evaluate("our $counter = 0")
		let seen = ThreadResultBox<[Int]>()
		seen.value = []
		let lock = NSLock()
		let failures = ThreadResultBox<[String]>()
		failures.value = []
		DispatchQueue.concurrentPerform(iterations: InterpreterConcurrencyTests.threadCount) { worker in
			for call in 0..<InterpreterConcurrencyTests.callsPerThread {
				// Two writes in one call: if calls interleaved, another call's
				// text could land between them.
				let tag = "\(worker):\(call)"
				let source = "our $counter; print '\(tag) a '; print \"\(tag) b\\n\"; $counter++"
				do {
					let before = try interpreter.evaluate(source).int
					lock.withLock {
						seen.value = (seen.value ?? []) + [before ?? -1]
					}
				} catch {
					lock.withLock {
						failures.value = (failures.value ?? []) + ["\(error)"]
					}
				}
			}
		}
		let total = InterpreterConcurrencyTests.threadCount * InterpreterConcurrencyTests.callsPerThread
		#expect(failures.value == [])
		// Each call saw a different value of the counter: none ran in
		// parallel with another or on stale state.
		#expect((seen.value ?? []).sorted() == Array(0..<total))
		let final = try host.evaluate("our $counter; $counter")
		#expect(final.int == total)
	}

	@Test("the text of one call is never split by the text of another")
	func outputIsNotInterleaved() throws {
		let host = try CollectedInterpreter()
		let interpreter = host.interpreter
		DispatchQueue.concurrentPerform(iterations: InterpreterConcurrencyTests.threadCount) { worker in
			for call in 0..<InterpreterConcurrencyTests.callsPerThread {
				let tag = "\(worker):\(call)"
				_ = try? interpreter.evaluate("print '\(tag) a '; print \"\(tag) b\\n\"")
			}
		}
		let lines = host.output.lines
		#expect(lines.count == InterpreterConcurrencyTests.threadCount * InterpreterConcurrencyTests.callsPerThread)
		for line in lines {
			// "<tag> a <tag> b": the same tag on both halves.
			let parts = line.split(separator: " ")
			let intact = parts.count == 4 && parts[1] == "a" && parts[3] == "b" && parts[0] == parts[2]
			#expect(intact, "\(line.debugDescription)")
		}
	}

	@Test("an error in a call from one thread does not disturb calls from the others")
	func errorsAreIsolated() throws {
		let interpreter = try Interpreter()
		let successes = ThreadResultBox<Int>()
		successes.value = 0
		let errors = ThreadResultBox<Int>()
		errors.value = 0
		let lock = NSLock()
		DispatchQueue.concurrentPerform(iterations: 8) { worker in
			for _ in 0..<10 {
				if worker % 2 == 0 {
					if (try? interpreter.evaluate("1 + 1").int) == 2 {
						lock.withLock { successes.value = (successes.value ?? 0) + 1 }
					}
				} else {
					if (try? interpreter.evaluate("$undeclared")) == nil {
						lock.withLock { errors.value = (errors.value ?? 0) + 1 }
					}
				}
			}
		}
		#expect(successes.value == 40)
		#expect(errors.value == 40)
	}

	@Test("an interpreter shared by threads and released afterwards ends cleanly")
	func sharedInterpreterIsReleased() throws {
		for _ in 0..<3 {
			let interpreter = try Interpreter()
			let finished = ThreadResultBox<Int>()
			finished.value = 0
			let lock = NSLock()
			DispatchQueue.concurrentPerform(iterations: 4) { _ in
				_ = try? interpreter.evaluate("my $x = 1; $x + 1")
				lock.withLock { finished.value = (finished.value ?? 0) + 1 }
			}
			#expect(finished.value == 4)
		}
	}
}
