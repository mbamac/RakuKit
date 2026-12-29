// Where a method belongs: the class or the role a method given as a value was
// declared in, and the method a `multi` candidate is a candidate of. Both are
// asked by programs that look at their own classes; no call needs them.

extension Runtime {
	/// The type a method written in the language was declared in: the class,
	/// or the role that brought it to the class.
	///
	/// Neither the method nor its code says so, so every class is asked for
	/// what it declares under the name of the method.
	///
	/// - Parameter callable: A method, or the dispatcher of one; a container
	///   is replaced by its content.
	/// - Returns: The type; `nil` for a method no class has, and for one
	///   written in Swift.
	public mutating func declaringType(ofMethod callable: Value) -> TypeID? {
		let value = heap.decont(callable)
		guard value.isObject, heap.isClosure(value) || heap.isDispatcher(value) else {
			return nil
		}
		let name = methodName(of: value)
		guard !name.isEmpty, let symbol = symbols.lookup(name) else {
			return nil
		}
		var raw: UInt32 = 1
		let last = UInt32(types.count)
		while raw <= last {
			let type = TypeID(raw: raw)
			raw += 1
			let own = types.ownMethod(symbol, of: type)
			var declares = own.kind == .code && own.code == value.ref
			if let info = types.classInfo(type) {
				if let submethod = info.pointee.submethods[symbol], submethod.kind == .code, submethod.code == value.ref {
					declares = true
				}
				if declares, let brought = info.pointee.roleMethods.first(where: { $0.name == symbol && $0.code == value.ref }) {
					return brought.role
				}
			}
			if declares {
				return type
			}
		}
		// A candidate stands in no table of its own.
		return dispatcher(ofMethodCandidate: value) == nil ? nil : invocantType(ofMethod: value)
	}

	/// Whether a role brought a class the method it has under a name. For
	/// who knows the class already: ``declaringType(ofMethod:)`` asks every
	/// type there is.
	///
	/// Mutating only so that the call does not copy the runtime.
	///
	/// - Parameters:
	///   - code: The method, as the class holds it.
	///   - name: The name it is held under.
	///   - type: The class.
	public mutating func isBroughtByRole(_ code: ObjRef, named name: Symbol, to type: TypeID) -> Bool {
		guard let info = types.classInfo(type) else {
			return false
		}
		return info.pointee.roleMethods.contains { $0.name == name && $0.code == code }
	}

	/// The name a regex is a method under (`token TOP` in a grammar).
	///
	/// The code of a regex is built without the name of the method, so
	/// the types are asked which of them holds the regex, and under what
	/// name. Only for a value a program looks at; no call needs it.
	///
	/// - Parameter callable: Any value without a container.
	/// - Returns: The name; `nil` for anything that is no regex, and for
	///   a regex no type has as a method.
	public func ruleName(of callable: Value) -> String? {
		guard callable.isObject, heap.isClosure(callable) || heap.isCode(callable),
			heap.closureType(of: heap.code(of: callable.ref)) == .regex
		else {
			return nil
		}
		// The types of the core declare no regex.
		var raw = TypeID.submethod.raw + 1
		let last = UInt32(types.count)
		while raw <= last {
			let type = TypeID(raw: raw)
			raw += 1
			for name in types.ownMethodNames(of: type) {
				let own = types.ownMethod(name, of: type)
				if own.kind == .code && own.code == callable.ref {
					return symbols.name(of: name)
				}
			}
		}
		return nil
	}

	/// The method a `multi` candidate declared in a class belongs to.
	///
	/// - Parameter candidate: A closure; a container is replaced by its
	///   content.
	/// - Returns: The dispatcher the class has under the name, which keeps
	///   the candidate; `nil` for anything that is no such candidate.
	public mutating func dispatcher(ofMethodCandidate candidate: Value) -> Value? {
		let value = heap.decont(candidate)
		guard value.isObject, heap.isClosure(value), let type = invocantType(ofMethod: value) else {
			return nil
		}
		let name = methodName(of: value)
		guard let symbol = symbols.lookup(name) else {
			return nil
		}
		var entry = types.ownMethod(symbol, of: type)
		if let submethod = types.classInfo(type)?.pointee.submethods[symbol] {
			entry = submethod
		}
		guard entry.kind == .code, heap.isDispatcher(.object(entry.code)) else {
			return nil
		}
		let list = heap.field(entry.code, DispatcherLayout.candidates).ref
		var index = 0
		while index < heap.listCount(list) {
			if heap.listSlot(list, Int64(index)) == value {
				return .object(entry.code)
			}
			index += 1
		}
		return nil
	}

	// The class a role gave this very method to; null when no role brought
	// it. The code of a role's method is shared by every class that does
	// the role and says `Mu` for the invocant: the signature of the method
	// as a class has it names the class. Asked when a signature is
	// written out, never by a call.
	func classGiven(roleMethod method: ObjRef) -> TypeID {
		var raw: UInt32 = 1
		let last = UInt32(types.count)
		while raw <= last {
			let type = TypeID(raw: raw)
			raw += 1
			guard let info = types.classInfo(type), !info.pointee.roleMethods.isEmpty else {
				continue
			}
			for entry in info.pointee.roleMethods where entry.code == method {
				return type
			}
		}
		return .null
	}

	// The type the invocant of a method is declared with; nil for code
	// without an invocant.
	private mutating func invocantType(ofMethod value: Value) -> TypeID? {
		guard let first = heap.parameters(of: heap.codeObject(of: value.ref)).first, first.isInvocant else {
			return nil
		}
		return first.type
	}
}
