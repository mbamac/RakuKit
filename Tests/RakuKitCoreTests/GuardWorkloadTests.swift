// Tests of the two benchmark guard workloads: they have to compute the right
// results on small sizes, and the values they are checked against have to be
// right themselves. Sizes are small and nothing is timed; the full sizes and
// the measurement belong to the benchmark program.

import RakuKitCore
import Testing

// The expected values below are computed here, by code that shares nothing
// with the workloads or with their `expected…` functions.

// Fibonacci numbers by recursion on the definition; fine for small n.
private func referenceFibonacci(_ n: Int) -> Int64 {
	n < 2 ? Int64(n) : referenceFibonacci(n - 1) + referenceFibonacci(n - 2)
}

// Number of calls the recursive definition makes for n, the first included.
private func referenceCallCount(_ n: Int) -> Int {
	n < 2 ? 1 : 1 + referenceCallCount(n - 1) + referenceCallCount(n - 2)
}

// The sum the loop adds up, one turn at a time.
private func referenceLoopSum(_ iterations: Int) -> Int64 {
	var sum: Int64 = 0
	var counter: Int64 = 0
	while counter < Int64(iterations) {
		sum += (counter * 3) % 7
		counter += 1
	}
	return sum
}

@Suite("Guard workloads")
struct GuardWorkloadTests {
	// MARK: Reference values

	@Test func fibonacciReferenceMatchesKnownValues() {
		let known: [Int64] = [0, 1, 1, 2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233, 377, 610, 987, 1597, 2584, 4181, 6765]
		for (n, value) in known.enumerated() {
			#expect(referenceFibonacci(n) == value, "fib(\(n))")
		}
	}

	@Test(arguments: [
		(0, Int64(0)), (1, 1), (2, 1), (10, 55), (20, 6765), (32, 2_178_309),
		(50, 12_586_269_025), (90, 2_880_067_194_370_816_120), (91, 4_660_046_610_375_530_309),
	])
	func expectedFibonacciMatchesKnownValues(n: Int, value: Int64) {
		#expect(GuardWorkloads.expectedFibonacci(n) == value)
	}

	@Test(arguments: Array(0...22))
	func expectedFibonacciMatchesTheDefinition(n: Int) {
		#expect(GuardWorkloads.expectedFibonacci(n) == referenceFibonacci(n))
	}

	@Test(arguments: Array(0...22))
	func callCountMatchesTheDefinition(n: Int) {
		#expect(GuardWorkloads.fibonacciCallCount(n) == Int64(referenceCallCount(n)))
	}

	@Test func callCountOfTheBenchmarkSize() {
		// fib(32), the size the benchmark runs, makes 7 049 155 calls.
		#expect(GuardWorkloads.fibonacciCallCount(32) == 7_049_155)
	}

	@Test(arguments: Array(0...60))
	func expectedLoopSumMatchesTheLoop(iterations: Int) {
		#expect(GuardWorkloads.expectedCountingLoopSum(iterations: Int64(iterations)) == referenceLoopSum(iterations))
	}

	@Test(arguments: [100, 1000, 12_345, 1_000_000])
	func expectedLoopSumMatchesTheLoopOnLargerSizes(iterations: Int) {
		#expect(GuardWorkloads.expectedCountingLoopSum(iterations: Int64(iterations)) == referenceLoopSum(iterations))
	}

	// MARK: Fibonacci

