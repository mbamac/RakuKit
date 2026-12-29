// Types a program builds while it runs, and classes built by a metaclass
// of the program.
//
// `Metamodel::ClassHOW.new_type` makes a class that no name finds, with a
// metaobject of the class it was called on; `add_method`, `add_attribute`,
// `add_parent`, `add_role` and `compose` then give it what a declaration
// gives a class. The type is a class like any other from the first moment:
// it has its default parent (`Any`, or `Grammar` for a grammar) until one
// is added, and each step works at once, so `compose` has little left to
// do. The type table keeps the type, its metaobject and everything added
// to it alive, whoever else holds them.
//
// A metaclass of the program is a class derived from `Metamodel::ClassHOW`.
// The metaobject of a type it made is an instance of it, which is all that
// tells such a type from another: the functions compiled code calls to add
// a method and to end the body of a class look at the metaobject of the
// class, and when it is of a class of the program they call the method of
// that name on it instead of doing the step. The method of the built-in
// kind, which `callsame` reaches, does the step. A class whose metaobject
// was never asked for, which is nearly every class, pays one test of a
// reference for it.

extension Runtime {
	/// The name of the routine that gives the table of the package a
	/// module keeps its declarators in: no argument, returns a hash that
	/// is the same object every time. No program can write the name.
	public static let declaratorStashRoutineName = "declarator stash"

	/// The package a module names the metaclasses of its declarators in.
	public static let declaratorPackageName = "EXPORTHOW"

	// The metaobject of a type when it is an instance of a class of the
	// program, ``Value/absent`` otherwise: for a type without a
	// metaobject, with one of a built-in kind, with roles mixed into such
	// a one, and with one that only holds the methods a class declares for
	// its metaobject.
	@inline(never)
	mutating func customMetaObject(of type: TypeID) -> Value {
		let held = types.metaObject(of: type)
		if held.isNull {
			return .absent
		}
		var holder = unmixed(heap.header(of: held).typeID)
		while let info = types.classInfo(holder), info.pointee.metaOwner != .null, let parent = types.parents(of: holder).first {
			// The class of the methods a type declares for its
			// metaobject: what it was derived from decides.
			holder = unmixed(parent)
		}
		guard types.classInfo(holder) != nil else {
			return .absent
		}
		return .object(held)
	}

	// Calls a step of building a class as a method of its metaobject, when
	// that is of a class of the program. Returns false, having done
	// nothing, for every other class.
	@inline(never)
	mutating func handToMetaclass(_ operation: String, of type: TypeID, _ arguments: [Value]) throws(Raise) -> Bool {
		let how = customMetaObject(of: type)
		guard !how.isAbsent else {
			return false
		}
		_ = try callMethod(symbols.intern(operation), on: how, arguments)
		return true
	}

	// Makes a class no name finds, with a metaobject of `metaclass`: one
	// of the built-in kinds, or a class of the program derived from one,
	// whose constructor then makes the metaobject.
	@inline(never)
	mutating func makeBuiltType(metaclass: TypeID, name: String) throws(Raise) -> TypeID {
		guard classSupport.metaType != .null, types.isSubtype(metaclass, of: classSupport.metaType) else {
			throw raise(.adHoc, "Cannot make a type with \(types.name(of: metaclass)), which is no kind of metaobject")
		}
		var parent = TypeID.any
		let grammar = regexSupport.grammarType
		if grammar != .null, let kind = findType(named: Runtime.metaPackagePrefix + "GrammarHOW"), types.isSubtype(metaclass, of: kind) {
			parent = grammar
		}
		let type = try defineUnnamedType(name: name, parents: [parent])
		makeClass(of: type)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let how: Value
		if types.isClass(metaclass) {
			// A class of the program: its attributes get their default
			// values the way those of every object do.
			let made = try callMethod(symbols.intern(CoreClasses.blessName), on: .object(types.typeObject(of: metaclass)))
			how = heap.keep(heap.decont(made))
			guard how.isObject, !heap.header(of: how.ref).isTypeObject,
				Int(heap.header(of: how.ref).fieldCount) >= MetaObjectLayout.fieldCount
			else {
				throw raise(.adHoc, "\(types.name(of: metaclass)) did not make a metaobject")
			}
		} else {
			let object = heap.allocate(type: metaclass, fieldCount: max(MetaObjectLayout.fieldCount, types.slotCount(of: metaclass)))
			how = heap.keep(.object(object))
		}
		heap.setField(how.ref, MetaObjectLayout.type, .object(types.typeObject(of: type)))
		types.setMetaObject(how.ref, of: type)
		return type
	}

