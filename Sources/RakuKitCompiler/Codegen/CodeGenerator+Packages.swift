// The code generator: the name of a package used as a value.
//
// A name becomes that of a package when something is declared under a longer
// name that starts with it: after `class A::B::C { }` both `A` and `A::B` are
// packages, and so is `X` from the start, because the library has `X::AdHoc`.
// The parser reads such a name as a routine called without arguments, since
// no type and no value is known under it.
//
// A package may get a class of its name further down (`class A::B { … }`
// after `class A::B::C { }`). Every class of the unit is declared before any
// code is generated, so the name then stands for that class wherever it is
// used after the place that made it a package.
//
// A package that never becomes a class is stood for by a type the runtime
// makes for it (`Runtime.packageObjectType(named:isModule:)`): a type object
// without instances whose metaobject says whether the package was declared
// with `module` or is a plain package.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// What a call stands for when it is the name of a package written
	// alone, without parentheses and arguments: the full name of the
	// package and the type declared under that name, if one is. Nil for
	// every other call.
	func packageTerm(_ call: Call, _ runtime: borrowing Runtime) -> (name: String, type: TypeID?)? {
		guard call.arguments.arguments.isEmpty, call.arguments.range.count == 0, !call.hasInvocantArgument else {
			return nil
		}
		var parts = call.name.parts
		if parts.count > 1 && parts[0] == "GLOBAL" {
			parts.removeFirst()
		}
		let text = parts.joined(separator: "::")
		if let full = environment.packageName(text, usedAt: call.nameRange.lowerBound, from: lexicalScope) {
			return (name: full, type: namedType(full, runtime))
		}
		// What earlier units and the library have declared. The types of
		// this unit are in the runtime by now as well, wherever they are
		// declared: they count from their place on, which was asked above.
		let start = text + "::"
		var own: Set<TypeID> = []
		for type in classTypes.values {
			own.insert(type)
		}
		for known in runtime.types.namedTypes where known.name.hasPrefix(start) && !own.contains(known.id) {
			return (name: text, type: namedType(text, runtime))
		}
		return nil
	}

	// `GLOBAL::A` and `OUR::A` written alone: the type the outermost
	// package, or the package around the place, has under the rest of the
	// name. Every class of the unit that a package holds is in the runtime
	// under its full name by the time code is generated. Nil for any
	// other call, and when no such type is known.
	func typeOfNamedPackage(_ call: Call, _ runtime: borrowing Runtime) -> TypeID? {
		let parts = call.name.parts
		guard parts.count > 1, parts[0] == "GLOBAL" || parts[0] == "OUR", CodeGenerator.isBareName(call) else {
			return nil
		}
		let rest = parts.dropFirst().joined(separator: "::")
		if parts[0] == "OUR", let type = namedType(packagePrefix(of: lexicalScope) + rest, runtime) {
			return type
		}
		guard parts[0] == "GLOBAL" || packagePrefix(of: lexicalScope).isEmpty else {
			return nil
		}
		return namedType(rest, runtime)
	}

	// The type the runtime has under a full name, if a program can name it.
	func namedType(_ name: String, _ runtime: borrowing Runtime) -> TypeID? {
		let type = runtime.findType(named: name)
		return type == .storage ? nil : type
	}

	// The name of a package where it stands as a value. Returns false,
	// having emitted nothing, for a call that is no such name.
	@inline(never)
	mutating func emitPackageTerm(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		if let type = typeOfNamedPackage(call, runtime) {
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
			return true
		}
		if call.name.text == Runtime.declaratorPackageName, call.arguments.arguments.isEmpty, call.arguments.range.count == 0,
			!call.hasInvocantArgument, exportingModule != nil, try emitDeclaratorPackage(at: position, into: target, &runtime)
		{
			// The package a module keeps its declarators in: its table,
			// which the module stores into.
			return true
		}
		guard let found = packageTerm(call, runtime) else {
			return false
		}
		if let type = found.type {
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)
			return true
		}
		// A package that is no class: the type the runtime keeps for the
		// package as a value, which a declaration with `module` or
		// `package` has told what kind it is.
		let type = try runtime.packageObjectType(named: found.name)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
		return true
	}

	// `module M:ver<1.2> { }`, `package P { }`: tells the runtime what
	// kind of package the name stands for where it is used as a value,
	// and the version, author and interface a module says it has. Done
	// while the code is generated, as for a class, and again without
	// effect when the declaration is met a second time.
	@inline(never)
	mutating func declarePackageObject(_ package: PackageDeclaration, _ runtime: inout Runtime) throws {
		let prefix = packagePrefix(of: package.body.scope)
		guard prefix.hasSuffix("::"), prefix.count > 2 else {
			return
		}
		let type = try runtime.packageObjectType(named: String(prefix.dropLast(2)), isModule: package.keyword == .module)
		if package.keyword == .module, runtime.typeVersion(of: type) == nil {
			// An adverb a class would be refused for leaves the module
			// without what it says: the declaration itself has always
			// been taken with whatever adverbs it has.
			try? declareTypeVersion(package.adverbs, of: type, &runtime)
		}
	}

	// `GLOBAL::<A>:exists`, `OUR::<A>:exists`, `MY::<A>:exists` for a name
	// without a sigil: whether the package, or the scopes around the
	// place, hold a type or a package of that name. What the unit and the
	// runtime hold is known while the code is generated; the adverb is
	// computed when the code runs and may turn the answer round
	// (`:!exists`). Every other adverb, package and kind of name is
	// refused.
	@inline(never)
	mutating func emitPackageLookupAdverbs(_ lookup: PackageLookup, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let package = lookup.package.text
		let symbol = lookup.symbol
		guard lookup.adverbs.count == 1, lookup.adverbs[0].key == "exists", package == "GLOBAL" || package == "OUR" || package == "MY",
			let first = symbol.unicodeScalars.first, first == "_" || first.properties.isAlphabetic
		else {
			throw notYetImplemented(
				"The adverb ':\(lookup.adverbs[0].key)' on a lookup in the pseudo-package '\(package)'", at: lookup.adverbs[0].keyRange.lowerBound)
		}
		var exists = false
		switch package {
		case "MY":
			exists = typeID(named: symbol, runtime) != nil || environment.packageName(symbol, usedAt: position, from: lexicalScope) != nil
		case "OUR" where !packagePrefix(of: lexicalScope).isEmpty:
			let full = packagePrefix(of: lexicalScope) + symbol
			exists = namedType(full, runtime) != nil || environment.globalPackageHolds(full)
		default:
			if environment.globalPackageHolds(symbol) {
				exists = true
			} else if !environment.isLexicalType(named: symbol, from: lexicalScope) {
				// What earlier units and the library left under the name.
				exists = namedType(symbol, runtime) != nil
				if !exists {
					let start = symbol + "::"
					var own: Set<TypeID> = []
					for type in classTypes.values {
						own.insert(type)
					}
					for known in runtime.types.namedTypes where known.name.hasPrefix(start) && !own.contains(known.id) {
						exists = true
						break
					}
				}
			}
		}
		let mark = nextRegister
		let flag = try allocate(at: position)
		try emitValue(lookup.adverbs[0].value, into: flag, &runtime)
		let negated = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfFalse, flag, to: negated)
		builder.emitLoadBool(target, exists)
		builder.emitJump(to: done)
		builder.bind(negated)
		builder.emitLoadBool(target, !exists)
		builder.bind(done)
		release(to: mark)
	}

	// `Package.new`: a package has no instances. Returns false, having
	// emitted nothing, when the invocant is anything but the name of a
	// package no type is declared under.
	@inline(never)
	mutating func emitNewOfPackage(_ invocant: Expr, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .call(let call) = invocant.kind, call.arguments.arguments.isEmpty, locate("&" + call.name.text) == nil,
			runtime.findRoutine(call.name.text) == nil, coreRoutine(named: call.name.text, runtime) == nil,
			let found = packageTerm(call, runtime), found.type == nil
		else {
			return false
		}
		return try emitPackageFailure("You cannot create an instance of this type (\(found.name))", at: position, into: target, &runtime)
	}

	// Code that fails with a message when it is reached. Returns false,
	// having emitted nothing, in a runtime without the routine that throws.
	mutating func emitPackageFailure(_ message: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let die = runtime.findRoutine("die") else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		let text = builder.constant(string: message)
		builder.emit(.loadConst, window, text)
		setLine(position)
		builder.emitCallNative(die, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// Tells whether a call is a name written alone: no parentheses, no
	// arguments.
	static func isBareName(_ call: Call) -> Bool {
		call.arguments.arguments.isEmpty && call.arguments.range.count == 0 && !call.hasInvocantArgument
	}
}
