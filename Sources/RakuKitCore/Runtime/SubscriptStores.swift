// Stores through a subscript of an object whose class answers the subscript
// itself: `$o[0] = 5`, `$o<a b> = 5, 6`, `$o[0] := $x`.
//
// Reading such an element calls `AT-POS` or `AT-KEY`, and a store into what
// the method gave is no business of the class. An assignment written
// straight to the subscript is different: a class with `ASSIGN-POS` or
// `ASSIGN-KEY` is given the value and is not asked for the element first.
// Only the compiler knows that an element is read for such an assignment,
// and it says so where it reads the element: with a mark in the `atPos`
// instruction (`Instruction.storeMark`), and for `{ }` by calling the
// routine named here in the place of `at-key`. Arrays and hashes never look
// at either. A binding has natives of its own, which ask here first.

extension Runtime {
	/// The name of the routine that gives the element of `target{key}` as
	/// the target of an assignment written straight to the subscript. Two
	/// arguments, as they are: what is subscripted and the key. It gives
	/// what the routine of `{ }` gives, except that an object whose class
	/// has a method `ASSIGN-KEY` is not asked for the element: the result
	/// is then a container that hands the value assigned to it to that
	/// method. No program can write the name.
	public static let keyElementForStoreRoutineName = "element under a key to store into"

	/// The name of the routine that gives `target[index]` as the target of
	/// an assignment written straight to the subscript, for an index that
	/// may turn out to be a list of indices and so has no instruction of
	/// its own. Two arguments, as they are. It gives what the routine of
	/// `[ ]` gives without adverbs, except that for one index an object
	/// whose class has a method `ASSIGN-POS` is not asked for the element.
	/// No program can write the name.
	public static let positionElementForStoreRoutineName = "element at an index to store into"

	/// Installs the routines of this file. Called once, when the runtime
	/// is created, behind everything else, so that the numbers of the
	/// native functions before them stay as they are.
	mutating func installCoreSubscriptStores() {
		registerRoutine(Runtime.keyElementForStoreRoutineName, CoreHashes.atKeyForStore)
		registerRoutine(Runtime.positionElementForStoreRoutineName, CoreSubscriptStores.positionElement)
	}

	// Tells whether a native function is one of the routines that give
	// the elements of a subscript beside `at-key`: the routine of `[ ]`
	// and the two variants for a subscript that is assigned to. Called
	// over the values of a junction of indices or keys, such a routine
	// gives the junction of the elements as the containers they are, so
	// that an assignment to it reaches every one of them. Asked only when
	// a call is made over a junction.
	func givesElements(_ native: NativeID) -> Bool {
		for name in [
			Runtime.keyElementForStoreRoutineName, Runtime.positionElementForStoreRoutineName, Runtime.positionalSubscriptRoutineName,
		] {
			if let routine = findRoutine(name), routine.raw == native.raw {
				return true
			}
		}
		return false
	}

	// `target[index] := value` and `target{key} := value` for an object
	// whose class has a method `BIND-POS` or `BIND-KEY`: the method is
	// given the index or key and the value as it is. `arguments` are those
	// of the native of the binding. False when the class has no such
	// method, and for arrays and hashes, which are never asked.
	@inline(never)
	mutating func bindThroughMethod(_ arguments: Arguments, positional: Bool) throws(Raise) -> Bool {
		let receiver = heap.decont(arguments[0])
		guard receiver.isObject, !heap.isList(receiver), !heap.isHash(receiver) else {
			return false
		}
		let binder = symbols.intern(positional ? "BIND-POS" : "BIND-KEY")
		guard hasSubscriptMethod(binder, receiver) else {
			return false
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let place = heap.keep(try subscriptArgument(arguments[1], of: receiver, positional: positional))
		_ = try callMethod(binder, on: receiver, [place, arguments[2]])
		return true
	}
}

enum CoreSubscriptStores {
	// See `Runtime.positionElementForStoreRoutineName`.
	static func positionElement(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.positionElementForStoreRoutineName, &runtime)
		return try runtime.elements(of: arguments[0], at: arguments[1], positional: true, forStore: true)
	}
}
