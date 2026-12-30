// Types made of a metaobject alone: `Metamodel::Primitives`.
//
// `create_type` makes a type whose metaobject is whatever object the
// program hands over, of any class. Such a type inherits from nothing and
// has no methods, so everything that is asked of it fails the ordinary
// way first, and the failure is what asks the metaobject:
//
// - a method the type does not have is looked for with `find_method` of
//   the metaobject, and what that gives is called with the invocant
//   (`methodOfPrimitive`, reached from where a missing method is answered
//   for and from the calls the runtime makes by itself);
// - a test of types the tables refuse asks `type_check` of the metaobject
//   of the type on the left, unless the type was configured to be
//   authoritative, and then `accepts_type` of the metaobject of the type
//   on the right, when that was configured to be asked
//   (`primitiveConforms`, reached from `roleConforms`).
//
// What `configure_type_checking` lists as the types the new type passes
// for lies where the roles of a class lie, behind the linearization: the
// test of types every assignment and call makes finds it there, and no
// method is looked for in it. `Mu` is there from the start.
//
// A type of any other kind pays nothing: its lookups and tests succeed,
// or fail into the slow ways that were there before.

/// What a class record keeps about a type `create_type` made.
enum PrimitiveMark {
	// The type was made by `create_type`.
	static let made: UInt16 = 1
	// The types listed are all the type passes for: `type_check` is not
	// asked.
	static let authoritative: UInt16 = 1 << 1
	// A test against the type the tables refuse asks `accepts_type`.
	static let callsAccepts: UInt16 = 1 << 2
	// An object may be given this type in the place of its own.
	static let mixin: UInt16 = 1 << 3
	// The number of the representation, in `representationNames`.
	static let representationShift: UInt16 = 8

	// The names of representations a type can be made with; all of them
	// give the same row of slots, and only the first has instances.
	static let representationNames = [
		"P6opaque", "Uninstantiable", "P6int", "P6num", "P6str", "P6bigint", "VMArray", "VMHash", "NativeRef",
		"CPointer", "CStruct", "CUnion", "CPPStruct", "CArray", "Decoder",
	]

	static func representation(of mark: UInt16) -> String {
		let number = Int(mark >> representationShift)
		return number < representationNames.count ? representationNames[number] : representationNames[0]
	}
}

extension TypeTable {
	// Whether a type was made by `create_type`.
	func hasPrimitiveMark(_ type: TypeID) -> Bool {
		guard let info = classInfo(type) else {
			return false
		}
		return info.pointee.primitive & PrimitiveMark.made != 0
	}

	// Makes the types a type made by `create_type` passes for the ones
	// listed and `Mu`, in the place of what it passed for. The type has
	// no parents, so its linearization is itself.
	func setTypeCheckCache(_ cache: [TypeID], of type: TypeID) {
		let entry = record(type)
		entry.pointee.conformCount = entry.pointee.mroCount
		appendConformance(.mu, to: type)
		for member in cache where member != type {
			appendConformance(member, to: type)
		}
	}
}

extension Runtime {
	// What the metaobject of a type made by `create_type` gives for a
	// method name: something to call with the invocant and the arguments,
	// or nil when it gives nothing defined. Fails as a call of a missing
	// method does when the metaobject has no `find_method`. The result is
	// not rooted.
	@inline(never)
	mutating func methodOfPrimitive(_ name: Symbol, in type: TypeID) throws(Raise) -> Value? {
		let how = types.metaObject(of: type)
		guard !how.isNull else {
			return nil
		}
		if symbols.name(of: name) == "REPR" {
			// The representation is what the type was made with, which
			// the runtime knows: the metaobject is not asked. The method
			// is the one every other type inherits, kept by the runtime.
			let inherited = types.findMethod(name, in: .mu)
			if inherited.kind == .native {
				return callableValue(of: inherited.native, named: "REPR", ofMethod: true)
			}
		}
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.keep(heap.makeStr(symbols.name(of: name)))
		let given = try callMethod(symbols.intern("find_method"), on: .object(how), [.object(types.typeObject(of: type)), text])
		let found = heap.decont(given)
		guard found.holdsReference, heap.isDefined(found) else {
			return nil
		}
		return found
	}

