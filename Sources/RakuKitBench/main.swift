// The benchmark guard: times the two guard workloads on the virtual machine
// and prints nanoseconds per call and per loop iteration.
//
// Exit status: 0 when both workloads returned the right value, 1 when one
// failed or returned a wrong value, 2 for a wrong command line.

import Foundation
import RakuKitCore

// The parameters of the measurement. They are static constants, not
// variables of this file's top level, so that the functions below can read
// them from any context.
enum Guard {
	static let fibonacciArgument = 32
	static let loopIterations: Int64 = 30_000_000
	static let repetitions = 7

	static var usage: String {
		"""
		Measures the RakuKit virtual machine on two fixed workloads.

		usage: RakuKitBench [--help]

		Prints the best of \(repetitions) runs, in processor time of the thread:
		  fib(\(fibonacciArgument)) ns/call      recursive calls
		  loop ns/iteration   \(loopIterations) turns of s = s + (i * 3) % 7; i = i + 1

		"""
	}
}

func writeError(_ text: String) {
	FileHandle.standardError.write(Data((text + "\n").utf8))
}

// Runs a code object several times and returns the shortest run in
// nanoseconds of thread processor time, or nil when a run failed or returned
// something else than `expected`.
func bestTime(_ runtime: inout Runtime, _ code: ObjRef, _ arguments: [Value], expecting expected: Int64, label: String) -> UInt64? {
	var best = UInt64.max
	for _ in 0..<Guard.repetitions {
		let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
		let result: Value
		do {
			result = try runtime.call(.object(code), arguments)
		} catch {
			let fault = runtime.takeFault()
			let reason = fault?.message ?? "no description"
			writeError("\(label): the run failed: \(reason)")
			return nil
		}
		let elapsed = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
		guard result.isInt, result.intValue == expected else {
			writeError("\(label): wrong result, expected \(expected)")
			return nil
		}
		if elapsed < best {
			best = elapsed
		}
	}
	return best
}

func perUnit(_ nanoseconds: UInt64, _ units: Int64) -> String {
	let value = Double(nanoseconds) / Double(units)
	return String((value * 100).rounded() / 100)
}

// The whole measurement runs inside a function: variables at the top level
// of this file are globals, and every access to a global is checked for
// exclusivity at run time, which would be measured along with the loop.
func runGuard() -> Int32 {
	do {
		// The production heap parameters, whatever the environment says:
		// the stress mode would measure the collector, not the loop.
		var runtime = try Runtime(configuration: HeapConfiguration())
		let fibonacci = try GuardWorkloads.fibonacci(&runtime)
		_ = runtime.heap.addPermanentRoot(.object(fibonacci))
		let loop = try GuardWorkloads.countingLoop(&runtime, iterations: Guard.loopIterations)
		_ = runtime.heap.addPermanentRoot(.object(loop))

		let fibonacciLabel = "fib(\(Guard.fibonacciArgument))"
		guard let fibonacciTime = bestTime(
			&runtime,
			fibonacci,
			[.int(Int64(Guard.fibonacciArgument))],
			expecting: GuardWorkloads.expectedFibonacci(Guard.fibonacciArgument),
			label: fibonacciLabel
		) else {
			return 1
		}
		guard let loopTime = bestTime(
			&runtime,
			loop,
			[],
			expecting: GuardWorkloads.expectedCountingLoopSum(iterations: Guard.loopIterations),
			label: "loop"
		) else {
			return 1
		}

		let calls = GuardWorkloads.fibonacciCallCount(Guard.fibonacciArgument)
		print("\(fibonacciLabel) ns/call: \(perUnit(fibonacciTime, calls))")
		print("loop ns/iteration: \(perUnit(loopTime, Guard.loopIterations))")
		return 0
	} catch {
		writeError("RakuKitBench: cannot set up the virtual machine: \(error)")
		return 1
	}
}

let options = CommandLine.arguments.dropFirst()
if options.isEmpty {
	exit(runGuard())
} else if options.count == 1, options.first == "--help" {
	print(Guard.usage, terminator: "")
	exit(0)
} else {
	writeError("usage: RakuKitBench [--help]")
	exit(2)
}
