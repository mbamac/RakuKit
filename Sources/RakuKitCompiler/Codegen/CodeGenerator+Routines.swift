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

	/// What a routine is to the set of routines that share its name.
	enum RoutineRole {
		/// A routine alone under its name, or without a name.
		case single
		/// A `multi` candidate: entered only through its dispatcher, which
		/// has checked the types of the arguments.
		case candidate
		/// A `proto`.
		case proto
	}

	// Tells whether the body of a `proto` is `{*}` and nothing else: such
	// a `proto` is never run, its dispatcher goes on to the candidates by
	// itself.
	func isOnlyStar(_ body: Block) -> Bool {
		guard body.statements.count == 1, case .expression(let expression) = body.statements[0].kind else {
			return false
		}
		if case .protoDispatch = expression.kind {
			return true
		}
		return false
	}

	// Puts the function being generated aside and starts a new one, nested
	// in it. `endFunction` takes the outer one up again.
	mutating func beginFunction(kind: FunctionKind, name: String, parameterCount: Int, closureType: TypeID, at position: Int) {
		enclosing.append(FunctionState(
			builder: builder,
			nextRegister: nextRegister,
			scopeChain: scopeChain,
			variableRegisters: variableRegisters,
			kind: functionKind,
			captureIndices: captureIndices,
			captureNames: captureNames,
			hiddenError: hiddenError,
			argumentsRegister: argumentsRegister,
			functionName: functionName,
			loops: loops,
			openControlHandlers: openControlHandlers,
			succeedTargets: succeedTargets,
			handlerGroupCount: handlerGroupCount,
			returnsThroughToken: returnsThroughToken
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
		argumentsRegister = nil
		functionName = name
		// A jump cannot leave a frame: the loops, the handlers and the
		// blocks a `when` leaves are those of one function.
		loops = []
		openControlHandlers = 0
		succeedTargets = []
		handlerGroupCount = 0
		returnsThroughToken = false
		// What the code around says about values nobody reads is about
		// its own statements, not about those of a function made in the
		// middle of them.
		enclosing[enclosing.count - 1].valueIsUnread = valueIsUnread
		enclosing[enclosing.count - 1].blockValueIsUnread = blockValueIsUnread
		valueIsUnread = false
		blockValueIsUnread = false
		enclosing[enclosing.count - 1].whenContexts = whenContexts
		whenContexts = []
		enclosing[enclosing.count - 1].leaveTargets = leaveTargets
		leaveTargets = []
		enclosing[enclosing.count - 1].leavingScopes = leavingScopes
		leavingScopes = []
	}

	mutating func endFunction() {
		guard let outer = enclosing.popLast() else {
			return
		}
		builder = outer.builder
		nextRegister = outer.nextRegister
		scopeChain = outer.scopeChain
		variableRegisters = outer.variableRegisters
		functionKind = outer.kind
		captureIndices = outer.captureIndices
		captureNames = outer.captureNames
		hiddenError = outer.hiddenError
		argumentsRegister = outer.argumentsRegister
		functionName = outer.functionName
		loops = outer.loops
		openControlHandlers = outer.openControlHandlers
		succeedTargets = outer.succeedTargets
		handlerGroupCount = outer.handlerGroupCount
		returnsThroughToken = outer.returnsThroughToken
		valueIsUnread = outer.valueIsUnread
		blockValueIsUnread = outer.blockValueIsUnread
		whenContexts = outer.whenContexts
		leaveTargets = outer.leaveTargets
		leavingScopes = outer.leavingScopes
	}

	// Generates a nested function to its end and takes the function around
	// it up again.
	//
	// A routine takes what its signature says, and so does a block written
	// with an arrow, which is a block with a signature. A block without
	// one takes its topic, and may be called without it.
	mutating func compileFunction(
		kind: FunctionKind,
		name: String,
		body: Block,
		signature: Signature?,
		closureType: TypeID,
		role: RoutineRole = .single,
		isMethod: Bool = false,
		isLexicalMethod: Bool = false,
		isDefault: Bool = false,
		takesClass: Bool = false,
		marks: RoutineMarks = [],
		returnsRaw: Bool = false,
		returnKeepsContainer: Bool = false,
		deprecated: DeprecatedRoutine? = nil,
		bodyIsUnread: Bool = false,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		let position = body.range.lowerBound
		// The placeholder variables of a block or a routine without a
		// signature are its parameters.
		if isMethod, signature == nil,
			let placeholder = body.placeholders.first(where: {
				$0.written.twigil == .positionalPlaceholder || $0.written.twigil == .namedPlaceholder
					|| $0.written.text == CodeGenerator.restPlaceholderName
			})
		{
			// A method has an invocant in front of what it takes, which
			// no placeholder says: the parameters have to be written out.
			// Only `%_` is a method's without being written: every method
			// takes the named arguments nobody asked for.
			let spelled = placeholder.parameter.variable?.text ?? placeholder.written.text
			let message = "Placeholder variables (eg. \(placeholder.written.text)) cannot be used in a method.\n"
				+ "Please specify an explicit signature, like method m (\(spelled)) { ... }"
			// The class is the plain one, not the one of the errors that
			// arise while compiling.
			throw SyntaxError(
				.custom(
					typeName: "X::AdHoc", fields: [SyntaxError.Field("payload", .string(message))],
					message: message),
				at: placeholder.written.range.lowerBound,
				in: source
			)
		}
		// The parameters placeholder variables stand for take any value,
		// like those of a block, whatever kind of code they are in.
		let takesPlaceholders = signature == nil && !body.placeholders.isEmpty
		var signature = CodeGenerator.settlingParameterTraits(signature ?? body.implicitSignature)
		if isMethod, let written = signature, !written.parameters.contains(where: { $0.collectsNamed }),
			let named = body.placeholders.first(where: { $0.written.text == CodeGenerator.namedRestPlaceholderName }),
			!written.parameters.contains(where: { $0 == named.parameter })
		{
			// `%_` in the body of a method with a signature: the hash of
			// the named arguments no parameter asked for, which the method
			// takes without saying so. It is a parameter behind the
			// written ones.
			signature?.parameters.append(named.parameter)
		}
		if let signature {
			try refuseUnsupportedForms(of: signature)
		}
		let takesTopic = kind == .block && signature == nil
		// A method takes its invocant in front of what its signature says,
		// and the body of a role the class it is composed into.
		let offset = isMethod || takesClass ? 1 : 0
		let onlyStar = role == .proto && isOnlyStar(body) && !protoHasToRun(signature, runtime)
		// The body of a `proto` reaches the candidates through a record of
		// the arguments, kept in a parameter of its own after the written
		// ones. A candidate with a parameter that is constrained by more
		// than its type is given such a record too: when a condition
		// fails, it hands the call on through it.
		var recordsDispatch = false
		if role == .candidate, let signature {
			// So is one whose parameter is taken apart by a signature
			// written behind it: an argument that does not come apart
			// that way is one the candidate does not take.
			for parameter in signature.parameters where isConstrained(parameter, runtime) || parameter.subSignature != nil {
				recordsDispatch = true
			}
		}
		let recordsArguments = (role == .proto && !onlyStar) || recordsDispatch
		// Code in which a word that goes on to the next routine in line is
		// written, at whatever depth, keeps the record of its call too:
		// the word looks for it on the stack of calls. A block without a
		// signature keeps none; a word in it goes on from the code around
		// the block's call.
		let keepsRecord = !recordsArguments && !takesTopic && !takesClass && role != .proto
			&& (kind == .routine || kind == .block)
			&& TreeSurvey.mentionsRedispatch(body.statements)
		var parameterCount = 0
		if takesTopic {
			parameterCount = 1
		} else if kind == .routine || kind == .block, let signature {
			parameterCount = signature.parameters.count
		}
		if recordsArguments || keepsRecord {
			parameterCount += 1
		}
		parameterCount += offset

		beginFunction(kind: kind, name: name, parameterCount: parameterCount, closureType: closureType, at: position)
		defer { endFunction() }
		if role == .candidate, kind == .routine, !isMethod, !name.isEmpty {
			// A candidate holds the dispatcher of its name, whether or
			// not its body names it: that is how the candidate is asked
			// which dispatcher it belongs to.
			_ = locate("&" + name)
		}
		builder.marks = marks.union(CodeGenerator.loopPhaserMarks(of: body.statements))
		if kind == .routine {
			// What a routine says of itself when asked (`.rw`, `.yada`).
			if returnsRaw {
				builder.marks.insert(.returnsContainer)
			}
			if CodeGenerator.isStubBody(body) {
				builder.marks.insert(.stub)
			}
		}
		if let written = signature?.returnType, written.arguments == nil, written.native == nil,
			let declared = typeID(named: written.name.text, runtime)
		{
			// What the code says it returns, for whoever asks it (`.of`).
			builder.returnType = declared
		}
		if let written = signature?.returnType,
			written.definedness != nil || written.coercionSource != nil || written.arguments != nil || written.native != nil
				|| isCoerced(written, runtime)
		{
			// A type that says more than its name is shown as it is
			// written.
			builder.signatureNotes.returnShown = CodeGenerator.typeText(written)
		}
		if let value = signature?.returnValue {
			CodeGenerator.noteReturnValue(value, in: source, &builder)
		}
		if kind == .routine {
			// What a `return` in the routine, or in a block nested in it,
			// checks its value against, or returns in place of one.
			returnTypes.append(signature?.returnType)
			returnValues.append(signature?.returnValue)
			// A routine declared `is raw` hands out what it returns as it
			// is: a variable stays the variable. One declared `is rw`
			// does so only with what its body ends in; its `return`
			// gives a value like any other, and `return-rw` is what
			// keeps the variable.
			rawReturns.append(returnKeepsContainer)
		}
		defer {
			if kind == .routine {
				returnTypes.removeLast()
				returnValues.removeLast()
				rawReturns.removeLast()
			}
		}

		// Names the scope of the function starts out with.
		if takesTopic {
			var placed: [String: Register] = [:]
			builder.optionalParameterCount = 1
			// The topic as a parameter: it takes any value as it comes.
			// Only the description says so; the way into the block is
			// the one of a parameter declared by its name alone.
			builder.declareParameter(0, CodeGenerator.topicParameterInfo())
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
			variableRegisters[body.scope] = placed
		} else if kind == .routine || kind == .block {
			// A routine declared without a signature takes nothing.
			let written = signature ?? Signature(parameters: [], range: body.range)
			var bindsInvocant = false
			if isMethod {
				bindsInvocant = try emitInvocant(
					written.invocant, scope: body.scope, isCandidate: role == .candidate, isRoutine: isLexicalMethod, at: position, &runtime)
			} else if takesClass {
				builder.declareParameter(0, ParameterInfo(name: "$?CLASS", type: .mu))
				variableRegisters[body.scope, default: [:]][CodeGenerator.composingClassName] = Register(0)
				builder.emit(.decont, Register(0), Register(0))
			}
			builder.isDefaultCandidate = isDefault
			try emitSignature(
				written,
				scope: body.scope,
				ofBlock: kind == .block || takesPlaceholders,
				isCandidate: role == .candidate,
				recordsArguments: recordsArguments,
				recordsDispatch: recordsDispatch,
				keepsRecord: keepsRecord,
				offset: offset,
				bindsInvocant: bindsInvocant,
				&runtime
			)
			if !extendsCoreTypes {
				// The parameters are variables of the frame too, in scope
				// for all of it: a frame asked by name has them.
				for (index, parameter) in written.parameters.enumerated() {
					if let variable = parameter.variable, !Runtime.isDynamicName(variable.text) {
						builder.addLexicalVariable(runtime.symbols.intern(variable.text), in: Register(index + offset))
					}
				}
			}
			if kind == .routine && TreeSurvey.asksForRoutine(body.statements) {
				try emitRunningRoutine(
					scope: body.scope,
					record: recordsArguments || keepsRecord ? Register(written.parameters.count + offset) : nil,
					at: position,
					&runtime
				)
			}
			// A placeholder variable is known under its name with the
			// twigil as well.
			if !body.placeholders.isEmpty {
				var placed = variableRegisters[body.scope] ?? [:]
				CodeGenerator.placeWrittenPlaceholders(of: body, in: &placed)
				variableRegisters[body.scope] = placed
			}
		}

		let result = try allocate(at: position)
		if onlyStar {
			// Never run: the dispatcher uses the signature and nothing else.
			builder.isOnlyStar = true
			builder.emit(.loadNil, result)
			builder.emit(.ret, result)
			let code = try builder.finish(&runtime)
			runtime.heap.protect(.object(code))
			return CompiledFunction(code: code, captureNames: captureNames)
		}
		// A `CONTROL` block in the frame of the routine is shown every
		// `return` of that frame: they are thrown, by way of the token,
		// instead of ending the frame on the spot.
		returnsThroughToken = kind == .routine && TreeSurvey.hasControlHandler(body.statements)
		// A text the routine has compiled while it runs is a block of the
		// routine too, and may hold a `return`.
		let needsToken = returnsThroughToken || TreeSurvey.returnsFromNestedBlock(body.statements) || TreeSurvey.callsEval(body.statements)
		if kind == .routine && needsToken {
			// A `return` in a block nested in this routine has to end this
			// very call of it, however many calls of the routine are
			// running. Every call makes a token, a container nothing else
			// holds; the nested blocks capture it like a variable, and the
			// frame that holds it is the one to end.
			let token = try allocate(at: position)
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "")
			builder.emit(.newScalar, token, descriptor)
			builder.returnRegister = token
			variableRegisters[body.scope, default: [:]][CodeGenerator.returnTokenName] = token
		}
		if kind == .routine && marks.contains(.usesCallerContext) && TreeSurvey.usesCallerChain(body.statements) {
			try emitCallerChainRegister(scope: body.scope, at: position, &runtime)
		}
		try emitFunctionEntry(body.statements, scope: body.scope, at: position, &runtime)
		var roleStatements: RoleStatements?
		if takesClass, let declaration = pendingRole, declaration.body.scope == body.scope {
			try emitRoleMembers(declaration, &runtime)
			roleStatements = try beginRoleStatements(of: declaration, &runtime)
		}
		if let deprecated {
			try emitDeprecationNotice(deprecated, name: name, at: position, &runtime)
		}
		builder.emit(.loadNil, result)
		// The body of a `gather` gives its value to nobody: its last
		// statement is one nobody reads, like those in front of it.
		// So does the body of code that says what it returns whatever its
		// body does (`--> 42`): the value is computed when the body is
		// done, with the variables of the body still in place.
		valueIsUnread = bodyIsUnread || signature?.returnValue != nil
		// Code whose handler block has dealt with an exception gives
		// `Nil`, also when it says what it returns: the way out of the
		// handler goes past the value. Nothing is added to any other way
		// out. A body with leave actions keeps the value (the jump would
		// leave their range).
		var handled: Label?
		if signature?.returnValue != nil, !TreeSurvey.handlers(in: body.statements).isEmpty,
			!scopesAreLeft || TreeSurvey.leavingNeeds(of: body.statements).isEmpty
		{
			let label = builder.newLabel()
			handled = label
			handlerCaughtTarget = label
		}
		// A routine whose body ends in `$.name` makes the item with the
		// instruction it ends with. A type to check the value against
		// would come in between.
		let outerResultStart = routineResultStart
		var endsInSelfItem = false
		if kind == .routine && !returnsRaw && !valueIsUnread && signature?.returnType == nil {
			routineResultStart = endingSelfItem(of: body.statements)
			endsInSelfItem = routineResultStart >= 0
		}
		try emitScopeBody(body.statements, into: result, &runtime)
		if let roleStatements {
			try endRoleStatements(roleStatements, at: position, &runtime)
		}
		routineResultStart = outerResultStart
		valueIsUnread = false
		if let value = signature?.returnValue {
			try emitReturnValue(value, into: result, &runtime)
		}
		if let handled {
			builder.bind(handled)
		}
		leaveScope()
		// A routine gives back a value, not one of its variables; a list
		// it held as one item stays one item on the way out. A block gives
		// back what its last statement gave, as it is: a block that ends
		// in a variable hands out the variable, which the caller can
		// assign to.
		if kind == .routine {
			if let returnType = signature?.returnType {
				try emitReturnTypeCheck(result, returnType, at: position, &runtime)
			}
			if !returnsRaw {
				builder.emit(.item, result, result, immediate: endsInSelfItem ? ItemMode.always : ItemMode.onlyFromContainer)
			}
		} else if kind == .block, let returnType = signature?.returnType {
			// A block that says of which type its value is
			// (`-> --> Int { … }`) has it checked where the block ends;
			// the value goes out as it is, like that of any block.
			try emitReturnTypeCheck(result, returnType, at: position, &runtime)
		} else if kind != .block {
			builder.emit(.decont, result, result)
		}
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// The value code returns whatever its body does (`--> 42`,
	// `--> $result`), computed where the code ends: a constant gives
	// itself, a variable what it holds then.
	@inline(never)
	mutating func emitReturnValue(_ value: ReturnValue, into target: Register, _ runtime: inout Runtime) throws {
		setLine(value.range.lowerBound)
		try emitExpression(value.expression, into: target, &runtime)
	}

	// What code that always returns one value says of itself: the text of
	// the value as its signature shows it, and, for a whole number or a
	// string written out, the value as a constant and its type as the
	// type returned.
	static func noteReturnValue(_ value: ReturnValue, in source: Source, _ builder: inout CodeBuilder) {
		builder.signatureNotes.returnsValue = true
		builder.signatureNotes.returnShown = CodeGenerator.valueText(value.expression) ?? source.text(in: value.range)
		switch value.expression.kind {
		case .integer(let literal):
			if let number = literal.value {
				builder.signatureNotes.returnConstraint = Int32(builder.constant(int: Int64(number)).index)
				builder.returnType = .int
			}
		case .string(let text):
			builder.signatureNotes.returnConstraint = Int32(builder.constant(string: text).index)
			builder.returnType = .str
		default:
			break
		}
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
	//
	// `declarations` are the named routines of the scope
	// (`TreeSurvey.ScopeSurvey.routines`).
	//
	// `constants` are the constants the scope declares: candidates
	// declared under the name of a constant that stands for another
	// `multi` routine add to that routine (`routineJoinedThroughConstant`).
	//
	// Returns the routines whose traits are still to be given to them, in
	// the order they are written, each with the register that holds it:
	// the traits are called once the constants of the scope have their
	// values, which an argument of a trait may name (`emitRoutineTraits`).
	mutating func emitRoutines(
		of scope: ScopeID, _ written: [RoutineDeclaration], constants: [Expr] = [], at position: Int, _ runtime: inout Runtime
	) throws -> [(declaration: RoutineDeclaration, object: Register)] {
		placeImportedRoutines(of: scope)
		if written.isEmpty {
			return []
		}
		// A routine declared again after a stub of its name: the last
		// declaration is the routine, from the entry of the scope on.
		var lastSingle: [String: Int] = [:]
		for (index, declaration) in written.enumerated() where declaration.multiplicity == .single {
			if let name = declaration.name?.text {
				lastSingle[name] = index
			}
		}
		var declarations: [RoutineDeclaration] = []
		for (index, declaration) in written.enumerated() {
			if declaration.multiplicity == .single, let name = declaration.name?.text, lastSingle[name] != index {
				continue
			}
			declarations.append(declaration)
		}
		var homes: [String: Register] = [:]
		// Known before any body is compiled: a call in one routine of the
		// scope is checked against the signature of another.
		var byName: [String: [RoutineDeclaration]] = [:]
		for declaration in declarations {
			guard let name = declaration.name?.text else {
				continue
			}
			guard let home = variableRegisters[scope]?["&" + name] else {
				throw internalError("Routine '\(name)' has no storage", at: declaration.body.range.lowerBound)
			}
			homes[name] = home
			byName[name, default: []].append(declaration)
		}
		routineDeclarations[scope] = byName

		// A `proto` and its candidates share one dispatcher.
		var dispatchers: Set<String> = []
		// The names whose candidates add to the routine of another name,
		// each with that other name; settled once every dispatcher of the
		// scope exists.
		var joined: [(home: Register, other: String)] = []
		for declaration in declarations where declaration.multiplicity != .single {
			guard let name = declaration.name?.text, let home = homes[name], !dispatchers.contains(name) else {
				continue
			}
			dispatchers.insert(name)
			if !constants.isEmpty, let other = routineJoinedThroughConstant(name, byName, constants, in: scope) {
				joined.append((home: home, other: other))
				continue
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			let pooled = builder.constant(string: name)
			builder.emit(.loadConst, window, pooled)
			var argumentCount = 1
			// A `proto` declared here starts a set of its own: the
			// candidates further out are out of sight.
			let startsAnew = (byName[name] ?? []).contains { $0.multiplicity == .proto }
			if !startsAnew, outerRoutineIsMulti(name, outside: scope) {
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
			} else if !startsAnew, let imported = environment.importedRoutines(in: scope).first(where: { $0.name == name }),
				runtime.heap.isDispatcher(runtime.heap.decont(imported.routine))
			{
				// A module gave the scope candidates under this name: the
				// ones declared here add to them, for this scope only.
				let held = builder.constant(rooted: imported.routine)
				builder.emit(.loadConst, window.advanced(by: 1), held)
				argumentCount = 2
			} else if let library = libraryRoutine(joinedBy: name, declaredIn: scope, byName[name] ?? [], &runtime) {
				// The candidates add to a routine of the library.
				let held = builder.constant(rooted: library)
				builder.emit(.loadConst, window.advanced(by: 1), held)
				argumentCount = 2
			} else if startsAnew, name.contains(":"), !extendsCoreTypes {
				// A `proto` of the program under the name of an operator:
				// the dispatcher is told not to start from the operator
				// of the library.
				builder.emitLoadBool(window.advanced(by: 1), false)
				argumentCount = 2
			}
			builder.emitCallNative(runtime.intrinsics.newDispatcher, window, argumentCount: argumentCount)
			builder.emit(.move, home, window)
			release(to: mark)
		}
		for entry in joined {
			// One dispatcher under two names: a candidate declared under
			// either is one of both.
			if let source = homes[entry.other] {
				builder.emit(.move, entry.home, source)
			} else if let outer = locate("&" + entry.other) {
				emitLoad(outer, into: entry.home)
			}
		}

		// The single routines in the order their closures are made.
		var made: [(name: String, home: Register, captureNames: [String])] = []
		for declaration in declarations where declaration.multiplicity == .single {
			guard let name = declaration.name?.text, let home = homes[name] else {
				continue
			}
			let function = try compileRoutine(declaration, handlesTraits: true, &runtime)
			emitClosure(function, into: home)
			made.append((name: name, home: home, captureNames: function.captureNames))
		}
		// The routines whose traits are given to them once every routine
		// of the scope exists, in the order they are written, each with
		// the register that holds it. A candidate is kept in a register of
		// its own until then.
		var traited: [(declaration: RoutineDeclaration, object: Register)] = []
		let traitMark = nextRegister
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

		// The `proto` of a name goes to the dispatcher, and so do the
		// candidates.
		for declaration in declarations where declaration.multiplicity != .single {
			guard let name = declaration.name?.text, let home = homes[name] else {
				continue
			}
			let function = try compileRoutine(declaration, handlesTraits: true, &runtime)
			var kept: Register?
			if routineHasLateTraits(declaration) {
				let register = try allocate(at: position)
				traited.append((declaration: declaration, object: register))
				kept = register
			}
			let mark = nextRegister
			let window = try allocate(2, at: position)
			builder.emit(.move, window, home)
			emitClosure(function, into: window.advanced(by: 1))
			if let kept {
				// The routines of a program that judge a trait on a
				// `proto` get what `&name` holds: what they mix into it
				// or wrap it with is there for every call.
				let isWhole = declaration.multiplicity == .proto && !declaration.customTraits.isEmpty && declaration.builtinTraits.isEmpty
					&& declaration.deprecation == nil && markedTellingTraits(declaration).isEmpty
				builder.emit(.move, kept, isWhole ? window : window.advanced(by: 1))
			}
			let native = declaration.multiplicity == .proto ? runtime.intrinsics.setProto : runtime.intrinsics.addCandidate
			builder.emitCallNative(native, window, argumentCount: 2)
			release(to: mark)
		}
		for declaration in declarations where declaration.multiplicity == .single && routineHasLateTraits(declaration) {
			if let name = declaration.name?.text, let home = homes[name] {
				traited.append((declaration: declaration, object: home))
			}
		}
		if traited.isEmpty {
			release(to: traitMark)
		} else {
			// The registers that keep the candidates stay taken: the
			// traits are called by the caller, further down the entry of
			// the scope.
			traited.sort { $0.declaration.body.range.lowerBound < $1.declaration.body.range.lowerBound }
		}
		try emitGlobalRoutines(of: scope, declarations, homes, at: position, &runtime)
		return traited
	}

	// The `multi` routine the candidates of a name add to because the
	// scope also declares the name as a constant that stands for that
	// routine (`constant &b := &a; multi sub b(…) { … }`): the name of the
	// other routine without `&`. Nil when the name is no such constant,
	// when a `proto` of the name starts a set of its own, and when the
	// constant is given anything but the name of a `multi` routine of this
	// scope or of one around it.
	@inline(never)
	func routineJoinedThroughConstant(
		_ name: String, _ byName: [String: [RoutineDeclaration]], _ constants: [Expr], in scope: ScopeID
	) -> String? {
		if (byName[name] ?? []).contains(where: { $0.multiplicity == .proto }) {
			return nil
		}
		for expression in constants {
			guard case .constantDeclaration(let declaration) = expression.kind,
				case .variable(let target) = declaration.target, target.sigil == .code, target.twigil == nil, target.name == name
			else {
				continue
			}
			let given: Expr
			switch declaration.initializer {
			case .assign(let initial), .bind(let initial):
				given = initial
			}
			guard case .variable(let source) = given.kind, source.sigil == .code, source.twigil == nil, source.name != name else {
				return nil
			}
			if let here = byName[source.name] {
				return here.contains(where: { $0.multiplicity != .single }) ? source.name : nil
			}
			return outerRoutineIsMulti(source.name, outside: scope) ? source.name : nil
		}
		return nil
	}

	// A routine declared with `our` belongs to the package around it,
	// `GLOBAL` outside of every package: it goes into the variable of
	// that package, which is what `our &name` in another block, a name
	// written with the package (`A::name`, `&OUR::name`) and the table of
	// the package read. This holds in whatever scope the routine stands:
	// a block, the outermost scope of a unit, a unit that is the body of
	// a package (`unit package A;`). The block of a package stores its
	// routines once more (`emitPackageRoutines`), which changes nothing.
	@inline(never)
	mutating func emitGlobalRoutines(
		of scope: ScopeID, _ declarations: [RoutineDeclaration], _ homes: [String: Register], at position: Int, _ runtime: inout Runtime
	) throws {
		let prefix = packagePrefix(of: scope)
		var stored: Set<String> = []
		for declaration in declarations {
			guard let written = declaration.name, !stored.contains(written.text), let home = homes[written.text] else {
				continue
			}
			let name = written.text
			let key: String
			if written.parts.count > 1 {
				// `sub Foo::b { }`, `sub GLOBAL::f { }`: a routine of the
				// package it is named with, whatever stands around it.
				var parts = written.parts
				if parts[0] == Runtime.globalPackageName {
					parts.removeFirst()
				}
				key = "&" + parts.joined(separator: "::")
			} else if declaration.scope == .our {
				key = "&" + prefix + name
			} else {
				continue
			}
			stored.insert(name)
			let container = runtime.globalVariable(key)
			try fillPackageRoutineEarly(declaration, container, in: scope, &runtime)
			let mark = nextRegister
			let holder = try allocate(at: position)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, holder, pooled)
			builder.emit(.assign, holder, home)
			release(to: mark)
		}
	}

	// What an `import` from the block of a package of this unit needs at
	// the entry of a scope, when every name of the scope has its register
	// and no package of the scope has been entered yet.
	//
	// A scope that declares a package whose routines blocks nested in it
	// import keeps each such routine under a name of its own: the block
	// of the package finds that register placed under the name of the
	// routine when it is entered, and makes the routine there. When the
	// scope imports the same routine itself, that register is the one,
	// under both names.
	//
	// A block that imports from a package declared further out takes
	// each routine from the scope that keeps it. That scope was entered
	// before this one, so the routine is made by now.
	@inline(never)
	mutating func placeImportedRoutines(of scope: ScopeID) {
		for hoisted in environment.hoistedImports(in: scope) {
			let name = "&" + hoisted.name
			if let placed = variableRegisters[hoisted.package]?[name] {
				variableRegisters[scope, default: [:]][hoisted.home] = placed
			} else if let home = variableRegisters[scope]?[hoisted.home] {
				variableRegisters[hoisted.package, default: [:]][name] = home
			}
		}
		for alias in environment.importAliases(in: scope) {
			guard let home = variableRegisters[scope]?[alias.name], let source = locate(alias.source) else {
				continue
			}
			emitLoad(source, into: home)
		}
	}

	// The routines declared with `our` in the blocks and routines below a
	// scope that runs before anything can ask for them, the outermost
	// scope of a unit or the block of a package: each is made here, at
	// the entry of that scope, and put into its package, so that the
	// package has it whether or not the code around its declaration ever
	// runs (`sub outer { our sub inner { … } }; &OUR::inner()`).
	//
	// The routine made here is compiled from its declaration as a routine
	// of this scope. What it names of this scope and of the scopes around
	// are the variables themselves, which exist by now. What it names of
	// the blocks and routines between this scope and its declaration,
	// which nothing has entered, are variables made for it alone, empty.
	// When the scope of the declaration is entered, the routine made
	// there, which sees the variables of that entry, takes its place.
	//
	// Left to the entry of its own scope: a `multi`, whose candidates are
	// gathered there; a routine with traits, which are applied there; a
	// routine with a class or a role between here and its declaration.
	@inline(never)
	mutating func emitNestedPackageRoutines(of scope: ScopeID, _ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		guard environment.declaresNestedPackageRoutines else {
			return
		}
		switch environment.kind(of: scope) {
		case nil:
			guard scope == environment.unitScope else {
				return
			}
		case .package?:
			break
		default:
			return
		}
		var found: [RoutineDeclaration] = []
		TreeSurvey.visit(statements, reach: .unit) { expression in
			if case .routine(let declaration) = expression.kind, declaration.scope == .our, declaration.multiplicity == .single,
				let name = declaration.name, name.parts.count == 1
			{
				found.append(declaration)
			}
		}
		for declaration in found {
			guard let name = declaration.name?.text, declaration.customTraits.isEmpty, declaration.builtinTraits.isEmpty,
				!earlyPackageRoutines.contains(declaration.body.range.lowerBound)
			else {
				continue
			}
			// The scopes between this one and the routine, from the one
			// the routine is declared in outwards.
			var between: [ScopeID] = []
			var reaches = false
			var next = environment.parent(of: declaration.body.scope)
			walk: while let current = next {
				if current == scope {
					reaches = true
					break
				}
				switch environment.kind(of: current) {
				case .package?, .classBody?, .roleBody?:
					break walk
				default:
					between.append(current)
					next = environment.parent(of: current)
				}
			}
			guard reaches, let home = between.first else {
				continue
			}
			earlyPackageRoutines.insert(declaration.body.range.lowerBound)
			let container = runtime.globalVariable("&" + packagePrefix(of: home) + name)
			let mark = nextRegister
			for entered in between.reversed() {
				var registers: [String: Register] = [:]
				for variable in environment.declarations(in: entered) {
					let register = try allocate(at: position)
					registers[variable.name] = register
					if let sigil = variable.name.unicodeScalars.first, sigil == "$" || sigil == "@" || sigil == "%" || sigil == "&" {
						let standIn = DeclaredVariable(name: variable.name, scope: .my, range: variable.range, role: .variable)
						try emitNewVariableStorage(standIn, type: nil, scope: entered, into: register, at: position, &runtime)
					} else {
						let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: variable.name)
						builder.emit(.newScalar, register, cell)
					}
				}
				variableRegisters[entered] = registers
				scopeChain.append(entered)
			}
			let function = try compileRoutine(declaration, &runtime)
			let made = try allocate(2, at: position)
			emitClosure(function, into: made)
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, made.advanced(by: 1), pooled)
			builder.emit(.assign, made.advanced(by: 1), made)
			if let own = variableRegisters[home]?["&" + name] {
				// The routine calls itself through the name its scope has
				// for it.
				builder.emit(.assign, own, made)
			}
			for entered in between {
				scopeChain.removeLast()
				variableRegisters[entered] = nil
			}
			release(to: mark)
		}
	}

	// A routine declared with `our` in a block or in another routine is
	// in its package from the moment the unit is compiled, whether or not
	// the code around it ever runs: `&OUR::inner` in front of the call
	// that would enter that code finds a routine. The package gets one
	// here, while the code is generated, compiled from the same
	// declaration; the variables of the code around it that the body
	// names are variables of its own, because no entry of that code has
	// made any. When the scope is entered, the routine made there, which
	// sees the variables of that entry, takes its place.
	//
	// Nothing is done in the outermost scope of a unit and in the block
	// of a package or a class, which run before anything can ask; for a
	// `multi`, whose candidates are gathered when the scope is entered;
	// for a routine with traits, which are applied there; and for a name
	// the package holds a routine under already.
	@inline(never)
	mutating func fillPackageRoutineEarly(
		_ declaration: RoutineDeclaration, _ container: Value, in scope: ScopeID, _ runtime: inout Runtime
	) throws {
		guard scope != environment.unitScope, declaration.multiplicity == .single, declaration.customTraits.isEmpty,
			declaration.builtinTraits.isEmpty, container.isContainer, !runtime.heap.isDefined(runtime.heap.decont(container)),
			!earlyPackageRoutines.contains(declaration.body.range.lowerBound)
		else {
			return
		}
		switch environment.kind(of: scope) {
		case .package?, .classBody?, .roleBody?:
			return
		default:
			break
		}
		let function = try compileRoutine(declaration, &runtime)
		let standIns = makeStandIns(for: function.captureNames, &runtime)
		let closure = runtime.makeClosure(of: function.code, capturing: standIns)
		runtime.heap.setField(container.ref, ScalarLayout.value, closure)
	}

	// `handlesTraits` says that the caller gives the routine the traits
	// that are applied once it exists (`emitRoutineTraits`); a place that
	// cannot refuses a routine with one.
	mutating func compileRoutine(_ declaration: RoutineDeclaration, handlesTraits: Bool = false, _ runtime: inout Runtime) throws -> CompiledFunction {
		if !handlesTraits {
			try refuseCustomTraits(declaration.customTraits, on: "a routine")
			try refuseBuiltinTraits(declaration.builtinTraits, on: "a routine")
		}
		let role: RoutineRole
		switch declaration.multiplicity {
		case .single:
			role = .single
		case .multi:
			role = .candidate
		case .proto:
			role = .proto
		}
		return try compileFunction(
			kind: .routine,
			name: declaration.name?.text ?? declaration.detachedName?.text ?? "",
			body: declaration.body,
			signature: handlesTraits ? CodeGenerator.withoutParameterTraits(declaration.signature) : declaration.signature,
			closureType: .sub,
			role: role,
			isDefault: declaration.isDefault,
			marks: CodeGenerator.marks(
				of: declaration.traits, usesCallerContext: readsCallerContext(declaration), associativity: declaration.associativity),
			returnsRaw: declaration.traits.returnsContainer,
			returnKeepsContainer: declaration.traits.contains(.raw),
			deprecated: declaration.deprecation.map {
				DeprecatedRoutine(trait: $0, kind: "Sub", package: packageName(around: declaration.body.scope))
			},
			&runtime
		)
	}

	// MARK: Deprecated code

	// A routine declared `is DEPRECATED`: what each of its calls reports.
	struct DeprecatedRoutine {
		var trait: DeprecationTrait
		// The kind of code as the report names it: `Sub`, `Method`,
		// `Submethod`.
		var kind: String
		// The package the routine belongs to.
		var package: String
	}

	// The name of the package a scope belongs to; `GLOBAL` outside of
	// every package.
	func packageName(around scope: ScopeID) -> String {
		var prefix = packagePrefix(of: scope)
		guard !prefix.isEmpty else {
			return "GLOBAL"
		}
		prefix.removeLast(2)
		return prefix
	}

	// The start of a routine declared `is DEPRECATED`: the call is noted,
	// with the place it was made from, by the routine the library has
	// for it (`Runtime.deprecatedCallRoutineName`). Its arguments are the
	// alternative the trait names (`Nil` when it names none), the kind
	// of code, its name, its package and the source it is written in. A
	// runtime without the library keeps no record.
	@inline(never)
	mutating func emitDeprecationNotice(_ deprecated: DeprecatedRoutine, name: String, at position: Int, _ runtime: inout Runtime) throws {
		guard let notice = runtime.findRoutine(Runtime.deprecatedCallRoutineName) else {
			return
		}
		let mark = nextRegister
		let window = try allocate(5, at: position)
		if let replacement = deprecated.trait.replacement {
			try emitExpression(replacement, into: window, &runtime)
		} else {
			builder.emit(.loadNil, window)
		}
		let texts = [deprecated.kind, name, deprecated.package, source.name]
		for (index, text) in texts.enumerated() {
			let pooled = builder.constant(string: text)
			builder.emit(.loadConst, window.advanced(by: index + 1), pooled)
		}
		setLine(position)
		builder.emitCallNative(notice, window, argumentCount: 5)
		release(to: mark)
	}

	// Which phasers of a loop the body of a block or a routine writes. The
	// phasers are instructions of the body and leave nothing else behind;
	// code of the library that calls a block for every value of a list
	// cannot run them, and asks so that it can say so.
	static func loopPhaserMarks(of statements: [Statement]) -> RoutineMarks {
		var marks: RoutineMarks = []
		for site in TreeSurvey.leavingNeeds(of: statements).phasers {
			switch site.phaser.phase {
			case .first:
				marks.insert(.writesFirst)
			case .next:
				marks.insert(.writesNext)
			case .last:
				marks.insert(.writesLast)
			default:
				break
			}
		}
		return marks
	}

	// What the traits of a declaration, and what the parser found in its
	// body, say about a routine beyond its signature.
	static func marks(of traits: RoutineTraits, usesCallerContext: Bool, associativity: Associativity? = nil) -> RoutineMarks {
		var marks: RoutineMarks = []
		// Only what the declaration writes: an operator that says nothing
		// is asked about by its name, when somebody wants to know.
		marks.associativity = associativity.flatMap { Compiler.routineAssociativity(of: $0) }
		if traits.contains(.testAssertion) {
			marks.insert(.testAssertion)
		}
		if traits.contains(.hiddenFromBacktrace) {
			marks.insert(.hiddenFromBacktrace)
		}
		if traits.contains(.export) {
			marks.insert(.exported)
		}
		if usesCallerContext {
			marks.insert(.usesCallerContext)
		}
		return marks
	}

	// A routine declaration where it stands in an expression: a named
	// routine was made at the entry of its scope, an anonymous one is made
	// here.
	mutating func emitRoutineValue(_ declaration: RoutineDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if let name = declaration.name?.text {
			if declaration.multiplicity == .multi {
				// The candidate, not the set it was added to.
				try emitDeclaredCandidate(declaration, named: name, at: position, into: target, &runtime)
				return
			}
			guard let location = locate("&" + name) else {
				throw internalError("Routine '\(name)' has no storage", at: position)
			}
			emitLoad(location, into: target)
			return
		}
		guard declaration.multiplicity == .single else {
			throw notYetImplemented("A multi routine without a name", at: position)
		}
		let function = try compileRoutine(declaration, handlesTraits: true, &runtime)
		emitClosure(function, into: target)
		if routineHasLateTraits(declaration) {
			try emitRoutineTraits(declaration, on: target, &runtime)
		}
	}

	// MARK: END

	// The `END` blocks written directly in a scope
	// (`TreeSurvey.ScopeSurvey.endPhasers`).
	mutating func emitEndPhasers(_ phasers: [StatementPrefix], at position: Int, _ runtime: inout Runtime) throws {
		for prefix in phasers {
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
		let function: CompiledFunction
		switch prefix.body {
		case .block(let block):
			function = try compileFunction(kind: .phaser, name: "END", body: block, signature: nil, closureType: .block, &runtime)
		case .statement(let statement):
			// A statement has no scope of its own: its names are those
			// of the code around it.
			function = try compileDetachedStatement(statement, name: "END", at: position, &runtime)
		}

		let standIns = makeStandIns(for: function.captureNames, &runtime)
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

	// Variables of its own for a closure the compiler makes itself, in
	// place of the ones its code captured: a container by the sigil of
	// each name, and nothing for a name that is no variable. All of them
	// are rooted for the rest of the generation.
	mutating func makeStandIns(for names: [String], _ runtime: inout Runtime) -> [Value] {
		var standIns: [Value] = []
		for name in names {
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
				// The code reads the variable through its cell, so the
				// stand-in is a cell too.
				let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
				runtime.heap.setField(cell.ref, ScalarLayout.value, standIn)
				runtime.heap.protect(cell)
				standIn = cell
			}
			standIns.append(standIn)
		}
		return standIns
	}

	// MARK: Statements that run away from where they stand

	// What a function made of one statement does before it: the register
	// of `$/` and somewhere to keep an exception, as at the entry of any
	// function. The statement has no scope of its own: every name in it
	// belongs to the code around it.
	mutating func emitDetachedEntry(_ statements: [Statement], at position: Int, _ runtime: inout Runtime) throws {
		if let location = locateRoutineVariable("$/") {
			builder.matchRegister = try materialize(location, at: position)
		}
		if TreeSurvey.touchesErrorVariable(statements), locateRoutineVariable("$!") == nil {
			let register = try allocate(at: position)
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .nilType, name: "$!")
			builder.emit(.newScalar, register, descriptor)
			hiddenError = register
		}
	}

	// Compiles a statement as a function of its own that takes nothing
	// and returns the value of the statement: the form of `INIT` without
	// a block.
	//
	// With `takingTurns` the statement is a loop whose turns are the
	// values of a lazy sequence: each value is handed over where the
	// turn ends (`loopTurnsAreTaken`), and the function is the producer
	// of that sequence.
	mutating func compileDetachedStatement(
		_ statement: Statement,
		name: String,
		takingTurns: Bool = false,
		valueIsUnread unread: Bool = false,
		at position: Int,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		beginFunction(kind: .phaser, name: name, parameterCount: 0, closureType: .block, at: position)
		defer { endFunction() }
		let result = try allocate(at: position)
		try emitDetachedEntry([statement], at: position, &runtime)
		builder.emit(.loadNil, result)
		// The statement is not one of a list, so nobody has said yet what
		// becomes of the value of the blocks it runs: the body of a loop
		// gives its value to nobody, here as anywhere.
		blockValueIsUnread = blocksAreUnread(in: statement, unread: unread, listIsUnread: unread)
		if takingTurns {
			loopValueIsRead = true
			loopTurnsAreTaken = true
		}
		try emitStatement(statement, into: result, &runtime)
		loopTurnsAreTaken = false
		// The statement of a `gather` gives its value to nobody.
		if unread && mayLeaveFailure(statement) {
			try emitSink(result, of: statement, &runtime)
		}
		blockValueIsUnread = false
		builder.emit(.decont, result, result)
		builder.emit(.ret, result)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: Routines of the program in code that runs while it is read

	// The container of a closure of a routine the program has declared,
	// for code that runs while the unit is read; nil when the routine has
	// not been read to its end or has several candidates.
	//
	// The program makes its own closure of the routine when the scope of
	// the declaration is entered; that scope has no frame yet. The one
	// made here is compiled from the same declaration, once for all such
	// code of the unit. The variables of the program it uses are the
	// storage that code is given (`compileTimeLocation`), so what it
	// stores is what the program finds. The container exists before the
	// body is compiled: a routine that calls itself finds it.
	@inline(never)
	mutating func compileTimeRoutine(_ name: String, from scope: ScopeID, _ runtime: inout Runtime) throws -> Value? {
		guard let found = environment.completedRoutine(named: name, from: scope) else {
			return nil
		}
		if let container = environment.compileTimeRoutine(named: name, in: found.scope) {
			return container
		}
		let container = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		environment.setCompileTimeRoutine(container, named: name, in: found.scope, &runtime)
		// The storage of what the body names, as seen from where the
		// routine stands and from where it is called.
		for variable in TreeSurvey.variableNames(in: found.declaration.body.statements) {
			environment.prepareCompileTimeStorage(of: variable, from: found.scope, &runtime)
			environment.prepareCompileTimeStorage(of: variable, from: scope, &runtime)
		}
		let function = try compileRoutine(found.declaration, &runtime)
		// Nothing of the code that calls it belongs to the routine: a
		// name that happened to be found there gets a variable of its
		// own.
		let standIns = makeStandIns(for: function.captureNames, &runtime)
		let closure = runtime.makeClosure(of: function.code, capturing: standIns)
		runtime.heap.setField(container.ref, ScalarLayout.value, closure)
		return container
	}

	// MARK: Handler blocks

	// Compiles a `CATCH` or `CONTROL` block.
	//
	// The block is a function of one parameter, what was thrown, which is
	// its topic; it has a `$!` and a `$/` of its own. It does not return:
	// it ends by telling the machine whether it has dealt with what was
	// thrown, which is so when a `when` or `default` among its statements
	// ran. A `return` in it returns from the routine around it, and a
	// method like `.resume` leaves it by throwing.
	mutating func compileHandler(_ handler: HandlerBlock, _ runtime: inout Runtime) throws -> CompiledFunction {
		let body = handler.body
		let position = body.range.lowerBound
		beginFunction(kind: .handler, name: "", parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		builder.declareParameter(0, name: "$_")
		variableRegisters[body.scope] = ["$_": Register(0)]
		let flag = try allocate(at: position)
		let scratch = try allocate(at: position)
		let handled = builder.newLabel()
		let end = builder.newLabel()
		try emitFunctionEntry(body.statements, scope: body.scope, at: position, &runtime)
		// A handler block whose own `CATCH` took what its statements
		// threw has ended as one that dealt with its exception.
		handlerCaughtTarget = handled
		try emitScopeBody(body.statements, into: scratch, succeedAt: handled, &runtime)
		handlerCaughtTarget = nil
		leaveScope()
		builder.emitLoadBool(flag, false)
		builder.emitJump(to: end)
		builder.bind(handled)
		builder.emitLoadBool(flag, true)
		builder.bind(end)
		builder.emitEndHandler(flag)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// MARK: INIT

	// The `INIT` constructs written directly in a scope
	// (`TreeSurvey.ScopeSurvey.initPhasers`).
	mutating func emitInitPhasers(_ phasers: [StatementPrefix], _ runtime: inout Runtime) throws {
		for prefix in phasers {
			_ = try emitInitPhaser(prefix, &runtime)
		}
	}

	// Compiles an `INIT` construct and makes its closure now, at compile
	// time, like the closure of an `END` block: it runs before the first
	// statement of the unit, when no scope but the unit's has been
	// entered. The variables of the unit it uses are given to it there;
	// for every other variable it keeps the stand-in it starts out with,
	// in which nothing was ever stored.
	//
	// Returns the cell the value of the construct is kept in: the code
	// where the construct stands reads it.
	mutating func emitInitPhaser(_ prefix: StatementPrefix, _ runtime: inout Runtime) throws -> Value {
		let position = prefix.keywordRange.lowerBound
		if let cell = initCells[position] {
			return cell
		}
		// A text compiled while a program runs is a unit like any other:
		// its constructs run before its first statement. Code that runs
		// while a unit is read has no such moment.
		guard compileTimeScope == nil || isEvaluatedText else {
			throw notYetImplemented("INIT inside BEGIN", at: position)
		}
		let scope = lexicalScope
		let function: CompiledFunction
		switch prefix.body {
		case .block(let block):
			function = try compileFunction(kind: .phaser, name: "INIT", body: block, signature: nil, closureType: .block, &runtime)
		case .statement(let statement):
			function = try compileDetachedStatement(statement, name: "INIT", at: position, &runtime)
		}
		var standIns = makeStandIns(for: function.captureNames, &runtime)
		// A variable of a scope that is entered later, or many times, is
		// the storage that scope starts its variable out from
		// (`emitVariableStorage`): what the construct stores there is
		// what the variable holds when the scope is entered.
		for (index, name) in function.captureNames.enumerated() {
			guard let declaring = environment.declaringScope(of: name, from: scope), declaring != environment.unitScope,
				let prepared = environment.preparedStorage(of: name, in: declaring)
			else {
				continue
			}
			if isBoxed(name) {
				// The stand-in is a cell that holds the container.
				runtime.heap.setField(standIns[index].ref, ScalarLayout.value, prepared)
			} else {
				standIns[index] = prepared
			}
		}
		let closure = runtime.makeClosure(of: function.code, capturing: standIns)
		runtime.heap.protect(closure)
		let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
		runtime.heap.protect(cell)
		initCells[position] = cell
		initPhasers.append(InitPhaser(position: position, closure: closure, cell: cell, captureNames: function.captureNames, scope: scope))
		return cell
	}

	// The part of the unit's code that runs the `INIT` constructs, in the
	// order they are written, each once: the variables of the unit it
	// captured are put in place of their stand-ins, the closure is called,
	// and its value goes into the cell the construct is read from.
	//
	// The runtime is told when the first starts and when the last is done:
	// a program that ends in between has not started, and its `END` blocks
	// do not run.
	mutating func emitInitSection(at position: Int, _ runtime: inout Runtime) throws {
		let unit = environment.unitScope
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emitCallNative(runtime.intrinsics.beginInitPhasers, window, argumentCount: 0)
		for phaser in initPhasers.sorted(by: { $0.position < $1.position }) {
			setLine(phaser.position)
			let closure = builder.constant(rooted: phaser.closure)
			for (index, name) in phaser.captureNames.enumerated() {
				guard let scope = phaser.scope, environment.declaringScope(of: name, from: scope) == unit,
					let home = variableRegisters[unit]?[name]
				else {
					continue
				}
				builder.emit(.loadConst, window, closure)
				builder.emitLoadInt(window.advanced(by: 1), Int64(index))
				builder.emit(.move, window.advanced(by: 2), home)
				builder.emitCallNative(runtime.intrinsics.setCapture, window, argumentCount: 3)
			}
			let cell = builder.constant(rooted: phaser.cell)
			builder.emit(.loadConst, window, cell)
			builder.emit(.loadConst, window.advanced(by: 1), closure)
			builder.emitCall(window.advanced(by: 1), argumentCount: 0)
			builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		}
		builder.emitCallNative(runtime.intrinsics.endInitPhasers, window, argumentCount: 0)
		release(to: mark)
	}

	// MARK: Calls

	/// Where the callee of a call comes from.
	enum Callee {
		/// A variable or a routine found by name.
		case located(Location)
		/// The value of an expression.
		case value(Expr)
		/// A method, looked up by name on the value of an expression when
		/// the call runs; that value is the first argument of the call.
		case method(invocant: Expr, name: String)
		/// A method of the metaobject of the value of an expression,
		/// looked up when the call runs; the metaobject and that value are
		/// the first two arguments of the call.
		case metaMethod(subject: Expr, name: String)
		/// A built-in routine, called with arguments passed by name or
		/// flattened.
		case native(NativeID)
		/// A routine a package holds under its name: the content of the
		/// variable of the package, which may still be empty when the
		/// call runs.
		case packageRoutine(container: Value, name: String, package: String)
		/// The method a type has under a name (`invocant.Type::name`),
		/// looked up before the arguments are computed; the value of the
		/// invocant is the first argument of the call.
		case qualifiedMethod(invocant: Expr, qualifier: TypeConstraint, name: String)
		/// A private method (`invocant!name`), found in the class the
		/// call names before the arguments are computed; the value of
		/// the invocant is the first argument of the call.
		case privateMethod(PrivateMethodCall)
		/// A method as `method`, called only when the invocant has one
		/// (`invocant.?name`): without one the arguments are computed
		/// all the same and the call gives `Nil`.
		case maybeMethod(invocant: Expr, name: String)
	}

	// A call of a callable value: the callee and the arguments, as they
	// are, in one window; the result comes back in its first register.
	//
	// Positional arguments alone are the plain call instruction. With an
	// argument passed by name or flattened, the call goes with a
	// description of its arguments, and so does every call whose callee
	// is the name of a method or a built-in routine: the description says
	// what the callee register holds. Without flattening the window holds
	// the positional arguments first and the named ones after them,
	// whatever order they are written in; each is still computed where it
	// is written, so the order of evaluation is the order of the source.
	// With flattening the window keeps the written order, because where a
	// flattened hash stands among named arguments decides which of two
	// equal names is the last.
	mutating func emitCall(_ callee: Callee, _ list: ArgumentList, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let arguments = list.arguments
		let mark = nextRegister
		// The invocant of a method is one more argument, in front of the
		// written ones.
		var lead = 0
		if case .method = callee {
			lead = 1
		}
		if case .metaMethod = callee {
			// The metaobject as the invocant, then the object asked about.
			lead = 2
		}
		if case .qualifiedMethod = callee {
			lead = 1
		}
		if case .privateMethod = callee {
			lead = 1
		}
		if case .maybeMethod = callee {
			lead = 1
		}
		let window = try allocate(arguments.count + 1 + lead, at: position)
		switch callee {
		case .privateMethod(let call):
			try emitPrivateCallee(call, into: window, at: position, &runtime)
		case .maybeMethod(let invocant, let name):
			selfItemIsReadNext = true
			try emitValue(invocant, into: window.advanced(by: 1), &runtime)
			builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
			try emitPunOfWrittenRole(invocant, named: name, in: window.advanced(by: 1), at: position, &runtime)
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(name).id))
		case .qualifiedMethod(let invocant, let qualifier, let name):
			try emitQualifiedCallee(invocant: invocant, qualifier: qualifier, name: name, into: window, at: position, &runtime)
		case .located(let location):
			emitLoad(location, into: window)
		case .value(let expression):
			try emitExpression(expression, into: window, &runtime)
			if isWrittenAsRole(expression, runtime) {
				// A role called like a routine (`R.()`): the class that
				// stands in for it is what is called.
				try emitPunIfRole(window, at: position, forCall: true, &runtime)
			}
		case .method(let invocant, let name):
			// The invocant goes without its container.
			selfItemIsReadNext = true
			try emitValue(invocant, into: window.advanced(by: 1), &runtime)
			builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
			if isWrittenAsRole(invocant, runtime) && !CodeGenerator.methodsOfRoleItself.contains(name) {
				// A role used as a class: the method is called on the
				// class that stands in for it.
				try emitPunIfRole(window.advanced(by: 1), at: position, forCall: true, &runtime)
			}
			// The name stands for the callee: the call looks the method
			// up on the invocant, and calls one written in Swift with the
			// named arguments beside the positional ones.
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(name).id))
		case .native(let native):
			builder.emitLoadInt(window, Int64(native.raw))
		case .metaMethod(let subject, let name):
			let object = window.advanced(by: 2)
			let how = window.advanced(by: 1)
			selfItemIsReadNext = true
			try emitValue(subject, into: object, &runtime)
			builder.emit(.decont, object, object)
			if CodeGenerator.metaMethodsOfPun.contains(name) {
				try emitPunIfRole(object, at: position, &runtime)
			}
			builder.emit(.move, how, object)
			setLine(position)
			builder.emitCallNative(runtime.classIntrinsics.how, how, argumentCount: 1)
			// As for a method: the metaobject is the invocant.
			builder.emitLoadInt(window, Int64(runtime.symbols.intern(name).id))
		case .packageRoutine(let container, let name, let package):
			let pooled = builder.constant(rooted: container)
			builder.emit(.loadConst, window, pooled)
			builder.emit(.decont, window, window)
			let found = builder.newLabel()
			builder.emitJump(.jumpIfDefined, window, to: found)
			let failureMark = nextRegister
			let failure = try allocate(2, at: position)
			let routineName = builder.constant(string: name)
			builder.emit(.loadConst, failure, routineName)
			let packageName = builder.constant(string: package)
			builder.emit(.loadConst, failure.advanced(by: 1), packageName)
			setLine(position)
			builder.emitCallNative(runtime.classIntrinsics.missingSymbol, failure, argumentCount: 2)
			release(to: failureMark)
			builder.bind(found)
		}
		var positionalCount = 0
		var flattens = false
		for argument in arguments {
			switch argument {
			case .positional:
				positionalCount += 1
			case .named:
				break
			case .flattened:
				flattens = true
			}
		}
		// What the call site says the callee register holds. Only a value
		// to call can take the plain call instruction.
		var calleeKind = CallSiteCallee.value
		switch callee {
		case .method, .metaMethod, .maybeMethod:
			calleeKind = .methodName
		case .native:
			calleeKind = .native
		case .located, .value, .packageRoutine, .qualifiedMethod, .privateMethod:
			break
		}
		if positionalCount == arguments.count && calleeKind == .value {
			for (index, argument) in arguments.enumerated() {
				if case .positional(let expression) = argument {
					try emitExpression(expression, into: window.advanced(by: index + 1 + lead), &runtime)
					try emitNativeArgument(expression, window.advanced(by: index + 1 + lead))
				}
			}
			setLine(position)
			builder.emitCall(window, argumentCount: arguments.count + lead)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}

		// The invocant of a method is described as the first positional
		// argument.
		var site = [CallSiteArgument](repeating: .positional, count: lead)
		var names: [CallSiteArgument] = []
		var nextPositional = 0
		var nextNamed = 0
		for (index, argument) in arguments.enumerated() {
			switch argument {
			case .positional(let expression):
				let place = flattens ? index : nextPositional
				nextPositional += 1
				try emitExpression(expression, into: window.advanced(by: place + 1 + lead), &runtime)
				site.append(.positional)
			case .named(let named):
				let place = flattens ? index : positionalCount + nextNamed
				nextNamed += 1
				try emitExpression(named.value, into: window.advanced(by: place + 1 + lead), &runtime)
				let name = CallSiteArgument.named(runtime.symbols.intern(named.name))
				if flattens {
					site.append(name)
				} else {
					names.append(name)
				}
			case .flattened(let expression):
				try emitExpression(expression, into: window.advanced(by: index + 1 + lead), &runtime)
				site.append(.flattened)
			}
		}
		let described = builder.constant(callSite: site + names, callee: calleeKind)
		setLine(position)
		var skipped: Label?
		if case .maybeMethod = callee {
			skipped = try emitMethodQuestion(window, at: position, &runtime)
		}
		builder.emitCallWith(window, argumentCount: arguments.count + lead, callSite: described)
		if let skipped {
			builder.bind(skipped)
		}
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// A call of the value of an expression.
	mutating func emitInvocation(_ invocation: Invocation, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if try emitBuiltinInvocation(invocation, at: position, into: target, &runtime) {
			return
		}
		if case .coercionType = invocation.callee.kind, try emitCoercionTypeCall(invocation, at: position, into: target, &runtime) {
			return
		}
		if case .typeName = invocation.callee.kind, !invocation.arguments.arguments.isEmpty {
			// `Int.("8")` is `Int("8")`: the routine calls the method
			// `CALL-ME` of a type that has one and converts otherwise.
			// For a role it asks the class that stands in for it, which
			// has the methods of the role only once it is made.
			try emitPunOfCalledRole(invocation.callee, at: position, &runtime)
			if try emitCoercionTypeCall(invocation, at: position, into: target, &runtime) {
				return
			}
		}
		if case .termName(let name) = invocation.callee.kind, name.parts.count > 1, !invocation.hasInvocantArgument {
			// `E::key(1)` with a value of an enumeration that came from
			// elsewhere, which is read as a term: the same call as with
			// one of this unit, which is read as a routine.
			let call = Call(name: name, nameRange: invocation.callee.range, arguments: invocation.arguments)
			if try emitEnumMemberCall(call, at: position, into: target, &runtime) {
				return
			}
		}
		try emitCall(.value(invocation.callee), invocation.arguments, at: position, into: target, &runtime)
	}

	// `&name(…)` where the name is a routine written in Swift, an
	// operator included: no value is loaded for the callee, because
	// calling the routine by its name does the same without the code in
	// between. False for every other callee: a routine or variable of the
	// program and a routine of the prelude are values, and the words the
	// generator turns into jumps are no routines at all.
	@inline(never)
	mutating func emitBuiltinInvocation(_ invocation: Invocation, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .variable(let variable) = invocation.callee.kind,
			variable.sigil == .code, variable.twigil == nil, !variable.isQualified
		else {
			return false
		}
		let name = variable.name
		if locate(variable.text) != nil || CodeGenerator.wordsWithoutRoutineValue.contains(name) {
			return false
		}
		// An operator named as a routine is called by that name too: its
		// value is code of two operands (one for a prefix or postfix),
		// while the routine itself takes as many as it is given.
		if coreRoutine(named: name, runtime) != nil {
			return false
		}
		guard runtime.findRoutine(name) != nil else {
			return false
		}
		let call = Call(name: Name(name), nameRange: variable.range, arguments: invocation.arguments)
		try emitNamedCall(call, at: position, into: target, &runtime)
		return true
	}

	// Names a call by name gives a meaning of its own, which a call
	// through `&name` must not take over.
	static let wordsWithoutRoutineValue: Set<String> = ["return", "next", "last", "redo", "die", "fail", "EVAL"]

	// The placeholder variables that stand for the arguments nobody asked
	// for: the positional ones and the named ones.
	static let restPlaceholderName = "@_"
	static let namedRestPlaceholderName = "%_"

	// The words among those that are built-in routines all the same, which
	// a call by name only reaches when it cannot be a jump or needs no
	// routine: as values they are the routines.
	static let wordsWithRoutine: Set<String> = ["next", "last", "redo", "die"]

	// One of the words a call by name gives a meaning of its own, as a
	// value (`my &r = &return; f(&next)`): the built-in routine for the
	// words that have one, and for `return` and `fail` code of the runtime
	// that ends the nearest routine on the stack of calls. Nil for every
	// other name.
	@inline(never)
	func controlWordValue(named name: String, _ runtime: inout Runtime) -> Value? {
		if CodeGenerator.wordsWithRoutine.contains(name) {
			return runtime.routineValue(named: name)
		}
		// The runtime registers what stands behind these two when they are
		// first asked for, which the units it starts with must not cause:
		// their state is kept and brought back without it.
		if (name == "return" || name == "fail") && !extendsCoreTypes {
			return runtime.controlRoutineValue(named: name)
		}
		return nil
	}

	// The failure of `&name` where nothing gives the name a value: a word
	// that has no routine to stand for it yet, or a routine nobody
	// declared.
	@inline(never)
	func routineWithoutValue(_ name: String, at position: Int) -> SyntaxError {
		if CodeGenerator.wordsWithoutRoutineValue.contains(name) {
			return notYetImplemented("The routine '\(name)' as a value", at: position)
		}
		return undeclaredName(name, hasArguments: true, at: position)
	}

	// The topic of a block without a signature, described as the
	// parameter it is: it takes any value, as it comes, and may be left
	// out.
	static func topicParameterInfo() -> ParameterInfo {
		var info = ParameterInfo(name: "$_", type: .mu)
		info.absentType = .mu
		info.isRaw = true
		info.isMultiInvocant = false
		return info
	}

	// A call of a routine by name. A routine of the program hides a
	// built-in of the same name; `return` and a `die` without arguments
	// are not calls at all.
	//
	// A call nests in its own arguments (`f(f(f(1)))`), so this function
	// only chooses: every kind of call is compiled by a function of its
	// own, and none of their locals lies in the frame that recurses.
	mutating func emitNamedCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if try emitTypeCallBesideRoutine(call, at: position, into: target, &runtime) {
			return
		}
		if try emitProgramRoutineCall(call, at: position, into: target, &runtime) {
			return
		}
		if call.name.parts.count > 1 {
			try emitPackageRoutineCall(call, at: position, into: target, &runtime)
			return
		}
		if try emitCompileTimeRoutineCall(call, at: position, into: target, &runtime) {
			return
		}
		if try emitWordCall(call, at: position, into: target, &runtime) {
			return
		}
		if try emitRedispatchCall(call, at: position, into: target, &runtime) {
			return
		}
		if try emitCoreRoutineCall(call, at: position, into: target, &runtime) {
			return
		}
		if try emitBuiltinCallWithNamed(call, at: position, into: target, &runtime) {
			return
		}
		try emitBuiltinCall(call, at: position, into: target, &runtime)
	}

	// A name that is a type and a routine of the program at once, called
	// with arguments: the type wins, wherever either is declared, and the
	// arguments are turned into it. The routine is reached as `&name(…)`
	// alone. Returns false, having emitted nothing, for every other call.
	@inline(never)
	mutating func emitTypeCallBesideRoutine(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		// Without arguments the call names the coercion of anything into
		// the type; a name written alone is no call and never comes here.
		guard call.name.parts.count == 1, !CodeGenerator.isBareName(call), typeID(named: call.name.text, runtime) != nil,
			locate("&" + call.name.text) != nil
		else {
			return false
		}
		return try emitTypeCoercion(call, at: position, into: target, &runtime)
	}

	// A call of a routine the program declares, or one a scope around
	// the call holds. Returns false, having emitted nothing, when no
	// scope has the name.
	@inline(never)
	mutating func emitProgramRoutineCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = call.name.text
		guard let routine = locate("&" + name) else {
			return false
		}
		if CodeGenerator.isBareName(call), call.name.parts.count == 1,
			let declared = environment.declaredClass(named: name, from: lexicalScope), runtime.isPackageObjectType(declared)
		{
			// A package of the scope and a routine under one name: the
			// name written alone is the package, and the routine is
			// reached with parentheses or as `&name`.
			return try emitPackageTerm(call, at: position, into: target, &runtime)
		}
		try checkCall(of: name, call.arguments, at: position, runtime)
		if calleeWantsContext(name, routine, runtime) {
			try emitCallHandingContext(routine, call.arguments, at: position, into: target, &runtime)
			return true
		}
		if isBoxed("&" + name) {
			// A variable the program binds is kept in a cell: what is
			// called is what the cell holds now, read as where the
			// variable is written with its sigil.
			let variable = Variable(sigil: .code, name: name, range: call.nameRange)
			try emitCall(.value(Expr(kind: .variable(variable), range: call.nameRange)), call.arguments, at: position, into: target, &runtime)
			return true
		}
		try emitCall(.located(routine), call.arguments, at: position, into: target, &runtime)
		return true
	}

	// `B::c` where `B` is an enumeration of the unit whose keys are plain
	// words, reached before the keys were given their values at the entry
	// of the scope (the initializer of a constant runs there first): the
	// keys up to the one asked for are made here, in order, as the entry
	// of the scope makes them, which then finds them made. Returns false,
	// having emitted nothing, for any other name.
	@inline(never)
	mutating func emitEarlyEnumKey(_ name: Name, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard !plainUnitEnums.isEmpty, name.parts.count > 1, let key = name.parts.last else {
			return false
		}
		let owner = Name(parts: Array(name.parts.dropLast()))
		guard let type = typeID(named: owner.text, runtime), plainUnitEnums.contains(type.raw), let keys = unitEnumKeys[type.raw],
			let wanted = keys.firstIndex(of: key)
		else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(4, at: position)
		let last = try allocate(at: position)
		setLine(position)
		for index in 0...wanted {
			try emitEnumKey(keys[index], at: index, of: type, written: false, window, last, position, &runtime)
		}
		builder.emit(.move, target, last)
		release(to: mark)
		return true
	}

	// A routine named with its package: what the package holds under the
	// name when the call runs. The package may be declared further down;
	// its routines are known under its name from the entry of the scope
	// it is declared in.
	@inline(never)
	mutating func emitPackageRoutineCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let ownPackage = packagePrefix(of: lexicalScope).split(separator: ":", omittingEmptySubsequences: true).map(String.init)
		if call.name.parts.count > 1, call.name.parts[0] == "OUR", call.name.parts.count > 2 || !ownPackage.isEmpty {
			// `OUR::E::b`: `OUR` is the package the code stands in, so the
			// name is the one written without it, from that package.
			let prefix = ownPackage
			var renamed = call
			renamed.name = Name(parts: prefix + Array(call.name.parts.dropFirst()))
			try emitPackageRoutineCall(renamed, at: position, into: target, &runtime)
			return
		}
		if call.name.parts.count > 1 {
			// `constant G = Type; G::name`: the constant is another name
			// of the type, and so of its package.
			let owner = Name(parts: Array(call.name.parts.dropLast()))
			if let aliased = environment.typeNamed(byConstant: owner.text, from: lexicalScope), aliased.text != owner.text {
				var renamed = call
				renamed.name = Name(parts: aliased.parts + [call.name.parts[call.name.parts.count - 1]])
				try emitPackageRoutineCall(renamed, at: position, into: target, &runtime)
				return
			}
		}
		if call.name.parts.count == 2,
			environment.packagePrefix(ofPackageNamed: call.name.parts[0], from: lexicalScope) == nil,
			let declared = environment.declaredClass(named: call.name.parts[0], from: lexicalScope), runtime.isPackageObjectType(declared)
		{
			// A package an `import` brought under its short name: what
			// is asked of it is asked of the package under its full
			// name, which is where its routines are kept.
			let full = runtime.types.name(of: declared)
			if full != call.name.parts[0], full.hasSuffix("::" + call.name.parts[0]) {
				var parts: [String] = []
				for part in full.split(separator: ":", omittingEmptySubsequences: true) {
					parts.append(String(part))
				}
				var renamed = call
				renamed.name = Name(parts: parts + [call.name.parts[1]])
				try emitPackageRoutineCall(renamed, at: position, into: target, &runtime)
				return
			}
		}
		if call.name.parts.count > 1, call.name.parts[0] != Runtime.globalPackageName, call.name.parts[0] != "OUR",
			let found = environment.packagePrefix(ofPackageLeading: call.name.parts, from: lexicalScope)
		{
			// A package named by its own name, of one part or several,
			// from inside the package it is declared in (`Q::f()` and
			// `A::B::f()` in `package P` for `P::Q` and `P::A::B`): its
			// routines are kept under the full name.
			var resolved: [String] = []
			for part in found.prefix.split(separator: ":", omittingEmptySubsequences: true) {
				resolved.append(String(part))
			}
			if resolved.count > found.count, resolved != Array(call.name.parts.prefix(resolved.count)) {
				var renamed = call
				renamed.name = Name(parts: resolved + Array(call.name.parts.dropFirst(found.count)))
				try emitPackageRoutineCall(renamed, at: position, into: target, &runtime)
				return
			}
		}
		if try emitPackageTerm(call, at: position, into: target, &runtime) {
			return
		}
		if !call.arguments.arguments.isEmpty, try emitEnumMemberCall(call, at: position, into: target, &runtime) {
			return
		}
		var parts = call.name.parts
		if parts.count == 2, parts[0] == "GLOBAL" || parts[0] == "OUR" {
			// `GLOBAL::f(…)`, and `OUR::f(…)` outside of every package:
			// the routine the outermost package has under the name; a
			// name written alone may be a package that exists because
			// something in it does (`$OUR::A::x = 1; OUR::A.WHO`).
			let name = parts[1]
			if CodeGenerator.isBareName(call), runtime.existingGlobalVariable("&" + name) == nil, runtime.isKnownPackage(name) {
				let type = try runtime.packageObjectType(named: name)
				let pooled = builder.constant(typeObject: type)
				builder.emit(.loadConst, target, pooled)
				return
			}
			if CodeGenerator.isBareName(call), runtime.existingGlobalVariable("&" + name) == nil,
				let late = runtime.findRoutine(Runtime.outermostNameRoutineName)
			{
				// Nothing has the name yet. A text compiled before the
				// code gets here may declare a class of the name, and a
				// module of the name may be loaded by then: what the
				// name stands for is asked when the code runs.
				let mark = nextRegister
				let window = try allocate(at: position)
				let pooled = builder.constant(string: name)
				builder.emit(.loadConst, window, pooled)
				setLine(position)
				builder.emitCallNative(late, window, argumentCount: 1)
				builder.emit(.move, target, window)
				release(to: mark)
				return
			}
			// Naming the routine declares nothing: see below.
			let container = runtime.mentionedPackageVariable("&" + name)
			try emitCall(
				.packageRoutine(container: container, name: name, package: Runtime.globalPackageName),
				call.arguments, at: position, into: target, &runtime)
			return
		}
		if parts[0] == "GLOBAL" && parts.count > 2 {
			parts.removeFirst()
		}
		let routineName = parts.removeLast()
		let package = parts.joined(separator: "::")
		// The call only names the routine. The container is the one a
		// declaration of the routine fills, now or later, but until
		// something is in it the package does not show the name: a name
		// that turns out to be a constant or a key of an enumeration
		// (`E::key`) must not leave an empty routine behind.
		let container = runtime.mentionedPackageVariable("&" + package + "::" + routineName)
		var found: Label?
		if call.arguments.arguments.isEmpty {
			// Without arguments the name may be that of a constant of
			// the package, which is its value. Whether the package has
			// one is known when the code runs: a package may be declared
			// further down, or by another unit. A constant holds a
			// defined value; anything else goes on to the routine.
			let constant = runtime.globalVariable(packageTermKey(call.name))
			let pooled = builder.constant(rooted: constant)
			let done = builder.newLabel()
			builder.emit(.loadConst, target, pooled)
			builder.emit(.decont, target, target)
			builder.emitJump(.jumpIfDefined, target, to: done)
			if try emitEarlyEnumKey(call.name, at: position, into: target, &runtime) {
				// A key of an enumeration of the unit, asked for before
				// the enumeration was given its keys: no routine is meant.
				builder.bind(done)
				return
			}
			found = done
		}
		defer {
			if let found {
				builder.bind(found)
			}
		}
		try emitCall(
			.packageRoutine(container: container, name: routineName, package: package),
			call.arguments,
			at: position,
			into: target,
			&runtime
		)
	}

	// Code that runs while the program is read: the routines the program
	// declares have no code yet. One that has been read to its end is
	// compiled for this code. Returns false, having emitted nothing, for
	// any other call.
	@inline(never)
	mutating func emitCompileTimeRoutineCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = call.name.text
		guard let scope = compileTimeScope, environment.role(of: "&" + name, from: scope) == .routine else {
			return false
		}
		guard let container = try compileTimeRoutine(name, from: scope, &runtime) else {
			throw notYetImplemented("Calling the routine '\(name)' of the program from BEGIN", at: position)
		}
		try emitCall(
			.packageRoutine(container: container, name: name, package: "GLOBAL"),
			call.arguments, at: position, into: target, &runtime)
		return true
	}

	// The words that are a construct of the language written as a call:
	// `fail`, `succeed`, `proceed`, `leave`, `EVAL`. Returns false, having
	// emitted nothing, for any other name, and for one of these that
	// turns out to be an ordinary call.
	@inline(never)
	mutating func emitWordCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = call.name.text
		if name == CodeGenerator.mainEntryName {
			try emitMainEntry(at: position, into: target, &runtime)
			return true
		}
		if name == "fail", try emitFail(call, at: position, into: target, &runtime) {
			return true
		}
		if name == "succeed" || name == "proceed", try emitWhenJump(call, at: position, into: target, &runtime) {
			return true
		}
		if name == "leave", runtime.findRoutine(name) == nil, try emitLeave(call, at: position, into: target, &runtime) {
			return true
		}
		if name == "EVAL" {
			try checkEvalPolicy(call, at: position)
			if try emitEval(call, at: position, into: target, &runtime) {
				return true
			}
		}
		return false
	}

	// A routine of the library that is written in the language: code the
	// runtime keeps, called like any code. Returns false, having emitted
	// nothing, for any other name.
	@inline(never)
	mutating func emitCoreRoutineCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = call.name.text
		guard runtime.findRoutine(name) == nil, let routine = coreRoutine(named: name, runtime) else {
			return false
		}
		let location = Location.constant(routine)
		if calleeWantsContext(name, location, runtime) {
			try emitCallHandingContext(location, call.arguments, at: position, into: target, &runtime)
		} else {
			try emitCall(.located(location), call.arguments, at: position, into: target, &runtime)
		}
		return true
	}

	// What is left of the calls by name: a built-in routine called with
	// positional arguments, or one of the words `return`, `next`, `last`,
	// `redo` and `die`, which take no others. A name nothing has is said
	// to be that, whatever the arguments of the call are.
	@inline(never)
	mutating func emitBuiltinCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let name = call.name.text
		let isWord = name == "return" || name == "next" || name == "last" || name == "redo" || name == "die"
		if !isWord && runtime.findRoutine(name) == nil {
			if try emitPackageTerm(call, at: position, into: target, &runtime) {
				return
			}
			if CodeGenerator.isBareName(call) {
				if call.nameRange.count != name.unicodeScalars.count, let type = typeID(named: name, runtime) {
					// A name the parser made up for a type that a
					// construct names before its declaration (the grammar
					// of `<G::rule>`): the type, known by now.
					let pooled = builder.constant(typeObject: type)
					builder.emit(.loadConst, target, pooled)
					return
				}
				// A name written alone that nothing stood for when it was
				// read: a type declared further down does not reach back.
				throw undeclaredName(name, hasArguments: false, at: call.nameRange.lowerBound)
			}
			if try emitTypeCoercion(call, at: position, into: target, &runtime) {
				return
			}
			throw undeclaredName(name, hasArguments: !call.arguments.arguments.isEmpty, at: call.nameRange.lowerBound)
		}
		if name == "return", try emitReturnOfFlattened(call, at: position, into: target, &runtime) {
			return
		}
		let arguments = try positionalArguments(call.arguments)
		if name == "return" {
			try emitReturn(arguments, at: position, into: target, &runtime)
			return
		}
		if name == "next" || name == "last" || name == "redo" {
			if try emitLoopJump(name, arguments, at: position, into: target, &runtime) {
				return
			}
		}
		if name == "die" && arguments.isEmpty {
			try emitDieAgain(at: position, into: target, &runtime)
			return
		}
		guard let native = runtime.findRoutine(name) else {
			throw undeclaredName(name, hasArguments: !arguments.isEmpty, at: call.nameRange.lowerBound)
		}
		try checkBuiltinCall(of: name, native, arguments, at: position, runtime)
		try emitRoutineCall(native, arguments, at: position, into: target, &runtime)
	}

	// `return |a, $b, |c`: a `return` with an argument flattened into its
	// list. The list is made by the list constructor, called with the
	// arguments as any call passes them, the flattened ones giving their
	// elements; the routine returns that list. Returns false, having
	// emitted nothing, for a `return` without such an argument and for
	// one with an argument passed by name.
	@inline(never)
	mutating func emitReturnOfFlattened(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		var flattens = false
		for argument in call.arguments.arguments {
			switch argument {
			case .positional:
				break
			case .named:
				return false
			case .flattened:
				flattens = true
			}
		}
		guard flattens, let list = runtime.findRoutine("infix:<,>") else {
			return false
		}
		try emitCall(.native(list), call.arguments, at: position, into: target, &runtime)
		try emitReturnOfValue(at: position, into: target, &runtime)
		return true
	}

	// A call of a built-in routine with an argument passed by name or
	// flattened: the native function is called with the positional
	// arguments, and asks the runtime for the named ones it knows. Returns
	// false, having emitted nothing, for a call with positional arguments
	// alone, for the words that are not calls (`return`, `next`, `last`,
	// `redo`, `die`) and for a name no built-in has.
	@inline(never)
	mutating func emitBuiltinCallWithNamed(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let isPlain = !call.arguments.arguments.contains { argument in
			if case .positional = argument {
				return false
			}
			return true
		}
		if isPlain {
			return false
		}
		let name = call.name.text
		if name == "return" || name == "next" || name == "last" || name == "redo" || name == "die" {
			return false
		}
		guard let native = runtime.findRoutine(name) else {
			return false
		}
		try emitCall(.native(native), call.arguments, at: position, into: target, &runtime)
		return true
	}

	// `Type(…)`, the name of a type called with arguments where no routine
	// has that name: the arguments are turned into the type. The routine
	// that does it gets the type object in front of the arguments, which
	// go as they are written. Returns false, having emitted nothing, for
	// a name that is no type and for a call without arguments, which
	// names a type of its own instead of making a value.
	@inline(never)
	mutating func emitTypeCoercion(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard call.name.parts.count == 1, let wantedType = typeID(named: call.name.text, runtime) else {
			return false
		}
		if call.arguments.arguments.isEmpty {
			// `Int()`: the type that turns anything into an `Int`.
			try emitCoercionTypeValue(wantedType, from: nil, at: position, into: target, &runtime)
			return true
		}
		guard let native = runtime.findRoutine(Runtime.coercionRoutineName) else {
			return false
		}
		if call.arguments.arguments.count == 1, case .positional(let only) = call.arguments.arguments[0] {
			switch only.kind {
			case .typeName, .definiteType, .parameterizedType:
				// A type between the parentheses names the type of the
				// values that are turned: a type again, not a value.
				try emitCoercionTypeValue(wantedType, from: only, at: position, into: target, &runtime)
				return true
			default:
				break
			}
		}
		let wanted = Expr(kind: .typeName(call.name), range: call.nameRange)
		try emitPunOfCalledRole(wanted, at: position, &runtime)
		var values: [Expr] = [wanted]
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				// An argument passed by name or flattened: the call is
				// described to the routine, which takes the flattened
				// ones and refuses the named.
				let arguments = ArgumentList(
					arguments: [.positional(wanted)] + call.arguments.arguments,
					range: call.arguments.range
				)
				try emitCall(.native(native), arguments, at: position, into: target, &runtime)
				return true
			}
			values.append(expression)
		}
		try emitRoutineCall(native, values, at: position, into: target, &runtime)
		return true
	}

	// A role called like a routine is the class that stands in for it:
	// the class is made here, in front of the call, and the routine that
	// takes the call finds it with the methods of the role. Nothing is
	// emitted for a type that is no role.
	@inline(never)
	mutating func emitPunOfCalledRole(_ wanted: Expr, at position: Int, _ runtime: inout Runtime) throws {
		guard isWrittenAsRole(wanted, runtime) else {
			return
		}
		let mark = nextRegister
		let scratch = try allocate(at: position)
		try emitExpression(wanted, into: scratch, &runtime)
		builder.emit(.decont, scratch, scratch)
		try emitPunIfRole(scratch, at: position, &runtime)
		release(to: mark)
	}

	// Checks a call of a built-in routine that was registered with a
	// description of its parameters. When every argument is one whose type
	// is known while compiling, and their number is one the routine never
	// takes, the program does not compile.
	func checkBuiltinCall(of name: String, _ native: NativeID, _ arguments: [Expr], at position: Int, _ runtime: borrowing Runtime) throws {
		guard let signature = runtime.signature(ofRoutine: native) else {
			return
		}
		var shown: [String] = []
		for argument in arguments {
			guard let known = knownArgument(argument, runtime) else {
				return
			}
			shown.append(known.shown)
		}
		var fits = arguments.count >= signature.required
		if let most = signature.most, arguments.count > most {
			fits = false
		}
		if !fits {
			throw callNeverWorks(
				name,
				"Calling \(name)(\(shown.joined(separator: ", "))) will never work with signature of the proto \(signature.shown)",
				at: position
			)
		}
		try checkBuiltinCandidates(of: name, native, arguments, at: position, runtime)
	}

	// Tells whether the function being generated, a block, stands in a
	// routine: whether a `return` in it has a routine to return from.
	func isNestedInRoutine() -> Bool {
		var level = enclosing.count - 1
		while level >= 0 {
			switch enclosing[level].kind {
			case .routine:
				return true
			case .unit:
				return false
			case .block, .phaser, .handler:
				level -= 1
			}
		}
		return false
	}

	// `return` returns from the routine it is written in.
	//
	// In the body of the routine, the frame of the routine is the frame
	// that is running, so the instruction that ends it is all it takes,
	// wherever in the body it stands: blocks of conditionals and loops run
	// in that frame too.
	//
	// In a block that is a value, another frame is running, possibly many
	// calls away from the routine's. The block has captured the activation
	// token of the routine it is written in; the machine finds the frame
	// that holds the token, gives up every frame above it and lets the
	// caller of the routine go on. That is the shape of a control
	// exception: thrown here, taken by one frame further down, and what
	// lies in between unwound through the one place where frames end
	// without returning.
	//
	// Where no routine is around, the `return` fails when it is reached.
	mutating func emitReturn(_ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		if arguments.isEmpty, let written = returnValues.last, let value = written {
			// A routine that says what it returns: a `return` without a
			// value gives that.
			try emitReturnValue(value, into: target, &runtime)
		} else if arguments.isEmpty {
			builder.emit(.loadNil, target)
		} else if arguments.count == 1, returnsSelfItem(arguments[0]) {
			// The instruction the return ends with makes the item.
			try emitBareSelfCall(arguments[0], into: target, &runtime)
			try emitReturnOfValue(at: position, into: target, itemMode: ItemMode.always, &runtime)
			return
		} else if arguments.count == 1 {
			try emitExpression(arguments[0], into: target, &runtime)
		} else {
			guard let list = runtime.findRoutine("infix:<,>") else {
				throw internalError("The list constructor is missing", at: position)
			}
			try emitRoutineCall(list, arguments, at: position, into: target, &runtime)
		}
		try emitReturnOfValue(at: position, into: target, &runtime)
	}

	// Returns the value in `target` from the routine the code stands in:
	// what `return` does once its value is computed, and what `fail` does
	// with the failure it made.
	//
	// `keepingContainer` says that the value goes out with the container
	// it sits in, whatever the routine is declared with. `itemMode` says
	// which lists leave as one item: those that lie in a container, or,
	// for a value that is an item by the way it is written, every one.
	mutating func emitReturnOfValue(
		at position: Int, into target: Register, keepingContainer: Bool = false, itemMode: Int = ItemMode.onlyFromContainer,
		_ runtime: inout Runtime
	) throws {
		setLine(position)
		if isInCondition(), emitLeavingCondition(target, at: position, &runtime) {
			// The condition of a subset or of a `where` is nothing to
			// return from: the call never comes back.
			return
		}
		if let written = returnTypes.last, let returnType = written {
			// Checked where the value is, before any frame is given up.
			try emitReturnTypeCheck(target, returnType, at: position, &runtime)
		}
		// A routine declared `is raw` returns what it was given, as it is.
		let returnsRaw = keepingContainer || (rawReturns.last ?? false)
		if functionKind == .routine && !returnsThroughToken {
			// As at the end of the body: a value, and an item as an item.
			if !returnsRaw {
				builder.emit(.item, target, target, immediate: itemMode)
			}
			emitReturnLeaving(target)
			return
		}
		// In a routine with a `CONTROL` block the `return` is thrown from
		// the routine's own frame, so that the block gets to see it; when
		// the block lets it pass, the frame ends as it would have.
		guard functionKind == .routine || (functionKind != .unit && isNestedInRoutine()) else {
			// A text compiled while a program runs is a block of the
			// routine that had it compiled, when there is one: that
			// routine handed its token over with everything else the
			// text can see.
			if isEvaluatedText, let token = locateRoutineVariable(CodeGenerator.returnTokenName) {
				builder.emit(.item, target, target, immediate: itemMode)
				let mark = nextRegister
				let holder = try materialize(token, at: position)
				builder.emitReturnFrom(target, token: holder)
				release(to: mark)
				return
			}
			builder.emitCallNative(runtime.intrinsics.returnOutside, target, argumentCount: 0)
			return
		}
		guard let token = locate(CodeGenerator.returnTokenName) else {
			throw internalError("The routine around a return keeps no activation token", at: position)
		}
		if !returnsRaw {
			builder.emit(.item, target, target, immediate: itemMode)
		}
		let mark = nextRegister
		let holder = try materialize(token, at: position)
		builder.emitReturnFrom(target, token: holder)
		release(to: mark)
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
	//
	// A block with a `CATCH` of its own is not protected by the `try`: the
	// `CATCH` decides what is caught, what it lets pass goes on outwards,
	// and `$!` is left as the block leaves it.
	mutating func emitTry(_ prefix: StatementPrefix, into target: Register, _ runtime: inout Runtime) throws {
		let position = prefix.keywordRange.lowerBound
		// In the block of a `try` a call that gives a `Failure` throws
		// it, as under `use fatal`. A statement after `try` is not such
		// a place: only the value it leaves counts as thrown (below).
		var isBlock = false
		if case .block = prefix.body {
			isBlock = true
		}
		if isBlock {
			tryDepth += 1
		}
		defer {
			if isBlock {
				tryDepth -= 1
			}
		}
		if case .block(let block) = prefix.body,
			TreeSurvey.handlers(in: block.statements).contains(where: { $0.kind == .catch })
		{
			try emitBlock(block, into: target, &runtime)
			return
		}
		// The value of what a `try` governs is read: by the `try`.
		let outerBlockIsUnread = blockValueIsUnread
		blockValueIsUnread = false
		defer { blockValueIsUnread = outerBlockIsUnread }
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
			// A loop after `try` gives the values of its turns.
			loopValueIsRead = true
			try emitStatement(statement, into: target, &runtime)
		}
		builder.bind(end)
		setLine(position)
		let cleared = try allocate(at: position)
		builder.emit(.loadNil, cleared)
		builder.emit(.assign, container, cleared)
		if let ending = runtime.findRoutine(Runtime.tryValueRoutineName) {
			// A failure nobody has handled, left as the value of what the
			// `try` governs, counts as thrown. Only an undefined value can
			// be one, so every other value passes with one test.
			builder.emitJump(.jumpIfDefined, target, to: done)
			let window = try allocate(2, at: position)
			builder.emit(.move, window, target)
			builder.emit(.move, window.advanced(by: 1), container)
			builder.emitCallNative(ending, window, argumentCount: 2)
			builder.emit(.move, target, window)
		}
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
		case .integer, .decimal, .floating, .string, .typeName, .termName, .term, .wordList, .variable, .regex, .block, .routine,
			.whateverCode:
			return false
		default:
			return true
		}
	}

	// The right side of a smartmatch, computed with the left side as the
	// topic.
	mutating func emitSmartmatchOperand(_ expression: Expr, topic: Register, into target: Register, _ runtime: inout Runtime) throws {
		if case .regex(let literal) = expression.kind {
			// Matched where it stands: nobody asks this regex for its
			// truth, so it is not told where it was written.
			try emitRegexLiteral(literal, at: expression.range.lowerBound, into: target, &runtime)
			return
		}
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
	// word the empty list. A lone word the parser marks as a number (a
	// fraction, or a complex number with both parts, from bracket to
	// bracket) is the number alone.
	mutating func emitWordList(_ list: WordList, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var values: [Value] = []
		for word in list.words {
			values.append(try wordValue(word, at: position, &runtime))
		}
		var constant: Value
		if values.count == 1 {
			constant = values[0]
			// The word read as a number with a text; a word marked as a
			// number keeps the number only. A word the library does not
			// read as a number stays the text it is.
			if list.number != nil && runtime.heap.typeID(of: constant) != .str {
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