	// A call of a method the invocant does not have, made by the runtime
	// itself: the metaobject of a type made by `create_type` is asked for
	// the method, and every other invocant has none. `receiver` holds no
	// container.
	@inline(never)
	mutating func callMissingMethod(
		_ name: Symbol, on receiver: Value, _ positional: [Value], named: [(name: String, value: Value)]
	) throws(Raise) -> Value {
		let type = heap.typeID(of: receiver)
		guard type != .null, types.hasPrimitiveMark(type) else {
			throw methodNotFound(name, receiver)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(receiver)
		for argument in positional {
			heap.protect(argument)
		}
		for argument in named {
			heap.protect(argument.value)
		}
		guard let answer = try methodOfPrimitive(name, in: type) else {
			throw methodNotFound(name, receiver)
		}
		return try call(heap.keep(answer), [receiver] + positional, named: named)
	}

	// Whether a type passes for another when one of the two was made by
	// `create_type` and the tables have said no. `value` is what the
	// question is about, in rooted memory, or absent; the type object of
	// `type` stands in for it then.
	@inline(never)
	mutating func primitiveConforms(_ type: TypeID, to wanted: TypeID, of value: Value) throws(Raise) -> Bool {
		if wanted == .mu || type == wanted {
			return true
		}
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let own = types.classInfo(type)?.pointee.primitive ?? 0
		if own != 0, own & PrimitiveMark.authoritative == 0 {
			let how = types.metaObject(of: type)
			let check = symbols.intern("type_check")
			if !how.isNull, findMethod(check, on: .object(how)).isPresent {
				let answer = heap.keep(
					try callMethod(check, on: .object(how), [.object(types.typeObject(of: type)), .object(types.typeObject(of: wanted))]))
				if try truth(of: answer) {
					return true
				}
			}
		}
		let other = types.classInfo(wanted)?.pointee.primitive ?? 0
		guard other & PrimitiveMark.callsAccepts != 0 else {
			return false
		}
		let how = types.metaObject(of: wanted)
		guard !how.isNull else {
			return false
		}
		let subject = value.isAbsent ? Value.object(types.typeObject(of: type)) : heap.decont(value)
		let answer = heap.keep(
			try callMethod(symbols.intern("accepts_type"), on: .object(how), [.object(types.typeObject(of: wanted)), subject]))
		return try truth(of: answer)
	}

	/// Installs the type `Metamodel::Primitives` and its methods. Called
	/// once, when the runtime is created, behind everything else: the
	/// numbers of the types and native functions before it stay as they
	/// are.
	mutating func installCorePrimitives() {
		guard let type = try? defineType(name: "Metamodel::Primitives", parents: [.any]) else {
			fatalError("RakuKit: the type Metamodel::Primitives cannot be defined")
		}
		addMethod("create_type", to: type, CorePrimitives.createType)
		addMethod("compose_type", to: type, CorePrimitives.composeType)
		addMethod("configure_type_checking", to: type, CorePrimitives.configureTypeChecking)
		addMethod("is_type", to: type, CorePrimitives.isType)
		addMethod("rebless", to: type, CorePrimitives.rebless)
		// Registered here and not with the other routines of traits, so
		// that those keep their numbers.
		registerRoutine(Runtime.typeTraitCheckRoutineName, CoreTraitSupport.typeTraitCheck)
		registerRoutine(Runtime.buildArgumentRoutineName, CoreMetaObjects.buildArgument)
		installCorePackageObjects()
		installPseudoPackages()
	}

	/// The name of the routine the code `Attribute.build` hands out calls
	/// first: one argument, the record of the arguments it was called
	/// with; the first of them, `Mu` when there is none. No program can
	/// write the name.
	static let buildArgumentRoutineName = "argument of a build"
}

enum CorePrimitives {
	// The type an operation is asked about and its record, when
	// `create_type` made it.
	static func primitive(_ runtime: inout Runtime, _ argument: Value) -> (type: TypeID, info: UnsafeMutablePointer<ClassRecord>)? {
		let value = runtime.heap.decont(argument)
		guard value.isObject, runtime.heap.header(of: value.ref).isTypeObject else {
			return nil
		}
		let type = runtime.heap.typeID(of: value)
		guard let info = runtime.types.classInfo(type), info.pointee.primitive & PrimitiveMark.made != 0 else {
			return nil
		}
		return (type: type, info: info)
	}