	@Test(arguments: HeapMode.allCases)
	func fibonacciComputesSmallArguments(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, code)
		let callee = Value.object(code)
		for n in 0...15 {
			let outcome = runCode(&runtime, callee, [.int(Int64(n))])
			#expect(outcome == .value(.int(referenceFibonacci(n))), "fib(\(n))")
		}
		let depth = runtime.frameDepth
		let top = runtime.registerTop
		#expect(depth == 0)
		#expect(top == 0)
	}

	@Test func fibonacciOfTwentyIsRight() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, code)
		let outcome = runCode(&runtime, .object(code), [.int(20)])
		#expect(outcome == .value(.int(6765)))
	}

	@Test(arguments: [0, 1, 2, 5, 10, 15])
	func fibonacciMakesTheExpectedNumberOfCalls(n: Int) throws {
		// With a safepoint at every call, the counter counts the calls made
		// from bytecode: all of them but the one from Swift.
		var runtime = try makeVMRuntime(.plain, safepointInterval: 1)
		let code = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, code)
		let before = runtime.vmStatistics.safepoints
		let outcome = runCode(&runtime, .object(code), [.int(Int64(n))])
		let after = runtime.vmStatistics.safepoints
		#expect(outcome == .value(.int(referenceFibonacci(n))))
		#expect(after - before == referenceCallCount(n) - 1)
	}

	@Test func fibonacciIsOneBlockOfOneParameter() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, code)
		let parameters = runtime.heap.parameterCount(of: code)
		let name = runtime.heap.name(ofCode: code)
		let isCode = runtime.heap.isCode(.object(code))
		#expect(parameters == 1)
		#expect(name == "fib")
		#expect(isCode)
	}

	@Test(arguments: [0, 2])
	func fibonacciTakesExactlyOneArgument(argumentCount: Int) throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, code)
		var arguments: [Value] = []
		for index in 0..<argumentCount {
			arguments.append(.int(Int64(index)))
		}
		let outcome = runCode(&runtime, .object(code), arguments)
		#expect(outcome.failure?.code == .wrongArgumentCount)
	}

	// MARK: Counting loop

	@Test(arguments: HeapMode.allCases)
	func countingLoopSumsSmallSizes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		for iterations in [0, 1, 2, 6, 7, 8, 13, 14, 15, 100, 5000] {
			let code = try GuardWorkloads.countingLoop(&runtime, iterations: Int64(iterations))
			keepAlive(&runtime.heap, code)
			let outcome = runCode(&runtime, .object(code))
			#expect(outcome == .value(.int(referenceLoopSum(iterations))), "\(iterations) iterations")
		}
	}

	@Test(arguments: [(1000, 10), (999, 10), (50, 7)])
	func countingLoopTurnsAreBackwardJumps(iterations: Int, interval: Int) throws {
		var runtime = try makeVMRuntime(.plain, safepointInterval: interval)
		let code = try GuardWorkloads.countingLoop(&runtime, iterations: Int64(iterations))
		keepAlive(&runtime.heap, code)
		let before = runtime.vmStatistics.safepoints
		let outcome = runCode(&runtime, .object(code))
		let after = runtime.vmStatistics.safepoints
		#expect(outcome == .value(.int(referenceLoopSum(iterations))))
		#expect(after - before == iterations / interval)
	}

	@Test func countingLoopTakesNoArguments() throws {
		var runtime = try makeVMRuntime(.plain)
		let code = try GuardWorkloads.countingLoop(&runtime, iterations: 10)
		keepAlive(&runtime.heap, code)
		let parameters = runtime.heap.parameterCount(of: code)
		let name = runtime.heap.name(ofCode: code)
		let outcome = runCode(&runtime, .object(code), [.int(1)])
		#expect(parameters == 0)
		#expect(name == "loop")
		#expect(outcome.failure?.code == .wrongArgumentCount)
	}

	@Test func countingLoopLoadsALargeBoundFromThePool() throws {
		// A bound beyond 32 bits cannot be an immediate. The loop is only
		// assembled here, not run.
		var runtime = try makeVMRuntime(.plain)
		let code = try GuardWorkloads.countingLoop(&runtime, iterations: 1 << 40)
		keepAlive(&runtime.heap, code)
		let lines = runtime.disassemble(code)
		let constants = runtime.heap.constantCount(of: code)
		let boundConstant = runtime.heap.constant(0, of: code)
		#expect(lines.contains("loadConst r2, k0 (1099511627776)"))
		#expect(constants == 1)
		#expect(boundConstant == .int(1 << 40))
	}

	@Test(arguments: HeapMode.allCases)
	func workloadsSurviveCollectionsBetweenRuns(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let fibonacci = try GuardWorkloads.fibonacci(&runtime)
		keepAlive(&runtime.heap, fibonacci)
		let loop = try GuardWorkloads.countingLoop(&runtime, iterations: 700)
		keepAlive(&runtime.heap, loop)
		runtime.heap.collect()
		let fibonacciOutcome = runCode(&runtime, .object(fibonacci), [.int(12)])
		runtime.heap.collect()
		let loopOutcome = runCode(&runtime, .object(loop))
		#expect(fibonacciOutcome == .value(.int(144)))
		#expect(loopOutcome == .value(.int(referenceLoopSum(700))))
	}
}
