// `undefine`: takes the value out of a variable or an element, which goes
// back to its default; an array or a hash loses its elements.

import RakuKitCore

enum Undefining {
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine("undefine", undefine)
		runtime.declareSignature(of: "undefine", RoutineSignature("(Mu, *%)", required: 1, most: 1))
	}

	// It is an assignment: of `Nil` to a container, whatever it holds, and
	// of nothing at all to an array or a hash itself. So what cannot be
	// assigned to is refused the way an assignment refuses it.
	// The result is the argument as it came, which can be assigned to.
	static func undefine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "undefine", &runtime)
		let target = arguments[0]
		if runtime.heap.isHash(target) && !SubscriptMethods.isMutableHash(runtime, target) {
			throw runtime.fail(.readOnlyAssignment, "Cannot modify an immutable \(runtime.describeForMessage(target))")
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var replacement = runtime.nilValue
		if !target.isContainer && (runtime.heap.isArray(target) || SubscriptMethods.isMutableHash(runtime, target)) {
			replacement = runtime.heap.keep(runtime.makeEmptyList(type: .slip))
		}
		try runtime.assign(replacement, to: target)
		return target
	}
}
