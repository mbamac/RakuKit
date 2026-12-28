// `multi submethod` and `proto submethod`.
//
// A submethod answers for its own class alone, and so does a submethod with
// candidates: its dispatcher is the entry of the class's table of
// submethods, made for the class and started empty. Nothing a parent has
// under the name joins it, neither methods nor submethods, and a class
// derived from this one does not see it. A call finds the dispatcher the way
// it finds any submethod and enters it the long way, like the dispatcher of
// a `multi method`.

extension TypeID {
	/// `Submethod`: the closure type of submethods. A routine beside
	/// `Method`, not below it: neither passes for the other.
	@inlinable @inline(__always)
	public static var submethod: TypeID { TypeID(raw: 37) }
}

extension TypeTable {
	/// Tells whether a closure type is that of code called on an
	/// invocant: `Method`, `Submethod`, or a type derived from either.
	///
	/// Nearly every question is about one of four types of the core,
	/// which are answered without a walk of the linearization: the binder
	/// asks this for every call that has a record.
	@inline(__always)
	func isMethodType(_ type: TypeID) -> Bool {
		let raw = type.raw
		if raw == TypeID.sub.raw || raw == TypeID.block.raw || raw == 0 {
			return false
		}
		if raw == TypeID.method.raw || raw == TypeID.submethod.raw {
			return true
		}
		return isSubtype(type, of: .method) || isSubtype(type, of: .submethod)
	}
}

extension Runtime {
	/// The name of the native function that adds a `multi` candidate to a
	/// submethod of a class. Three arguments: the class, the name, the
	/// candidate. Returns the dispatcher. No program can write the name.
	public static let addMultiSubmethodRoutineName = "add multi submethod"

	/// The name of the native function that answers with the dispatcher a
	/// class has as the submethod of a name, made when there is none: what
	/// a `proto submethod` is the `proto` of. Two arguments: the class and
	/// the name. No program can write the name.
	public static let submethodDispatcherRoutineName = "submethod dispatcher"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreSubmethods() {
		registerRoutine(Runtime.addMultiSubmethodRoutineName, CoreSubmethods.addCandidate)
		registerRoutine(Runtime.submethodDispatcherRoutineName, CoreSubmethods.dispatcher)
	}