	// `create_type(how, repr = 'P6opaque', :mixin)`: a new type each
	// time, with `how` as its metaobject. The type keeps the metaobject
	// alive.
	static func createType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 || arguments.count == 3 else {
			throw runtime.fail(.wrongArgumentCount, "create_type takes 1 or 2 arguments, but got \(arguments.count - 1)")
		}
		let how = runtime.heap.decont(arguments[1])
		guard how.isObject else {
			throw runtime.raise(.adHoc, "create_type needs an object as the metaobject, not \(runtime.typeName(of: how))")
		}
		var representation = PrimitiveMark.representationNames[0]
		if arguments.count == 3 {
			representation = try runtime.stringify(runtime.heap.decont(arguments[2]))
		}
		guard let number = PrimitiveMark.representationNames.firstIndex(of: representation) else {
			throw runtime.raise(.adHoc, "Lookup by name of unknown REPR: \(representation)")
		}
		var mark = PrimitiveMark.made | UInt16(number) << PrimitiveMark.representationShift
		for argument in CoreMethodForms.namedArguments(&runtime, arguments) where argument.name == "mixin" {
			if try runtime.truth(of: runtime.heap.decont(argument.value)) {
				mark |= PrimitiveMark.mixin
			}
		}
		// The metaobject lies in the arguments of the call.
		let type = try runtime.defineUnnamedType(name: "<anon|\(runtime.types.count + 1)>", parents: [])
		// Nothing can be made of the type until `compose_type`.
		runtime.types.makeClass(type, firstSlot: 0, isInstantiable: false, form: .slots, formBase: .null)
		runtime.types.classInfo(type)?.pointee.primitive = mark
		runtime.types.setTypeCheckCache([], of: type)
		runtime.types.setMetaObject(how.ref, of: type)
		runtime.types.classesChanged()
		return .object(runtime.types.typeObject(of: type))
	}

