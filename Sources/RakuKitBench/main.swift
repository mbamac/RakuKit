// The benchmark guard: times the two guard workloads on the virtual machine
// and prints nanoseconds per call and per loop iteration. With `--kernels`
// it times the big-integer kernels instead.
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

		usage: RakuKitBench [--kernels | --closures | --help]

		Without an option prints the best of \(repetitions) runs, in processor time of the thread:
		  fib(\(fibonacciArgument)) ns/call      recursive calls
		  loop ns/iteration   \(loopIterations) turns of s = s + (i * 3) % 7; i = i + 1

		With --closures measures the same recursive calls made through a
		closure that reads itself from its captured values.

		With --kernels measures the big-integer kernels instead, on random
		operands made from a fixed seed: both multiplications, long division
		and decimal text in both directions, in nanoseconds per operation.

		"""
	}
}

// The measurement of the big-integer kernels.
//
// The operands are random limbs: carries on such data are unpredictable,
// which is the case the kernels are written for, and regular data would
// hide it. All sizes are above 128 limbs, where the cost of the carry
// handling dominates.
enum KernelBench {
	static let seed: UInt64 = 0x5EED_2026_1110_0001
	static let sizes = [256, 1024, 4096]
	static let repetitions = 5

	// A small generator with a fixed sequence for a seed, so that every run
	// measures the same numbers.
	struct Generator {
		var state: UInt64

		mutating func next() -> UInt64 {
			state &+= 0x9E37_79B9_7F4A_7C15
			var mixed = state
			mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
			mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
			return mixed ^ (mixed >> 31)
		}
	}

	static func fill(_ limbs: UnsafeMutablePointer<UInt64>, _ count: Int, _ generator: inout Generator) {
		var index = 0
		while index < count {
			limbs[index] = generator.next()
			index += 1
		}
		// The top limb must not be zero, or the operand would be shorter
		// than announced.
		limbs[count - 1] |= 1
	}

	static func equal(_ a: UnsafePointer<UInt64>, _ b: UnsafePointer<UInt64>, _ count: Int) -> Bool {
		var index = 0
		while index < count {
			if a[index] != b[index] {
				return false
			}
			index += 1
		}
		return true
	}

	// How many times an operation that is quadratic in the operand length
	// runs inside one timed repetition: enough to rise above the clock.
	static func iterations(_ limbs: Int) -> Int {
		let count = 13_000_000 / (limbs * limbs)
		return count < 1 ? 1 : count
	}

	static func now() -> UInt64 {
		clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
	}

	static func report(_ name: String, _ limbs: Int, _ nanoseconds: UInt64, _ iterations: Int) {
		let value = Double(nanoseconds) / Double(iterations)
		print("\(name) \(limbs) limbs ns/op: \(String((value * 10).rounded() / 10))")
	}

	// Measures one operand length. Returns false when a kernel produced a
	// wrong result.
	static func measure(_ n: Int, _ generator: inout Generator) -> Bool {
		let a = UnsafeMutablePointer<UInt64>.allocate(capacity: n)
		let b = UnsafeMutablePointer<UInt64>.allocate(capacity: n)
		let quadratic = UnsafeMutablePointer<UInt64>.allocate(capacity: 2 * n)
		let split = UnsafeMutablePointer<UInt64>.allocate(capacity: 2 * n)
		let multiplyScratch = UnsafeMutablePointer<UInt64>.allocate(capacity: BigIntKernel.karatsubaScratchLimbs(n) + 1)
		let quotient = UnsafeMutablePointer<UInt64>.allocate(capacity: n + 1)
		let remainder = UnsafeMutablePointer<UInt64>.allocate(capacity: n)
		let divideScratch = UnsafeMutablePointer<UInt64>.allocate(capacity: BigIntKernel.divideScratchLimbs(2 * n, n))
		defer {
			a.deallocate()
			b.deallocate()
			quadratic.deallocate()
			split.deallocate()
			multiplyScratch.deallocate()
			quotient.deallocate()
			remainder.deallocate()
			divideScratch.deallocate()
		}
		fill(a, n, &generator)
		fill(b, n, &generator)
		let rounds = iterations(n)

		var best = UInt64.max
		for _ in 0..<repetitions {
			let start = now()
			for _ in 0..<rounds {
				BigIntKernel.multiplySchoolbook(quadratic, a, n, b, n)
			}
			let elapsed = now() - start
			if elapsed < best {
				best = elapsed
			}
		}
		report("mul schoolbook", n, best, rounds)

		best = UInt64.max
		for _ in 0..<repetitions {
			let start = now()
			for _ in 0..<rounds {
				BigIntKernel.multiplyKaratsuba(split, a, b, n, multiplyScratch)
			}
			let elapsed = now() - start
			if elapsed < best {
				best = elapsed
			}
		}
		report("mul karatsuba", n, best, rounds)
		guard equal(quadratic, split, 2 * n) else {
			writeError("kernels: the two multiplications disagree at \(n) limbs")
			return false
		}

		// The product divided by one factor has to give back the other,
		// with nothing left over.
		best = UInt64.max
		for _ in 0..<repetitions {
			let start = now()
			for _ in 0..<rounds {
				BigIntKernel.divide(quotient, remainder, quadratic, 2 * n, b, n, divideScratch)
			}
			let elapsed = now() - start
			if elapsed < best {
				best = elapsed
			}
		}
		report("div 2n by n", n, best, rounds)
		guard quotient[n] == 0, equal(quotient, a, n), BigIntKernel.significantCount(remainder, n) == 0 else {
			writeError("kernels: the division does not undo the multiplication at \(n) limbs")
			return false
		}

		// Decimal text of the 2n-limb product, and back.
		var arena = LimbArena(initialLimbs: 8 * n + 64)
		let product = IntView(limbs: UnsafePointer(quadratic), count: BigIntKernel.significantCount(quadratic, 2 * n), isNegative: false)
		let textRounds = iterations(2 * n)
		var text = ""
		best = UInt64.max
		for _ in 0..<repetitions {
			let start = now()
			for _ in 0..<textRounds {
				text = IntArithmetic.decimalString(product, &arena)
			}
			let elapsed = now() - start
			if elapsed < best {
				best = elapsed
			}
		}
		report("to decimal", 2 * n, best, textRounds)

		let digitCount = text.utf8.count
		let digits = UnsafeMutablePointer<UInt8>.allocate(capacity: digitCount)
		defer { digits.deallocate() }
		var position = 0
		for byte in text.utf8 {
			digits[position] = byte - 48
			position += 1
		}
		var agrees = true
		best = UInt64.max
		for _ in 0..<repetitions {
			let start = now()
			for _ in 0..<textRounds {
				let mark = arena.mark()
				let parsed = IntArithmetic.parse(digits: UnsafePointer(digits), count: digitCount, radix: 10, negative: false, &arena)
				agrees = agrees && parsed.count == product.count && equal(parsed.limbs, product.limbs, product.count)
				arena.release(mark)
			}
			let elapsed = now() - start
			if elapsed < best {
				best = elapsed
			}
		}
		report("from decimal", 2 * n, best, textRounds)
		guard agrees else {
			writeError("kernels: decimal text does not read back to the same number at \(2 * n) limbs")
			return false
		}
		return true
	}

	static func run() -> Int32 {
		var generator = Generator(state: seed)
		print("kernels: seed 0x\(String(seed, radix: 16)), best of \(repetitions)")
		for size in sizes {
			if !measure(size, &generator) {
				return 1
			}
		}
		return 0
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

// Times the Fibonacci workload called through a closure that reads itself
// from its captures. A measurement of its own, so that the two lines of the
// guard keep meaning what they meant.
func runClosures() -> Int32 {
	do {
		var runtime = try Runtime(configuration: HeapConfiguration())
		let fibonacci = try GuardWorkloads.closureFibonacci(&runtime)
		_ = runtime.heap.addPermanentRoot(fibonacci)
		let label = "fib(\(Guard.fibonacciArgument)) through a closure"
		guard let time = bestTime(
			&runtime,
			fibonacci.ref,
			[.int(Int64(Guard.fibonacciArgument))],
			expecting: GuardWorkloads.expectedFibonacci(Guard.fibonacciArgument),
			label: label
		) else {
			return 1
		}
		print("\(label) ns/call: \(perUnit(time, GuardWorkloads.fibonacciCallCount(Guard.fibonacciArgument)))")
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
} else if options.count == 1, options.first == "--kernels" {
	exit(KernelBench.run())
} else if options.count == 1, options.first == "--closures" {
	exit(runClosures())
} else {
	writeError("usage: RakuKitBench [--kernels | --closures | --help]")
	exit(2)
}
