// What a method called with `$.name` gives.
//
// `$.name` is `self.name` taken as one item. A container the method gives
// stays what it is, so an accessor declared `is rw` can be assigned to. A value
// that could be walked (a list, a hash, a sequence, a range) is put into a
// container, as `$( … )` does; any other value is its own item. That is an
// instruction (`ControlOpcode.selfItem`), not a function of this file: it has
// to be right for whoever is handed the item, a parameter of any kind or the
// code put in front of a routine, at a cost near that of the test alone.
//
// Where `$.name` is the target of an assignment, every value without a
// container gets one, which refuses the assignment. An array or a hash is
// left as it is: it takes the assignment as a whole.
//
// A name written with `$` that was bound to an array or a hash is no
// container either, and unlike a name without a sigil it does not hand an
// assignment on to what it stands for.

extension Runtime {
	/// The name of the native function that makes of what a method gave
	/// what `$.name` stands for as the target of an assignment. One
	/// argument. No program can write the name.
	public static let selfTargetRoutineName = "target of a self call"

	/// The name of the native function that assigns to a variable written
	/// with `$` that may stand for a value instead of a container. Two
	/// arguments: what the variable stands for and the value. Returns the
	/// target. No program can write the name.
	public static let assignScalarNameRoutineName = "assign to a scalar name"

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreSelfItems() {
		registerRoutine(Runtime.assignScalarNameRoutineName, CoreSelfItems.assignScalarName)
		registerRoutine(Runtime.selfTargetRoutineName, CoreSelfItems.target)
	}
}

enum CoreSelfItems {
	// See `Runtime.assignScalarNameRoutineName`. An array or a hash under
	// such a name is refused like any other value; everything else is what
	// the assignment to a name does.
	static func assignScalarName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.assignScalarNameRoutineName, &runtime)
		let target = arguments[0]
		if !target.isContainer && (runtime.heap.isList(target) || runtime.heap.isHash(target)) {
			throw runtime.raise(.adHoc, "Cannot assign to an immutable value")
		}
		return try CoreHashes.assignVariable(&runtime, arguments)
	}

	// See `Runtime.selfTargetRoutineName`.
	static func target(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let given = arguments[0]
		if given.isContainer || runtime.heap.isList(given) || runtime.heap.isHash(given) || runtime.heap.isJunction(given)
			|| runtime.isFailure(given) || runtime.storesItself(given)
		{
			return given
		}
		// The argument stays in its register, which roots it.
		return runtime.makeItem(given, holding: given)
	}
}