	/// Declares a class through a metaclass: what a declaration written
	/// with a word a module brought does in the place of
	/// ``declareClass(name:parents:isFoundByName:)``. The metaclass is
	/// asked for the type (`new_type`) and told its name (`set_name`); the
	/// parents are those of the declaration.
	///
	/// - Parameters:
	///   - metaclass: The type object of the metaclass.
	///   - name: The name of the class with the packages around it.
	///   - parents: The direct parents in declaration order; the default
	///     of the metaclass when empty.
	///   - isFoundByName: See ``declareClass(name:parents:isFoundByName:)``.
	/// - Returns: The type, which is a class whose body has not run.
	/// - Throws: ``Raise`` when the metaclass fails or gives no class, and
	///   when the parents have no consistent linearization.
	public mutating func declareClass(
		through metaclass: Value, name: String, parents: [TypeID], isFoundByName: Bool
	) throws(Raise) -> TypeID {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let text = heap.keep(heap.makeStr(name))
		let given = try callMethod(symbols.intern("new_type"), on: metaclass, [], named: [(name: "name", value: text)])
		let made = heap.keep(heap.decont(given))
		let type = heap.typeID(of: made)
		guard made.isObject, heap.header(of: made.ref).isTypeObject, let info = types.classInfo(type), !info.pointee.isComposed else {
			throw raise(.adHoc, "The metaclass of '\(name)' gave no type to declare")
		}
		if !parents.isEmpty {
			do {
				try types.setParents(parents, of: type)
			} catch {
				throw raise(.adHoc, "Could not build C3 linearization: ambiguous hierarchy")
			}
			refreshRepresentation(of: type, info)
		}
		let how = metaObject(of: type)
		_ = try callMethod(symbols.intern("set_name"), on: how, [made, text])
		if isFoundByName {
			typeNames[symbols.intern(name)] = type
		}
		types.classesChanged()
		return type
	}

	/// Tells the metaclass of a class about the attributes the class
	/// declares, in their order (`add_attribute`). Nothing happens for a
	/// class whose metaobject is of a built-in kind.
	///
	/// - Throws: ``Raise`` when the metaclass fails.
	public mutating func handAttributesToMetaclass(of type: TypeID) throws(Raise) {
		let how = customMetaObject(of: type)
		guard !how.isAbsent else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let subject = Value.object(types.typeObject(of: type))
		let name = symbols.intern("add_attribute")
		// The operation of the built-in kind takes these as declared.
		let outer = deferralSupport.declaredType
		deferralSupport.declaredType = type
		defer { deferralSupport.declaredType = outer }
		var index = 0
		while index < types.attributes(of: type).count {
			let attribute = heap.keep(makeAttributeObject(declaredBy: type, index: index))
			_ = try callMethod(name, on: how, [subject, attribute])
			index += 1
		}
	}

	/// Tells the metaclass of a class declared through one what the
	/// header of the declaration says: `add_parent` for each parent, then
	/// `add_role` for each role. The declaration has set the parents, and
	/// its body composes the roles; the operations of the built-in kind
	/// do nothing more when a metaclass hands these on to them. Nothing
	/// happens for a class whose metaobject is of a built-in kind.
	///
	/// - Throws: ``Raise`` when the metaclass fails.
	public mutating func handHeaderToMetaclass(of type: TypeID, parents: [TypeID], roles: [TypeID]) throws(Raise) {
		let how = customMetaObject(of: type)
		guard !how.isAbsent else {
			return
		}
		// The type roots its metaobject, and every type its type object.
		let subject = Value.object(types.typeObject(of: type))
		let outer = deferralSupport.declaredType
		deferralSupport.declaredType = type
		defer { deferralSupport.declaredType = outer }
		let addParent = symbols.intern("add_parent")
		for parent in parents {
			_ = try callMethod(addParent, on: how, [subject, .object(types.typeObject(of: parent))])
		}
		let addRole = symbols.intern("add_role")
		for role in roles {
			// A role is no class: the two kinds of step cannot be
			// taken for each other.
			deferralSupport.declaredType = role
			_ = try callMethod(addRole, on: how, [subject, .object(types.typeObject(of: role))])
		}
	}