	// `compose_type(type, { attribute => [] })`: the type can have
	// instances from now on, when its representation has any. Returns
	// the type.
	static func composeType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "compose_type", &runtime)
		guard let subject = primitive(&runtime, arguments[1]), !subject.info.pointee.isComposed else {
			throw runtime.raise(.adHoc, "Type \(runtime.typeName(of: runtime.heap.decont(arguments[1]))) is already composed")
		}
		let configuration = runtime.heap.decont(arguments[2])
		var attributes = Value.absent
		if configuration.isObject, runtime.heap.isHash(configuration) {
			var entry = 0
			let count = runtime.heap.hashEntryCount(configuration.ref)
			while entry < count {
				let key = runtime.heap.hashEntryKey(configuration.ref, entry)
				if runtime.heap.isStr(key), runtime.heap.string(of: key) == "attribute" {
					attributes = runtime.heap.decont(runtime.heap.hashEntrySlot(configuration.ref, entry))
				}
				entry += 1
			}
		}
		guard attributes.isObject, runtime.heap.isList(attributes) else {
			throw runtime.raise(.adHoc, "compose_type needs a hash with the attributes of the type under 'attribute'")
		}
		try runtime.forceWhole(attributes, "compose_type")
		guard runtime.heap.listCount(attributes.ref) == 0 else {
			throw runtime.raise(.notYetImplemented, "Attributes of a type made by create_type not yet implemented. Sorry.")
		}
		subject.info.pointee.isComposed = true
		subject.info.pointee.isInstantiable = subject.info.pointee.primitive >> PrimitiveMark.representationShift == 0
		runtime.types.classesChanged()
		return arguments[1]
	}

	// `configure_type_checking(type, cache, :authoritative = True,
	// :call_accepts = False)`: what the type passes for without a
	// question, and which questions are asked for the rest. Returns the
	// type.
	static func configureTypeChecking(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "configure_type_checking", &runtime)
		guard let subject = primitive(&runtime, arguments[1]) else {
			throw runtime.raise(
				.notYetImplemented,
				"configure_type_checking of \(runtime.typeName(of: runtime.heap.decont(arguments[1]))), a type create_type did not make, not yet implemented. Sorry."
			)
		}
		let list = runtime.heap.decont(arguments[2])
		guard list.isObject, runtime.heap.isList(list) else {
			throw runtime.raise(.adHoc, "configure_type_checking needs a list of types, not \(runtime.typeName(of: list))")
		}
		try runtime.forceWhole(list, "configure_type_checking")
		var cache: [TypeID] = []
		var index = 0
		let count = runtime.heap.listCount(list.ref)
		while index < count {
			let member = runtime.listValue(list.ref, index)
			index += 1
			guard member.isObject, runtime.heap.header(of: member.ref).isTypeObject else {
				throw runtime.raise(.adHoc, "configure_type_checking needs a list of types, and \(runtime.typeName(of: member)) is none")
			}
			cache.append(runtime.heap.typeID(of: member))
		}
		var mark = subject.info.pointee.primitive | PrimitiveMark.authoritative
		mark &= ~PrimitiveMark.callsAccepts
		for argument in CoreMethodForms.namedArguments(&runtime, arguments) {
			let isSet = try runtime.truth(of: runtime.heap.decont(argument.value))
			switch argument.name {
			case "authoritative":
				if !isSet {
					mark &= ~PrimitiveMark.authoritative
				}
			case "call_accepts":
				if isSet {
					mark |= PrimitiveMark.callsAccepts
				}
			default:
				break
			}
		}
		// The record may have moved while the arguments were asked for
		// their truth.
		runtime.types.classInfo(subject.type)?.pointee.primitive = mark
		runtime.types.setTypeCheckCache(cache, of: subject.type)
		runtime.types.classesChanged()
		return arguments[1]
	}

	// `is_type(value, type)`: what a smartmatch against the type gives,
	// as a `Bool`. A junction is one value here.
	static func isType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "is_type", &runtime)
		let value = runtime.heap.decont(arguments[1])
		let asked = runtime.heap.decont(arguments[2])
		let type = runtime.heap.typeID(of: value)
		let wanted = runtime.heap.typeID(of: asked)
		guard type != .null, wanted != .null else {
			return .bool(false)
		}
		if runtime.types.isSubset(wanted) || runtime.isCoercionType(wanted) {
			// A type that runs code to answer: its own method does.
			let answer = try runtime.callMethod(runtime.symbols.intern("ACCEPTS"), on: asked, [value])
			return .bool(try runtime.truth(of: answer))
		}
		if wanted == .mu || runtime.typeConforms(type, to: wanted) {
			return .bool(true)
		}
		// The arguments lie in registers of the caller.
		return .bool(try runtime.roleConforms(type, to: wanted, of: value))
	}

	// `rebless(object, type)`: the same object is of the type from now
	// on, which `create_type` made with `:mixin`. Returns the object.
	static func rebless(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "rebless", &runtime)
		let object = runtime.heap.decont(arguments[1])
		let target = runtime.heap.decont(arguments[2])
		let name = runtime.typeName(of: object)
		guard object.isObject else {
			throw runtime.raise(.notYetImplemented, "Changing the type of a value of \(name) not yet implemented. Sorry.")
		}
		if runtime.heap.header(of: object.ref).isTypeObject {
			throw runtime.raise(.adHoc, "Cannot change the type of a \(name) type object")
		}
		guard let made = primitive(&runtime, target), made.info.pointee.primitive & PrimitiveMark.mixin != 0 else {
			throw runtime.raise(.adHoc, "New type \(runtime.typeName(of: target)) for \(name) is not a mixin type")
		}
		// Only a row of slots can become an object of a type that holds
		// nothing: a value with a form of its own would lose it.
		let own = runtime.heap.typeID(of: object)
		guard let info = runtime.types.classInfo(own), info.pointee.form == .slots else {
			throw runtime.raise(.notYetImplemented, "Changing the type of a value of \(name) not yet implemented. Sorry.")
		}
		runtime.heap.headerPointer(Int(object.ref.index)).pointee.typeID = made.type
		return arguments[1]
	}
}
