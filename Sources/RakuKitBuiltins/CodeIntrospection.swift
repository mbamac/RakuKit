// `Code.name` and `Mu.can`: what a program asks about the methods it finds.

import RakuKitCore

/// Installs `.name` of code and `.can` of any value into a runtime. Called
/// from `installBuiltins(into:)`.
func installCodeIntrospectionBuiltins(into runtime: inout Runtime) {
	CodeIntrospection.install(into: &runtime)
}

enum CodeIntrospection {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("name", to: .code, codeName)
		runtime.addMethod("can", to: .mu, muCan)
	}

	// The name a routine, a method or a block was declared under; empty for
	// code that has none.
	static func codeName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "name", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isDispatcher(invocant) {
			return runtime.heap.field(invocant.ref, DispatcherLayout.name)
		}
		guard runtime.heap.isClosure(invocant) || runtime.heap.isCode(invocant) else {
			throw runtime.fail(.invalidOperand, "name needs code, not \(runtime.typeName(of: invocant))")
		}
		let code = runtime.heap.code(of: invocant.ref)
		return runtime.heap.makeStr(runtime.heap.name(ofCode: code))
	}

	// `$object.can('name')`, the same list `.^can` gives: the methods a call
	// under the name could reach, the one it would run first. A method
	// written in Swift is no value a program can hold, so when such methods
	// are all there is the answer is `True`.
	static func muCan(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "can", &runtime)
		let text = try runtime.stringify(arguments[1])
		guard let name = runtime.symbols.lookup(text) else {
			return runtime.makeList([])
		}
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		var methods: [Value] = []
		var native = false
		for entry in runtime.methodsAnswering(name, in: type) {
			if entry.kind == .code {
				methods.append(.object(entry.code))
			} else {
				native = true
			}
		}
		if methods.isEmpty && native {
			return .bool(true)
		}
		return runtime.makeList(methods)
	}
}