	// The step `compose` of the built-in kind: the public attributes that
	// have no method of their name get their accessors, and the class is
	// complete. A class that was complete gets its plan of construction
	// worked out anew.
	@inline(never)
	mutating func composeBuiltType(_ type: TypeID) throws(Raise) {
		guard types.classInfo(type) != nil else {
			return
		}
		try addMissingAccessors(to: type)
		guard let info = types.classInfo(type) else {
			return
		}
		try refuseUnmetRequirements(ofBuilt: type)
		if !info.pointee.isComposed || info.pointee.bodyIsOpen {
			try finishClassBody(type)
			return
		}
		types.classesChanged()
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
	}

	// Refuses to compose a class a program built while a role it was
	// given asks for a method the class cannot call: the roles have
	// brought their methods and the accessors exist by now, so a method
	// of the name, wherever the class has it from (itself, a role, a
	// parent, those every object inherits included), meets the demand.
	// The compiler asks the same of a class it declares.
	@inline(never)
	mutating func refuseUnmetRequirements(ofBuilt type: TypeID) throws(Raise) {
		guard let info = types.classInfo(type), !info.pointee.composedRoles.isEmpty else {
			return
		}
		let roles = info.pointee.composedRoles
		for role in roles {
			guard let asking = types.roleInfo(types.roleGroup(of: role)), let facts = asking.pointee.facts, !facts.required.isEmpty else {
				continue
			}
			for name in facts.required.sorted() where !types.findMethod(symbols.intern(name), in: type).isPresent {
				var askers: [String] = []
				for other in roles {
					guard let record = types.roleInfo(types.roleGroup(of: other)), let known = record.pointee.facts,
						known.required.contains(name)
					else {
						continue
					}
					let shown = types.name(of: types.roleGroup(of: other))
					if !askers.contains(shown) {
						askers.append(shown)
					}
				}
				throw raise(
					.adHoc,
					"Method '\(name)' must be implemented by \(types.name(of: type)) because it is required by roles: "
						+ "\(askers.joined(separator: ", "))."
				)
			}
		}
	}

	// Gives a class the accessor of each public attribute it declares
	// that has no method or submethod of its name yet. A class the
	// compiler built has them all.
	@inline(never)
	mutating func addMissingAccessors(to type: TypeID) throws(Raise) {
		let declared = types.attributes(of: type)
		var index = 0
		while index < declared.count {
			let declaration = declared[index]
			let place = index
			index += 1
			guard declaration.isPublic else {
				continue
			}
			let symbol = symbols.intern(declaration.name)
			if types.ownMethod(symbol, of: type).isPresent {
				continue
			}
			if let info = types.classInfo(type), info.pointee.submethods[symbol] != nil {
				continue
			}
			let holdsOneValue = declaration.sigil == .scalar || declaration.sigil == .code
			let native = holdsOneValue && !declaration.isRW ? classIntrinsics.attributeValue : classIntrinsics.attribute
			let builder = CoreBuiltTypes.assembleAccessor(
				declaration.name, native: native, key: Runtime.attributeKey(declaredBy: type, index: place))
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let code: ObjRef
			do {
				code = try builder.finish(&self)
			} catch {
				throw fail(.invalidOperand, "The accessor of '\(declaration.name)' cannot be assembled")
			}
			heap.protect(.object(code))
			let closure = makeClosure(of: code)
			// The type keeps the closure alive from here on.
			types.addMethod(.codeObject(closure.ref), named: symbol, to: type)
		}
	}

