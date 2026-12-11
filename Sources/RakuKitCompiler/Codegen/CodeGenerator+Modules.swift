// The code generator: what a module exports, names without a sigil, and
// the parts of a signature that take an argument apart.
//
// Exports. The unit of a module tells the runtime what it exports while it
// runs, at the entry of the scope a declaration stands in: there the
// routine, the container or the type exists. Nothing is recorded while the
// unit is compiled.
//
// Names without a sigil. Such a name stands for a value, or for the
// container the value came in. It is kept in a cell, like a variable the
// program binds: the cell exists from the entry of the scope, the
// declaration fills it, and every use reads it. A closure made before the
// declaration ran shares the cell and sees the value afterwards. A
// constant is computed once, at the entry of its scope, after the
// routines and classes of the scope exist.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Exports

	// Emits the call that adds one declaration to the exports of a module.
	// `value` holds what is exported, as it is.
	@inline(never)
	mutating func emitExport(
		of module: String,
		package: String,
		name: String,
		kind: ExportKind,
		tags: [String],
		from value: Register,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let window = try allocate(6, at: position)
		let moduleName = builder.constant(string: module)
		builder.emit(.loadConst, window, moduleName)
		let packageName = builder.constant(string: package)
		builder.emit(.loadConst, window.advanced(by: 1), packageName)
		let exportName = builder.constant(string: name)
		builder.emit(.loadConst, window.advanced(by: 2), exportName)
		builder.emitLoadInt(window.advanced(by: 3), Int64(kind.rawValue))
		let tagNames = builder.constant(string: tags.joined(separator: ","))
		builder.emit(.loadConst, window.advanced(by: 4), tagNames)
		builder.emit(.move, window.advanced(by: 5), value)
		setLine(position)
		builder.emitCallNative(runtime.moduleIntrinsics.exportSymbol, window, argumentCount: 6)
		release(to: mark)
	}

	// Exports a type a module declares, a class, a role or a subset: what
	// is handed over is its type object, and the importing scope knows the
	// type under the short name.
	@inline(never)
	mutating func emitTypeExport(
		of module: String,
		package: String,
		name: String,
		tags: [String],
		type: TypeID,
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let holder = try allocate(at: position)
		let pooled = builder.constant(typeObject: type)
		builder.emit(.loadConst, holder, pooled)
		try emitExport(of: module, package: package, name: name, kind: .type, tags: tags, from: holder, at: position, &runtime)
		release(to: mark)
	}

	// The package a scope belongs to, as an export names it: without the
	// separator at its end.
	func exportPackage(of scope: ScopeID) -> String {
		var package = packagePrefix(of: scope)
		if package.hasSuffix("::") {
			package.removeLast(2)
		}
		return package
	}

	// Hands what a scope of a module's unit declares for export to the
	// runtime: its routines, its `our` variables and its classes, roles
	// and subsets, and then those of the packages whose blocks stand in
	// it. Called at the
	// entry of the unit, when all of them exist. Constants are exported
	// where they are computed; see `emitConstants`.
	//
	// The candidates of a `multi` share one name and one routine; the
	// tags of all of them add up.
	@inline(never)
	mutating func emitModuleExports(of module: String, scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		let package = exportPackage(of: scope)
		var order: [String] = []
		var tagsByName: [String: [String]] = [:]
		for declaration in TreeSurvey.routines(in: statements) {
			guard let name = declaration.name?.text else {
				continue
			}
			var tags = declaration.export?.tags
			if tags == nil, declaration.scope == .our, scope == environment.unitScope, !environment.hasUnitPackage {
				// The older way to export, kept until every module shipped
				// with the library says `is export`: an `our` routine of a
				// unit that is not the body of a package.
				tags = [ExportTrait.defaultTag]
			}
			guard let tags else {
				continue
			}
			if tagsByName[name] == nil {
				order.append(name)
				tagsByName[name] = []
			}
			for tag in tags where !(tagsByName[name]?.contains(tag) ?? false) {
				tagsByName[name]?.append(tag)
			}
		}
		for name in order {
			guard let home = variableRegisters[scope]?["&" + name] else {
				continue
			}
			try emitExport(
				of: module, package: package, name: "&" + name, kind: .routine, tags: tagsByName[name] ?? [], from: home,
				at: position, &runtime)
		}
		if scope == environment.unitScope, tagsByName["EXPORT"] == nil, let home = variableRegisters[scope]?["&EXPORT"] {
			// The routine a module computes its exports with: exported
			// under no tag, which is how the runtime knows it.
			try emitExport(of: module, package: "", name: "&EXPORT", kind: .routine, tags: [], from: home, at: position, &runtime)
		}
		for declaration in TreeSurvey.exportedVariables(in: statements) {
			let name = declaration.variable.text
			guard let export = declaration.export, let home = variableRegisters[scope]?[name] else {
				continue
			}
			let mark = nextRegister
			let holder = try allocate(at: position)
			// A variable the program binds is read through its cell.
			emitLoad(.register(home), into: holder)
			if boxedVariables[scope]?.contains(name) ?? false {
				builder.emit(.decont, holder, holder)
			}
			try emitExport(of: module, package: package, name: name, kind: .variable, tags: export.tags, from: holder, at: position, &runtime)
			release(to: mark)
		}
		// The declarations of a role with several parameter lists share one
		// name and one type; like the candidates of a `multi`, they are
		// exported once, under the tags of all of them.
		var roleOrder: [TypeID] = []
		var roleNames: [UInt32: String] = [:]
		var roleTags: [UInt32: [String]] = [:]
		for expression in TreeSurvey.packageBlocks(in: statements) {
			guard case .roleDeclaration(let declaration) = expression.kind, let export = declaration.export,
				let type = roleTypes[declaration.nameRange.lowerBound]
			else {
				continue
			}
			let key = UInt32(type.raw)
			if roleTags[key] == nil {
				roleOrder.append(type)
				roleNames[key] = declaration.name.text
				roleTags[key] = []
			}
			for tag in export.tags where !(roleTags[key]?.contains(tag) ?? false) {
				roleTags[key]?.append(tag)
			}
		}
		for type in roleOrder {
			let key = UInt32(type.raw)
			try emitTypeExport(of: module, package: package, name: roleNames[key] ?? "", tags: roleTags[key] ?? [], type: type, at: position, &runtime)
		}
		for expression in TreeSurvey.packageBlocks(in: statements) {
			switch expression.kind {
			case .classDeclaration(let declaration):
				guard let export = declaration.export, let type = classTypes[declaration.nameRange.lowerBound] else {
					continue
				}
				try emitTypeExport(of: module, package: package, name: declaration.name.text, tags: export.tags, type: type, at: position, &runtime)
			case .subsetDeclaration(let declaration):
				guard let export = declaration.export, let type = subsetTypes[declaration.nameRange.lowerBound] else {
					continue
				}
				try emitTypeExport(of: module, package: package, name: declaration.name.text, tags: export.tags, type: type, at: position, &runtime)
			case .package(let declaration):
				// The registers of the block were taken at the entry of
				// the scope around it.
				try emitModuleExports(of: module, scope: declaration.body.scope, declaration.body.statements, at: position, &runtime)
			default:
				break
			}
		}
	}

	// MARK: Names without a sigil

	// Fills the cell of a name declared without a sigil (`my \x = …`) with
	// whatever its initializer is, container included.
	@inline(never)
	mutating func emitTermBinding(_ declaration: TermDeclaration, _ runtime: inout Runtime) throws {
		let position = declaration.nameRange.lowerBound
		// A type in front of the name is what the value has to fit; a
		// subset, a type with arguments or with `:D` is not checked yet.
		var wanted: TypeID? = nil
		if let type = declaration.type {
			guard type.arguments == nil, type.native == nil, type.definedness == nil,
				let found = typeID(named: type.name.text, runtime), runtime.types.subsetBase(of: found) == found
			else {
				throw notYetImplemented("The type '\(type.text)' on a name without a sigil", at: position)
			}
			wanted = found
		}
		guard let location = locate(declaration.name) else {
			throw internalError("The name '\(declaration.name)' has no storage", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		switch declaration.initializer {
		case .assign(let value), .bind(let value):
			try emitExpression(value, into: window.advanced(by: 1), &runtime)
		}
		setLine(position)
		if let wanted {
			// The fourth argument says that the failure is of a binding,
			// not of a parameter.
			let check = try allocate(4, at: position)
			builder.emit(.move, check, window.advanced(by: 1))
			let typeObject = builder.constant(typeObject: wanted)
			builder.emit(.loadConst, check.advanced(by: 1), typeObject)
			let name = builder.constant(string: declaration.name)
			builder.emit(.loadConst, check.advanced(by: 2), name)
			builder.emitLoadBool(check.advanced(by: 3), true)
			builder.emitCallNative(runtime.intrinsics.checkParameterType, check, argumentCount: 4)
		}
		// The cell itself, from the register or from the captures.
		emitLoad(location, into: window)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		release(to: mark)
	}

	// MARK: Constants

	// The name a constant is found under, with its sigil if it has one;
	// nil for a constant without a name.
	static func constantName(_ declaration: ConstantDeclaration) -> String? {
		switch declaration.target {
		case .term(let name, _):
			return name
		case .variable(let variable):
			return variable.text
		case .anonymous:
			return nil
		}
	}

	// The cell that holds the value of a constant, a constant of the code
	// object, and the code that fills it: once for the code object, the
	// first time control gets here, however often the scope of the
	// constant is entered afterwards. So the initializer runs once, and
	// every closure of the code sees the one value.
	//
	// `position` is where the declaration stands; a declaration is asked
	// for once at the entry of its scope, and what is asked for again is
	// the cell made then.
	@inline(never)
	mutating func constantCell(of declaration: ConstantDeclaration, at position: Int, _ runtime: inout Runtime) throws -> Value {
		let cell = reserveConstantCell(at: position, &runtime)
		if computedConstants.contains(position) {
			return cell
		}
		computedConstants.insert(position)
		guard let native = runtime.findRoutine(Runtime.constantValueRoutineName) else {
			throw notYetImplemented("Constants", at: position)
		}
		var shape: Int64 = 0
		var name = ""
		switch declaration.target {
		case .term(let written, _):
			name = written
		case .variable(let variable):
			name = variable.text
			shape = variable.sigil == .array ? 1 : (variable.sigil == .hash ? 2 : 0)
		case .anonymous(let sigil):
			name = sigil.rawValue
			shape = sigil == .array ? 1 : (sigil == .hash ? 2 : 0)
		}
		let skip = try emitOnceGuard(at: position, &runtime)
		let mark = nextRegister
		// The cell, and above it the arguments of the call that makes the
		// value; the first of them comes back as the value.
		let window = try allocate(5, at: position)
		let value = window.advanced(by: 1)
		switch declaration.initializer {
		case .assign(let initial), .bind(let initial):
			// As it is: whether the value came in a container is for the
			// routine to see, which takes it out.
			try emitExpression(initial, into: value, &runtime)
		}
		builder.emitLoadInt(window.advanced(by: 2), shape)
		if let type = declaration.type {
			if type.arguments != nil {
				// A type with arguments is computed where it stands, like
				// the same type written as a term.
				var bare = type
				bare.definedness = nil
				try emitParameterizedType(bare, into: window.advanced(by: 3), &runtime)
			} else {
				guard type.native == nil, let found = typeID(named: type.name.text, runtime) else {
					throw notYetImplemented("The type '\(type.text)' on a constant", at: type.range.lowerBound)
				}
				let wanted = builder.constant(typeObject: found)
				builder.emit(.loadConst, window.advanced(by: 3), wanted)
			}
		} else {
			builder.emit(.loadNil, window.advanced(by: 3))
		}
		let written = builder.constant(string: name)
		builder.emit(.loadConst, window.advanced(by: 4), written)
		setLine(position)
		builder.emitCallNative(native, value, argumentCount: 4)
		let pooled = builder.constant(rooted: cell)
		builder.emit(.loadConst, window, pooled)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		if declaration.scope != .my, let key = packageConstantKey(of: declaration) {
			// A constant that is not declared with `my` belongs to the
			// package around it as well: a name written with the package
			// finds it there. The call above left the value in place.
			let container = runtime.globalVariable(key)
			let home = builder.constant(rooted: container)
			builder.emit(.loadConst, window, home)
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		}
		release(to: mark)
		builder.bind(skip)
		return cell
	}

	// The cell of the constant declared at a position, made the first
	// time it is asked for. No code is emitted: a name can be given the
	// cell before the constant is computed.
	mutating func reserveConstantCell(at position: Int, _ runtime: inout Runtime) -> Value {
		if let made = constantCells[position] {
			return made
		}
		let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		// Held by the scope of roots of the whole generation.
		runtime.heap.protect(cell)
		constantCells[position] = cell
		return cell
	}

	// The name the package around a constant keeps it under: the name with
	// its packages, and in front of it the sigil of a constant declared
	// with `$` or `&`, which is found like a variable or a routine of the
	// package. Nil for a constant without a name, and for one with `@` or
	// `%`, which a package has no place for yet.
	func packageConstantKey(of declaration: ConstantDeclaration) -> String? {
		let prefix = packagePrefix(of: lexicalScope)
		switch declaration.target {
		case .term(let name, _):
			return prefix + name
		case .variable(let variable):
			guard variable.sigil == .scalar || variable.sigil == .code else {
				return nil
			}
			return variable.sigil.rawValue + prefix + variable.name
		case .anonymous:
			return nil
		}
	}

	// The name a package keeps a constant under, for a name written with
	// its package (`P::yak`). A package declared inside another is named,
	// in there, by its own name alone.
	func packageTermKey(_ name: Name) -> String {
		var parts = name.parts
		if parts.count > 2 && parts[0] == "GLOBAL" {
			parts.removeFirst()
		} else if parts.count > 1, let prefix = environment.packagePrefix(ofPackageNamed: parts[0], from: lexicalScope) {
			parts.removeFirst()
			return prefix + parts.joined(separator: "::")
		}
		return parts.joined(separator: "::")
	}

	// Gives the names of the constants a scope declares their cells, at
	// the entry of the scope and before anything else of it is made: a
	// routine of the scope is a closure made at the entry too, and what it
	// captures of a constant has to be the cell the constant is computed
	// into.
	@inline(never)
	mutating func emitConstantHomes(_ statements: [Statement], in registers: [String: Register], _ runtime: inout Runtime) {
		for expression in TreeSurvey.constants(in: statements) {
			guard case .constantDeclaration(let declaration) = expression.kind,
				let name = CodeGenerator.constantName(declaration), let home = registers[name]
			else {
				continue
			}
			let cell = reserveConstantCell(at: expression.range.lowerBound, &runtime)
			let pooled = builder.constant(rooted: cell)
			builder.emit(.loadConst, home, pooled)
		}
	}

	// Computes the constants a scope declares, at its entry, in the order
	// they are written, and exports those the unit of a module marks. The
	// names have their cells already; see `emitConstantHomes`.
	@inline(never)
	mutating func emitConstants(of scope: ScopeID, _ statements: [Statement], _ runtime: inout Runtime) throws {
		for expression in TreeSurvey.constants(in: statements) {
			guard case .constantDeclaration(let declaration) = expression.kind else {
				continue
			}
			let position = expression.range.lowerBound
			let cell = try constantCell(of: declaration, at: position, &runtime)
			guard let name = CodeGenerator.constantName(declaration) else {
				continue
			}
			guard let export = declaration.export, let module = exportingModule else {
				continue
			}
			let mark = nextRegister
			let holder = try allocate(at: position)
			let pooled = builder.constant(rooted: cell)
			builder.emit(.loadConst, holder, pooled)
			builder.emit(.decont, holder, holder)
			try emitExport(
				of: module, package: exportPackage(of: scope), name: name, kind: .constant, tags: export.tags,
				from: holder, at: position, &runtime)
			release(to: mark)
		}
	}

	// The declaration of a constant where it stands: the value it has had
	// since the entry of its scope.
	@inline(never)
	mutating func emitConstantDeclaration(_ declaration: ConstantDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let cell = try constantCell(of: declaration, at: position, &runtime)
		let pooled = builder.constant(rooted: cell)
		builder.emit(.loadConst, target, pooled)
		builder.emit(.decont, target, target)
	}

	// The declaration of a name without a sigil where it stands: `my \x`
	// is given its value here. The value of the term is what the name
	// stands for.
	@inline(never)
	mutating func emitTermDeclaration(_ declaration: TermDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		try emitTermBinding(declaration, &runtime)
		try emitTermName(declaration.name, at: position, into: target, &runtime)
	}

	// A use of a name declared without a sigil: what its cell holds, as
	// it is.
	@inline(never)
	mutating func emitTermName(_ name: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if locate(name) == nil, name.contains("::") {
			// A constant named with its package: what the package holds
			// under the name when the code runs.
			var parts: [String] = []
			for part in name.split(separator: ":", omittingEmptySubsequences: true) {
				parts.append(String(part))
			}
			let container = runtime.globalVariable(packageTermKey(Name(parts: parts)))
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, target, pooled)
			builder.emit(.decont, target, target)
			return
		}
		guard let location = locate(name) else {
			if let prefix = environment.packagePrefix(ofTerm: name, from: lexicalScope) {
				// A constant declared in a block that is closed here: it
				// belongs to its package, which holds what it was given.
				let container = runtime.globalVariable(prefix + name)
				let pooled = builder.constant(rooted: container)
				builder.emit(.loadConst, target, pooled)
				builder.emit(.decont, target, target)
				return
			}
			for key in [packagePrefix(of: lexicalScope) + name, name] {
				// A constant a package got from code that has run
				// already, named in a text compiled while the program
				// runs.
				if let container = runtime.existingGlobalVariable(key), runtime.heap.isDefined(container) {
					let pooled = builder.constant(rooted: container)
					builder.emit(.loadConst, target, pooled)
					builder.emit(.decont, target, target)
					return
				}
			}
			throw notYetImplemented("The term '\(name)'", at: position)
		}
		emitLoad(location, into: target)
		// A name a `use` brought in is its value, which reads as itself.
		builder.emit(.decont, target, target)
	}

	// A parameter written without a sigil keeps its argument as it was
	// passed, in a cell like every such name.
	@inline(never)
	mutating func emitSigillessParameter(_ name: SigillessName, _ register: Register, scope: ScopeID, _ runtime: inout Runtime) throws {
		let position = name.range.lowerBound
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name.name)
		builder.emit(.newScalar, window, cell)
		builder.emit(.move, window.advanced(by: 1), register)
		builder.emit(.move, register, window)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		release(to: mark)
		variableRegisters[scope]?[name.name] = register
	}

	// MARK: Sub-signatures

	// Takes the value of a parameter apart: every parameter of the
	// sub-signature, all of which are named, gets the part of that name.
	// The call has bound the outer parameter and checked its type; this
	// runs behind it, in the code of the callee.
	//
	// The variables of the sub-signature are variables of the function's
	// scope. They get their containers here, in front of the entry of that
	// scope, which then finds them made. The registers taken on the way
	// are kept: there are two for each part.
	@inline(never)
	mutating func emitSubSignature(_ signature: Signature, of value: Register, scope: ScopeID, _ runtime: inout Runtime) throws {
		for parameter in signature.parameters {
			let position = parameter.range.lowerBound
			guard case .named(let names) = parameter.kind, let part = names.first else {
				throw notYetImplemented("A parameter that is not named in a sub-signature", at: position)
			}
			var home: Register?
			if let variable = parameter.variable {
				// A variable with `&` holds code the way one with `$`
				// holds any value: in a container.
				guard variable.sigil == .scalar || variable.sigil == .code, variable.twigil == nil else {
					throw notYetImplemented("The variable '\(variable.text)' in a sub-signature", at: position)
				}
				let register = try allocate(at: position)
				let type = try parameterType(parameter, runtime)
				let descriptor = builder.constant(descriptorWithConstraint: type ?? .mu, defaultType: type ?? .any, name: variable.text)
				builder.emit(.newScalar, register, descriptor)
				variableRegisters[scope]?[variable.text] = register
				home = register
			}
			let window = try allocate(2, at: position)
			builder.emit(.move, window, value)
			let pooled = builder.constant(string: part)
			builder.emit(.loadConst, window.advanced(by: 1), pooled)
			setLine(position)
			builder.emitCallNative(runtime.moduleIntrinsics.unpackNamed, window, argumentCount: 2)
			if let home {
				// The container checks the type the parameter asks for.
				builder.emit(.assign, home, window)
			}
			if let nested = parameter.subSignature {
				try emitSubSignature(nested, of: window, scope: scope, &runtime)
			}
		}
	}
}
