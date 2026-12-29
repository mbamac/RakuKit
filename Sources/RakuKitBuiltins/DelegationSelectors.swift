// `handles` with a value that is no name: which methods an attribute declared
// so answers for.

import RakuKitCore

enum DelegationSelectors {
	// Installed after everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		let accepts = runtime.symbols.intern("ACCEPTS")
		runtime.registerRoutine(Runtime.delegationSelectorRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(3, arguments, Runtime.delegationSelectorRoutineName, &runtime)
			let name = try runtime.stringify(arguments[1])
			return .bool(try selects(&runtime, runtime.heap.decont(arguments[0]), name, arguments, accepts))
		}
		runtime.registerRoutine(Runtime.delegateNamesRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Support.expect(2, arguments, Runtime.delegateNamesRoutineName, &runtime)
			return try runtime.delegateNames(in: arguments[1], toAttribute: arguments[0])
		}
	}

	// See `Runtime.delegationSelectorRoutineName`. A type object takes the
	// methods the type has, those of its parents and roles included; a role
	// arrives here as the class that stands in for it. A hash takes its
	// keys, a list what one of its values takes, `*` what the value of the
	// attribute has. Any other value takes the names it accepts: a regex
	// those it matches, a block those it is true for. `selector` is reached
	// from the arguments, whose second and third are the name and whether
	// the value has a method of it.
	static func selects(
		_ runtime: inout Runtime, _ selector: Value, _ name: String, _ arguments: Arguments, _ accepts: Symbol
	) throws(Raise) -> Bool {
		if Support.isTypeObject(runtime, selector) {
			guard let method = runtime.symbols.lookup(name) else {
				return false
			}
			// A subset has the methods of the type it refines.
			let type = runtime.heap.typeID(of: selector)
			let nominal = runtime.bindingType(of: type) ?? type
			return runtime.types.findMethod(method, in: nominal).isPresent
		}
		if runtime.heap.isHash(selector) {
			return !runtime.hashFind(selector.ref, name).isAbsent
		}
		if runtime.heap.isList(selector) {
			try runtime.requireNativeStack()
			var index = 0
			while index < runtime.heap.listCount(selector.ref) {
				let value = runtime.heap.decont(runtime.listValue(selector.ref, index))
				if try selects(&runtime, value, name, arguments, accepts) {
					return true
				}
				index += 1
			}
			return false
		}
		if selector.isObject, runtime.heap.typeID(of: selector) == .whatever {
			return try runtime.truth(of: arguments[2])
		}
		let answer = try runtime.callMethod(accepts, on: selector, [runtime.heap.decont(arguments[1])])
		return try runtime.truth(of: answer)
	}
}
