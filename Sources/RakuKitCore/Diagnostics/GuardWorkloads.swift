// The two workloads of the benchmark guard, assembled from bytecode.
//
// They exist as bytecode because the language cannot express them yet: there
// are no routines and no loops to compile. The benchmark program and the
// tests that check the results build them from here, so both run the same
// code.

/// Builders of the benchmark guard workloads.
///
/// Both workloads compute with untyped registers: every arithmetic and
/// comparison instruction tests the kinds of its operands and checks for
/// overflow, as compiled Raku code would.
public enum GuardWorkloads {
	/// Builds the recursive Fibonacci function: one parameter `n`, returns
	/// `n` for `n < 2` and `fib(n - 1) + fib(n - 2)` otherwise.
	///
	/// Each call tests that its callee is code and that the argument count
	/// matches, and makes a frame in the task's memory.
	///
	/// - Parameter runtime: The runtime the code will run in.
	/// - Returns: The code object, not rooted.
	public static func fibonacci(_ runtime: inout Runtime) throws(CodeBuilderError) -> ObjRef {
		var builder = CodeBuilder(name: "fib", parameterCount: 1)
		let n = builder.parameter(0)
		let scratch = builder.newRegister()
		// Two call windows: each holds the callee, then its one argument.
		let first = builder.newRegisters(2)
		let second = builder.newRegisters(2)
		let recurse = builder.newLabel()

		builder.emitLoadInt(scratch, 2)
		builder.emitJump(.jumpIfNotLt, n, scratch, to: recurse)
		builder.emit(.ret, n)

		builder.bind(recurse)
		builder.emit(.loadCurrentCode, first)
		builder.emit(.addImm, first.advanced(by: 1), n, immediate: -1)
		builder.emitCall(first, argumentCount: 1)
		// The second window lies above the first result, which the second
		// call therefore leaves alone.
		builder.emit(.loadCurrentCode, second)
		builder.emit(.addImm, second.advanced(by: 1), n, immediate: -2)
		builder.emitCall(second, argumentCount: 1)
		builder.emit(.add, scratch, first, second)
		builder.emit(.ret, scratch)
		return try builder.finish(&runtime)
	}

	/// Builds the recursive Fibonacci function as compiled Raku code has
	/// it: a closure of type `Sub` that finds itself among its captured
	/// values, the way a routine finds the name it was declared under.
	///
	/// The result is the same as that of ``fibonacci(_:)``; what differs is
	/// that every call goes through a closure and every recursion reads a
	/// capture.
	///
	/// - Parameter runtime: The runtime the code will run in.
	/// - Returns: The closure, not rooted.
	public static func closureFibonacci(_ runtime: inout Runtime) throws(CodeBuilderError) -> Value {
		var builder = CodeBuilder(name: "fib", parameterCount: 1)
		builder.closureType = .sub
		// The closure is made from Swift below, so the register named here
		// is never read.
		let itself = builder.capture(register: Register(0))
		let n = builder.parameter(0)
		let scratch = builder.newRegister()
		let first = builder.newRegisters(2)
		let second = builder.newRegisters(2)
		let recurse = builder.newLabel()

		builder.emitLoadInt(scratch, 2)
		builder.emitJump(.jumpIfNotLt, n, scratch, to: recurse)
		builder.emit(.ret, n)

		builder.bind(recurse)
		builder.emitLoadCapture(first, itself)
		builder.emit(.addImm, first.advanced(by: 1), n, immediate: -1)
		builder.emitCall(first, argumentCount: 1)
		builder.emitLoadCapture(second, itself)
		builder.emit(.addImm, second.advanced(by: 1), n, immediate: -2)
		builder.emitCall(second, argumentCount: 1)
		builder.emit(.add, scratch, first, second)
		builder.emit(.ret, scratch)
		let code = try builder.finish(&runtime)
		let closure = runtime.makeClosure(of: code, capturing: [.absent])
		runtime.heap.setField(closure.ref, ClosureLayout.firstCapture + itself, closure)
		return closure
	}

	/// Builds the counting loop: no parameters, runs
	/// `s = s + (i * 3) % 7; i = i + 1` for `i` from 0 up to `iterations`
	/// and returns `s`.
	///
	/// - Parameters:
	///   - runtime: The runtime the code will run in.
	///   - iterations: Number of turns of the loop.
	/// - Returns: The code object, not rooted.
	public static func countingLoop(_ runtime: inout Runtime, iterations: Int64) throws(CodeBuilderError) -> ObjRef {
		var builder = CodeBuilder(name: "loop", parameterCount: 0)
		let sum = builder.newRegister()
		let counter = builder.newRegister()
		let bound = builder.newRegister()
		let scratch = builder.newRegister()
		let body = builder.newLabel()
		let test = builder.newLabel()

		builder.emitLoadInt(sum, 0)
		builder.emitLoadInt(counter, 0)
		builder.emitLoadInt(bound, iterations)
		builder.emitJump(to: test)

		builder.bind(body)
		builder.emit(.mulImm, scratch, counter, immediate: 3)
		builder.emit(.modImm, scratch, scratch, immediate: 7)
		builder.emit(.add, sum, sum, scratch)
		builder.emit(.addImm, counter, counter, immediate: 1)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, counter, bound, to: body)
		builder.emit(.ret, sum)
		return try builder.finish(&runtime)
	}

	/// The value the Fibonacci workload has to return for `n`, computed
	/// without the virtual machine.
	///
	/// - Parameter n: 0 ... 92; the next Fibonacci number does not fit in
	///   64 bits.
	public static func expectedFibonacci(_ n: Int) -> Int64 {
		if n <= 0 {
			return 0
		}
		// The loop stops at F(n) and never forms F(n + 1), which for the
		// last representable `n` would overflow.
		var previous: Int64 = 0
		var current: Int64 = 1
		var index = 1
		while index < n {
			(previous, current) = (current, previous + current)
			index += 1
		}
		return current
	}

	/// Number of calls the Fibonacci workload makes for `n`, the outermost
	/// one included.
	///
	/// - Parameter n: 0 ... 89; beyond that the count itself does not fit in
	///   64 bits.
	public static func fibonacciCallCount(_ n: Int) -> Int64 {
		// calls(n) = 1 + calls(n - 1) + calls(n - 2), which is
		// 2 * fib(n + 1) - 1.
		2 * expectedFibonacci(n + 1) - 1
	}

	/// The value the counting loop has to return, computed without the
	/// virtual machine.
	public static func expectedCountingLoopSum(iterations: Int64) -> Int64 {
		// (i * 3) % 7 repeats with period 7 and adds up to 21 per period.
		let period: [Int64] = [0, 3, 6, 2, 5, 1, 4]
		var sum = (iterations / 7) * 21
		var index = 0
		while index < Int(iterations % 7) {
			sum += period[index]
			index += 1
		}
		return sum
	}
}
