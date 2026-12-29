// Parents a role names by a parameter: `role R[::T] is T`.
//
// The parents a role names by their own names are known where the role is
// declared, and whoever declares a class that does the role adds them to the
// parents of the class (`Runtime.addRoleParents`). A parent that is a
// parameter of the role is known only where the body of the role runs, for
// one class, with the arguments in place: the body starts by handing the
// class and the type over to the function of this file, which makes the type
// a parent of the class while the class is still unused.

extension Runtime {
	/// The name of the routine the body of a role calls for a parent the
	/// role names by one of its parameters. Two arguments: the class the
	/// role is being composed into, and the type the parameter stands
	/// for. No program can write the name.
	public static let adoptRoleParentRoutineName = "adopt role parent"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreRoleParents() {
		registerRoutine(Runtime.adoptRoleParentRoutineName, CoreRoleParents.adopt)
	}
}

enum CoreRoleParents {
	// See `Runtime.adoptRoleParentRoutineName`.
	static func adopt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "adopt-role-parent", &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "adopt-role-parent")
		let written = runtime.heap.decont(arguments[1])
		let parent = runtime.heap.typeID(of: written)
		guard written.isObject, runtime.heap.header(of: written.ref).isTypeObject, parent != .null,
			runtime.types.classInfo(parent) != nil || !runtime.types.isRole(parent) && !runtime.types.isSubset(parent)
		else {
			// Only a class can be inherited from: no role, no subset and
			// no value.
			throw runtime.raise(
				ExceptionName("X::Inheritance::Unsupported"),
				"\(runtime.typeName(of: written)) does not support inheritance, so \(runtime.types.name(of: type)) cannot inherit from it"
			)
		}
		try runtime.adoptParents([parent], into: type)
		return .absent
	}
}
