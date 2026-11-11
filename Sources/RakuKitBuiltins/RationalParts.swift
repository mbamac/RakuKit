// `.nude` of `Rat` and `FatRat`: numerator and denominator as a list.

import RakuKitCore

enum RationalParts {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("nude", to: .rat, ratNude)
		runtime.addMethod("nude", to: .fatRat, ratNude)
	}

	// The parts as stored: reduced, the sign on the numerator, and a zero
	// denominator kept as it is (`(1/0).nude` is `(1 0)`).
	static func ratNude(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.heap.isRational(invocant) else {
			throw Rationals.noAttributes(&runtime, invocant)
		}
		// The parts belong to the invocant, which is rooted for the call;
		// `makeList` protects them across its allocations.
		let parts = runtime.rationalParts(of: invocant)
		return runtime.makeList([parts.numerator, parts.denominator])
	}
}