	/// The dispatcher a class has as the submethod of a name. When the
	/// class has none, one without candidates is made and becomes the
	/// submethod of that name.
	///
	/// - Parameters:
	///   - name: The name of the submethod.
	///   - type: A class.
	/// - Returns: The dispatcher; the class keeps it alive.
	/// - Throws: ``Raise`` when `type` is not a class, and of class
	///   `X::Method::Duplicate` when the class has a submethod of the name
	///   that is no dispatcher, or a method of the name.
	public mutating func submethodDispatcher(named name: String, in type: TypeID) throws(Raise) -> Value {
		guard types.isClass(type) else {
			throw fail(.invalidOperand, "The submethod '\(name)' has to be added to a class")
		}
		let symbol = symbols.intern(name)
		if let info = types.classInfo(type), let existing = info.pointee.submethods[symbol] {
			if existing.kind == .code && heap.isDispatcher(.object(existing.code)) {
				return .object(existing.code)
			}
			throw duplicateMember(name, kind: "submethod", in: type)
		}
		if types.ownMethod(symbol, of: type).isPresent {
			// Methods and submethods of a class share their names.
			throw duplicateMember(name, kind: "submethod", in: type)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let dispatcher = heap.keep(makeDispatcher(name: name, type: .submethod))
		types.addSubmethod(.codeObject(dispatcher.ref), named: symbol, to: type)
		noteLateMember(.submethod, name: symbol, in: type)
		return dispatcher
	}

	/// Adds a `multi` candidate to a submethod of a class.
	///
	/// - Parameters:
	///   - name: The name of the submethod.
	///   - type: The class.
	///   - candidate: A closure or a code object whose first parameter is
	///     the invocant.
	/// - Returns: The dispatcher that is the submethod of that name.
	/// - Throws: ``Raise`` as ``submethodDispatcher(named:in:)``, and when
	///   `candidate` is not code.
	@discardableResult
	public mutating func addMultiSubmethod(_ name: String, to type: TypeID, _ candidate: Value) throws(Raise) -> Value {
		let dispatcher = try submethodDispatcher(named: name, in: type)
		// The class keeps the dispatcher alive.
		let code = heap.decont(candidate)
		if heap.isInvocable(code), standsAside(code.ref, named: name, in: type, dispatcher) {
			return dispatcher
		}
		try addCandidate(candidate, to: dispatcher)
		if code.isObject {
			noteRoleMethod(code.ref, named: name, in: type)
		}
		types.classInfo(type)?.pointee.candidatesChanged = true
		return dispatcher
	}

	// Settles a candidate that has the very signature of one the
	// submethod has already, before it is added. Returns true when the
	// candidate does not join the dispatcher.
	//
	// What the class declares itself hides what a role brought, and what
	// a role declares hides what the roles it does brought, in whichever
	// order they arrive. Two roles that know nothing of each other tie.
	// For `BUILD` and `TWEAK` that is no conflict: the first one stays the
	// candidate, the later ones are remembered beside it, and the plan of
	// construction calls them all. Under any other name both stay, and a
	// call that reaches them is ambiguous.
	@inline(never)
	mutating func standsAside(_ code: ObjRef, named name: String, in type: TypeID, _ dispatcher: Value) -> Bool {
		guard let info = types.classInfo(type) else {
			return false
		}
		let symbol = symbols.intern(name)
		let role = info.pointee.memberRole
		let added = heap.parameters(of: heap.codeObject(of: code))
		let list = heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
		let count = heap.listCount(list)
		var hidden: [Int] = []
		var index = 0
		while index < count {
			let other = heap.listSlot(list, Int64(index))
			index += 1
			guard other.isObject, Runtime.haveSameSignature(added, heap.parameters(of: heap.codeObject(of: other.ref)), ignoringInvocant: true) else {
				continue
			}
			var source = TypeID.null
			for entry in info.pointee.roleMethods where entry.name == symbol && entry.code == other.ref {
				source = entry.role
			}
			if role == .null {
				if source != .null {
					hidden.append(index - 1)
				}
				continue
			}
			if source == .null || (source != role && types.isSubtype(source, of: role)) {
				// The class's own, or that of a role built on this one.
				return true
			}
			if source == role {
				continue
			}
			if types.isSubtype(role, of: source) {
				hidden.append(index - 1)
				continue
			}
			if symbol == classSupport.build || symbol == classSupport.tweak {
				info.pointee.tiedConstructors.append((name: symbol, first: other.ref, code: code))
				// A call that names the role still finds it.
				noteRoleMethod(code, named: name, in: type)
				// No count of changes reaches this number: the plan is
				// computed anew.
				info.pointee.planMethodEpoch = .max
				return true
			}
		}
		if !hidden.isEmpty {
			dropCandidates(hidden, of: dispatcher.ref, in: info)
		}
		return false
	}

	// Takes candidates out of the dispatcher of a submethod, and with them
	// what was to be called behind them. `dispatcher` lies in rooted
	// memory.
	mutating func dropCandidates(_ hidden: [Int], of dispatcher: ObjRef, in info: UnsafeMutablePointer<ClassRecord>) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let old = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let count = heap.listCount(old)
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: count))
		var index = 0
		while index < count {
			let candidate = heap.listSlot(old, Int64(index))
			if hidden.contains(index) {
				if candidate.isObject {
					info.pointee.tiedConstructors.removeAll { $0.first == candidate.ref }
				}
			} else {
				listPush(fresh, candidate)
			}
			index += 1
		}
		heap.setField(dispatcher, DispatcherLayout.candidates, fresh)
		// Both tables describe the old set.
		heap.setField(dispatcher, DispatcherLayout.order, .absent)
		heap.setField(dispatcher, DispatcherLayout.cache, .absent)
		info.pointee.planMethodEpoch = .max
	}

	// Tells whether the candidate a step of construction holds is to be
	// called: the dispatcher of the `BUILD` or `TWEAK` it belongs to chooses,
	// for these arguments, the candidate it ties with. `initializers` is
	// the hash of the named arguments, or absent for none.
	@inline(never)
	mutating func tiedConstructorRuns(_ step: ConstructionStep, on object: Value, named initializers: Value) throws(Raise) -> Bool {
		guard let info = types.classInfo(step.type), step.attribute >= 0, step.attribute < info.pointee.tiedConstructors.count else {
			return false
		}
		let tied = info.pointee.tiedConstructors[step.attribute]
		guard let entry = info.pointee.submethods[tied.name], entry.kind == .code, heap.isDispatcher(.object(entry.code)) else {
			return false
		}
		// The hash stays in the register of the constructor, and its
		// values with it.
		var named: [(name: String, value: Value)] = []
		let hash = heap.decont(initializers)
		if heap.isHash(hash) {
			var number = 0
			while number < heap.hashEntryCount(hash.ref) {
				let key = heap.hashEntryKey(hash.ref, number)
				if heap.isStr(key) {
					named.append((name: heap.string(of: key), value: heap.decont(heap.hashEntrySlot(hash.ref, number))))
				}
				number += 1
			}
		}
		let accepting = try acceptingCandidates(of: .object(entry.code), [object], named: named)
		guard let chosen = accepting.first, chosen.isObject else {
			return false
		}
		return chosen.ref == tied.first
	}

	// The failure of a second member of a class under one name.
	mutating func duplicateMember(_ name: String, kind: String, in type: TypeID) -> Raise {
		let package = types.name(of: type)
		return raise(
			ExceptionName("X::Method::Duplicate"),
			"Package '\(package)' already has a \(kind) '\(name)' (did you mean to declare a multi method?)",
			fields: [
				FaultField("method-type", .string(kind)),
				FaultField("method", .string(name)),
				FaultField("typename", .string(package)),
			]
		)
	}
}

enum CoreSubmethods {
	// See `Runtime.addMultiSubmethodRoutineName`.
	static func addCandidate(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-multi-submethod", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "add-multi-submethod")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "add-multi-submethod")
		return try runtime.addMultiSubmethod(name, to: type, arguments[2])
	}

	// See `Runtime.submethodDispatcherRoutineName`.
	static func dispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "submethod-dispatcher", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "submethod-dispatcher")
		let name = try CoreClasses.nameArgument(&runtime, arguments[1], "submethod-dispatcher")
		return try runtime.submethodDispatcher(named: name, in: type)
	}
}
