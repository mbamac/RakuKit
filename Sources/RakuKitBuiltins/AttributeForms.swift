// `.type` of an attribute that holds an array or a hash: the role with the
// type of the elements the declaration names. The core keeps the role alone.

import RakuKitCore

enum AttributeForms {
	// Installed last; it registers no native function, so that those
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		guard let attribute = runtime.findType(named: "Attribute") else {
			return
		}
		let entry = runtime.types.findMethod(runtime.symbols.intern("type"), in: attribute)
		guard entry.kind == .native else {
			return
		}
		let original = runtime.natives.function(entry.native)
		runtime.natives.replace(entry.native) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			let declared = try original(&runtime, arguments)
			return try elementsNamed(&runtime, declared, arguments[0]) ?? declared
		}
	}

	// `has Int @.a` is `Positional[Int]`, `has Str %.h` `Associative[Str]`;
	// nil for an attribute that says nothing of its elements, and for one
	// with another type than the role of its sigil. A native type is named
	// as it was written (`Positional[int]`).
	static func elementsNamed(_ runtime: inout Runtime, _ declared: Value, _ attribute: Value) throws(Raise) -> Value? {
		let invocant = runtime.heap.decont(attribute)
		let role = runtime.heap.typeID(of: declared)
		guard let declaration = declarationBehind(runtime, invocant) else {
			return nil
		}
		let roleName: String
		switch declaration.sigil {
		case .array:
			roleName = "Positional"
		case .hash:
			roleName = "Associative"
		case .scalar, .code:
			return nil
		}
		guard role == runtime.findType(named: roleName) else {
			return nil
		}
		var element = declaration.type
		if let name = SignatureIntrospection.nativeName(declaration.native), let native = runtime.findType(named: name) {
			element = native
		}
		guard element != .null, element != .mu, element != .any else {
			return nil
		}
		let typed = try runtime.parameterizedPositionalType(role, element: element, definedness: declaration.definedness)
		return .object(runtime.types.typeObject(of: typed))
	}

	// What the class of an attribute object says of the attribute.
	static func declarationBehind(_ runtime: borrowing Runtime, _ attribute: Value) -> AttributeDeclaration? {
		let key = runtime.heap.field(attribute.ref, AttributeObjectLayout.key)
		let owner = runtime.heap.typeID(of: runtime.heap.field(attribute.ref, AttributeObjectLayout.package))
		guard key.isInt, owner != .null else {
			return nil
		}
		let declarations = runtime.types.attributes(of: owner)
		return declarations.indices.first { Runtime.attributeKey(declaredBy: owner, index: $0) == key.intValue }.map { declarations[$0] }
	}
}
