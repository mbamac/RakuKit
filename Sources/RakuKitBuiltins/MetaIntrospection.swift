// `.^parents`, `.^methods` and `.^attributes` with their adverbs, and the
// question `.WALK` of the prelude asks about the methods of one type.

import RakuKitCore

enum MetaIntrospection {
	/// The routine `.WALK` asks for the methods one type declares itself.
	static let ownMethodsName = "RAKUKIT-OWN-METHODS"

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		runtime.registerRoutine(ownMethodsName, ownMethods)
		guard let how = runtime.findType(named: "Perl6::Metamodel::ClassHOW") else {
			return
		}
		// In the place of the methods of the runtime, which list no method
		// written in Swift and know no `:tree`.
		runtime.addMethod("parents", to: how, howParents)
		runtime.addMethod("methods", to: how, howMethods)
		// The objects that describe attributes are made by the runtime, so
		// its method stays the one that lists them, under another name.
		let original = runtime.types.ownMethod(runtime.symbols.intern("attributes"), of: how)
		guard original.isPresent else {
			return
		}
		runtime.types.addMethod(original, named: runtime.symbols.intern(listedName), to: how)
		runtime.addMethod("attributes", to: how, attributes)
		// What stands for the one attribute the type of attribute objects
		// shows of itself: an object that only knows its texts.
		if runtime.findType(named: ownAttributeTypeName) == nil,
			let own = try? runtime.defineType(name: ownAttributeTypeName, parents: [.any])
		{
			runtime.addMethod("name", to: own, ownAttributeName)
			runtime.addMethod("Str", to: own, ownAttributeName)
			runtime.addMethod("gist", to: own, ownAttributeGist)
			runtime.addMethod("raku", to: own, ownAttributeRaku)
			runtime.addMethod("perl", to: own, ownAttributeRaku)
		}
		runtime.addMethod("shortname", to: how, howShortName)
		giveStrItsMethods(&runtime)
	}

	// `.raku` of a metaobject: the expression that gives it, `Name.HOW`.
	// One of a type without a name gives what its `.gist` gives. The
	// metaobjects of roles, subsets and enumerations are of types derived
	// from the one of classes. Installed last, so that the native functions registered
	// before keep their numbers.
	static func installRaku(into runtime: inout Runtime) {
		guard let how = runtime.findType(named: "Perl6::Metamodel::ClassHOW") else {
			return
		}
		runtime.addMethod("raku", to: how, howRaku)
		runtime.addMethod("perl", to: how, howRaku)
	}

	private static func howRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		let name = runtime.typeName(of: invocant)
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(name)
		}
		if invocant.isObject, Int(runtime.heap.header(of: invocant.ref).fieldCount) > MetaObjectLayout.type {
			let described = runtime.heap.field(invocant.ref, MetaObjectLayout.type)
			if described.isObject, Support.isTypeObject(runtime, described) {
				let typeName = runtime.typeName(of: described)
				if !typeName.hasPrefix("<anon") {
					return runtime.heap.makeStr("\(typeName).HOW")
				}
			}
		}
		return runtime.heap.makeStr("\(name).new")
	}

	// The string methods a `Str` declares itself in the language. They are
	// written once, on `Cool`; `Str` gets the same functions under its own
	// name, so that `Str.^methods` lists them.
	private static let strMethodNames = [
		"uc", "lc", "tc", "tclc", "fc", "flip", "trim", "trim-leading", "trim-trailing", "words", "lines", "comb", "split",
		"chars", "codes", "substr", "index", "rindex", "indices", "contains", "starts-with", "ends-with",
	]

	private static func giveStrItsMethods(_ runtime: inout Runtime) {
		for name in strMethodNames {
			let symbol = runtime.symbols.intern(name)
			guard !runtime.types.ownMethod(symbol, of: .str).isPresent else {
				continue
			}
			let shared = runtime.types.ownMethod(symbol, of: .cool)
			guard shared.isPresent else {
				continue
			}
			runtime.types.addMethod(shared, named: symbol, to: .str)
		}
	}

	// `.^shortname`: the name without the packages in front of it, also in
	// front of the names written inside brackets.
	private static func howShortName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 1 else {
			throw runtime.raise(.adHoc, "Too few positionals passed to 'shortname'")
		}
		// The name the metaobject gives, which a metaclass may change.
		let full = try runtime.callMethod(runtime.symbols.intern("name"), on: arguments[0], [arguments[1]])
		let text = try runtime.stringify(full)
		return runtime.heap.makeStr(withoutQualifiers(text))
	}

	static func withoutQualifiers(_ name: String) -> String {
		let scalars = Array(name.unicodeScalars)
		var result: [Unicode.Scalar] = []
		var index = 0
		while index < scalars.count {
			if scalars[index] == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
				// What has been read of the qualifier goes.
				while let last = result.last, last.properties.isAlphabetic || last.properties.numericType != nil
					|| last == "_" || last == "-" || last == "'"
				{
					result.removeLast()
				}
				index += 2
				continue
			}
			result.append(scalars[index])
			index += 1
		}
		var text = ""
		text.unicodeScalars.append(contentsOf: result)
		return text
	}

	// The name of the type of the attribute `Attribute.^attributes` lists.
	private static let ownAttributeTypeName = "BOOTSTRAPATTR"

	// The attribute it stands for: the name of an attribute, a string.
	private static let ownAttributeText = "$!name"

	private static func ownAttributeName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(ownAttributeText)
	}

	// The type in front of the name, as a declaration writes the two.
	private static func ownAttributeGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			return runtime.heap.makeStr("(\(ownAttributeTypeName))")
		}
		return runtime.heap.makeStr("str \(ownAttributeText)")
	}

	private static func ownAttributeRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			return runtime.heap.makeStr(ownAttributeTypeName)
		}
		return runtime.heap.makeStr("\(ownAttributeTypeName).new")
	}

	// The name the method of the runtime that lists attributes goes by.
	private static let listedName = "RakuKit::attributes"

	// The type a metaobject is asked about: the metaobject comes first and
	// then the object.
	private static func subject(_ runtime: inout Runtime, _ arguments: Arguments, _ name: String) throws(Raise) -> TypeID {
		guard arguments.count > 1 else {
			throw runtime.raise(.adHoc, "Too few positionals passed to '\(name)'")
		}
		return runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
	}

	// The type every enumeration is derived from is how the runtime knows
	// one, and no parent a program declared.
	private static func hiddenType(_ runtime: borrowing Runtime, of type: TypeID) -> TypeID {
		guard let hidden = runtime.findType(named: Enumerations.typeName), hidden != type else {
			return .null
		}
		return hidden
	}

	// The types left out of a list unless all of them are asked for.
	private static func isUniversal(_ type: TypeID) -> Bool {
		type == .cool || type == .any || type == .mu
	}

	// MARK: Parents

	static func howParents(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try subject(&runtime, arguments, "parents")
		let hidden = hiddenType(runtime, of: type)
		if try runtime.namedFlag("tree", of: arguments) {
			return parentTree(&runtime, type, hidden)
		}
		let local = try runtime.namedFlag("local", of: arguments)
		let all = try runtime.namedFlag("all", of: arguments)
		var members: [TypeID] = []
		if runtime.types.isRole(type) {
			// A role is no class: what it names behind `is` becomes a
			// parent of whoever does it, and is listed only when the
			// parents written in the role itself are asked for.
			if local {
				members = runtime.roleParents(of: type)
			}
		} else if local {
			members = runtime.types.parents(of: type).filter { $0 != hidden }
		} else {
			for member in runtime.types.mro(of: type).dropFirst() where member != hidden && (all || !isUniversal(member)) {
				members.append(member)
			}
			// A match is also a `Capture`, which is no parent in the type
			// tables.
			if let match = members.firstIndex(of: .match), let capture = runtime.findType(named: Runtime.captureTypeName) {
				members.insert(capture, at: match + 1)
			}
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for member in members {
			runtime.listPush(list, .object(runtime.types.typeObject(of: member)))
		}
		return list
	}

	// What stands behind a type in a tree: the node of its parent, or a
	// list of the nodes of its parents when it has another number of them.
	private static func parentTree(_ runtime: inout Runtime, _ type: TypeID, _ hidden: TypeID) -> Value {
		let parents = runtime.types.parents(of: type).filter { $0 != hidden }
		if parents.count == 1 {
			return parentNode(&runtime, parents[0], hidden)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for parent in parents {
			let node = runtime.heap.keep(parentNode(&runtime, parent, hidden))
			runtime.listPush(list, node)
		}
		return list
	}

	// A type with what stands behind it, `[Any, [Mu]]`.
	private static func parentNode(_ runtime: inout Runtime, _ type: TypeID, _ hidden: TypeID) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let node = runtime.heap.keep(runtime.makeEmptyList(type: .array))
		runtime.listPush(node, .object(runtime.types.typeObject(of: type)))
		if !runtime.types.parents(of: type).isEmpty {
			let behind = runtime.heap.keep(parentTree(&runtime, type, hidden))
			runtime.listPush(node, behind)
		}
		return node
	}

	// MARK: Methods

	static func howMethods(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try subject(&runtime, arguments, "methods")
		var index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			guard name == "local" || name == "all" || name == "excl" || name == "tree" || name == "private" else {
				throw runtime.raise(.adHoc, "Unexpected named argument '\(name)' passed")
			}
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if try runtime.namedFlag("tree", of: arguments) {
			return try methodTree(&runtime, type, asArray: false)
		}
		let local = try runtime.namedFlag("local", of: arguments)
		let all = try runtime.namedFlag("all", of: arguments)
		let withPrivate = try runtime.namedFlag("private", of: arguments)
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let members = local ? [type] : runtime.types.mro(of: type)
		for member in members where all || member == type || !isUniversal(member) {
			try pushOwnMethods(&runtime, of: member, to: list)
			if withPrivate {
				pushPrivateMethods(&runtime, of: member, to: list)
			}
		}
		return list
	}

	// Appends the private methods a class has itself, each as a routine
	// of its own whose name starts with `!`: the method the class holds
	// goes by its bare name.
	private static func pushPrivateMethods(_ runtime: inout Runtime, of type: TypeID, to list: Value) {
		for name in runtime.privateMethodNames(of: type) {
			guard let method = runtime.privateMethod(named: name, in: type) else {
				continue
			}
			let copy = runtime.heap.keep(runtime.routine(like: method, named: "!" + name))
			runtime.listPush(list, copy)
		}
	}

	// The methods of a type, and behind them one array for each of its
	// parents, made the same way.
	private static func methodTree(_ runtime: inout Runtime, _ type: TypeID, asArray: Bool) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: asArray ? .array : .list))
		try pushOwnMethods(&runtime, of: type, to: list)
		let hidden = hiddenType(runtime, of: type)
		for parent in runtime.types.parents(of: type) where parent != hidden && !isUniversal(parent) {
			let branch = runtime.heap.keep(try methodTree(&runtime, parent, asArray: true))
			runtime.listPush(list, branch)
		}
		return list
	}

	// Appends the public methods and submethods a type declares itself, in
	// the order of the language: the methods written in the class, the
	// accessors in the order of their attributes, the methods roles
	// brought, and the routines with several candidates.
	private static func pushOwnMethods(_ runtime: inout Runtime, of type: TypeID, to list: Value) throws(Raise) {
		let names = runtime.types.ownMethodNames(of: type) + runtime.types.submethodNames(of: type)
		var accessorPlaces: [String: Int] = [:]
		for (place, attribute) in runtime.types.attributes(of: type).enumerated() where attribute.isPublic {
			accessorPlaces[attribute.name] = place
		}
		// The methods are kept alive by their types, the values of the ones
		// written in Swift by the runtime.
		var written: [Value] = []
		var accessors: [(place: Int, value: Value)] = []
		var brought: [Value] = []
		var dispatchers: [Value] = []
		for name in names {
			let text = runtime.symbols.name(of: name)
			// Private methods, methods of the interpreter and the ones it
			// makes to build an object are not listed.
			if text.hasPrefix("!") || text.contains("RakuKit") || text == "POPULATE" || text == "BUILDALL" {
				continue
			}
			var entry = runtime.types.ownMethod(name, of: type)
			if !entry.isPresent, let submethod = runtime.methodsAnswering(name, in: type).first {
				entry = submethod
			}
			guard entry.isPresent else {
				continue
			}
			let value = try CodeIntrospection.methodValue(&runtime, entry, text)
			if entry.kind == .code, runtime.heap.isDispatcher(value) {
				dispatchers.append(value)
			} else if let place = accessorPlaces[text] {
				accessors.append((place: place, value: value))
			} else if entry.kind == .code, runtime.isBroughtByRole(entry.code, named: name, to: type) {
				brought.append(value)
			} else {
				written.append(value)
			}
		}
		accessors.sort { $0.place < $1.place }
		for value in written {
			runtime.listPush(list, value)
		}
		for accessor in accessors {
			runtime.listPush(list, accessor.value)
		}
		for value in brought {
			runtime.listPush(list, value)
		}
		for value in dispatchers {
			runtime.listPush(list, value)
		}
	}

	// MARK: Attributes

	// `.^attributes`: the list of the runtime, which has the attributes of
	// one class of the MRO behind those of the other, cut into the parts
	// the adverbs ask for.
	static func attributes(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try subject(&runtime, arguments, "attributes")
		let local = try runtime.namedFlag("local", of: arguments)
		let tree = try runtime.namedFlag("tree", of: arguments)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		if !tree, let attribute = runtime.findType(named: "Attribute"), type == attribute,
			let own = runtime.findType(named: ownAttributeTypeName)
		{
			// The type of attribute objects is written in no class body:
			// it shows one attribute, the name, as an object that is no
			// attribute object and can read no value.
			let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
			let object = runtime.heap.keep(.object(runtime.heap.allocate(type: own, fieldCount: 1)))
			runtime.listPush(list, object)
			return list
		}
		let listed = runtime.symbols.intern(listedName)
		let full = runtime.heap.keep(try runtime.callMethod(listed, on: arguments[0], [arguments[1]]))
		if tree {
			return attributeTree(&runtime, type, full, type, asArray: false)
		}
		guard local else {
			return full
		}
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		pushAttributes(&runtime, of: type, from: full, listedFor: type, to: list)
		return list
	}

	// Appends the attributes `member` declares, taken from the list of all
	// the attributes of `type`.
	private static func pushAttributes(
		_ runtime: inout Runtime, of member: TypeID, from full: Value, listedFor type: TypeID, to list: Value
	) {
		var start = 0
		for holder in runtime.types.mro(of: type) {
			let count = runtime.types.attributes(of: holder).count
			if holder == member {
				for index in start..<start + count where index < runtime.heap.listCount(full.ref) {
					runtime.listPush(list, runtime.listValue(full.ref, index))
				}
				return
			}
			start += count
		}
	}

	private static func attributeTree(
		_ runtime: inout Runtime, _ member: TypeID, _ full: Value, _ type: TypeID, asArray: Bool
	) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: asArray ? .array : .list))
		pushAttributes(&runtime, of: member, from: full, listedFor: type, to: list)
		let hidden = hiddenType(runtime, of: member)
		for parent in runtime.types.parents(of: member) where parent != hidden && !isUniversal(parent) {
			let branch = runtime.heap.keep(attributeTree(&runtime, parent, full, type, asArray: true))
			runtime.listPush(list, branch)
		}
		return list
	}

	// MARK: WALK

	// `RAKUKIT-OWN-METHODS(type, name, submethods, methods)`: the submethod
	// and the method of the name the type declares itself, those of the two
	// kinds that are asked for.
	static func ownMethods(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(4, arguments, ownMethodsName, &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let text = try runtime.stringify(arguments[1])
		let wantsSubmethods = try runtime.truth(of: runtime.heap.decont(arguments[2]))
		let wantsMethods = try runtime.truth(of: runtime.heap.decont(arguments[3]))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard let name = runtime.symbols.lookup(text) else {
			return list
		}
		if wantsSubmethods, runtime.types.submethodNames(of: type).contains(name),
			let submethod = runtime.methodsAnswering(name, in: type).first
		{
			runtime.listPush(list, try CodeIntrospection.methodValue(&runtime, submethod, text))
		}
		let entry = runtime.types.ownMethod(name, of: type)
		if wantsMethods && entry.isPresent {
			runtime.listPush(list, try CodeIntrospection.methodValue(&runtime, entry, text))
		}
		return list
	}
}
