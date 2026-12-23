// The code generator: arrays declared with a native type of elements
// (`my int @a`, `my @a of num32`, `our str @a`, `state int8 @a`).
//
// Such an array keeps its elements without containers. The runtime makes
// one from another one: for every declaration the generator makes an empty
// array of the right type now, which the code holds as a constant and
// never stores into, and the code asks for a new one like it each time the
// scope is entered. A variable that outlives its scope (`our`, `state`
// held by the code) is that array itself.
//
// An assignment written straight to an element of a variable declared so
// goes to a routine that stores into the array at once, without a
// container that stands for the element.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The empty array a declaration with a native type of elements stands
	// for, made now. It is held by the scope of roots of the whole
	// generation.
	@inline(never)
	mutating func makeNativeArray(_ type: TypeConstraint, name: String, _ runtime: inout Runtime) throws -> Value {
		let native = coreNative(type)
		guard native != .none, type.arguments == nil, let elementType = typeID(named: type.name.text, runtime) else {
			throw notYetImplemented("Variables of this kind declared with the type '\(type.text)'", at: type.range.lowerBound)
		}
		// The sigil alone is a variable without a name.
		let made = runtime.makeDeclaredNativeArray(element: native, elementType: elementType, name: name.count > 1 ? name : "")
		runtime.heap.protect(made)
		return made
	}

	// A new array of a native type in `target`, made when the code runs.
	@inline(never)
	mutating func emitNewNativeArray(
		_ type: TypeConstraint, name: String, into target: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard let maker = runtime.findRoutine(Runtime.newPackedArrayRoutineName) else {
			throw internalError("The runtime has no routine that makes an array of a native type", at: position)
		}
		let model = try makeNativeArray(type, name: name, &runtime)
		let pooled = builder.constant(rooted: model)
		builder.emit(.loadConst, target, pooled)
		builder.emitCallNative(maker, target, argumentCount: 1)
	}

	// The array of a declaration with a type of elements that is made
	// now, for a variable whose storage exists before the program runs:
	// one of a native type without containers, any other with containers
	// held to the type. Held by the scope of roots of the whole
	// generation.
	@inline(never)
	mutating func makeTypedArray(_ type: TypeConstraint, name: String, _ runtime: inout Runtime) throws -> Value {
		if type.native != nil {
			return try makeNativeArray(type, name: name, &runtime)
		}
		let types = try declaredVariableTypes(type, &runtime)
		let initial = Value.object(runtime.types.typeObject(of: types.initial))
		let descriptor = runtime.makeDescriptor(
			constraint: types.constraint, defaultValue: initial, name: name.count > 1 ? name : "",
			definedness: CodeGenerator.descriptorDefinedness(of: type))
		runtime.heap.protect(.object(descriptor))
		let made = runtime.makeArray(descriptor: descriptor)
		runtime.heap.protect(made)
		return made
	}

	// `our int @a`, `our Int @a`: the array of the package, made with its
	// type of elements the first time it is declared so.
	@inline(never)
	mutating func emitGlobalTypedArray(
		_ key: String, _ type: TypeConstraint, name: String, into register: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		let made = try makeTypedArray(type, name: name, &runtime)
		guard let array = runtime.globalArray(key, installing: made) else {
			throw notYetImplemented("A type of elements on a package variable that is in use already", at: type.range.lowerBound)
		}
		let pooled = builder.constant(rooted: array)
		builder.emit(.loadConst, register, pooled)
	}

	// MARK: What the body of a loop does with its topic

	// What the statements of the body of a `for` loop without parameters
	// do with `$_`, as far as it can be told for sure.
	enum TopicUse {
		// Only its value is used, or it is not used at all.
		case reads
		// It is stored into (`$_ = …`, `$_ += …`, `$_++`) and read, and
		// nothing in the body could keep it or store into the source of
		// the loop another way.
		case writes
		// Anything else: the body may keep the topic.
		case unknown
	}

	// The operators whose operands are used for their values alone.
	static let valueInfixes: Set<String> = [
		"+", "-", "*", "/", "%", "%%", "div", "mod", "**", "~", "x", "==", "!=", "<", ">", "<=", ">=", "eq", "ne", "lt", "gt", "le", "ge",
		"+&", "+|", "+^", "+<", "+>", "<=>", "cmp", "leg",
	]
	static let valuePrefixes: Set<String> = ["-", "+", "!", "?", "~", "so", "not"]

	// The routines that only show their arguments.
	static let showingRoutines: Set<String> = ["say", "print", "put", "note"]

	static func isTopic(_ expression: Expr) -> Bool {
		if case .variable(let variable) = expression.kind {
			return variable.text == "$_"
		}
		return false
	}

	// See `TopicUse`. The test is one of form, and of a short list of
	// forms: every statement has to be an expression made of literals,
	// variables, arithmetic, comparisons, assignments to `$_` and to
	// variables with `$`, method calls on `$_` and calls of the routines
	// that show values. Whatever else stands in the body makes the answer
	// `unknown`, which costs nothing but speed.
	static func topicUse(in statements: [Statement]) -> TopicUse {
		var writes = false
		var calls = false
		for statement in statements {
			guard usesTopicPlainly(statement, &writes, &calls) else {
				return .unknown
			}
		}
		if !writes {
			return .reads
		}
		// A call could run code that stores into the source of the loop
		// through the container the turns share.
		return calls ? .unknown : .writes
	}

	// Whether a statement is of the forms `topicUse` knows: an expression
	// of those forms; `if`, `unless`, `elsif` and `else` with conditions
	// and bodies of those forms, and no parameters; and a statement of
	// those forms with `if` or `unless` behind it. The blocks of a
	// conditional share the topic of the loop.
	static func usesTopicPlainly(_ statement: Statement, _ writes: inout Bool, _ calls: inout Bool) -> Bool {
		guard statement.labels.isEmpty else {
			return false
		}
		switch statement.kind {
		case .expression(let expression):
			// The topic alone would be the value of the body.
			return !isTopic(expression) && usesTopicPlainly(expression, &writes, &calls)
		case .conditional(let conditional):
			guard conditional.elseSignature == nil else {
				return false
			}
			for branch in conditional.branches {
				guard branch.keyword == .if || branch.keyword == .unless || branch.keyword == .elsif, branch.signature == nil,
					usesTopicPlainly(branch.condition, &writes, &calls)
				else {
					return false
				}
				for inner in branch.body.statements {
					guard usesTopicPlainly(inner, &writes, &calls) else {
						return false
					}
				}
			}
			for inner in conditional.elseBlock?.statements ?? [] {
				guard usesTopicPlainly(inner, &writes, &calls) else {
					return false
				}
			}
			return true
		case .modified(let modified):
			guard modified.loop == nil, let condition = modified.condition,
				condition.keyword == .if || condition.keyword == .unless
			else {
				return false
			}
			return usesTopicPlainly(condition.expression, &writes, &calls) && usesTopicPlainly(modified.body, &writes, &calls)
		default:
			return false
		}
	}

	// Whether an expression is of the forms `topicUse` knows, in a place
	// where its value is what is used. Notes a store into `$_` and a call
	// of a method.
	static func usesTopicPlainly(_ expression: Expr, _ writes: inout Bool, _ calls: inout Bool) -> Bool {
		switch expression.kind {
		case .integer, .decimal, .floating, .string:
			return true
		case .variable(let variable):
			// A variable is read; one with another sigil could be the
			// source of the loop, which is only read here too.
			return variable.twigil == nil
		case .infix(let reference, let left, let right):
			return !reference.isDeclaredInProgram && valueInfixes.contains(reference.canonicalSymbol)
				&& usesTopicPlainly(left, &writes, &calls) && usesTopicPlainly(right, &writes, &calls)
		case .prefix(let reference, let operand), .postfix(let reference, let operand):
			guard !reference.isDeclaredInProgram else {
				return false
			}
			if reference.canonicalSymbol == "++" || reference.canonicalSymbol == "--" {
				guard case .variable(let variable) = operand.kind, variable.sigil == .scalar, variable.twigil == nil else {
					return false
				}
				if isTopic(operand) {
					writes = true
				}
				return true
			}
			return valuePrefixes.contains(reference.canonicalSymbol) && usesTopicPlainly(operand, &writes, &calls)
		case .assignment(let assignment):
			// A variable with `$` takes the value, without its container.
			guard case .variable(let variable) = assignment.target.kind, variable.sigil == .scalar, variable.twigil == nil else {
				return false
			}
			if isTopic(assignment.target) {
				writes = true
			}
			return usesTopicPlainly(assignment.value, &writes, &calls)
		case .compoundAssignment(let compound):
			guard case .variable(let variable) = compound.target.kind, variable.sigil == .scalar, variable.twigil == nil,
				!compound.baseOperator.isDeclaredInProgram, valueInfixes.contains(compound.baseOperator.canonicalSymbol)
			else {
				return false
			}
			if isTopic(compound.target) {
				writes = true
			}
			return usesTopicPlainly(compound.value, &writes, &calls)
		case .ternary(let ternary):
			return usesTopicPlainly(ternary.condition, &writes, &calls) && usesTopicPlainly(ternary.whenTrue, &writes, &calls)
				&& usesTopicPlainly(ternary.whenFalse, &writes, &calls)
		case .parentheses(let statements):
			guard statements.count == 1, case .expression(let inner) = statements[0].kind else {
				return false
			}
			return usesTopicPlainly(inner, &writes, &calls)
		case .methodCall(let call):
			// A method gets its invocant without the container.
			calls = true
			guard isTopic(call.invocant) || usesTopicPlainly(call.invocant, &writes, &calls) else {
				return false
			}
			for argument in call.arguments.arguments {
				guard case .positional(let value) = argument, !isTopic(value), usesTopicPlainly(value, &writes, &calls) else {
					return false
				}
			}
			return true
		case .call(let call):
			guard call.name.parts.count == 1, showingRoutines.contains(call.name.parts[0]) else {
				return false
			}
			// Showing an object runs a method of its class.
			calls = true
			for argument in call.arguments.arguments {
				guard case .positional(let value) = argument, isTopic(value) || usesTopicPlainly(value, &writes, &calls) else {
					return false
				}
			}
			return true
		default:
			return false
		}
	}

	// Whether a name is that of a variable declared in this unit as an
	// array of a native type.
	func isNativeArrayVariable(_ name: String) -> Bool {
		guard let scope = innermostProgramScope, let declaring = environment.declaringScope(of: name, from: scope) else {
			return false
		}
		return nativeArrayVariables[declaring]?.contains(name) ?? false
	}

	// Whether an expression is one element, under one index, of a
	// variable declared in this unit as an array of a native type.
	func isNativeArrayElement(_ expression: Expr) -> Bool {
		guard case .subscripted(let subscripted) = expression.kind, subscripted.kind == .positional, subscripted.adverbs.isEmpty,
			case .variable(let variable) = subscripted.base.kind, variable.sigil == .array,
			let scope = innermostProgramScope, let declaring = environment.declaringScope(of: variable.text, from: scope)
		else {
			return false
		}
		return nativeArrayVariables[declaring]?.contains(variable.text) ?? false
	}

	// The store of `@a[index] = value` for a variable declared as an array
	// of a native type, behind the right side: the routine of the runtime
	// is handed the array, the index and the value, and what it gives is
	// the result of the assignment. False when the target is no such
	// element or the runtime has no such routine; nothing is emitted then.
	@inline(never)
	mutating func emitNativeElementStore(
		_ pending: PendingElement, of target: Expr, _ value: Register, into result: Register, at position: Int, _ runtime: inout Runtime
	) throws -> Bool {
		guard case .position(let owner, let place, let line) = pending, isNativeArrayElement(target),
			let store = runtime.findRoutine(Runtime.packedElementStoreRoutineName)
		else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(3, at: position)
		builder.emit(.move, window, owner)
		builder.emit(.move, window.advanced(by: 1), place)
		builder.emit(.move, window.advanced(by: 2), value)
		setLine(line)
		builder.emitCallNative(store, window, argumentCount: 3)
		builder.emit(.move, result, window)
		release(to: mark)
		return true
	}
}
