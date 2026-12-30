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

	// The routines a package written in the program marks for export are
	// names of packages inside it: `A::EXPORT::ALL` holds every one of
	// them, and `A::EXPORT::<tag>` those of a tag. Each is bound there at
	// the entry of the scope it is declared in, when the routine exists;
	// the packages exist through what is in them. Nothing is emitted for
	// a scope without such a routine, and outside of every package.
	//
	// The candidates of a `multi` share one name and one routine; the
	// tags of all of them add up.
	@inline(never)
	mutating func emitPackageExportTable(of scope: ScopeID, _ routines: [RoutineDeclaration], at position: Int, _ runtime: inout Runtime) throws {
		var order: [String] = []
		var tagsByName: [String: [String]] = [:]
		for declaration in routines {
			guard let name = declaration.name?.text, let export = declaration.export else {
				continue
			}
			if tagsByName[name] == nil {
				order.append(name)
				tagsByName[name] = ["ALL"]
			}
			for tag in export.tags where !(tagsByName[name]?.contains(tag) ?? false) {
				tagsByName[name]?.append(tag)
			}
		}
		guard !order.isEmpty, let binder = runtime.findRoutine(Runtime.bindPackageVariableRoutineName) else {
			return
		}
		let package = exportPackage(of: scope)
		guard !package.isEmpty else {
			return
		}
		for name in order {
			guard let home = variableRegisters[scope]?["&" + name] else {
				continue
			}
			for tag in tagsByName[name] ?? [] {
				let key = "&" + package + "::EXPORT::" + tag + "::" + name
				let mark = nextRegister
				let window = try allocate(2, at: position)
				builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
				builder.emit(.move, window.advanced(by: 1), home)
				builder.emitCallNative(binder, window, argumentCount: 2)
				release(to: mark)
			}
		}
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
				// An `our` routine of a unit that is not the body of a
				// package is exported without the trait. The modules
				// shipped with the library all say `is export`; modules
				// of programs written for this rule still load through
				// it, so it stays.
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
			if let entry = environment.declaredOperator(routineNamed: name, in: scope) {
				// The routine of an operator: how the operator binds goes
				// along under the same tags, as a number the importing
				// unit asks the registry about.
				let mark = nextRegister
				let holder = try allocate(at: position)
				builder.emitLoadInt(holder, Int64(OperatorRegistry.shared.number(of: entry)))
				try emitExport(
					of: module, package: package, name: CompilerEnvironment.operatorExportPrefix + "&" + name, kind: .constant,
					tags: tagsByName[name] ?? [], from: holder, at: position, &runtime)
				release(to: mark)
			}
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
				if let export = declaration.export, let type = try packageObject(of: declaration, &runtime) {
					// `module M is export { }`: the package itself, under
					// its name as written.
					try emitTypeExport(of: module, package: package, name: declaration.name.text, tags: export.tags, type: type, at: position, &runtime)
				}
				// The registers of the block were taken at the entry of
				// the scope around it.
				try emitModuleExports(of: module, scope: declaration.body.scope, declaration.body.statements, at: position, &runtime)
			default:
				break
			}
		}
	}

	// MARK: Modules loaded when a statement is reached

	// `require Foo <&a $b>`, `require ::($name)`: loads the module when
	// the statement is reached and fills the names the statement
	// declared, which exist, empty, from the entry of the scope. The
	// value of the statement is the module.
	@inline(never)
	mutating func emitRequire(_ statement: UseStatement, into target: Register, _ runtime: inout Runtime) throws {
		let position = statement.targetRange.lowerBound
		guard let load = runtime.findRoutine(Runtime.requireRoutineName),
			let hand = runtime.findRoutine(Runtime.requiredSymbolRoutineName)
		else {
			throw notYetImplemented("The keyword 'require'", at: position)
		}
		let symbols = try CompilerEnvironment.requiredSymbols(of: statement, in: source)
		var written: String?
		if statement.computedName == nil, case .module(let name) = statement.target {
			written = name.text
		}
		let mark = nextRegister
		// The name, kept for the calls that hand the exports out, and
		// the module, kept for the value of the statement.
		let nameHome = try allocate(at: position)
		let module = try allocate(at: position)
		if let computed = statement.computedName {
			try emitValue(computed, into: nameHome, &runtime)
		} else if let written {
			let pooled = builder.constant(string: written)
			builder.emit(.loadConst, nameHome, pooled)
		} else {
			throw notYetImplemented("'require' of anything but a module", at: position)
		}
		let inner = nextRegister
		let window = try allocate(1 + symbols.count, at: position)
		builder.emit(.move, window, nameHome)
		var index = 1
		for symbol in symbols {
			let pooled = builder.constant(string: symbol)
			builder.emit(.loadConst, window.advanced(by: index), pooled)
			index += 1
		}
		setLine(position)
		builder.emitCallNative(load, window, argumentCount: 1 + symbols.count)
		builder.emit(.move, module, window)
		release(to: inner)
		if let written, environment.requireDeclaresModule(at: position) {
			// The name of the module is a name of the scope: from here on
			// it stands for the module.
			try emitRequiredName(written, from: module, at: position, &runtime)
		}
		for symbol in symbols {
			let pair = try allocate(2, at: position)
			builder.emit(.move, pair, nameHome)
			let pooled = builder.constant(string: symbol)
			builder.emit(.loadConst, pair.advanced(by: 1), pooled)
			builder.emitCallNative(hand, pair, argumentCount: 2)
			if symbol.hasPrefix("$") || symbol.hasPrefix("&") {
				guard let location = locate(symbol) else {
					throw internalError("The name '\(symbol)' has no storage", at: position)
				}
				// The variable of the scope takes what the module holds
				// under the name.
				let home = try materialize(location, at: position)
				builder.emit(.decont, pair, pair)
				builder.emit(.assign, home, pair)
			} else {
				try emitRequiredName(symbol, from: pair, at: position, &runtime)
			}
			release(to: inner)
		}
		builder.emit(.move, target, module)
		release(to: mark)
	}

	// Fills the cell of a name without a sigil that a `require` declared
	// with what `value` holds.
	mutating func emitRequiredName(_ name: String, from value: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let location = locate(name) else {
			throw internalError("The name '\(name)' has no storage", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		emitLoad(location, into: window)
		builder.emit(.move, window.advanced(by: 1), value)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		release(to: mark)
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
			// An initializer that catches an exception (`constant c = try
			// …`) needs somewhere to keep it. The function around made
			// such a place at its entry only for what its own statements
			// catch, and the initializer is not among them: it gets one
			// for itself, for as long as it runs.
			var borrowsErrorHome = false
			if hiddenError == nil, TreeSurvey.touchesErrorVariable([Statement(kind: .expression(initial), range: initial.range)]),
				locateRoutineVariable("$!") == nil
			{
				let home = try allocate(at: position)
				let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .nilType, name: "$!")
				builder.emit(.newScalar, home, descriptor)
				hiddenError = home
				borrowsErrorHome = true
			}
			defer {
				if borrowsErrorHome {
					hiddenError = nil
				}
			}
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
			// finds it there. The call above left the value in place. The
			// package has the name from here on, while the code is still
			// being generated, and the value once this code has run.
			let container = runtime.globalVariable(key)
			if key.hasPrefix("@") || key.hasPrefix("%"), let binder = runtime.findRoutine(Runtime.bindPackageVariableRoutineName) {
				// The package keeps a list or a hash as it is, and not in
				// a container: the name stands for the value of the
				// constant in place of the empty variable made above.
				// Whoever names the variable with its package afterwards
				// has to look it up when the code runs, as for a name the
				// unit binds.
				if let parts = Runtime.packageAndKey(ofVariable: key) {
					boundNames.insert(String(key.prefix(1)) + "OUR::" + parts.key.dropFirst())
				}
				builder.emitLoadInt(window, Int64(runtime.symbols.intern(key).id))
				builder.emitCallNative(binder, window, argumentCount: 2)
			} else {
				let home = builder.constant(rooted: container)
				builder.emit(.loadConst, window, home)
				builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
			}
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
	// with one, which is found like a variable or a routine of the
	// package. Nil for a constant without a name, and for one with a
	// twigil, which is no name of a package.
	func packageConstantKey(of declaration: ConstantDeclaration) -> String? {
		let prefix = packagePrefix(of: lexicalScope)
		switch declaration.target {
		case .term(let name, _):
			return prefix + name
		case .variable(let variable):
			guard variable.twigil == nil else {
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
		} else if parts.count > 2 && parts[0] == "OUR" {
			// `OUR` is the package the code stands in.
			parts.removeFirst()
			return packagePrefix(of: lexicalScope) + parts.joined(separator: "::")
		} else if parts.count > 1, let found = environment.packagePrefix(ofPackageLeading: parts, from: lexicalScope) {
			parts.removeFirst(found.count)
			return found.prefix + parts.joined(separator: "::")
		}
		return parts.joined(separator: "::")
	}

	// Gives the names of the constants a scope declares their cells, at
	// the entry of the scope and before anything else of it is made: a
	// routine of the scope is a closure made at the entry too, and what it
	// captures of a constant has to be the cell the constant is computed
	// into.
	@inline(never)
	mutating func emitConstantHomes(_ constants: [Expr], in registers: [String: Register], _ runtime: inout Runtime) {
		for expression in constants {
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

	// Gives the names of the constants a `BEGIN` declared in a scope their
	// cells, each filled with the value the construct gave while the unit
	// was read. The declaration ran in code of its own then, which this
	// code does not hold: the initializer is not run again.
	@inline(never)
	mutating func emitBeginConstantHomes(
		_ constants: [(declaration: Expr, value: CompileTimeValueID)], in registers: [String: Register], at position: Int,
		_ runtime: inout Runtime
	) throws {
		for entry in constants {
			guard case .constantDeclaration(let declaration) = entry.declaration.kind,
				let name = CodeGenerator.constantName(declaration), let home = registers[name],
				let value = environment.compileTimeValue(entry.value)
			else {
				continue
			}
			let cell = reserveConstantCell(at: entry.declaration.range.lowerBound, &runtime)
			let pooled = builder.constant(rooted: cell)
			builder.emit(.loadConst, home, pooled)
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.move, window, home)
			let given = builder.constant(rooted: value)
			builder.emit(.loadConst, window.advanced(by: 1), given)
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
			release(to: mark)
		}
	}

	// Computes the constants a scope declares, at its entry, in the order
	// they are written, and exports those the unit of a module marks. The
	// names have their cells already; see `emitConstantHomes`.
	@inline(never)
	mutating func emitConstants(of scope: ScopeID, _ constants: [Expr], _ runtime: inout Runtime) throws {
		for expression in constants {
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
			if let type = environment.enumOfImportedKey(name, from: lexicalScope) {
				// A key of an enumeration an `import` took from the block
				// of a package of this unit: the package of the
				// enumeration holds its value from the entry of that
				// block on.
				let home = runtime.enumerationPath(of: type) + "::" + name
				let container = runtime.globalVariable(home)
				let pooled = builder.constant(rooted: container)
				builder.emit(.loadConst, target, pooled)
				builder.emit(.decont, target, target)
				return
			}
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
		if handsContainersOut && !containerIsReadNext {
			// What the name was bound to goes on as it is, also to code
			// that reads containers by itself.
			builder.emit(.handOut, target)
		}
		containerIsReadNext = false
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
}