	/// Takes what a module that has just run left for the units that use
	/// it to declare packages with: the classes and constants of the
	/// packages inside `EXPORTHOW`, and what the module stored in the
	/// table of that package under a plain key. Each becomes an export of
	/// the module, a constant named `prefix`, then the name of the package
	/// inside (empty for a plain key), `::` and the word, whose value is
	/// the metaclass. The names are taken out of the runtime: the next
	/// module starts with none.
	///
	/// - Parameters:
	///   - module: The name of the module, which has a record.
	///   - prefix: What the names of the exports start with.
	///   - known: How many types there were before the module was read.
	///     Those are not the module's, whatever they are called: the
	///     classes of the errors about this package are
	///     `X::EXPORTHOW::...` themselves.
	public mutating func collectDeclaratorExports(ofModule module: String, prefix: String, typesBefore known: Int) {
		let package = Runtime.declaratorPackageName
		let start = package + "::"
		var found: [(name: String, value: Value)] = []
		// The classes, under their names with the packages around them.
		var taken: [Symbol] = []
		for (symbol, type) in typeNames where Int(type.raw) > known {
			let full = symbols.name(of: symbol)
			guard let rest = Runtime.declaratorName(in: full, after: start) else {
				continue
			}
			taken.append(symbol)
			found.append((name: rest, value: .object(types.typeObject(of: type))))
		}
		for symbol in taken {
			typeNames[symbol] = nil
		}
		// The constants: kept among the variables under their bare names.
		var constants: [String] = []
		for (symbol, slot) in globals {
			let full = symbols.name(of: symbol)
			guard let first = full.unicodeScalars.first, first != "$", first != "@", first != "%", first != "&",
				let rest = Runtime.declaratorName(in: full, after: start)
			else {
				continue
			}
			constants.append(full)
			let value = heap.decont(heap.permanentRoot(slot))
			if value.isObject, heap.header(of: value.ref).isTypeObject {
				found.append((name: rest, value: value))
			}
		}
		for name in constants {
			forgetGlobalVariable(name)
		}
		// What the module stored in the table of the package itself.
		if let slot = stashes[symbols.intern(package)] {
			let stash = heap.permanentRoot(slot)
			if stash.isObject, heap.isHash(stash) {
				var entry = 0
				let count = heap.hashEntryCount(stash.ref)
				while entry < count {
					let key = heap.hashEntryKey(stash.ref, entry)
					let value = heap.decont(heap.hashEntrySlot(stash.ref, entry))
					entry += 1
					guard heap.isStr(key), value.isObject, heap.header(of: value.ref).isTypeObject else {
						continue
					}
					let word = heap.string(of: key)
					// A type declared straight in the package is found by
					// its name above.
					if !found.contains(where: { $0.name == word }) {
						found.append((name: "::" + word, value: value))
					}
				}
			}
			stashes[symbols.intern(package)] = nil
			heap.removePermanentRoot(slot)
		}
		// The tables have no order; the exports are to come out the same
		// way every time.
		found.sort { $0.name < $1.name }
		for entry in found {
			let name = entry.name.contains("::") ? entry.name : "::" + entry.name
			addExport(
				ModuleExport(package: "", name: prefix + name, kind: .constant, tags: ["MANDATORY"], value: entry.value),
				toModule: module)
		}
	}

	// What follows the name of the package of declarators in a full name
	// (`EXPORTHOW::DECLARE::word` gives `DECLARE::word`), when the package
	// is the outermost one or stands right inside another; nil for every
	// other name.
	static func declaratorName(in full: String, after start: String) -> String? {
		if full.hasPrefix(start) {
			return String(full.dropFirst(start.count))
		}
		guard let range = full.range(of: "::" + start) else {
			return nil
		}
		return String(full[range.upperBound...])
	}

	/// Installs the methods of the metaobject that build a type and the
	/// routine of the table of declarators. Called once, when the runtime
	/// is created, behind everything else: the numbers of the native
	/// functions before it stay as they are.
	mutating func installCoreBuiltTypes() {
		let metaType = classSupport.metaType
		addMethod("new_type", to: metaType, CoreBuiltTypes.howNewType)
		addMethod("add_attribute", to: metaType, CoreBuiltTypes.howAddAttribute)
		addMethod("add_parent", to: metaType, CoreBuiltTypes.howAddParent)
		addMethod("add_role", to: metaType, CoreBuiltTypes.howAddRole)
		addMethod("compose", to: metaType, CoreBuiltTypes.howCompose)
		addMethod("is_composed", to: metaType, CoreBuiltTypes.howIsComposed)
		addMethod("set_name", to: metaType, CoreBuiltTypes.howSetName)
		registerRoutine(Runtime.declaratorStashRoutineName, CoreBuiltTypes.declaratorStash)
		installCorePrimitives()
	}
}

