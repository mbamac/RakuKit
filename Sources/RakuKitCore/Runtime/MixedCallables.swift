// Routines a role with a method `CALL-ME` was mixed into.
//
// An object that is no code is called through its `CALL-ME`, which is found
// when the call has failed (`Runtime.enterCallMe`). A routine is code, and a
// call of it does not fail; so the mixin puts a wrapper on the routine, and
// everything that calls the routine (its name, its value, a dispatcher that
// has chosen it, a method call that has found it) runs the wrapper, as it runs
// one of `.wrap`. The wrapper calls `CALL-ME` on the routine with the
// arguments of the call.

extension Runtime {
	/// Has the calls of a routine go to the method `CALL-ME` its type has
	/// got from a mixin. Nothing is done when the type has no such method
	/// written in the language, or had one before the mixin.
	///
	/// - Parameters:
	///   - routine: A closure or a dispatcher, in rooted memory, of the type
	///     of the mixin already.
	///   - old: The type the routine had before.
	/// - Throws: ``Raise`` when the routine cannot be wrapped.
	@inline(never)
	mutating func callThroughMixin(_ routine: Value, was old: TypeID) throws(Raise) {
		let name = classSupport.callMe
		guard name != .null, types.findMethod(name, in: heap.typeID(of: routine)).kind == .code,
			types.findMethod(name, in: old).kind != .code
		else {
			return
		}
		let builder = CoreMixedCallables.assembleWrapper(name)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(routine)
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			throw fail(.invalidOperand, "The code that calls `CALL-ME` of a routine cannot be assembled")
		}
		let wrapper = heap.keep(makeClosure(of: code, capturing: [routine]))
		_ = try wrap(routine, with: wrapper)
	}
}

enum CoreMixedCallables {
	// The wrapper: it takes whatever the routine is called with and calls
	// the method on the routine its closure holds.
	static func assembleWrapper(_ name: Symbol) -> CodeBuilder {
		var builder = CodeBuilder(name: "!call-me", parameterCount: 2)
		CoreFallbacks.declareAnyArguments(&builder)
		let routine = builder.captureFresh()
		let window = builder.newRegisters(3)
		builder.emitLoadInt(window, Int64(name.id))
		builder.emitLoadCapture(window.advanced(by: 1), routine)
		builder.emit(.move, window.advanced(by: 2), builder.parameter(1))
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		return builder
	}
}
