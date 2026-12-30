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

	// The type a name written through `OUR::` or `GLOBAL::` stands for
	// (`does OUR::List`, `is GLOBAL::Base`): the type the package holds
	// under the rest of the name, the package around the place for `OUR`
	// and the outermost one for `GLOBAL`. What the scopes around the
	// place declare for themselves under the short name, and what the
	// library has under it, is not asked: a role the package got may
	// have the name of a class of the library. Nil when the package holds
	// no such type.
	func packageTypeID(named name: String, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeID? {
		let isOur = name.hasPrefix("OUR::")
		let rest = String(name.dropFirst(isOur ? 5 : 8))
		guard !rest.isEmpty else {
			return nil
		}
		let prefix = isOur ? packagePrefix(of: scope) : ""
		if let found = packageTypeID(named: rest, inPackage: prefix, from: scope, runtime) {
			return found
		}
		// A name asked from inside the declaration of a class or a role
		// (`class C does OUR::R`): what the declaration names where its
		// own name stands belongs to the package around it.
		switch environment.nearestPackage(from: scope) {
		case .classBody?, .roleBody?:
			var parts = prefix.split(separator: ":", omittingEmptySubsequences: true)
			guard isOur, !parts.isEmpty else {
				return nil
			}
			parts.removeLast()
			let around = parts.isEmpty ? "" : parts.joined(separator: "::") + "::"
			return packageTypeID(named: rest, inPackage: around, from: scope, runtime)
		default:
			return nil
		}
	}

	// The type a package holds under a name; `prefix` is the name of the
	// package with the separator at its end, empty for the outermost one.
	func packageTypeID(named rest: String, inPackage prefix: String, from scope: ScopeID, _ runtime: borrowing Runtime) -> TypeID? {
		let full = prefix + rest
		// What the unit itself declares in the package goes first: the
		// runtime may not have been told yet, or may know a type of the
		// library under the same name. A type that belongs to a scope
		// alone is in no package.
		for written in prefix.isEmpty ? [rest] : [full, rest] {
			if !environment.isLexicalType(named: written, from: scope),
				let declared = environment.declaredClass(named: written, from: scope),
				runtime.types.name(of: declared) == full
			{
				return declared
			}
		}
		return namedType(full, runtime)
	}

	// The name of a package where it stands as a value. Returns false,
	// having emitted nothing, for a call that is no such name.
	@inline(never)
	mutating func emitPackageTerm(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		if let type = typeOfNamedPackage(call, runtime) {
			if call.name.parts.count == 2, call.name.parts[0] == "GLOBAL" || packagePrefix(of: lexicalScope).isEmpty,
				environment.declaredClass(named: call.name.parts[1], from: lexicalScope) != type,
				let late = runtime.findRoutine(Runtime.outermostNameRoutineName)
			{
				// A type of the outermost package this unit does not
				// declare itself: a text compiled before the code gets
				// here may give the package another type of the name (a
				// role named like a class of the library), so what the
				// package holds is asked when the code runs.
				let mark = nextRegister
				let window = try allocate(at: position)
				let name = builder.constant(string: call.name.parts[1])
				builder.emit(.loadConst, window, name)
				setLine(position)
				builder.emitCallNative(late, window, argumentCount: 1)
				builder.emit(.move, target, window)
				release(to: mark)
				return true
			}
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
		if CodeGenerator.isBareName(call), call.name.parts.count == 1,
			let declared = environment.declaredClass(named: call.name.text, from: lexicalScope), runtime.isPackageObjectType(declared)
		{
			// A package declared with `my`: the type of that very
			// declaration, which the scope around it knows.
			let pooled = builder.constant(typeObject: declared)
			builder.emit(.loadConst, target, pooled)
			return true
		}
		guard let found = packageTerm(call, runtime) else {
			if CodeGenerator.isBareName(call), locate("&" + call.name.text) == nil,
				let declared = runtime.declaredPackageType(named: call.name.text)
			{
				// A package a unit before this one declared, or a text
				// compiled earlier: it holds nothing the name could be
				// found by, and is a package all the same.
				let pooled = builder.constant(typeObject: declared)
				builder.emit(.loadConst, target, pooled)
				return true
			}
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
		_ = try packageObject(of: package, &runtime)
	}

	// The type that stands for a declared package as a value, made and
	// told its kind the first time and the same one from then on.
	//
	// A package declared with `my` is a type of its own for each
	// declaration, and the scope around the declaration knows it under
	// the name as written; every other package is one type for its full
	// name, whichever unit declares it. Nil for a declaration that names
	// no package.
	mutating func packageObject(of package: PackageDeclaration, _ runtime: inout Runtime) throws -> TypeID? {
		let prefix = packagePrefix(of: package.body.scope)
		guard prefix.hasSuffix("::"), prefix.count > 2 else {
			return nil
		}
		let full = String(prefix.dropLast(2))
		let type: TypeID
		if package.scope == .my {
			type = try runtime.packageObjectType(
				named: full, isModule: package.keyword == .module, declaration: "\(package.nameRange.lowerBound) \(source.name)")
			if let outer = environment.parent(of: package.body.scope), package.name.parts.count == 1 {
				environment.setClass(type, named: package.name.text, in: outer)
			}
		} else if let declared = namedType(full, runtime), !runtime.isPackageObjectType(declared) {
			// A class of the same name declared since: the name stands
			// for the class.
			return declared
		} else {
			if environment.meetsPackageDeclaration(at: package.nameRange.lowerBound), runtime.isDeclaredModule(named: full),
				environment.declaresModule(named: full) || environment.hasContext
			{
				// A module keeps its name to itself in every scope of
				// the unit, and in a text compiled by code that runs
				// after the module was declared: a second package of
				// the name, whatever its kind, is refused.
				throw redeclaration(of: package.name.text, at: package.nameRange.lowerBound)
			}
			// A package that is only announced says nothing about its
			// kind yet: the declaration that writes it does.
			let isAnnounced = environment.isStubPackage(at: package.nameRange.lowerBound)
			type = try runtime.packageObjectType(named: full, isModule: isAnnounced ? nil : package.keyword == .module)
			if package.keyword == .module, !isAnnounced {
				environment.noteDeclaredModule(named: full)
			}
		}
		if package.keyword == .module, runtime.typeVersion(of: type) == nil {
			// An adverb a class would be refused for leaves the module
			// without what it says: the declaration itself has always
			// been taken with whatever adverbs it has.
			try? declareTypeVersion(package.adverbs, of: type, &runtime)
		}
		if package.keyword == .module {
			// The code in the block asks for its module by the scope.
			environment.noteModule(type, body: package.body.scope)
		}
		if package.export != nil, package.scope != .my, package.name.parts.count == 1,
			let outer = environment.parent(of: package.body.scope), case .package? = environment.kind(of: outer)
		{
			// A package the package around it exports: a scope that
			// imports from that package knows this one by its short
			// name, as it knows an exported class, through the type the
			// declaring scope has for it.
			environment.setClass(type, named: package.name.text, in: outer)
		}
		return type
	}

	// The type that stands for the nearest module around the place, with
	// the classes, roles and plain packages in between left out; nil
	// outside of every module.
	mutating func enclosingModuleType(_ runtime: inout Runtime) throws -> TypeID? {
		switch environment.nearestModule(from: lexicalScope) {
		case .type(let type)?:
			return type
		case .unit(let name)?:
			// The statement that makes the unit a module may be yet to
			// come for the code generated here: a routine is made at the
			// entry of the scope.
			return try runtime.packageObjectType(named: name.text, isModule: true)
		case nil:
			return nil
		}
	}

	// `$?MODULE`: the module around the place.
	@inline(never)
	mutating func emitCurrentModule(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let type = try enclosingModuleType(&runtime) else {
			throw SyntaxError(
				.custom(
					typeName: "X::Undeclared",
					fields: [SyntaxError.Field("what", .string("Variable")), SyntaxError.Field("symbol", .string("$?MODULE"))],
					message: "Variable '$?MODULE' is not declared."),
				at: position,
				in: source)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// A module keeps its name to itself: a second module, package or
	// class of the same name declared in the same scope is refused. A
	// plain package does not: a module or a class declared after it takes
	// the name over, with what the package holds. `blocks` are the
	// package blocks of one scope, in source order.
	func refuseRedeclaredModules(_ blocks: [Expr]) throws {
		var modules: Set<String> = []
		for expression in blocks {
			switch expression.kind {
			case .package(let package):
				let key = (package.scope == .my ? "my " : "") + package.name.text
				if modules.contains(key) {
					throw redeclaration(of: package.name.text, at: package.nameRange.lowerBound)
				}
				// A module that only says it is still to be written
				// leaves its name to the declaration that writes it.
				if package.keyword == .module, !environment.isStubPackage(at: package.nameRange.lowerBound) {
					modules.insert(key)
				}
			case .classDeclaration(let declaration):
				let key = (declaration.scope == .my ? "my " : "") + declaration.name.text
				if modules.contains(key) {
					throw redeclaration(of: declaration.name.text, at: declaration.nameRange.lowerBound)
				}
			default:
				break
			}
		}
	}

	// The error of a name declared a second time.
	func redeclaration(of name: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Redeclaration",
				fields: [SyntaxError.Field("symbol", .string(name))],
				message: "Redeclaration of symbol '\(name)'."),
			at: position,
			in: source)
	}

	// The value of `package P { … }` where it stands, behind its block:
	// the package.
	@inline(never)
	mutating func emitPackageValue(_ package: PackageDeclaration, into target: Register, _ runtime: inout Runtime) throws {
		guard let type = try packageObject(of: package, &runtime) else {
			return
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
	}

	// `unit module M:ver<1>;`: the rest of the unit is the body of the
	// package, which is told its kind and what its adverbs say here, as
	// the declaration with a block is.
	@inline(never)
	mutating func emitUnitDeclaration(_ declaration: UnitDeclaration, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		let full = declaration.name.text
		if let declared = namedType(full, runtime), !runtime.isPackageObjectType(declared) {
			return
		}
		let type = try runtime.packageObjectType(named: full, isModule: declaration.keyword == .module)
		if declaration.keyword == .module, runtime.typeVersion(of: type) == nil {
			try? declareTypeVersion(declaration.adverbs, of: type, &runtime)
		}
		if let export = declaration.export, let module = exportingModule {
			// The module hands itself out under its own name.
			try emitTypeExport(
				of: module, package: "", name: declaration.name.parts.last ?? full, tags: export.tags, type: type, at: position, &runtime)
		}
	}

	// `$?PACKAGE` in a package or a module, and outside of all of them:
	// the type that stands for the package around the place; `GLOBAL`
	// where there is none.
	@inline(never)
	mutating func emitEnclosingPackage(named name: Name?, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var full = packagePrefix(of: lexicalScope)
		if full.hasSuffix("::") {
			full.removeLast(2)
		}
		var type: TypeID
		if full.isEmpty {
			type = try runtime.packageObjectType(named: Runtime.globalPackageName)
		} else if let name, name.parts.count == 1, let declared = environment.declaredClass(named: name.text, from: lexicalScope),
			runtime.types.name(of: declared) == full
		{
			// Declared with `my`, or a class by now.
			type = declared
		} else if let declared = namedType(full, runtime) {
			type = declared
		} else {
			type = try runtime.packageObjectType(named: full)
		}
		if runtime.types.typeObject(of: type).isNull {
			type = try runtime.packageObjectType(named: full.isEmpty ? Runtime.globalPackageName : full)
		}
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, target, pooled)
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
		if lookup.adverbs.count == 1, package == "GLOBAL" || package == "OUR",
			lookup.adverbs[0].key == "exists" || lookup.adverbs[0].key == "delete",
			let variable = CodeGenerator.variable(named: symbol, range: lookup.symbolRange), variable.twigil == nil
		{
			// A name with a sigil: a variable of the package.
			let qualified = Variable(sigil: variable.sigil, name: package + "::" + variable.name, range: lookup.symbolRange)
			try emitPackageVariableAdverb(
				lookup.adverbs[0], named: packageVariableKey(qualified), at: position, into: target, &runtime)
			return
		}
		guard lookup.adverbs.count == 1, lookup.adverbs[0].key == "exists", package == "GLOBAL" || package == "OUR" || package == "MY",
			let first = symbol.unicodeScalars.first, first == "_" || first.properties.isAlphabetic
		else {
			throw notYetImplemented(
				"The adverb ':\(lookup.adverbs[0].key)' on a lookup in the pseudo-package '\(package)'", at: lookup.adverbs[0].keyRange.lowerBound)
		}
		var exists = false
		// A package declared with `my` is a name of its scope and of no
		// package: the scope knows the type that stands for it, which is
		// how such a declaration is told from every other.
		var isLexicalPackage = false
		if let declared = environment.declaredClass(named: symbol, from: lexicalScope), runtime.isPackageObjectType(declared) {
			isLexicalPackage = true
		}
		switch package {
		case "MY":
			exists = typeID(named: symbol, runtime) != nil || environment.packageName(symbol, usedAt: position, from: lexicalScope) != nil
		case _ where isLexicalPackage:
			exists = false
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

	// MARK: Variables of packages

	// Whether the unit binds a variable of a package that goes by this
	// name, as far as its text tells (`$Foo::x := …`, `OUR::<$x> := …`).
	// The names are compared without their packages: which package `OUR`
	// is depends on the place, and a name looked up once too often costs
	// little. `key` is the full name with its sigil.
	func bindsPackageVariable(_ key: String) -> Bool {
		guard !boundNames.isEmpty, let parts = Runtime.packageAndKey(ofVariable: key) else {
			return false
		}
		if boundNames.contains(parts.key) {
			return true
		}
		for name in boundNames where name.contains("::") {
			if let other = Runtime.packageAndKey(ofVariable: name), other.key == parts.key {
				return true
			}
		}
		return false
	}

	// A variable of a package, as it is. The name is resolved here, once,
	// to the container, which the code then holds as a constant: that is
	// what makes such a variable as cheap as one of a scope. A name the
	// unit itself binds somewhere stands for different containers over
	// time and is looked up each time the code runs.
	//
	// `key` is the full name with its sigil, as the runtime keeps it
	// (`packageVariableKey`).
	@inline(never)
	mutating func emitPackageVariable(named key: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if bindsPackageVariable(key), let native = runtime.findRoutine(Runtime.packageVariableRoutineName) {
			let mark = nextRegister
			let window = try allocate(at: position)
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
			builder.emitCallNative(native, window, argumentCount: 1)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}
		let isDeclared = environment.declaresPackageVariable(key)
		let isKnown = isDeclared || (runtime.existingGlobalVariable(key) != nil && !runtime.isOnlyMentioned(key))
		if !isKnown, let native = runtime.findRoutine(Runtime.packageVariableRoutineName) {
			// Nothing declares the variable as far as anyone knows: the
			// name alone must not make one the package shows, and what
			// the name stands for may still be settled through the table
			// of the package. It is looked up each time the code runs.
			// The table of variables has it from here on, as it has every
			// variable that is named, unseen.
			_ = runtime.mentionedPackageVariable(key)
			// Where the code stores into the variable, the name declares
			// it when that code runs: the package shows it from then on,
			// also through a table somebody took before. The second
			// argument says so.
			let stores = storedPackagePlaces.contains(position)
			let mark = nextRegister
			let window = try allocate(stores ? 2 : 1, at: position)
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
			if stores {
				builder.emitLoadBool(window.advanced(by: 1), true)
			}
			builder.emitCallNative(native, window, argumentCount: stores ? 2 : 1)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}
		let container = runtime.globalVariable(key)
		if isDeclared {
			runtime.confirmPackageVariable(key)
		}
		let pooled = builder.constant(rooted: container)
		builder.emit(.loadConst, target, pooled)
	}

	// `$Foo::x := value`, `$OUR::x := value`: the package has the name
	// stand for the value from now on, for its table and for every lookup
	// of the name after this one. `variable` is the target as written,
	// for what its sigil asks of the value.
	@inline(never)
	mutating func emitPackageVariableBinding(
		named key: String, _ variable: Variable, _ binding: Binding, into target: Register, _ runtime: inout Runtime
	) throws {
		let position = binding.operatorRange.lowerBound
		guard let native = runtime.findRoutine(Runtime.bindPackageVariableRoutineName) else {
			throw notYetImplemented("Binding to the variable '\(variable.text)'", at: position)
		}
		// The package exists from here on for the code compiled after this
		// place, as it does once any of its variables is named.
		_ = runtime.globalVariable(key)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		// The value as it is: a container makes both names one variable.
		try emitExpression(binding.value, into: window.advanced(by: 1), &runtime)
		setLine(position)
		try emitSigilBindingCheck(variable, window.advanced(by: 1), at: position, &runtime)
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `our Int %h`: the hash variable of the package, which holds its
	// values to the type from here on. The package keeps one hash for the
	// name, which may exist already; it is given the descriptor the
	// declaration stands for while the code is generated.
	@inline(never)
	mutating func emitGlobalTypedHash(
		_ key: String, _ type: TypeConstraint, name: String, into register: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard type.native == nil, declaredLateType(type) == nil else {
			throw notYetImplemented("Variables of this kind declared with the type '\(type.name.text)'", at: type.range.lowerBound)
		}
		let types = try declaredVariableTypes(type, &runtime)
		let initial = Value.object(runtime.types.typeObject(of: types.initial))
		let descriptor = runtime.makeDescriptor(
			constraint: types.constraint, defaultValue: initial, name: name,
			definedness: type.coercionSource != nil ? .any : CodeGenerator.descriptorDefinedness(of: type))
		// Held by the scope of roots of the whole generation until the
		// hash refers to it.
		runtime.heap.protect(.object(descriptor))
		let container = runtime.globalVariable(key)
		guard runtime.retypeValues(ofHash: container, with: descriptor) else {
			throw notYetImplemented("A type of values on a package variable that is in use already", at: type.range.lowerBound)
		}
		let pooled = builder.constant(rooted: container)
		builder.emit(.loadConst, register, pooled)
	}

	// `my Int $C::x = 1`, `state $B::x`: a declaration whose variable is
	// named with its package. No scope gets a name: the variable is the
	// one of the package, which the declaration holds to its type, and
	// every use of it is written with the package too. The initializer of
	// one declared with `state` runs the first time the code gets here.
	@inline(never)
	mutating func emitPackageVariableDeclaration(_ declaration: VariableDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let variable = declaration.variable
		guard variable.twigil == nil, declaration.traits.isEmpty, declaration.export == nil,
			!variable.name.hasPrefix(CodeGenerator.processPackageName + "::"), CodeGenerator.pseudoPath(ofName: variable.name) == nil
		else {
			throw notYetImplemented("Traits on a variable declared with the name of its package", at: position)
		}
		let key = packageVariableKey(variable)
		if let type = declaration.type {
			switch variable.sigil {
			case .array:
				try emitGlobalTypedArray(key, type, name: variable.text, into: target, at: position, &runtime)
			case .hash:
				try emitGlobalTypedHash(key, type, name: variable.text, into: target, at: position, &runtime)
			default:
				try emitGlobalTypedScalar(key, type, name: variable.text, into: target, at: position, &runtime)
			}
		} else {
			try emitPackageVariable(named: key, at: position, into: target, &runtime)
		}
		guard let initializer = declaration.initializer else {
			return
		}
		var done: Label?
		if declaration.scope == .state {
			done = try emitOnceGuard(at: position, &runtime)
		}
		let place = Expr(kind: .variable(variable), range: variable.range)
		let mark = nextRegister
		let scratch = try allocate(at: position)
		switch initializer {
		case .assign(let value):
			let stored = Assignment(
				kind: variable.sigil == .scalar || variable.sigil == .code ? .item : .list, target: place, value: value,
				operatorRange: SourceRange(variable.range.upperBound, variable.range.upperBound))
			try emitAssignmentExpression(
				Expr(kind: .assignment(stored), range: SourceRange(variable.range.lowerBound, value.range.upperBound)),
				into: scratch, &runtime)
		case .bind(let value):
			let bound = Binding(target: place, value: value, operatorRange: SourceRange(variable.range.upperBound, variable.range.upperBound))
			try emitBinding(bound, into: scratch, &runtime)
		}
		release(to: mark)
		if let done {
			builder.bind(done)
		}
		// The variable as it is now: a binding may have changed what the
		// name stands for.
		try emitVariableExpression(place, into: target, &runtime)
	}

	// The variable a lookup in `OUR` or `GLOBAL` names, as one written
	// with the package in front of its name; nil for a name without a
	// sigil or with a twigil.
	func stashPackageVariable(_ lookup: PackageLookup) -> Variable? {
		guard let variable = CodeGenerator.variable(named: lookup.symbol, range: lookup.symbolRange), variable.twigil == nil else {
			return nil
		}
		return Variable(sigil: variable.sigil, name: lookup.package.text + "::" + variable.name, range: lookup.symbolRange)
	}

	// `OUR::<$x>`, `GLOBAL::<&f>`, `PROCESS::<$IN>`, `OUR::<Type>`: what a
	// package with variables of its own holds under a name written out.
	// Returns false, having emitted nothing, for any other package.
	@inline(never)
	mutating func emitStashPackageLookup(_ lookup: PackageLookup, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let package = lookup.package.text
		guard CodeGenerator.stashPseudoPackages.contains(package) else {
			return false
		}
		guard let variable = stashPackageVariable(lookup) else {
			guard CodeGenerator.variable(named: lookup.symbol, range: lookup.symbolRange) == nil else {
				throw notYetImplemented("Names with a twigil in the package '\(package)'", at: position)
			}
			// A name without a sigil: a type or a package, as where the
			// name is written with the package in front of it.
			let end = lookup.symbolRange.upperBound
			let call = Call(
				name: Name(parts: [package, lookup.symbol]), nameRange: lookup.symbolRange,
				arguments: ArgumentList(arguments: [], range: SourceRange(end, end)))
			try emitPackageRoutineCall(call, at: position, into: target, &runtime)
			return true
		}
		if package == CodeGenerator.processPackageName {
			return try emitProcessPackageVariable(variable, at: position, into: target, &runtime)
		}
		try emitPackageVariable(named: packageVariableKey(variable), at: position, into: target, &runtime)
		return true
	}

	// `OUR::<$x> := value`, `GLOBAL::<$x> := value`. Returns false, having
	// emitted nothing, for a lookup in any other package.
	@inline(never)
	mutating func emitStashPackageLookupBinding(_ lookup: PackageLookup, _ binding: Binding, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let package = lookup.package.text
		guard lookup.adverbs.isEmpty, package == "OUR" || package == "GLOBAL", let variable = stashPackageVariable(lookup) else {
			return false
		}
		try emitPackageVariableBinding(named: packageVariableKey(variable), variable, binding, into: target, &runtime)
		return true
	}

	// `OUR::<$x>:exists`, `GLOBAL::<$x>:delete`: the question put to the
	// package when the code runs, or the variable taken out of it. The
	// adverb is computed first and may turn the question round
	// (`:!exists`) or leave the variable where it is (`:!delete`).
	@inline(never)
	mutating func emitPackageVariableAdverb(
		_ adverb: PairLiteral, named key: String, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		let removes = adverb.key == "delete"
		let routine = removes ? Runtime.removePackageVariableRoutineName : Runtime.packageVariableExistsRoutineName
		guard let native = runtime.findRoutine(routine) else {
			throw notYetImplemented("The adverb ':\(adverb.key)' on a lookup in a package", at: adverb.keyRange.lowerBound)
		}
		let mark = nextRegister
		let flag = try allocate(at: position)
		try emitValue(adverb.value, into: flag, &runtime)
		let window = try allocate(at: position)
		let other = builder.newLabel()
		let done = builder.newLabel()
		setLine(position)
		if removes {
			builder.emitJump(.jumpIfFalse, flag, to: other)
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
			builder.emitCallNative(native, window, argumentCount: 1)
			builder.emit(.move, target, window)
			builder.emitJump(to: done)
			builder.bind(other)
			if let reader = runtime.findRoutine(Runtime.packageVariableRoutineName) {
				// Looked up when this is reached: naming the variable
				// here would make it.
				builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
				builder.emitCallNative(reader, window, argumentCount: 1)
				builder.emit(.move, target, window)
			} else {
				try emitPackageVariable(named: key, at: position, into: target, &runtime)
			}
			builder.bind(done)
			release(to: mark)
			return
		}
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emitJump(.jumpIfFalse, flag, to: other)
		builder.emit(.move, target, window)
		builder.emitJump(to: done)
		builder.bind(other)
		let absent = builder.newLabel()
		builder.emitJump(.jumpIfFalse, window, to: absent)
		builder.emitLoadBool(target, false)
		builder.emitJump(to: done)
		builder.bind(absent)
		builder.emitLoadBool(target, true)
		builder.bind(done)
		release(to: mark)
	}

	// Tells whether a call is a name written alone: no parentheses, no
	// arguments.
	static func isBareName(_ call: Call) -> Bool {
		call.arguments.arguments.isEmpty && call.arguments.range.count == 0 && !call.hasInvocantArgument
	}
}