extension TypeTable {
	// Changes the name a type calls itself by. No table of names is
	// touched: whoever found the type under the old name still does.
	func setName(_ name: String, of type: TypeID) {
		record(type).pointee.name = name
	}
}

enum CoreBuiltTypes {
	// The code of an accessor made while the program runs: the native
	// function that reads an attribute, with the invocant and the key of
	// the attribute.
	static func assembleAccessor(_ name: String, native: NativeID, key: Int64) -> CodeBuilder {
		var builder = CodeBuilder(name: name, parameterCount: 1)
		builder.closureType = .method
		let window = builder.newRegisters(2)
		builder.emit(.move, window, builder.parameter(0))
		builder.emitLoadInt(window.advanced(by: 1), key)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.ret, window)
		return builder
	}

	// `new_type(:name, :ver, :auth, :api, :repr)` on a kind of metaobject
	// or a class derived from one: a new class each time, not composed,
	// which no name finds. Other named arguments are passed over.
	static func howNewType(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.raise(.adHoc, "Too many positionals passed; expected 1 argument but got \(arguments.count)")
		}
		let metaclass = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let named = CoreMethodForms.namedArguments(&runtime, arguments)
		var name = "<anon|\(runtime.types.count + 1)>"
		var version = Value.absent
		var authority = ""
		var api = ""
		var hasVersion = false
		var representationNumber = 0
		for argument in named {
			let value = runtime.heap.decont(argument.value)
			switch argument.name {
			case "name":
				name = try runtime.stringify(value)
			case "ver":
				version = value
				hasVersion = true
			case "auth":
				authority = try runtime.stringify(value)
				hasVersion = true
			case "api":
				api = try runtime.stringify(value)
				hasVersion = true
			case "repr":
				let representation = try runtime.stringify(value)
				guard let number = PrimitiveMark.representationNames.firstIndex(of: representation) else {
					throw runtime.raise(.adHoc, "Lookup by name of unknown REPR: \(representation)")
				}
				representationNumber = number
			default:
				break
			}
		}
		let type = try runtime.makeBuiltType(metaclass: metaclass, name: name)
		if representationNumber != 0, let info = runtime.types.classInfo(type) {
			// A representation without instances: the class says which
			// one it was made with, and nothing can be made of it. The
			// mark is that of a type made by `create_type` without the
			// bit that says so, so the class stays a class in all else.
			info.pointee.primitive = UInt16(representationNumber) << PrimitiveMark.representationShift
			info.pointee.isInstantiable = false
		}
		if hasVersion {
			// The values are alive in the arguments of the call.
			runtime.setTypeVersion(type, ver: version, auth: authority, api: api)
		}
		return .object(runtime.types.typeObject(of: type))
	}

	// The class a step of building is asked of; a type that is no class
	// has no such method.
	static func builtClass(
		_ runtime: inout Runtime, _ arguments: Arguments, _ operation: String
	) throws(Raise) -> (type: TypeID, info: UnsafeMutablePointer<ClassRecord>) {
		let type = CoreClasses.subject(&runtime, arguments)
		guard type != .null, let info = runtime.types.classInfo(type) else {
			throw runtime.methodNotFound(runtime.symbols.intern(operation), arguments[0])
		}
		return (type: type, info: info)
	}

	// `add_attribute(type, attribute)` with an object `Attribute.new`
	// made: the class declares the attribute, and the object describes it
	// from then on. An object that describes an attribute of the class
	// already, which is how the attributes of a declaration arrive, is
	// returned as it is. Returns the attribute.
	static func howAddAttribute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add_attribute", &runtime)
		let subject = try builtClass(&runtime, arguments, "add_attribute")
		let type = subject.type
		let attribute = runtime.heap.decont(arguments[2])
		guard attribute.isObject, !runtime.heap.header(of: attribute.ref).isTypeObject,
			runtime.types.isSubtype(runtime.heap.typeID(of: attribute), of: runtime.classSupport.attributeType),
			Int(runtime.heap.header(of: attribute.ref).fieldCount) >= AttributeObjectLayout.fieldCount
		else {
			throw runtime.raise(.adHoc, "add_attribute needs an Attribute, not \(runtime.typeName(of: attribute))")
		}
		let typeName = runtime.types.name(of: type)
		let key = runtime.heap.field(attribute.ref, AttributeObjectLayout.key)
		if key.isInt {
			let place = try CoreClasses.keyArgument(&runtime, key, "add_attribute")
			if place.owner == type {
				if runtime.deferralSupport.declaredType == type {
					// The step of a declaration, which has declared it.
					return arguments[2]
				}
				let written = runtime.heap.field(attribute.ref, AttributeObjectLayout.name)
				let shown = runtime.heap.isStr(written) ? runtime.heap.string(of: written) : ""
				throw runtime.raise(.adHoc, "Package '\(typeName)' already has an attribute named '\(shown)'")
			}
			throw runtime.raise(
				.notYetImplemented,
				"Adding an attribute of \(runtime.types.name(of: place.owner)) to \(typeName) not yet implemented. Sorry.")
		}
		if subject.info.pointee.isComposed {
			throw runtime.raise(
				.notYetImplemented, "Adding an attribute to \(typeName), which is composed, not yet implemented. Sorry.")
		}
		let written = runtime.heap.field(attribute.ref, AttributeObjectLayout.name)
		let text = runtime.heap.isStr(written) ? runtime.heap.string(of: written) : ""
		let scalars = Array(text.unicodeScalars)
		guard scalars.count >= 3, scalars[1] == "!" || scalars[1] == "." else {
			throw runtime.raise(.adHoc, "The name of an attribute has a sigil and a twigil, unlike '\(text)'")
		}
		var sigil = ParameterInfo.Sigil.scalar
		switch scalars[0] {
		case "$":
			sigil = .scalar
		case "@":
			sigil = .array
		case "%":
			sigil = .hash
		case "&":
			sigil = .code
		default:
			throw runtime.raise(.adHoc, "The name of an attribute has a sigil and a twigil, unlike '\(text)'")
		}
		var bare = ""
		bare.unicodeScalars.append(contentsOf: scalars[2...])
		let hasAccessor = runtime.heap.field(attribute.ref, AttributeObjectLayout.hasAccessor) == .bool(true) || scalars[1] == "."
		let isRW = runtime.heap.field(attribute.ref, AttributeObjectLayout.readWrite) == .bool(true)
		// The type may have come from a container.
		let constraint = runtime.heap.typeID(of: runtime.heap.decont(runtime.heap.field(attribute.ref, AttributeObjectLayout.type)))
		let holdsOneValue = sigil == .scalar || sigil == .code
		let declaration = AttributeDeclaration(
			name: bare, sigil: sigil, isPublic: hasAccessor, isRW: isRW,
			type: holdsOneValue && constraint != .null ? constraint : .mu)
		guard let index = runtime.declareAttribute(declaration, in: type) else {
			throw runtime.raise(.adHoc, "Package '\(typeName)' already has an attribute named '\(declaration.variableName)'")
		}
		// The object the program holds is the object of the attribute.
		runtime.heap.setField(attribute.ref, AttributeObjectLayout.key, .int(Runtime.attributeKey(declaredBy: type, index: index)))
		runtime.heap.setField(attribute.ref, AttributeObjectLayout.package, .object(runtime.types.typeObject(of: type)))
		runtime.heap.setField(attribute.ref, AttributeObjectLayout.hasAccessor, .bool(hasAccessor))
		runtime.types.classInfo(type)?.pointee.attributes[index].object = attribute.ref
		try CoreAttributeForms.takeWaitingBuild(&runtime, attribute.ref, forAttribute: index, of: type)
		return arguments[2]
	}

	// `add_parent(type, parent)`: before the class is composed. The first
	// parent takes the place of the default one; the order of the calls
	// is the order of the parents. Returns the type.
	static func howAddParent(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add_parent", &runtime)
		let subject = try builtClass(&runtime, arguments, "add_parent")
		let type = subject.type
		let parent = runtime.heap.typeID(of: runtime.heap.decont(arguments[2]))
		let name = runtime.types.name(of: type)
		guard parent != .null else {
			throw runtime.raise(.adHoc, "add_parent needs a type")
		}
		let parentName = runtime.types.name(of: parent)
		if type == runtime.deferralSupport.declaredType, runtime.types.parents(of: type).contains(parent) {
			// The step of a declaration, which has set the parent.
			return arguments[1]
		}
		if subject.info.pointee.isComposed {
			throw runtime.raise(.adHoc, "Parents cannot be added to class '\(name)'after it has been composed")
		}
		if parent == type {
			throw runtime.raise(.adHoc, "Class \(name) cannot inherit from itself")
		}
		if let other = runtime.types.classInfo(parent), !other.pointee.isComposed, other.pointee.mixinBase == .null,
			!runtime.types.metaObject(of: parent).isNull
		{
			// A class built the same way that has not been composed.
			throw runtime.raise(
				ExceptionName("X::Inheritance::NotComposed"),
				"'\(name)' cannot inherit from '\(parentName)' because '\(parentName)' isn't composed yet (maybe it is stubbed)")
		}
		var parents = runtime.types.parents(of: type)
		let grammar = runtime.regexSupport.grammarType
		let hasDefault = parents.count == 1 && (parents[0] == .any || (grammar != .null && parents[0] == grammar))
		if hasDefault {
			if parents[0] == parent {
				return arguments[1]
			}
			parents = [parent]
		} else if parents.contains(parent) {
			throw runtime.raise(.adHoc, "Package '\(name)' already has parent '\(parentName)'")
		} else {
			parents.append(parent)
		}
		do {
			try runtime.types.setParents(parents, of: type)
		} catch {
			throw runtime.raise(.adHoc, "Could not build C3 linearization: ambiguous hierarchy")
		}
		runtime.refreshRepresentation(of: type, subject.info)
		runtime.types.classesChanged()
		return arguments[1]
	}

	// `add_role(type, role)`: the class passes for the role and has what
	// the role brings, at once. Returns the type.
	static func howAddRole(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add_role", &runtime)
		let type = try builtClass(&runtime, arguments, "add_role").type
		let role = runtime.heap.typeID(of: runtime.heap.decont(arguments[2]))
		guard role != .null else {
			throw runtime.raise(.adHoc, "add_role needs a role")
		}
		if role == runtime.deferralSupport.declaredType {
			// The step of a declaration, whose body composes the role.
			return arguments[1]
		}
		try runtime.requireNativeStack()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let body = runtime.heap.keep(try runtime.beginComposition(of: role, into: type))
		if !body.isAbsent {
			// The arguments of the role are kept alive by the role.
			var given: [Value] = [.object(runtime.types.typeObject(of: type))]
			given.append(contentsOf: runtime.roleArguments(of: role))
			_ = try runtime.call(body, given, named: runtime.namedRoleArguments(of: role))
		}
		return arguments[1]
	}

	// `compose(type)`: see `Runtime.composeBuiltType`. Returns the type.
	static func howCompose(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.raise(.adHoc, "Too few positionals passed; expected 2 arguments but got \(arguments.count)")
		}
		let type = CoreClasses.subject(&runtime, arguments)
		try runtime.composeBuiltType(type)
		return arguments[1]
	}

	// `is_composed(type)`: whether the body of the class has run to its
	// end, or `compose` was called. A built-in type always is.
	static func howIsComposed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = CoreClasses.subject(&runtime, arguments)
		// A whole number, 0 or 1, not a `Bool`.
		guard type != .null, let info = runtime.types.classInfo(type) else {
			return .int(1)
		}
		return .int(info.pointee.isComposed ? 1 : 0)
	}

	// `set_name(type, name)`: what the type calls itself from now on.
	// Returns the type.
	static func howSetName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set_name", &runtime)
		let type = CoreClasses.subject(&runtime, arguments)
		let name = try runtime.stringify(runtime.heap.decont(arguments[2]))
		guard type != .null else {
			throw runtime.methodNotFound(runtime.symbols.intern("set_name"), arguments[0])
		}
		runtime.types.setName(name, of: type)
		return arguments[1]
	}

	// See `Runtime.declaratorStashRoutineName`.
	static func declaratorStash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.stash(ofPackage: Runtime.declaratorPackageName)
	}
}
