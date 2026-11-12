// The code generator: everything that gets a frame of its own, and what
// goes with frames: calls, `return`, `try`, `die`, `END`.
//
// A routine, a block used as a value and an `END` block are each compiled to
// a code object of their own. What a program holds of them is a closure,
// made by the `closure` instruction where the block stands, or, for a named
// routine, at the entry of the scope that declares it.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	/// A nested function after its code has been generated.
	struct CompiledFunction {
		/// The code object; rooted for the rest of the generation.
		let code: ObjRef
		/// The variables of outer functions it captured, in the order of
		/// its capture indices.
		let captureNames: [String]
	}

	// MARK: Functions

	// What every function does before its first statement: the variables
	// and routines of its outermost scope, the register of `$/` for the
	// built-ins that match on its behalf, and somewhere to keep an
	// exception when it catches one and the program does not name `$!`.
	mutating func emitFunctionEntry(_ statements: [Statement], scope: ScopeID, at position: Int, _ runtime: inout Runtime) throws {
		try enterScope(scope, statements, at: position, &runtime)
		if let location = locateRoutineVariable("$/") {
			// A register taken here is never given back: it holds the
			// container for as long as the frame runs.
			builder.matchRegister = try materialize(location, at: position)
		}
		if TreeSurvey.touchesErrorVariable(statements), locateRoutineVariable("$!") == nil {
			let register = try allocate(at: position)
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .nilType, name: "$!")
			builder.emit(.newScalar, register, descriptor)
			hiddenError = register
		}
	}

	// Generates a nested function to its end and takes the function around
	// it up again.
	mutating func compileFunction(
		kind: FunctionKind,
		name: String,
		body: Block,
		signature: Signature?,
		closureType: TypeID,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		let position = body.range.lowerBound
		// A block takes its topic, and may be called without one. Other
		// functions take what their signature says.
		var parameterCount = 0
		if kind == .block {
			parameterCount = 1
		} else if kind == .routine, let signature {
			parameterCount = signature.parameters.count
		}

		enclosing.append(FunctionState(
			builder: builder,
			nextRegister: nextRegister,
			scopeChain: scopeChain,
			variableRegisters: variableRegisters,
			kind: functionKind,
			captureIndices: captureIndices,
			captureNames: captureNames,
			hiddenError: hiddenError
		))
		builder = CodeBuilder(name: name, parameterCount: parameterCount)
		builder.closureType = closureType
		builder.sourceName = source.name
		builder.currentLine = source.line(at: position)
		nextRegister = parameterCount
		scopeChain = []
		variableRegisters = [:]
		functionKind = kind
		captureIndices = [:]
		captureNames = []
		hiddenError = nil
		defer {
			if let outer = enclosing.popLast() {
				builder = outer.builder
				nextRegister = outer.nextRegister
				scopeChain = outer.scopeChain
				variableRegisters = outer.variableRegisters
				functionKind = outer.kind
				captureIndices = outer.captureIndices
				captureNames = outer.captureNames
				hiddenError = outer.hiddenError
			}
		}

		// Names the scope of the function starts out with.
		var placed: [String: Register] = [:]
		if kind == .routine, let signature {
			for (index, parameter) in signature.parameters.enumerated() {
				guard parameter.kind == .positional, !parameter.isOptional, parameter.defaultValue == nil, parameter.traits.isEmpty else {
					throw notYetImplemented("Parameters other than required positional ones", at: parameter.range.lowerBound)
				}
				var type = TypeID.any
				if let constraint = parameter.type {
					guard let found = typeID(named: constraint.name.text, runtime) else {
						throw notYetImplemented("The type '\(constraint.name.text)'", at: constraint.range.lowerBound)
					}
					type = found
				}
				builder.declareParameter(index, name: parameter.variable?.text ?? "", type: type)
				// A parameter is the value that was passed, not the
				// caller's variable: the register holds the content, which
				// cannot be assigned to. An array parameter is the array
				// itself. A scalar parameter takes its argument as one
				// item: a list passed to it stays one thing where a list
				// would otherwise give its elements.
				let register = Register(index)
				if parameter.variable?.sigil == .array {
					builder.emit(.decont, register, register)
				} else {
					builder.emit(.item, register, register, immediate: 0)
				}
				if let variable = parameter.variable {
					placed[variable.text] = register
				}
			}
		}
		if kind == .block {
			builder.optionalParameterCount = 1
			builder.declareParameter(0, name: "$_")
			if environment.usesOuter("$_", in: body.scope), let outerTopic = locateRoutineVariable("$_") {
				// The block has a topic of its own: its argument, or, when
				// it is called without one, the topic of the code around
				// it. The first register of the window keeps it.
				let window = try allocate(2, at: position)
				builder.emit(.move, window, Register(0))
				emitLoad(outerTopic, into: window.advanced(by: 1))
				builder.emitCallNative(runtime.intrinsics.blockTopic, window, argumentCount: 2)
				release(to: Int(window.index) + 1)
				placed["$_"] = window
			}
		}
		variableRegisters[body.scope] = placed

		let result = try allocate(at: position)
		try emitFunctionEntry(body.statements, scope: body.scope, at: position, &runtime)
		builder.emit(.loadNil, result)
		try emitStatements(body.statements, into: result, &runtime)
		leaveScope()
		// A routine gives back a value, not one of its variables; a list
		// it held as one item stays one item on the way out. A block gives
		// back what its last statement gave, as it is: a block that ends
		// in a variable hands out the variable, which the caller can
		// assign to.
		if kind == .routine {
			builder.emit(.item, result, result, immediate: 1)
		} else if kind != .block {
			builder.emit(.decont, result, result)
		}
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// Makes a closure of a compiled function in a register. The captures
	// are taken from the frame as it is when the instruction runs.
	mutating func emitClosure(_ function: CompiledFunction, into target: Register) {
		let pooled = builder.constant(rooted: .object(function.code))
		builder.emit(.closure, target, pooled)
	}

	// Gives a closure in `closure` its capture `index` anew: the value at
	// `location` as it is now.
	mutating func emitSetCapture(_ closure: Location, _ index: Int, from location: Location, at position: Int, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		emitLoad(closure, into: window)
		builder.emitLoadInt(window.advanced(by: 1), Int64(index))
		emitLoad(location, into: window.advanced(by: 2))
		builder.emitCallNative(runtime.intrinsics.setCapture, window, argumentCount: 3)
		release(to: mark)
	}

	// MARK: Routines of a scope

	// Tells whether the nearest routine of a name declared outside of a
	// scope is a set of `multi` candidates.
	func outerRoutineIsMulti(_ name: String, outside scope: ScopeID) -> Bool {
		var next = environment.parent(of: scope)
		while let candidate = next {
			if let multiplicity = environment.routineMultiplicity(named: name, in: candidate) {
				return multiplicity == .multi
			}
			next = environment.parent(of: candidate)
		}
		return false
	}

	// Makes the named routines a scope declares. They exist from the entry
	// of the scope on: a call may stand in front of the declaration, and
	// routines of one scope may call each other.
	//
	// The order is what makes that work without a second pass over the
	// code: first the dispatchers of `multi` names, then the closures of
	// single routines, then the candidates. Every routine finds the
	// dispatchers when its closure is made; a candidate finds everything.
	// What is left are single routines that capture a single routine made
	// at the same time or later, themselves included; those captures are
	// set once all the closures exist.
	mutating func emitRoutines(of scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		let declarations = TreeSurvey.routines(in: statements)
		if declarations.isEmpty {
			return
		}
		var homes: [String: Register] = [:]
		for declaration in declarations {
			guard let name = declaration.name?.text else {
				continue
			}
			guard let home = variableRegisters[scope]?["&" + name] else {
				throw internalError("Routine '\(name)' has no storage", at: declaration.body.range.lowerBound)
			}
			homes[name] = home
		}

		var dispatchers: Set<String> = []
		for declaration in declarations where declaration.multiplicity == .multi {
			guard let name = declaration.name?.text, let home = homes[name], !dispatchers.contains(name) else {
				continue
			}
			dispatchers.insert(name)
			let mark = nextRegister
			let window = try allocate(2, at: position)
			let pooled = builder.constant(string: name)
			builder.emit(.loadConst, window, pooled)
			var argumentCount = 1
			if outerRoutineIsMulti(name, outside: scope) {
				// The candidates declared here add to the ones visible
				// from outside, for this scope only. The name is looked up
				// as the code around this scope sees it.
				variableRegisters[scope]?["&" + name] = nil
				let outer = locate("&" + name)
				variableRegisters[scope]?["&" + name] = home
				if let outer {
					emitLoad(outer, into: window.advanced(by: 1))
					argumentCount = 2
				}
			}
			builder.emitCallNative(runtime.intrinsics.newDispatcher, window, argumentCount: argumentCount)
			builder.emit(.move, home, window)
			release(to: mark)
		}

		// The single routines in the order their closures are made.
		var made: [(name: String, home: Register, captureNames: [String])] = []
		for declaration in declarations where declaration.multiplicity == .single {
			guard let name = declaration.name?.text, let home = homes[name] else {
				continue
			}
			let function = try compileRoutine(declaration, &runtime)
			emitClosure(function, into: home)
			made.append((name: name, home: home, captureNames: function.captureNames))
		}
		for (order, routine) in made.enumerated() {
			for (index, captured) in routine.captureNames.enumerated() where captured.hasPrefix("&") {
				// Only a routine of this very scope can have been missing.
				guard let source = variableRegisters[scope]?[captured] else {
					continue
				}
				let later = made[order...].contains { "&" + $0.name == captured }
				if later {
					try emitSetCapture(.register(routine.home), index, from: .register(source), at: position, &runtime)
				}
			}
		}

		for declaration in declarations where declaration.multiplicity == .multi {
			guard let name = declaration.name?.text, let home = homes[name] else {
				continue
			}
			let function = try compileRoutine(declaration, &runtime)
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.move, window, home)
			emitClosure(function, into: window.advanced(by: 1))
			builder.emitCallNative(runtime.intrinsics.addCandidate, window, argumentCount: 2)
			release(to: mark)
		}
	}

	mutating func compileRoutine(_ declaration: RoutineDeclaration, _ runtime: inout Runtime) throws -> CompiledFunction {
		try compileFunction(
			kind: .routine,
			name: declaration.name?.text ?? "",
			body: declaration.body,
			signature: declaration.signature,
			closureType: .sub,
			&runtime
		)
	}

	// A routine declaration where it stands in an expression: a named
	// routine was made at the entry of its scope, an anonymous one is made
	// here.
	mutating func emitRoutineValue(_ declaration: RoutineDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let name = declaration.name?.text {
			guard let location = locate("&" + name) else {
				throw internalError("Routine '\(name)' has no storage", at: position)
			}
			emitLoad(location, into: target)
			return
		}
		guard declaration.multiplicity == .single else {
			throw notYetImplemented("A multi routine without a name", at: position)
		}
		let function = try compileRoutine(declaration, &runtime)
		emitClosure(function, into: target)
	}

	// MARK: END

	mutating func emitEndPhasers(_ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		for prefix in TreeSurvey.endPhasers(in: statements) {
			try emitEndPhaser(prefix, &runtime)
		}
	}

	// Compiles an `END` block and makes its closure now, at compile time:
	// the block belongs to the program whether or not control ever reaches
	// the place where it is written.
	//
	// The closure starts out with variables of its own in place of the ones
	// the block uses. The code emitted here, which runs when the scope
	// around the block is entered, gives it the real ones. A block whose
	// scope is never entered runs with the stand-ins, in which nothing was
	// ever stored.
	mutating func emitEndPhaser(_ prefix: StatementPrefix, _ runtime: inout Runtime) throws {
		let position = prefix.keywordRange.lowerBound
		guard !compiledEndPhasers.contains(position) else {
			return
		}
		compiledEndPhasers.insert(position)
		guard case .block(let block) = prefix.body else {
			throw notYetImplemented("END without a block", at: position)
		}
		let function = try compileFunction(kind: .phaser, name: "END", body: block, signature: nil, closureType: .block, &runtime)

		var standIns: [Value] = []
		for name in function.captureNames {
			var standIn: Value
			if name.hasPrefix("$") {
				standIn = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
			} else if name.hasPrefix("@") {
				standIn = runtime.makeArray()
			} else if name.hasPrefix("%") {
				standIn = runtime.makeHash()
			} else {
				standIn = runtime.nilValue
			}
			runtime.heap.protect(standIn)
			if isBoxed(name) {
				// The block reads the variable through its cell, so the
				// stand-in is a cell too.
				let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
				runtime.heap.setField(cell.ref, ScalarLayout.value, standIn)
				runtime.heap.protect(cell)
				standIn = cell
			}
			standIns.append(standIn)
		}
		let closure = runtime.makeClosure(of: function.code, capturing: standIns)
		runtime.heap.protect(closure)
		endPhasers.append((position: position, closure: closure))

		if function.captureNames.isEmpty {
			return
		}
		let mark = nextRegister
		let holder = try allocate(at: position)
		let pooled = builder.constant(rooted: closure)
		builder.emit(.loadConst, holder, pooled)
		for (index, name) in function.captureNames.enumerated() {
			guard let location = locate(name) else {
				continue
			}
			try emitSetCapture(.register(holder), index, from: location, at: position, &runtime)
		}
		release(to: mark)
	}

	// MARK: Calls

	// A call of a callable value: the callee and the arguments, as they
	// are, in one window; the result comes back in its first register.
	mutating func emitCall(of callee: Location, _ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(arguments.count + 1, at: position)
		emitLoad(callee, into: window)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 1), &runtime)
		}
		setLine(position)
		builder.emitCall(window, argumentCount: arguments.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// A call of the value of an expression.
	mutating func emitInvocation(_ invocation: Invocation, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let arguments = positionalArguments(invocation.arguments)
		let mark = nextRegister
		let window = try allocate(arguments.count + 1, at: position)
		try emitExpression(invocation.callee, into: window, &runtime)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 1), &runtime)
		}
		setLine(position)
		builder.emitCall(window, argumentCount: arguments.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// A call of a routine by name. A routine of the program hides a
	// built-in of the same name; `return` and a `die` without arguments
	// are not calls at all.
	mutating func emitNamedCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let name = call.name.text
		let arguments = positionalArguments(call.arguments)
		if let routine = locate("&" + name) {
			try emitCall(of: routine, arguments, at: position, into: target, &runtime)
			return
		}
		if name == "return" {
			try emitReturn(arguments, at: position, into: target, &runtime)
			return
		}
		if name == "die" && arguments.isEmpty {
			try emitDieAgain(at: position, into: target, &runtime)
			return
		}
		guard let native = runtime.findRoutine(name) else {
			throw undeclaredName(name, hasArguments: !arguments.isEmpty, at: call.nameRange.lowerBound)
		}
		try emitRoutineCall(native, arguments, at: position, into: target, &runtime)
	}

	// `return` in the body of a routine: the frame of the routine is the
	// frame that is running, so the instruction that ends it is all it
	// takes, wherever in the body it stands.
	mutating func emitReturn(_ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		switch functionKind {
		case .routine:
			break
		case .unit:
			throw notYetImplemented("return outside of a routine", at: position)
		case .block, .phaser:
			throw notYetImplemented("return from a block nested in a routine", at: position)
		}
		if arguments.isEmpty {
			builder.emit(.loadNil, target)
		} else if arguments.count == 1 {
			try emitExpression(arguments[0], into: target, &runtime)
		} else {
			guard let list = runtime.findRoutine("infix:<,>") else {
				throw internalError("The list constructor is missing", at: position)
			}
			try emitRoutineCall(list, arguments, at: position, into: target, &runtime)
		}
		setLine(position)
		// As at the end of the body: a value, and an item as an item.
		builder.emit(.item, target, target, immediate: 1)
		builder.emit(.ret, target)
	}

	// `die` without arguments: what `$!` holds is thrown again, and when
	// it holds nothing the exception is a new one.
	mutating func emitDieAgain(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(at: position)
		let container = try errorContainer(at: position)
		setLine(position)
		builder.emit(.move, window, container)
		builder.emitCallNative(runtime.intrinsics.dieAgain, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// A name that is neither a routine of the program nor a built-in. A
	// capitalized name without arguments reads as a type or a constant, a
	// name in any other use as a routine.
	func undeclaredName(_ name: String, hasArguments: Bool, at position: Int) -> SyntaxError {
		let line = source.line(at: position)
		if !hasArguments && (name.first?.isUppercase ?? false) {
			return SyntaxError(
				.custom(
					typeName: "X::Undeclared::Symbols",
					fields: [SyntaxError.Field("name", .string(name))],
					message: "Undeclared name:\n    \(name) used at line \(line)"
				),
				at: position,
				in: source
			)
		}
		return SyntaxError(
			.custom(
				typeName: "X::Undeclared::Symbols",
				fields: [SyntaxError.Field("routine", .string(name))],
				message: "Undeclared routine:\n    \(name) used at line \(line)"
			),
			at: position,
			in: source
		)
	}

	// MARK: try

	// `try`: what it governs runs where it stands, protected by a handler.
	// An exception thrown in it, or in anything it calls, ends up in `$!`,
	// and the value of the `try` is `Nil`; without one, `$!` is `Nil`
	// afterwards and the value is that of the governed code.
	mutating func emitTry(_ prefix: StatementPrefix, into target: Register, _ runtime: inout Runtime) throws {
		let position = prefix.keywordRange.lowerBound
		let mark = nextRegister
		let container = try errorContainer(at: position)
		let start = builder.newLabel()
		let end = builder.newLabel()
		let caught = builder.newLabel()
		let done = builder.newLabel()

		builder.bind(start)
		switch prefix.body {
		case .block(let block):
			try emitBlock(block, into: target, &runtime)
		case .statement(let statement):
			try emitStatement(statement, into: target, &runtime)
		}
		builder.bind(end)
		setLine(position)
		let cleared = try allocate(at: position)
		builder.emit(.loadNil, cleared)
		builder.emit(.assign, container, cleared)
		builder.emitJump(to: done)

		// The handler has dropped every frame above this one and stored the
		// exception; the registers above the ones in use here hold nothing
		// the code after it relies on.
		builder.bind(caught)
		builder.emit(.loadNil, target)
		builder.bind(done)
		// Added once the governed code is complete, so that a `try` inside
		// it has its handler in front of this one.
		builder.addHandler(from: start, to: end, target: caught, storingInto: container)
		release(to: mark)
	}

	// MARK: Smartmatch

	// Tells whether the right side of a smartmatch can see the topic at
	// all: a literal, a type, a regex cannot; a variable is taken as it is,
	// `$_` included, which then means the topic around the match; a block
	// has a topic of its own.
	func rightSideSeesTopic(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .typeName, .termName, .term, .wordList, .variable, .regex, .block, .routine:
			return false
		default:
			return true
		}
	}

	// The right side of a smartmatch, computed with the left side as the
	// topic.
	mutating func emitSmartmatchOperand(_ expression: Expr, topic: Register, into target: Register, _ runtime: inout Runtime) throws {
		guard rightSideSeesTopic(expression) else {
			try emitValue(expression, into: target, &runtime)
			return
		}
		// For the right side `$_` means the register of the left one. The
		// variable `$_` of the routine keeps its content, so nothing is
		// left to restore when the right side throws.
		pushTopic(topic)
		try emitValue(expression, into: target, &runtime)
		popTopic()
	}

	// `left ~~ right`: the right side decides, through its `ACCEPTS`.
	mutating func emitSmartmatch(negated: Bool, _ left: Register, _ right: Register, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		setLine(position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, right)
		builder.emit(.move, window.advanced(by: 1), left)
		let name = builder.constant(symbol: runtime.symbols.intern("ACCEPTS"))
		builder.emitCallMethod(name, window, argumentCount: 2)
		if negated {
			builder.emit(.not, target, window)
		} else {
			builder.emit(.move, target, window)
		}
		release(to: mark)
	}

	// MARK: Word lists

	// The value of one word of `< >`: what the built-in `val` makes of its
	// text, computed now and kept as a constant. Without that routine a
	// word is its text.
	mutating func wordValue(_ word: String, at position: Int, _ runtime: inout Runtime) throws -> Value {
		let text = runtime.heap.makeStr(word)
		runtime.heap.protect(text)
		guard let native = runtime.findRoutine("val") else {
			return text
		}
		do {
			let value = try runtime.callNative(native, [text])
			runtime.heap.protect(value)
			return value
		} catch {
			let fault = runtime.takeFault()
			throw internalError(fault?.message ?? "The word '\(word)' has no value", at: position)
		}
	}

	// `< >`: several words are a list; one word is that one value, and no
	// word the empty list. A lone word written as a fraction is the number
	// alone.
	mutating func emitWordList(_ list: WordList, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var values: [Value] = []
		for word in list.words {
			values.append(try wordValue(word, at: position, &runtime))
		}
		var constant: Value
		if values.count == 1 {
			constant = values[0]
			// The word read as a number with a text; alone, a fraction
			// keeps the number only.
			if list.words[0].contains("/") && runtime.heap.typeID(of: constant) != .str {
				do {
					constant = try runtime.callMethod(runtime.names.numeric, on: constant)
					runtime.heap.protect(constant)
				} catch {
					let fault = runtime.takeFault()
					throw internalError(fault?.message ?? "The word '\(list.words[0])' has no numeric value", at: position)
				}
			}
		} else {
			constant = runtime.makeList(values)
			runtime.heap.protect(constant)
		}
		let pooled = builder.constant(rooted: constant)
		builder.emit(.loadConst, target, pooled)
	}
}
