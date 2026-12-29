// An exception thrown by the statements in the body of a role.
//
// The body of a role runs when the role is put to use: for a class that
// does it, for the class that stands in for it, for the type of a mixin.
// What the statements of the body throw then says nothing to whoever
// wrote the class, so it is wrapped: the exception that goes on names the
// role and holds the one that was thrown. The compiled body catches what
// its statements throw and hands it to the function of this file. What
// the runtime refuses while it composes the role (a conflict, a missing
// method) is thrown outside those statements and goes on as it is.

extension ExceptionName {
	/// `X::Role::Instantiation`.
	public static let roleInstantiation = ExceptionName("X::Role::Instantiation")
}

extension Runtime {
	/// The name of the routine the body of a role calls with what its
	/// statements threw. Two arguments: the type object of the role and
	/// the container that holds the exception. It always throws. No
	/// program can write the name.
	public static let roleBodyFailedRoutineName = "role body failed"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreRoleInstantiation() {
		registerRoutine(Runtime.roleBodyFailedRoutineName, CoreRoleInstantiation.failed)
	}
}

enum CoreRoleInstantiation {
	// See `Runtime.roleBodyFailedRoutineName`.
	static func failed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "role-body-failed", &runtime)
		let role = runtime.heap.decont(arguments[0])
		// The container is a register of the body: it keeps the exception
		// alive.
		let caught = runtime.heap.decont(arguments[1])
		let wrapper = ExceptionName.roleInstantiation
		guard runtime.isException(caught), runtime.typeName(of: caught) != wrapper.name else {
			// The body of a role this one does has failed and said so:
			// one wrapper is enough.
			throw runtime.raiseObject(caught, keepingOrigin: true, asControl: false)
		}
		var details = runtime.exceptionMessage(of: caught)
		do {
			// What the exception shows of itself, with where it was
			// thrown.
			let shown = try runtime.callMethod(runtime.symbols.intern("gist"), on: caught)
			details = try runtime.stringify(shown)
		} catch {
			runtime.clearPendingFailure()
		}
		var indented = ""
		for line in details.split(separator: "\n", omittingEmptySubsequences: false) {
			if !indented.isEmpty {
				indented += "\n"
			}
			if !line.isEmpty {
				indented += "    "
			}
			indented += line
		}
		let message = "Could not instantiate role '\(runtime.typeName(of: role))' because it died with "
			+ "\(runtime.typeName(of: caught)); exception details:\n\n\(indented)"
		let made = runtime.makeException(wrapper, message: message, fields: [(name: "role", value: role), (name: "exception", value: caught)])
		throw runtime.raise(exception: made)
	}
}
