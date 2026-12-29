// What a mixin constructs besides the attributes of its roles.
//
// A fresh mixin runs the steps of its own class (`CoreRoles.mixinStep`).
// Two things are added here. A class a role names as a parent
// (`role R is P`) stands behind the type of the object among the classes of
// the mixin and is new to the object, so its steps run as well. And an
// attribute a role requires is asked about once the value written behind
// the role (`but R(7)`) is in place, which is after the steps.

extension Runtime {
	/// The name of the routine that asks, of an object roles were just
	/// mixed into, whether every attribute the roles require has a value.
	/// One argument, the object, which it returns. No program can write
	/// the name.
	public static let requireMixinAttributesRoutineName = "require mixin attributes"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreMixinConstruction() {
		registerRoutine(Runtime.requireMixinAttributesRoutineName, CoreMixinConstruction.requireAttributes)
	}

	// Tells whether a class is one the roles of a mixin brought: it is
	// among the classes of the mixin and is none of the type the roles
	// were mixed into. Declared as changing the runtime, which it does
	// not, so that no copy of the runtime is made for the call.
	mutating func isBroughtToMixin(_ member: TypeID, _ mixin: TypeID) -> Bool {
		guard member != mixin, let info = types.classInfo(mixin), info.pointee.mixinBase != .null else {
			return false
		}
		return !types.isSubtype(info.pointee.mixinBase, of: member)
	}

	// Fails when an attribute the roles of a fresh mixin require, or a
	// class they brought requires, has no value. The object is rooted by
	// the caller.
	mutating func requireMixinAttributes(of object: Value) throws(Raise) {
		let subject = heap.decont(object)
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject else {
			return
		}
		let type = heap.typeID(of: subject)
		guard let info = types.classInfo(type), info.pointee.mixinBase != .null else {
			return
		}
		let count = constructionStepCount(of: type)
		var number = 0
		while number < count {
			if let step = constructionStep(of: subject, .int(Int64(number))), step.kind == .require,
				step.type == type || isBroughtToMixin(step.type, type)
			{
				if try !isAttributeSet(of: subject, declaredBy: step.type, index: step.attribute) {
					throw attributeRequired(step.attribute, of: step.type)
				}
			}
			number += 1
		}
	}
}

enum CoreMixinConstruction {
	// See `Runtime.requireMixinAttributesRoutineName`.
	static func requireAttributes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "require-mixin-attributes", &runtime)
		try runtime.requireMixinAttributes(of: arguments[0])
		return arguments[0]
	}
}
