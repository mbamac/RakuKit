// The code generator: expressions.
//
// Every expression is compiled into a register chosen by its user. That
// register is never one a variable lives in and never one the expression's
// own operands can read, so an operator may compute its left operand
// straight into it.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The methods that make an array of a variable that holds nothing yet.
	static let vivifyingMethods: Set<String> = ["push", "append", "unshift", "prepend"]

	// The methods a subscript stands for, which make an array or a hash
	// of a variable that holds nothing yet, as the subscript does.
	static let subscriptMethods: Set<String> = [
		"AT-KEY", "EXISTS-KEY", "ASSIGN-KEY", "BIND-KEY", "DELETE-KEY",
		"AT-POS", "EXISTS-POS", "ASSIGN-POS", "BIND-POS", "DELETE-POS",
	]

	mutating func setLine(_ position: Int) {
		builder.currentLine = source.line(at: position)
	}

	// MARK: Native integers

	// The operators whose result on native integers is brought back into
	// 64 bits.
	static let wrappingOperators: Set<String> = ["+", "-", "*", "**"]

	// Tells whether an expression is an integer literal that fits a
	// machine integer, parentheses around it included.
	func isSmallIntegerLiteral(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .integer(let literal):
			return literal.value != nil
		case .prefix(let reference, let operand):
			// A literal with its sign.
			return reference.canonicalSymbol == "-" && isSmallIntegerLiteral(operand)
		case .parentheses(let statements):
			if statements.count == 1, case .expression(let inner) = statements[0].kind {
				return isSmallIntegerLiteral(inner)
			}
			return false
		default:
			return false
		}
	}

	// Tells whether an expression is, by the way it is written, a native
	// integer: a variable or parameter declared `int`, or arithmetic whose
	// operands are all native integers or integer literals, with at least
	// one native integer among them. What it computes wraps around at 64
	// bits. An operand that is anything else, a variable holding an `Int`
	// included, makes the operation an ordinary one, which does not wrap.
	func isNativeInteger(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .variable(let variable):
			guard variable.sigil == .scalar, variable.twigil == nil, !variable.isQualified,
				let scope = innermostProgramScope,
				let declaring = environment.declaringScope(of: variable.text, from: scope)
			else {
				return false
			}
			return nativeIntVariables[declaring]?.contains(variable.text) ?? false
		case .parentheses(let statements):
			if statements.count == 1, case .expression(let inner) = statements[0].kind {
				return isNativeInteger(inner)
			}
			return false
		case .infix(let reference, let left, let right):
			return CodeGenerator.wrappingOperators.contains(reference.canonicalSymbol)
				&& wrapsTogether(left, right)
		case .prefix(let reference, let operand):
			let symbol = reference.canonicalSymbol
			return (symbol == "-" || symbol == "++" || symbol == "--") && isNativeInteger(operand)
		case .postfix(let reference, let operand):
			let symbol = reference.canonicalSymbol
			return (symbol == "++" || symbol == "--") && isNativeInteger(operand)
		default:
			return false
		}
	}

	// Tells whether two operands make an operation one on native integers.
	func wrapsTogether(_ left: Expr, _ right: Expr) -> Bool {
		let leftNative = isNativeInteger(left)
		let rightNative = isNativeInteger(right)
		return (leftNative || rightNative)
			&& (leftNative || isSmallIntegerLiteral(left))
			&& (rightNative || isSmallIntegerLiteral(right))
	}

	// Brings the result of an operation on native integers, in `register`,
	// back into 64 bits.
	mutating func emitWrap(_ register: Register, _ runtime: inout Runtime) {
		builder.emitCallNative(runtime.intrinsics.wrapInt, register, argumentCount: 1)
	}

	// MARK: Values and containers

	// True when the expression can leave a reference to a container in its
	// register: a variable, or something that hands one of its operands on.
	func mayYieldContainer(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .variable, .declaration, .assignment, .compoundAssignment, .parentheses, .ternary, .listInfix, .subscripted, .statementPrefix, .binding,
			.attributeVariable, .contextualizer, .methodCallAssignment, .anonymousVariable, .localized, .whateverParameter,
			.dimensionSubscript:
			return true
		case .infix(let reference, _, _):
			let row = OperatorLowering.infix[reference.canonicalSymbol]
			return row == .and || row == .or || row == .definedOr
		default:
			return false
		}
	}

	// Tells whether an expression names a parameter that is a value. Such
	// a parameter has no container, so an assignment to it could not tell
	// at run time what it is failing on; the generator knows, and emits
	// the failure of an assignment to something read-only. An array
	// parameter is the caller's array and can be assigned to, and so can a
	// parameter declared `is copy` or `is rw`.
	func isReadonlyTarget(_ expression: Expr) -> Bool {
		guard case .variable(let variable) = expression.kind, variable.sigil == .scalar else {
			return false
		}
		return isReadonlyParameter(variable.text)
	}

	// Compiles an expression for its value: a container it may yield is
	// read, so that instructions find their operands in the form their
	// inline paths handle.
	mutating func emitValue(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		if isSelfItem(expression) {
			try emitSelfItemValue(expression, into: target, &runtime)
			return
		}
		selfItemIsReadNext = false
		if case .attributeVariable(let variable) = expression.kind {
			// Read without making the container of an attribute nobody
			// has touched.
			setLine(expression.range.lowerBound)
			try emitAttribute(variable, asValue: true, into: target, &runtime)
			return
		}
		if case .dimensionSubscript = expression.kind {
			// Read for the value: an element without a container comes
			// without one.
			setLine(expression.range.lowerBound)
			try emitDimensionSubscript(expression, .value, into: target, &runtime)
			return
		}
		if case .variable(let variable) = expression.kind, variable.sigil == .scalar,
			let second = variable.text.unicodeScalars.dropFirst().first, second == "_" || second.properties.isAlphabetic
		{
			// A plain variable with `$`: the instruction emitted below
			// reads what it stands for, a container that runs code
			// included, so its load need not ask first.
			containerIsReadNext = true
		}
		try emitExpression(expression, into: target, &runtime)
		containerIsReadNext = false
		if mayYieldContainer(expression) {
			markElementValue(expression, in: target)
			builder.emit(.decont, target, target)
		}
	}

	// Says of a subscript with one index that was just compiled into
	// `target`, and whose result is taken out of its container next, that
	// the element is wanted for its value alone: an array whose elements
	// have no containers need not make one. A function of its own: the
	// frame of `emitValue` is on the way of every nested expression.
	@inline(never)
	mutating func markElementValue(_ expression: Expr, in target: Register) {
		if case .subscripted(let subscripted) = expression.kind, subscripted.kind == .positional, subscripted.adverbs.isEmpty {
			builder.markElementReadAsValue(target)
		}
	}

	// MARK: Expressions

	// Compiles an expression as it is: a variable yields its container.
	mutating func emitExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		try requireNestingRoom(at: position, &runtime)
		setLine(position)
		if tryDepth > 0 || environment.usesFatal {
			noteFatalExemption(expression)
		}
		// Every nested expression passes through this function, so its
		// frame is what the depth of a program costs. It only tells the
		// kinds apart: it takes no part of the node out, and what a kind
		// needs lies in the frame of the function that compiles it.
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .interpolated:
			try emitLiteralExpression(expression, into: target, &runtime)
		case .variable:
			try emitVariableExpression(expression, into: target, &runtime)
		case .typeName, .termName, .termDeclaration, .term:
			try emitNameExpression(expression, into: target, &runtime)
		case .parentheses:
			try emitParentheses(expression, into: target, &runtime)
		case .prefix, .postfix, .infix, .listInfix, .chain, .ternary:
			try emitOperatorExpression(expression, into: target, &runtime)
		case .assignment, .compoundAssignment:
			try emitAssignmentExpression(expression, into: target, &runtime)
		case .methodCall:
			try emitMethodCallOrItem(expression, into: target, &runtime)
		case .declaration:
			try emitDeclarationExpression(expression, into: target, &runtime)
		case .wordList, .arrayComposer, .block:
			try emitComposerExpression(expression, into: target, &runtime)
		case .subscripted:
			try emitSubscriptExpression(expression, into: target, &runtime)
		case .call, .invocation, .routine:
			try emitCallableExpression(expression, into: target, &runtime)
		case .statementPrefix:
			try emitStatementPrefixExpression(expression, into: target, &runtime)
		case .callerContext, .label, .regex, .binding, .pair, .hashComposer, .objectHashComposer, .arrowBlock,
			.protoDispatch, .indirectMethodCall, .package, .classDeclaration, .attributeDeclaration, .method,
			.regexMethod, .selfReference, .attributeVariable, .currentClass, .metaMethodCall, .contextualizer:
			try emitOtherExpression(expression, into: target, &runtime)
		case .roleDeclaration, .subsetDeclaration, .parameterizedType, .currentRole, .composingClass, .currentPackage,
			.qualifiedMethodCall:
			try emitRoleExpression(expression, into: target, &runtime)
		case .methodCallAssignment, .declarationList, .anonymousVariable, .capture, .definiteType, .coercionType, .packageLookup,
			.enumDeclaration, .match, .callerChain, .whateverCode, .whateverParameter, .anonymousClass, .localized,
			.constantDeclaration, .phaser, .signatureBinding, .signatureLiteral, .imaginary, .dimensionSubscript, .stub,
			.stubWithMessage, .typeAugmentation, .alsoTrait, .attributeGroup:
			try emitLaterExpression(expression, into: target, &runtime)
		case .dispatchCall, .privateMethodCall, .trustDeclaration:
			try emitMethodFormExpression(expression, into: target, &runtime)
		}
		if tryDepth > 0 || environment.usesFatal {
			// Where a `Failure` counts as thrown, a call that gave one
			// throws it.
			try emitFatalCheck(expression, target, &runtime)
		}
	}

	// The functions below compile the kinds of expression, a few kinds
	// each. A kind handed to the wrong one is a mistake of the switch
	// above, which is the one that must name every kind.
	func misplacedExpression(at position: Int) -> SyntaxError {
		internalError("An expression was handed to the wrong part of the generator", at: position)
	}

	// MARK: Literals

	@inline(never)
	mutating func emitLiteralExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .integer(let literal):
			if let value = literal.value {
				builder.emitLoadInt(target, Int64(value))
			} else {
				// Too long for 64 bits: a constant made from the digits
				// when the code object is created.
				let digits = try digitValues(literal.digits, radix: literal.radix, at: position)
				let pooled = builder.constant(integerDigits: digits, radix: literal.radix)
				builder.emit(.loadConst, target, pooled)
			}

		case .decimal(let literal):
			// All the digits over a power of ten. The constant is reduced
			// to lowest terms and stays a rational whatever its
			// denominator, as a literal does.
			let whole = try digitValues(literal.integerDigits, radix: 10, at: position)
			let fraction = try digitValues(literal.fractionDigits, radix: 10, at: position)
			let denominator: [UInt8] = [1] + [UInt8](repeating: 0, count: fraction.count)
			let pooled = builder.constant(rationalNumerator: whole + fraction, denominator: denominator)
			builder.emit(.loadConst, target, pooled)

		case .floating(let literal):
			let pooled = builder.constant(num: literal.value)
			builder.emit(.loadConst, target, pooled)

		case .string(let text):
			let pooled = builder.constant(string: text)
			builder.emit(.loadConst, target, pooled)

		case .interpolated(let segments):
			try emitInterpolation(segments, at: position, into: target, &runtime)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Variables

	@inline(never)
	mutating func emitVariableExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .variable(let variable):
			if variable.isQualified {
				if let name = CodeGenerator.callerVariableName(variable) {
					try emitCallerVariable(name, at: position, into: target, &runtime)
					break
				}
				guard variable.twigil == nil else {
					throw notYetImplemented("Package-qualified names with a twigil", at: position)
				}
				// A variable of a package needs no declaration: it exists
				// from the first time it is named, as what its sigil says.
				let container = runtime.globalVariable(packageVariableKey(variable))
				let pooled = builder.constant(rooted: container)
				builder.emit(.loadConst, target, pooled)
				break
			}
			if let twigil = variable.twigil, twigil != .positionalPlaceholder, twigil != .namedPlaceholder {
				guard twigil == .dynamic else {
					throw notYetImplemented("Variables with the twigil '\(twigil.rawValue)'", at: position)
				}
				// A dynamic variable this very frame declares, and that is
				// in scope here, is read from its register. Any other is
				// looked for when the code runs: among the callers, not
				// among the scopes the code is written in.
				if let home = CodeGenerator.localRegister(variable.text, scopeChain, variableRegisters) {
					emitLoadVariable(variable.text, .register(home), into: target)
				} else {
					let mark = nextRegister
					let window = try allocate(at: position)
					builder.emitLoadInt(window, Int64(runtime.symbols.intern(variable.text).id))
					builder.emitCallNative(runtime.intrinsics.dynamicVariable, window, argumentCount: 1)
					builder.emit(.move, target, window)
					if handsContainersOut {
						// The variable may be bound to a container that
						// runs code when it is read: it is asked here, as
						// a variable of this frame is when it is loaded.
						builder.emit(.handOut, target)
					}
					release(to: mark)
				}
				break
			}
			guard let location = locate(variable.text) else {
				if variable.sigil == .code, let operatorValue = runtime.operatorValue(named: variable.name) {
					// An operator named as a routine: code the runtime
					// makes once and keeps, which calls the built-in.
					let pooled = builder.constant(rooted: operatorValue)
					builder.emit(.loadConst, target, pooled)
					break
				}
				if variable.sigil == .code, let routine = coreRoutine(named: variable.name, runtime) {
					// A routine of the library that is written in the
					// language is a value the runtime keeps.
					let pooled = builder.constant(rooted: routine)
					builder.emit(.loadConst, target, pooled)
					break
				}
				if variable.sigil == .code, let routine = controlWordValue(named: variable.name, &runtime) {
					let pooled = builder.constant(rooted: routine)
					builder.emit(.loadConst, target, pooled)
					break
				}
				if variable.sigil == .code, let routine = builtinRoutineValue(named: variable.name, &runtime) {
					let pooled = builder.constant(rooted: routine)
					builder.emit(.loadConst, target, pooled)
					break
				}
				if variable.sigil == .code {
					throw routineWithoutValue(variable.name, at: position)
				}
				throw internalError("Variable '\(variable.text)' has no storage", at: position)
			}
			emitLoadVariable(variable.text, location, into: target)
			if environment.isConstantVariable(variable.text, from: lexicalScope) {
				// A constant with a sigil: the name stands for the value,
				// not for the cell that keeps it, so nothing can be
				// assigned to it.
				builder.emit(.decont, target, target)
			}

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Names and terms

	@inline(never)
	mutating func emitNameExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .typeName(let name):
			if emitTypeCapture(name, into: target) {
				break
			}
			guard let type = typeID(named: name.text, runtime) else {
				if name.parts.count > 1 {
					// No type: a constant of the package the name is
					// written with.
					try emitTermName(name.text, at: position, into: target, &runtime)
					break
				}
				throw notYetImplemented("The type '\(name.text)'", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)

		case .termName(let name):
			if environment.declaredTermNames.contains(name.text), locate(name.text) != nil {
				// A name the program declared itself, where the
				// declaration reaches: it hides a word of the language
				// (`constant True = 42`).
				try emitTermName(name.text, at: position, into: target, &runtime)
				break
			}
			switch name.text {
			case "True", "Bool::True":
				builder.emitLoadBool(target, true)
			case "False", "Bool::False":
				builder.emitLoadBool(target, false)
			case "Empty":
				// The slip without elements.
				let empty = builder.constant(rooted: runtime.emptyValue)
				builder.emit(.loadConst, target, empty)
			default:
				// A name the program declared without a sigil.
				try emitTermName(name.text, at: position, into: target, &runtime)
			}

		case .termDeclaration(let declaration):
			try emitTermDeclaration(declaration, at: position, into: target, &runtime)

		case .term(let symbol):
			if symbol == Parser.enclosingRoutineTerm || symbol == Parser.enclosingBlockTerm {
				try emitEnclosingCodeTerm(symbol, at: position, into: target, &runtime)
				break
			}
			if symbol == "**" {
				// The two stars as a value: the one instance of its
				// type, which the runtime keeps alive.
				let pooled = builder.constant(rooted: runtime.hyperWhatever())
				builder.emit(.loadConst, target, pooled)
				break
			}
			guard symbol == "*" else {
				// A term without an instruction of its own (`rand`, `time`,
				// `now`) is the built-in routine of its name, called
				// without arguments.
				guard let routine = runtime.findRoutine(symbol) else {
					throw notYetImplemented("The term '\(symbol)'", at: position)
				}
				try emitRoutineCall(routine, [], at: position, into: target, &runtime)
				return
			}
			// The star as a value: what the upper end of `1..*` is. It is
			// the one instance of its type, which the runtime keeps alive.
			let pooled = builder.constant(rooted: .object(runtime.core.whateverInstance))
			builder.emit(.loadConst, target, pooled)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Parentheses

	// Parentheses are what a program nests deepest, so they have a
	// function, and a frame, of their own.
	@inline(never)
	mutating func emitParentheses(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .parentheses(let statements):
			if statements.isEmpty {
				// `()`: the list without elements.
				guard let list = runtime.findRoutine("infix:<,>") else {
					throw internalError("The list constructor is missing", at: position)
				}
				try emitRoutineCall(list, [], at: position, into: target, &runtime)
			} else {
				// A loop that is the last thing between the parentheses
				// gives the values of its turns.
				loopValueIsRead = true
				try emitStatements(statements, into: target, &runtime)
			}

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Operators

	@inline(never)
	mutating func emitOperatorExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		if environment.declaresOperators, let marked = markingLaterRoutines(expression) {
			// The routine of the operator is declared further down in a
			// scope around: the use means it all the same.
			try emitOperatorExpression(marked, into: target, &runtime)
			return
		}
		switch expression.kind {
		case .prefix(let reference, let operand):
			try emitUnary(reference, operand, rows: OperatorLowering.prefix, into: target, &runtime)

		case .postfix(let reference, let operand):
			try emitUnary(reference, operand, rows: OperatorLowering.postfix, into: target, &runtime)

		case .infix(let reference, let left, let right):
			try emitInfix(reference, left, right, into: target, &runtime)

		case .listInfix(let reference, let operands):
			try emitListInfix(reference, operands, into: target, &runtime)

		case .chain(let chain):
			try emitChain(chain, at: position, into: target, &runtime)

		case .ternary(let ternary):
			let otherwise = builder.newLabel()
			let end = builder.newLabel()
			try emitBranch(on: ternary.condition, to: otherwise, when: false, &runtime)
			try emitExpression(ternary.whenTrue, into: target, &runtime)
			builder.emitJump(to: end)
			builder.bind(otherwise)
			try emitExpression(ternary.whenFalse, into: target, &runtime)
			builder.bind(end)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Assignments

	@inline(never)
	mutating func emitAssignmentExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		if environment.declaresOperators, let marked = markingLaterRoutines(expression) {
			try emitAssignmentExpression(marked, into: target, &runtime)
			return
		}
		switch expression.kind {
		case .assignment(let assignment):
			if case .call = assignment.target.kind, let named = assignmentToVariableNamedByText(assignment, &runtime) {
				// `&::("name") = …`: the variable of that name.
				try emitAssignmentExpression(Expr(kind: .assignment(named), range: expression.range), into: target, &runtime)
				break
			}
			if let call = CodeGenerator.callOnTarget(of: assignment) {
				// `target .= "name"()`: the target is written once.
				try emitAssignedCall(assignment, call, at: position, into: target, &runtime)
				break
			}
			if case .item = assignment.kind {
				try checkLiteralAssignment(to: assignment.target, assignment.value)
				if !readonlyNativeParameters.isEmpty {
					try checkNativeParameterAssignment(to: assignment.target)
				}
			}
			// The target register holds the target, and afterwards is the
			// result: an assignment yields what it assigned to. A
			// variable is there while the value is computed; of a
			// subscript only what is subscripted and the index are
			// computed before the value, and the element is asked for
			// after it.
			let outer = nextRegister
			// Whether this very assignment is the statement nobody reads
			// the value of; an assignment inside it is another one.
			let resultIsUnread = unreadAssignmentStart == position
			unreadAssignmentStart = -1
			let pending = try emitElementOperands(assignment.target, into: target, &runtime)
			let mark = nextRegister
			let value = try allocate(at: position)
			switch assignment.kind {
			case .item:
				selfItemIsReadNext = isSelfItem(assignment.value) && isPlainScalarTarget(assignment.target)
				try emitValue(assignment.value, into: value, &runtime)
			case .list:
				// The right side goes as it is: whether a value on it sits
				// in a container decides whether it is one element or
				// gives its own, and that is for the assignment to see.
				try emitExpression(assignment.value, into: value, &runtime)
			}
			if try emitNativeElementStore(pending, of: assignment.target, value, into: target, at: position, &runtime) {
				// An element of a variable declared as an array of a
				// native type: stored at once, and the value is the result.
				release(to: mark)
				release(to: outer)
				break
			}
			storeResultIsUnread = resultIsUnread
			let owner = emitPendingElement(pending, into: target)
			storeResultIsUnread = false
			setLine(assignment.operatorRange.lowerBound)
			if isReadonlyTarget(assignment.target) {
				// The right side has run, as it would have; the store is
				// what fails.
				builder.emitCallNative(runtime.intrinsics.readonlyAssignment, value, argumentCount: 0)
			} else if let owner, owner.index != 0 {
				// Register 0 cannot be named as the owner.
				builder.emitAssign(target, value, elementOf: owner)
			} else {
				try emitStore(value, into: target, of: assignment.target, at: position, &runtime, storing: assignment.value)
			}
			release(to: mark)
			release(to: outer)

		case .compoundAssignment(let compound):
			try emitCompoundAssignment(compound, into: target, &runtime)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// `< >` without a word, which stands for the whole thing like empty
	// braces.
	static func isEmptyWordList(_ index: Expr) -> Bool {
		if case .wordList(let list) = index.kind {
			return list.words.isEmpty
		}
		return false
	}

	// What is left of the target of an assignment when its right side has
	// been computed: see `emitElementOperands`.
	enum PendingElement {
		// Nothing: the target is in its register.
		case none
		// The element a routine gives: what is subscripted and the index
		// lie in the two registers from `window` on.
		case routine(NativeID, window: Register, line: Int)
		// The element under a number: what is subscripted and the index.
		case position(owner: Register, place: Register, line: Int)
	}

	// Compiles the target of an assignment as it is, like `emitExpression`,
	// as far as that comes before the right side.
	//
	// A variable, and everything else that is no subscript, is the whole
	// target. Of a subscript that is assigned to straight away, only
	// what is subscripted and the index are computed here; the element is
	// asked for by `emitPendingElement`, behind the right side, so that
	// the value goes to the element that is there once the right side
	// has run: `%h<a> = %h<a>:delete` stores into the hash again, and
	// `@a[1] = @a.pop` into the array, not into an element that has left
	// it. The registers of the operands stay allocated for the caller to
	// release. The instructions are those of an element read first, in
	// another order.
	//
	// The element is read with a mark that says it is assigned to: the
	// same instruction with one bit set, or, where the subscript is a
	// call of a routine, the variant of that routine. An array, a hash
	// and everything else built in never looks at the mark and does what
	// the plain subscript does, with as many instructions; an object
	// whose class has `ASSIGN-POS` or `ASSIGN-KEY` is then given the
	// value by the assignment instead of being asked for the element.
	@inline(never)
	mutating func emitElementOperands(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws -> PendingElement {
		if case .dimensionSubscript = expression.kind {
			// Several dimensions: the element is asked for as the target
			// of an assignment, in front of the right side.
			setLine(expression.range.lowerBound)
			try emitDimensionSubscript(expression, .store, into: target, &runtime)
			return .none
		}
		guard case .subscripted(let subscripted) = expression.kind, subscripted.adverbs.isEmpty, let index = subscripted.index,
			!CodeGenerator.isEmptyWordList(index)
		else {
			try emitAssignmentTarget(expression, into: target, &runtime)
			return .none
		}
		let position = expression.range.lowerBound
		let line = subscripted.bracketRange.lowerBound
		if subscripted.kind == .associative {
			// As in `emitSubscriptExpression`: both as they are.
			let window = try allocate(2, at: position)
			try emitExpression(subscripted.base, into: window, &runtime)
			try emitExpression(index, into: window.advanced(by: 1), &runtime)
			let native = runtime.findRoutine(Runtime.keyElementForStoreRoutineName) ?? runtime.intrinsics.atKey
			return .routine(native, window: window, line: line)
		}
		if CodeGenerator.mayBeSlice(index), runtime.findRoutine(Runtime.positionalSubscriptRoutineName) != nil {
			// What may turn out to be a list of indices goes to the
			// routine of the brackets.
			guard let native = runtime.findRoutine(Runtime.positionElementForStoreRoutineName) else {
				try emitExpression(expression, into: target, &runtime)
				return .none
			}
			// As in `emitSliceSubscript`.
			let window = try allocate(2, at: position)
			try emitExpression(subscripted.base, into: window, &runtime)
			try emitExpression(index, into: window.advanced(by: 1), &runtime)
			return .routine(native, window: window, line: line)
		}
		setLine(position)
		let owner = try allocate(at: position)
		try emitExpression(subscripted.base, into: owner, &runtime)
		let place = try allocate(at: position)
		try emitValue(index, into: place, &runtime)
		return .position(owner: owner, place: place, line: line)
	}

	// Emits what `emitElementOperands` left for behind the right side:
	// the element, into `target`. A target that is one element under a
	// number (`base[index]`) names what it was read out of in a register
	// of its own, which is the result: the store names it
	// (`CodeBuilder.emitAssign`), so that an assignment to an element of a
	// list or a range, which is no container, fails as one to the list or
	// the range. Nil for every other target.
	mutating func emitPendingElement(_ pending: PendingElement, into target: Register) -> Register? {
		switch pending {
		case .none:
			return nil
		case .routine(let native, let window, let line):
			setLine(line)
			builder.emitCallNative(native, window, argumentCount: 2)
			builder.emit(.move, target, window)
			return nil
		case .position(let owner, let place, let line):
			setLine(line)
			builder.emitElementForStore(target, owner, place, resultIsUnread: storeResultIsUnread)
			return owner
		}
	}

	// MARK: Method calls

	// The method names the generator compiles in a way of their own.
	static let specialMethodNames: Set<String> = [
		"WHAT", "HOW", "DEFINITE", "EVAL", "lazy", "VAR", "raku", "perl", "new", "return", "return-rw",
	]

	// A method call the generator has its own code for: the words no
	// class can give another meaning, and the calls that are a construct
	// of the language written as a method. It tells whether the call was
	// one of them, and compiled.
	@inline(never)
	mutating func emitSpecialMethodCall(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		if (call.name == "WHAT" || call.name == "HOW") && call.arguments.arguments.isEmpty {
			// Not method calls: a class cannot give these words another
			// meaning.
			selfItemIsReadNext = true
			try emitValue(call.invocant, into: target, &runtime)
			builder.emit(.decont, target, target)
			setLine(call.nameRange.lowerBound)
			let native = call.name == "WHAT" ? runtime.classIntrinsics.what : runtime.classIntrinsics.how
			builder.emitCallNative(native, target, argumentCount: 1)
			return true
		}
		if call.name == "DEFINITE" && call.arguments.arguments.isEmpty,
			let native = runtime.findRoutine(Runtime.definiteRoutineName)
		{
			// The same: a method a class declares under the word is
			// called only by a name computed when the program runs.
			selfItemIsReadNext = true
			try emitValue(call.invocant, into: target, &runtime)
			setLine(call.nameRange.lowerBound)
			builder.emitCallNative(native, target, argumentCount: 1)
			return true
		}
		if call.name == "EVAL", try emitEvalMethod(call, at: position, into: target, &runtime) {
			return true
		}
		if call.name == "lazy", try emitLazyLoop(call, at: position, into: target, &runtime) {
			return true
		}
		if (call.name == "VAR" || call.name == "raku" || call.name == "perl") && call.arguments.arguments.isEmpty {
			if call.name == "VAR" {
				switch call.invocant.kind {
				case .variable, .termName:
					// `.VAR` asks about the container and never for what
					// it holds: the load of the name runs no code of a
					// container that has some.
					containerIsReadNext = true
				default:
					break
				}
			}
			let done = try emitContainerMethod(call, into: target, &runtime)
			containerIsReadNext = false
			if done {
				return true
			}
		}
		if call.name == "new", try emitKeyTypedHashConstruction(call, at: position, into: target, &runtime) {
			return true
		}
		if (call.name == "return" || call.name == "return-rw") && call.arguments.arguments.isEmpty {
			try emitReturnMethod(call, at: position, into: target, &runtime)
			return true
		}
		if call.name == "new" && call.arguments.arguments.isEmpty,
			try emitFailureFromError(call, at: position, into: target, &runtime)
		{
			return true
		}
		return false
	}

	// One of the methods behind a subscript called by name on something
	// that may be a variable holding nothing yet: `$a.AT-KEY("a") = 1`.
	//
	// A method gets its invocant without the container, so the variable
	// could never become an array or a hash through the call. When what
	// the invocant holds is undefined at the moment of the call, a routine
	// of the library does the work on the invocant as it is; a defined
	// one gets the ordinary call of the method, at the cost of one test.
	//
	// Returns false, with nothing emitted, for an invocant that cannot be
	// such a variable and for a runtime without the routine.
	@inline(never)
	mutating func emitSubscriptMethodOfVariable(
		_ call: MethodCall, _ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime
	) throws -> Bool {
		switch call.invocant.kind {
		case .variable(let variable):
			guard variable.sigil == .scalar else {
				return false
			}
		case .termName:
			// A role written by name is called through a class made of
			// it, not as it is.
			guard !isWrittenAsRole(call.invocant, runtime) else {
				return false
			}
		case .subscripted, .dimensionSubscript:
			break
		default:
			return false
		}
		guard let native = runtime.findRoutine(Runtime.unsetVariableSubscriptRoutineName) else {
			return false
		}
		let mark = nextRegister
		// The name of the method for the routine, then the invocant and
		// the arguments, which are the window of the ordinary call.
		let window = try allocate(arguments.count + 2, at: position)
		let invocant = window.advanced(by: 1)
		try emitExpression(call.invocant, into: invocant, &runtime)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 2), &runtime)
		}
		let ordinary = builder.newLabel()
		let done = builder.newLabel()
		setLine(call.nameRange.lowerBound)
		builder.emitJump(.jumpIfDefined, invocant, to: ordinary)
		let text = builder.constant(string: call.name)
		builder.emit(.loadConst, window, text)
		builder.emitCallNative(native, window, argumentCount: arguments.count + 2)
		builder.emit(.move, target, window)
		builder.emitJump(to: done)
		builder.bind(ordinary)
		let name = builder.constant(symbol: runtime.symbols.intern(call.name))
		builder.emitCallMethod(name, invocant, argumentCount: arguments.count + 1)
		builder.emit(.move, target, invocant)
		builder.bind(done)
		release(to: mark)
		return true
	}

	@inline(never)
	mutating func emitMethodCallExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .methodCall(let call):
			if call.name == "new", case .call = call.invocant.kind,
				try emitNewOfPackage(call.invocant, at: position, into: target, &runtime)
			{
				break
			}
			if CodeGenerator.specialMethodNames.contains(call.name),
				try emitSpecialMethodCall(call, at: position, into: target, &runtime)
			{
				break
			}
			if call.arguments.arguments.contains(where: { argument in
				if case .positional = argument {
					return false
				}
				return true
			}) {
				// Arguments passed by name or flattened: the call itself
				// looks the method up, once the arguments are computed.
				try emitCall(.method(invocant: call.invocant, name: call.name), call.arguments, at: call.nameRange.lowerBound, into: target, &runtime)
				break
			}
			let arguments = try positionalArguments(call.arguments)
			if try emitMixinMethod(expression, into: target, &runtime) {
				break
			}
			if CodeGenerator.subscriptMethods.contains(call.name),
				try emitSubscriptMethodOfVariable(call, arguments, at: position, into: target, &runtime)
			{
				break
			}
			let mark = nextRegister
			// The invocant, then the arguments, in one window.
			let window = try allocate(arguments.count + 1, at: position)
			if isSelfItem(call.invocant) {
				// The call takes the invocant out of its container.
				try emitBareSelfCall(call.invocant, into: window, &runtime)
			} else {
				try emitExpression(call.invocant, into: window, &runtime)
			}
			try emitPunForCall(expression, window, &runtime)
			var mayBeEmptyVariable = false
			switch call.invocant.kind {
			case .variable(let variable):
				// An array or hash variable is never empty in that sense.
				mayBeEmptyVariable = variable.sigil == .scalar
			case .termName:
				// A name without a sigil may stand for a variable that
				// holds nothing yet (`sub f(\target) { target.push(1) }`).
				mayBeEmptyVariable = true
			case .subscripted, .dimensionSubscript:
				mayBeEmptyVariable = true
			default:
				break
			}
			if mayBeEmptyVariable && CodeGenerator.vivifyingMethods.contains(call.name) {
				// A method gets its invocant without the container, so a
				// variable that holds nothing yet could never become an
				// array through one. For the methods that add elements
				// the variable is given its array first.
				builder.emitCallNative(runtime.intrinsics.vivifyArray, window, argumentCount: 1)
			}
			for (index, argument) in arguments.enumerated() {
				try emitExpression(argument, into: window.advanced(by: index + 1), &runtime)
			}
			setLine(call.nameRange.lowerBound)
			let symbol = runtime.symbols.intern(call.name)
			let name = builder.constant(symbol: symbol)
			builder.emitCallMethod(name, window, argumentCount: arguments.count + 1)
			builder.emit(.move, target, window)
			release(to: mark)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Declarations

	@inline(never)
	mutating func emitDeclarationExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .declaration(let declaration):
			// `my $.x` in a class is the variable `$x` here; the method
			// that gives it was made with the members of the class.
			try emitVariableTraits(declaration.variable, scope: declaration.scope, declaration.traits.customTraits, at: position, &runtime)
			if declaration.scope == .state || !declaration.traits.isEmpty {
				try emitSpecialDeclaration(declaration, at: position, into: target, &runtime)
				if declaration.traits.hasClassAccessor {
					// Inside a block or a routine of a class: the method
					// of the class gives this variable from now on.
					try emitClassVariableCell(declaration, at: position, &runtime)
				}
				break
			}
			if let twigil = declaration.variable.twigil, twigil != .dynamic {
				throw notYetImplemented("Variables with the twigil '\(twigil.rawValue)'", at: position)
			}
			// A type known only when the code runs (`my T $y`) is given to
			// the container here, in front of the initializer.
			_ = try emitLateVariableType(declaration, at: position, &runtime)
			if let native = declaration.type?.native, let initializer = declaration.initializer {
				try checkNativeInitializer(native, declaration.variable, initializer, at: position)
				if let sized = declaration.type?.sizedNative {
					try checkSizedInitializer(sized, declaration.variable, initializer)
				}
			} else if declaration.initializer == nil, declaration.type != nil {
				try requireInitializer(for: declaration, runtime)
			} else if declaration.type != nil {
				try checkLiteralInitializer(declaration)
				try refuseNumberLiteral(forEnumerationOf: declaration, runtime)
			}
			// The container was made when the scope was entered; the
			// declaration only names it and runs the initializer.
			// A statement that runs away from where it stands (`INIT`,
			// `BEGIN`) declares into the scope around it, which belongs
			// to another function: the variable is reached like any
			// other of that scope.
			let home: Register
			if CodeGenerator.localRegister(declaration.variable.text, scopeChain, variableRegisters) == nil,
				let location = locate(declaration.variable.text)
			{
				home = try materialize(location, at: position)
			} else {
				home = try register(of: declaration.variable)
			}
			let boxed = isBoxed(declaration.variable.text)
			if let initializer = declaration.initializer {
				let mark = nextRegister
				switch initializer {
				case .assign(let initial):
					// What is assigned to: the register holds it, or the
					// cell in the register does.
					var variable = home
					if boxed {
						variable = try allocate(at: position)
						builder.emit(.decont, variable, home)
					}
					let value = try allocate(at: position)
					if declaration.variable.sigil == .array || declaration.variable.sigil == .hash {
						// As in a list assignment: the right side as it is.
						try emitExpression(initial, into: value, &runtime)
					} else {
						// A variable nobody binds is a container of its own.
						selfItemIsReadNext = declaration.variable.sigil == .scalar && !boxed
						try emitValue(initial, into: value, &runtime)
					}
					setLine(position)
					if declaration.variable.sigil == .code, declaration.type == nil {
						try emitCallableCheck(value, named: declaration.variable.text, at: position, &runtime, storing: initial)
					}
					builder.emit(.assign, variable, value)
				case .bind(let bound):
					guard boxed else {
						throw notYetImplemented("Binding to the variable '\(declaration.variable.text)'", at: position)
					}
					let window = try allocate(2, at: position)
					try emitExpression(bound, into: window.advanced(by: 1), &runtime)
					setLine(position)
					try emitSigilBindingCheck(declaration.variable, window.advanced(by: 1), at: position, &runtime)
					builder.emit(.move, window, home)
					builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
				}
				release(to: mark)
			}
			if boxed {
				builder.emit(.decont, target, home)
			} else {
				builder.emit(.move, target, home)
			}

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Composers

	@inline(never)
	mutating func emitComposerExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .wordList(let list):
			try emitWordList(list, at: position, into: target, &runtime)

		case .arrayComposer(let statements):
			// A new array from what the brackets hold: one value, taken by
			// the rule of assignment to an array.
			let mark = nextRegister
			let window = try allocate(at: position)
			if !statements.isEmpty {
				// As between parentheses: a loop gives its values.
				loopValueIsRead = true
				try emitStatements(statements, into: window, &runtime)
			}
			setLine(position)
			builder.emitCallNative(runtime.intrinsics.arrayLiteral, window, argumentCount: statements.isEmpty ? 0 : 1)
			builder.emit(.move, target, window)
			release(to: mark)

		case .block(let block):
			let function = try compileFunction(kind: .block, name: "", body: block, signature: nil, closureType: .block, &runtime)
			setLine(position)
			emitClosure(function, into: target)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Subscripts

	@inline(never)
	mutating func emitSubscriptExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .subscripted(let subscripted):
			if !subscripted.adverbs.isEmpty {
				try emitSubscriptAdverbs(subscripted, at: position, into: target, &runtime)
				break
			}
			switch subscripted.kind {
			case .positional:
				if let index = subscripted.index, CodeGenerator.mayBeSlice(index),
					let native = runtime.findRoutine(Runtime.positionalSubscriptRoutineName)
				{
					// What may turn out to be a list of indices goes to
					// the routine of the brackets; an index that is one
					// number for sure keeps the instruction below.
					try emitSliceSubscript(subscripted, index, native, at: position, into: target, &runtime)
					break
				}
				try emitExpression(subscripted.base, into: target, &runtime)
				if let index = subscripted.index {
					let mark = nextRegister
					let place = try allocate(at: position)
					try emitValue(index, into: place, &runtime)
					setLine(subscripted.bracketRange.lowerBound)
					builder.emit(.atPos, target, target, place)
					release(to: mark)
				} else {
					// Empty brackets stand for the whole thing.
					builder.emit(.decont, target, target)
				}
			case .associative:
				guard let index = subscripted.index else {
					// Empty braces stand for the whole thing.
					try emitExpression(subscripted.base, into: target, &runtime)
					builder.emit(.decont, target, target)
					break
				}
				if case .wordList(let list) = index.kind, list.words.isEmpty {
					try emitExpression(subscripted.base, into: target, &runtime)
					builder.emit(.decont, target, target)
					break
				}
				// What is indexed goes as it is: a variable that holds
				// nothing yet becomes a hash when the element is assigned.
				// The key goes as it is too: a list of keys, outside of a
				// container, asks for the list of their elements.
				let mark = nextRegister
				let window = try allocate(2, at: position)
				try emitExpression(subscripted.base, into: window, &runtime)
				try emitExpression(index, into: window.advanced(by: 1), &runtime)
				setLine(subscripted.bracketRange.lowerBound)
				builder.emitCallNative(runtime.intrinsics.atKey, window, argumentCount: 2)
				builder.emit(.move, target, window)
				release(to: mark)
			}

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Calls and routines

	@inline(never)
	mutating func emitCallableExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .call(let call):
			try emitNamedCall(call, at: position, into: target, &runtime)

		case .invocation(let invocation):
			try emitInvocation(invocation, at: position, into: target, &runtime)

		case .routine(let declaration):
			try emitRoutineValue(declaration, at: position, into: target, &runtime)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Statement prefixes

	@inline(never)
	mutating func emitStatementPrefixExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .statementPrefix(let prefix):
			switch prefix.keyword {
			case .try:
				try emitTry(prefix, into: target, &runtime)
			case .end:
				// The block was compiled, and queued for the end of the
				// program, when its scope was entered; where it stands it
				// has no effect and no value.
				try emitEndPhaser(prefix, &runtime)
				builder.emit(.loadNil, target)
			case .initial:
				// The construct was compiled when its scope was entered,
				// and ran before the first statement of the unit; where it
				// stands it is the value it gave then.
				let cell = try emitInitPhaser(prefix, &runtime)
				let pooled = builder.constant(rooted: cell)
				builder.emit(.loadConst, target, pooled)
				builder.emit(.decont, target, target)
			case .begin, .check:
				// The construct ran while the program was read; where it
				// stands it is the value it gave then.
				guard let id = prefix.compileTimeValue, let value = environment.compileTimeValue(id) else {
					throw notYetImplemented("\(prefix.keyword.rawValue) without a runtime to run it in", at: position)
				}
				let pooled = builder.constant(rooted: value)
				builder.emit(.loadConst, target, pooled)
			case .gather:
				try emitGather(prefix, at: position, into: target, &runtime)
			case .do:
				try emitDo(prefix, into: target, &runtime)
			case .once:
				try emitOnce(prefix, into: target, &runtime)
			case .quietly:
				try emitQuietly(prefix, into: target, &runtime)
			}

		default:
			throw misplacedExpression(at: position)
		}
	}

	// MARK: Other expressions

	@inline(never)
	mutating func emitOtherExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		switch expression.kind {
		case .callerContext:
			try emitCallerContext(at: position, into: target, &runtime)

		case .label(let name):
			// The label itself, an object: what a jump to a loop names.
			guard let label = labelObject(name.text, usedAt: position, &runtime) else {
				throw undeclaredName(name.text, hasArguments: false, at: position)
			}
			let pooled = builder.constant(rooted: label)
			builder.emit(.loadConst, target, pooled)

		case .regex(let literal):
			// The regex compiler makes the code; the closure made of it
			// is the `Regex` the program holds.
			try emitRegexValue(literal, at: position, into: target, &runtime)

		case .binding(let binding):
			try emitBinding(binding, into: target, &runtime)

		case .pair(let pair):
			// The key is the word as written; the value goes as it is, so
			// a pair made from a variable holds the variable.
			let mark = nextRegister
			let window = try allocate(2, at: position)
			let key = builder.constant(string: pair.key)
			builder.emit(.loadConst, window, key)
			try emitExpression(pair.value, into: window.advanced(by: 1), &runtime)
			setLine(position)
			builder.emitCallNative(runtime.intrinsics.pair, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)

		case .hashComposer(let composer):
			// A new hash from what the braces hold: one value, which the
			// native flattens before it fills the hash. The scope of the braces
			// declares nothing, so it is not entered.
			let mark = nextRegister
			let window = try allocate(at: position)
			if let content = composer.content {
				try emitExpression(content, into: window, &runtime)
			}
			setLine(position)
			builder.emitCallNative(runtime.intrinsics.hashLiteral, window, argumentCount: composer.content == nil ? 0 : 1)
			builder.emit(.move, target, window)
			release(to: mark)

		case .objectHashComposer(let composer):
			try emitObjectHash(composer, at: position, into: target, &runtime)

		case .arrowBlock(let arrow):
			// A block with a signature: it takes what the signature says,
			// and has no topic of its own.
			let function = try compileFunction(
				kind: .block,
				name: "",
				body: arrow.body,
				signature: arrow.signature,
				closureType: .block,
				&runtime
			)
			setLine(position)
			emitClosure(function, into: target)

		case .protoDispatch:
			// The call of the candidate needs registers nothing else
			// uses: its frame starts right above the one it is given.
			let mark = nextRegister
			let window = try allocate(at: position)
			setLine(position)
			if let arguments = argumentsRegister {
				builder.emitDispatch(window, arguments: arguments)
			} else {
				// No `proto` is running here: the failure names the
				// routine the `{*}` stands in.
				let name = builder.constant(string: functionName.isEmpty ? "{*}" : functionName)
				builder.emit(.loadConst, window, name)
				builder.emitCallNative(runtime.intrinsics.noDispatcher, window, argumentCount: 1)
			}
			builder.emit(.move, target, window)
			release(to: mark)

		case .indirectMethodCall(let call):
			try emitIndirectMethodCall(call, at: position, into: target, &runtime)

		case .package(let package):
			// The block of a package runs once, where it stands. What it
			// declares with `our` belongs to the package, which the scope
			// of the block knows. Its variables and routines were made at
			// the entry of the scope around it; when nothing has entered
			// that scope in the usual way, they are made now.
			try refuseUnsupportedForms(of: package)
			try declarePackageObject(package, &runtime)
			try preEnterPackage(package.body, &runtime)
			try emitBlock(package.body, into: target, &runtime)

		case .classDeclaration(let declaration):
			try emitClassDeclaration(declaration, into: target, &runtime)

		case .attributeDeclaration:
			// The attribute was declared with its class, and its default
			// value given to the class at the entry of the scope around
			// it; where the declaration stands it has no effect. The
			// traits of the program were called there too.
			builder.emit(.loadNil, target)

		case .method(let declaration):
			try emitMethodValue(declaration, at: position, into: target, &runtime)

		case .regexMethod(let declaration):
			if declaration.isBody {
				// Inside the method made for a regex: the match itself.
				try emitRegexMethodBody(declaration, at: position, into: target, &runtime)
			} else {
				// The regex was given to its class at the entry of the
				// scope around the class; where the declaration stands
				// it has no effect.
				try refuseCustomTraits(declaration.customTraits, on: "a regex")
				builder.emit(.loadNil, target)
			}

		case .selfReference:
			try emitSelf(at: position, into: target)

		case .attributeVariable(let variable):
			try emitAttribute(variable, asValue: false, into: target, &runtime)

		case .currentClass(let name):
			guard let type = currentClass else {
				throw internalError("'\(name.text)' is used outside of a class", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)

		case .metaMethodCall(let call):
			try emitMetaMethodCall(call, at: position, into: target, &runtime)

		case .contextualizer(let contextualizer):
			try emitContextualizer(contextualizer, at: position, into: target, &runtime)

		default:
			throw misplacedExpression(at: position)
		}
	}

	// A subscript with adverbs: `:exists`, `:delete`, `:k`, `:v`, `:kv`,
	// `:p`, their negations and their combinations, on one element, on a
	// slice, and on the whole thing.
	//
	// It is a call of the routine of the brackets,
	// `Runtime.positionalSubscriptRoutineName` or
	// `Runtime.associativeSubscriptRoutineName`, with the adverbs as
	// arguments passed by name, in the order they are written: what is
	// subscripted as it is, then what stands between the brackets as it
	// is, which is left out for empty brackets. The routine decides what
	// a combination means and refuses the ones that mean nothing, so the
	// generator knows no adverb by name. What a failure calls the thing
	// that is subscripted, the routine finds out from the object.
	//
	// A lone `:exists` or `:!exists` on one index keeps its shorter code.
	@inline(never)
	mutating func emitSubscriptAdverbs(_ subscripted: Subscript, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		// A lone `:exists` on one index has a path of its own; on a slice
		// it gives a list, which the routine makes.
		if subscripted.adverbs.count == 1, let index = subscripted.index, !CodeGenerator.mayBeSlice(index),
			let adverb = subscripted.adverbs.first, adverb.key == "exists",
			case .termName(let flag) = adverb.value.kind, flag.text == "True" || flag.text == "False"
		{
			try emitExists(subscripted, adverb, at: position, into: target, &runtime)
			return
		}
		let name = subscripted.kind == .positional ? Runtime.positionalSubscriptRoutineName : Runtime.associativeSubscriptRoutineName
		guard let native = runtime.findRoutine(name), let first = subscripted.adverbs.first else {
			let key = subscripted.adverbs.first?.key ?? ""
			throw notYetImplemented("The adverb '\(key)' on a subscript", at: subscripted.bracketRange.lowerBound)
		}
		var arguments: [Argument] = [.positional(subscripted.base)]
		if let index = subscripted.index {
			var holdsNothing = false
			if case .wordList(let list) = index.kind, list.words.isEmpty {
				// `< >` without a word stands for the whole thing, like
				// empty braces.
				holdsNothing = true
			}
			if !holdsNothing {
				arguments.append(.positional(index))
			}
		}
		for adverb in subscripted.adverbs {
			arguments.append(.named(NamedArgument(name: adverb.key, nameRange: adverb.keyRange, value: adverb.value)))
		}
		let list = ArgumentList(arguments: arguments, range: subscripted.bracketRange)
		try emitCall(.native(native), list, at: first.keyRange.lowerBound, into: target, &runtime)
	}

	// The infix operators whose result can be a list of indices.
	static let listMakingInfixes: Set<String> = ["..", "^..", "..^", "^..^", "xx", "...", "...^", "^...", "^...^", "Z", "X", "minmax"]

	// Tells whether what stands between square brackets may, when the
	// program runs, be a list, a range, a sequence, the star or code:
	// something a slice is made of, or that has to be asked first. An
	// index that is one number whatever happens is not: a literal, a
	// variable with `$` (a list in a container is one index), arithmetic,
	// one element of something. The test is one of form, made so that the
	// common subscripts keep their instruction; an element that is itself
	// a list outside of a container (`@a[$list[0]]`) is taken for one
	// index.
	static func mayBeSlice(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .interpolated, .chain, .postfix:
			return false
		case .variable(let variable):
			return variable.sigil == .array || variable.sigil == .hash
		case .attributeVariable(let variable):
			return variable.sigil == .array || variable.sigil == .hash
		case .prefix(let reference, _):
			// `|` hands the elements of its operand on; `^` makes a range.
			return reference.canonicalSymbol == "|" || reference.canonicalSymbol == "^" || reference.isDeclaredInProgram
		case .infix(let reference, let left, let right):
			if reference.isDeclaredInProgram || listMakingInfixes.contains(reference.canonicalSymbol) {
				return true
			}
			let row = OperatorLowering.infix[reference.canonicalSymbol]
			if row == .and || row == .or || row == .definedOr {
				// One of the operands is the result, as it is.
				return mayBeSlice(left) || mayBeSlice(right)
			}
			return false
		case .ternary(let ternary):
			return mayBeSlice(ternary.whenTrue) || mayBeSlice(ternary.whenFalse)
		case .parentheses(let statements):
			if statements.count == 1, case .expression(let inner) = statements[0].kind {
				return mayBeSlice(inner)
			}
			return true
		case .subscripted(let subscripted):
			guard let index = subscripted.index, subscripted.adverbs.isEmpty else {
				return true
			}
			if subscripted.kind == .associative {
				// A key is one element unless it is a list of keys.
				if case .wordList(let list) = index.kind {
					return list.words.count != 1
				}
				if case .string = index.kind {
					return false
				}
				if case .variable(let variable) = index.kind {
					return variable.sigil != .scalar
				}
				return true
			}
			return mayBeSlice(index)
		case .contextualizer(let contextualizer):
			return contextualizer.sigil != .scalar
		case .wordList(let list):
			return list.words.count != 1
		default:
			return true
		}
	}

	// `target[index]` where the index may be a list of indices: the
	// routine of the brackets gets what is subscripted and the index, both
	// as they are (an index in a container is one index), and gives the
	// element or the list of elements.
	@inline(never)
	mutating func emitSliceSubscript(_ subscripted: Subscript, _ index: Expr, _ native: NativeID, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitExpression(subscripted.base, into: window, &runtime)
		try emitExpression(index, into: window.advanced(by: 1), &runtime)
		setLine(subscripted.bracketRange.lowerBound)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `target[index]:exists` and `target{key}:exists`, and their negation
	// `:!exists`, alone and on one index.
	mutating func emitExists(_ subscripted: Subscript, _ adverb: PairLiteral, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard adverb.key == "exists", subscripted.adverbs.count == 1, let index = subscripted.index,
			case .termName(let flag) = adverb.value.kind, flag.text == "True" || flag.text == "False"
		else {
			throw notYetImplemented("The adverb '\(adverb.key)' on a subscript", at: adverb.keyRange.lowerBound)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitExpression(subscripted.base, into: window, &runtime)
		try emitValue(index, into: window.advanced(by: 1), &runtime)
		setLine(subscripted.bracketRange.lowerBound)
		let native = subscripted.kind == .positional ? runtime.intrinsics.existsPosition : runtime.intrinsics.existsKey
		builder.emitCallNative(native, window, argumentCount: 2)
		if flag.text == "True" {
			builder.emit(.move, target, window)
		} else {
			builder.emit(.not, target, window)
		}
		release(to: mark)
	}

	// A literal that can never be the value of a natively typed variable
	// is refused where the variable is declared; so is binding such a
	// variable.
	func checkNativeInitializer(_ native: NativeType, _ variable: Variable, _ initializer: Initializer, at position: Int) throws {
		guard variable.sigil == .scalar else {
			// An array of a native type takes a binding, and what is
			// assigned to it is cut down to the type when the program
			// runs.
			return
		}
		let value: Expr
		switch initializer {
		case .bind:
			throw SyntaxError(
				.custom(
					typeName: "X::Bind::NativeType",
					fields: [SyntaxError.Field("name", .string(variable.text))],
					message: "Cannot bind to natively typed variable '\(variable.text)'; use assignment instead"
				),
				at: position,
				in: source
			)
		case .assign(let assigned):
			value = assigned
		}
		let literalType: String
		var whole = ""
		switch (native, value.kind) {
		case (.int, .decimal(let literal)):
			literalType = "Rat"
			whole = literal.integerDigits.isEmpty ? "0" : literal.integerDigits
		case (.int, .floating(let literal)):
			literalType = "Num"
			if let truncated = Int64(exactly: literal.value.rounded(.towardZero)) {
				whole = String(truncated)
			}
		case (.num, .integer):
			literalType = "Int"
		case (.num, .decimal):
			literalType = "Rat"
		case (.int, .wordList(let list)) where list.number != nil, (.num, .wordList(let list)) where list.number != nil:
			// One word in angle brackets that is a number alone.
			literalType = list.number == .complex ? "Complex" : "Rat"
		default:
			return
		}
		let text = source.text(in: value.range)
		var message = "Cannot assign a literal of type \(literalType) (\(text)) to a native variable (\(variable.text)) of\n"
		if native == .int {
			message += "type int. You can declare the variable to be of type Real, or try to\n"
			message += "coerce the value with \(text).Int or Int(\(text))"
			message += whole.isEmpty ? "." : ", or just write the value as \(whole)."
		} else {
			message += "type num. You can declare the variable to be of type Real, or try to\n"
			message += "coerce the value with \(text).Num or Num(\(text))."
		}
		throw SyntaxError(
			.custom(
				typeName: "X::Syntax::Number::LiteralType",
				fields: [SyntaxError.Field("vartype", .string(native.rawValue))],
				message: message
			),
			at: value.range.lowerBound,
			in: source
		)
	}

	// An integer literal outside the range of a native type with a size
	// is refused where a variable of the type is declared with it. Only
	// there, and only a literal: a value that is computed, or assigned
	// later, is cut down to the type when the program runs.
	@inline(never)
	func checkSizedInitializer(_ sized: SizedNativeType, _ variable: Variable, _ initializer: Initializer) throws {
		// Only a variable that holds one value: an array cuts what it is
		// given down to the type when the program runs.
		guard variable.sigil == .scalar, case .assign(let value) = initializer, let bits = sized.integerBits else {
			return
		}
		var isNegative = false
		var literal = value
		if case .prefix(let reference, let operand) = value.kind, reference.canonicalSymbol == "-" {
			isNegative = true
			literal = operand
		}
		// A literal too long for a machine word is refused when the
		// program runs, like for every native integer.
		guard case .integer(let written) = literal.kind, let magnitude = UInt64(written.digits, radix: written.radix) else {
			return
		}
		let greatest: UInt64
		let least: UInt64
		if sized.isUnsigned {
			greatest = bits == 64 ? UInt64.max : (UInt64(1) << UInt64(bits)) - 1
			least = 0
		} else {
			least = UInt64(1) << UInt64(bits - 1)
			greatest = least - 1
		}
		guard magnitude > (isNegative ? least : greatest) else {
			return
		}
		let range = "\(sized.isUnsigned || least == 0 ? "0" : "-\(least)")..\(greatest)"
		let got = source.text(in: value.range)
		throw SyntaxError(
			.custom(
				typeName: "X::OutOfRange",
				fields: [
					SyntaxError.Field("what", .string("Literal for the native variable '\(variable.text)' of type \(sized.rawValue)")),
					SyntaxError.Field("got", .string(got)),
					SyntaxError.Field("range", .string(range)),
				],
				message: "Literal for the native variable '\(variable.text)' of type \(sized.rawValue) out of range. Is: \(got), should be in \(range)"
			),
			at: value.range.lowerBound,
			in: source
		)
	}

	// `target := value`: the variable stands for what the right side gives
	// from now on: its container when it gives one, so that both names
	// mean one variable, and otherwise the value itself, which cannot be
	// assigned to. The result is what was bound.
	//
	// Only a variable kept in a cell can be bound; every variable a unit
	// binds is, except parameters and the variables of a routine (`$_`,
	// `$/`, `$!`).
	mutating func emitBinding(_ binding: Binding, into target: Register, _ runtime: inout Runtime) throws {
		let position = binding.operatorRange.lowerBound
		if case .subscripted(let subscripted) = binding.target.kind, subscripted.adverbs.isEmpty {
			try emitSubscriptBinding(subscripted, binding.value, at: position, into: target, &runtime)
			return
		}
		if case .attributeVariable(let attribute) = binding.target.kind {
			try emitAttributeBinding(attribute, binding.value, at: position, into: target, &runtime)
			return
		}
		if case .dimensionSubscript(let node) = binding.target.kind {
			try emitDimensionBinding(node, binding.value, at: position, into: target, &runtime)
			return
		}
		if case .signatureLiteral(let literal) = binding.target.kind {
			// `:($a, $b) := value`: the variables of that name around are
			// bound as those of a signature declared where it is bound.
			let declared = SignatureBinding(
				scope: .my, signature: literal.signature, value: binding.value, operatorRange: binding.operatorRange)
			try emitSignatureBinding(declared, at: position, into: target, &runtime)
			return
		}
		guard case .variable(let variable) = binding.target.kind else {
			throw notYetImplemented("Binding to anything but a variable or an element", at: position)
		}
		if let scope = innermostProgramScope, let declaring = environment.declaringScope(of: variable.text, from: scope),
			nativeVariables[declaring]?.contains(variable.text) ?? false
		{
			throw SyntaxError(
				.custom(typeName: "X::Bind", fields: [], message: "Cannot use bind operator with this left-hand side"),
				at: position,
				in: source
			)
		}
		if isReadonlyParameter(variable.text) {
			throw SyntaxError(
				.custom(
					typeName: "X::Bind::Rebind",
					fields: [SyntaxError.Field("target", .string(variable.text))],
					message: "Cannot bind to '\(variable.text)' because it was bound in a signature and variables\nbound in signatures cannot be rebound unless they were declared with the\n'is rw' or 'is copy' traits"
				),
				at: position,
				in: source
			)
		}
		if compileTimeScope != nil, !isBoxed(variable.text), variable.sigil == .scalar || variable.sigil == .code,
			case .constant? = locate(variable.text)
		{
			// Code that runs while the program is read reaches a variable
			// of the program through the storage made for it, which is
			// the variable for good: the value is stored there.
			let stored = Assignment(kind: .item, target: binding.target, value: binding.value, operatorRange: binding.operatorRange)
			try emitAssignmentExpression(
				Expr(kind: .assignment(stored), range: SourceRange(binding.target.range.lowerBound, binding.value.range.upperBound)),
				into: target, &runtime)
			return
		}
		guard isBoxed(variable.text), let location = locate(variable.text) else {
			throw notYetImplemented("Binding to the variable '\(variable.text)'", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitExpression(binding.value, into: window.advanced(by: 1), &runtime)
		setLine(position)
		try emitSigilBindingCheck(variable, window.advanced(by: 1), at: position, &runtime)
		// The cell itself, from the register or from the captures: a
		// closure binds the variable for everybody who shares it.
		emitLoad(location, into: window)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The type a variable that is bound somewhere was declared with, when
	// it was: looked for in the scope that declares the variable, in this
	// function or in one around it, the way `isBoxed` finds the scope.
	func declaredBindingType(of name: String, keys: Bool = false) -> TypeConstraint? {
		// With `keys`, the type of the keys of a hash variable.
		let table = keys ? boundVariableKeyTypes : boundVariableTypes
		if let scope = CodeGenerator.declaringScope(name, scopeChain, variableRegisters) {
			return table[scope]?[name]
		}
		var level = enclosing.count - 1
		while level >= 0 {
			if let scope = CodeGenerator.declaringScope(name, enclosing[level].scopeChain, enclosing[level].variableRegisters) {
				return table[scope]?[name]
			}
			level -= 1
		}
		return nil
	}

	// `$CALLER::x` and `$DYNAMIC::x`: the name, with its sigil, of the
	// variable such a term looks for among the callers; nil for any other
	// variable named with a package.
	static func callerVariableName(_ variable: Variable) -> String? {
		for prefix in ["CALLER::", "DYNAMIC::"] where variable.name.hasPrefix(prefix) {
			let rest = String(variable.name.dropFirst(prefix.count))
			if rest.isEmpty || rest.contains("::") {
				return nil
			}
			return variable.sigil.rawValue + rest
		}
		return nil
	}

	// A variable of the calling code: one declared `is dynamic` (or with
	// the twigil `*`) is in scope for whatever its code calls, and is
	// found among the frames of the callers when the term runs. A variable
	// declared without the trait is not found, and the lookup fails.
	@inline(never)
	mutating func emitCallerVariable(_ name: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(name).id))
		builder.emitCallNative(runtime.intrinsics.dynamicVariable, window, argumentCount: 1)
		builder.emit(.move, target, window)
		if handsContainersOut {
			builder.emit(.handOut, target)
		}
		release(to: mark)
	}

	// What a variable with `@`, `%` or `&` is bound to has to be what the
	// sigil stands for: the check runs before the variable changes. A
	// variable with `$` takes anything and gets no code here, unless it
	// was declared with a type: then it takes only what is of the type.
	@inline(never)
	mutating func emitSigilBindingCheck(_ variable: Variable, _ value: Register, at position: Int, _ runtime: inout Runtime) throws {
		if variable.sigil == .array, isNativeArrayVariable(variable.text),
			let check = runtime.findRoutine(Runtime.packedBindingCheckRoutineName)
		{
			// Declared as an array of a native type: only such an array
			// can be bound to it, where the variable is declared and
			// later.
			builder.emitCallNative(check, value, argumentCount: 1)
		}
		let asked: ParameterInfo.Sigil
		switch variable.sigil {
		case .scalar:
			guard let constraint = declaredBindingType(of: variable.text), constraint.native == nil, constraint.arguments == nil,
				var found = typeID(named: constraint.name.text, runtime), found != .mu
			else {
				return
			}
			if constraint.coercionSource != nil {
				// A coercion takes what it ends in and what it starts
				// from, as it is: a binding converts nothing.
				found = try ensureWrittenType(constraint, from: lexicalScope, &runtime)
			}
			let mark = nextRegister
			let window = try allocate(4, at: position)
			builder.emit(.move, window, value)
			let wanted = builder.constant(typeObject: found)
			builder.emit(.loadConst, window.advanced(by: 1), wanted)
			let name = builder.constant(string: variable.text)
			builder.emit(.loadConst, window.advanced(by: 2), name)
			// The failure of a binding that is not to a parameter.
			builder.emitLoadBool(window.advanced(by: 3), true)
			builder.emitCallNative(runtime.intrinsics.checkParameterType, window, argumentCount: 4)
			release(to: mark)
			return
		case .array:
			asked = .array
		case .hash:
			asked = .hash
		case .code:
			asked = .code
		}
		// An array or a hash declared with a type of its elements takes
		// only one held to that type.
		var elements: TypeID?
		if asked != .code, let constraint = declaredBindingType(of: variable.text), constraint.native == nil,
			constraint.arguments == nil, constraint.coercionSource == nil, let found = typeID(named: constraint.name.text, runtime)
		{
			elements = found
		}
		// A hash declared with a type of its keys takes only one that
		// keeps its keys as objects of that type.
		var keys: TypeID?
		if asked == .hash, let written = declaredBindingType(of: variable.text, keys: true), written.native == nil, written.arguments == nil {
			keys = try ensureWrittenType(written, from: lexicalScope, &runtime)
		}
		let mark = nextRegister
		let window = try allocate(4, at: position)
		builder.emit(.move, window, value)
		builder.emitLoadInt(window.advanced(by: 1), Int64(asked.rawValue))
		var count = 2
		if let elements {
			let wanted = builder.constant(typeObject: elements)
			builder.emit(.loadConst, window.advanced(by: 2), wanted)
			count = 3
		}
		if let keys {
			if elements == nil {
				// No type of values: `Mu` stands for that.
				let anything = builder.constant(typeObject: .mu)
				builder.emit(.loadConst, window.advanced(by: 2), anything)
			}
			let wanted = builder.constant(typeObject: keys)
			builder.emit(.loadConst, window.advanced(by: 3), wanted)
			count = 4
		}
		builder.emitCallNative(runtime.bindingIntrinsics.checkSigilBinding, window, argumentCount: count)
		release(to: mark)
		if asked != .code {
			// An array or a hash variable stands for the object, not for
			// the scalar variable the object came in: an assignment to it
			// afterwards is one to the object, which says itself whether
			// it can be stored into.
			builder.emit(.decont, value, value)
		}
	}

	// `target[index] := value` and `target{key} := value`.
	//
	// An index that is one index whatever happens keeps the routine of
	// one element: the slot in the array or the hash becomes what the
	// right side gives, as it is. Any other index is handed over as it
	// is, and judged when the binding runs: code and the star are
	// refused, what can be walked binds element by element
	// (`SliceBinding.swift`). A subscript without an index is refused when
	// it runs, after both sides were evaluated.
	@inline(never)
	mutating func emitSubscriptBinding(_ subscripted: Subscript, _ value: Expr, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitExpression(subscripted.base, into: window, &runtime)
		guard let index = subscripted.index else {
			try emitExpression(value, into: window.advanced(by: 1), &runtime)
			setLine(position)
			builder.emitCallNative(runtime.bindingIntrinsics.bindZenSlice, window, argumentCount: 2)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}
		let native: NativeID
		if CodeGenerator.mayBeSlice(index) {
			try emitExpression(index, into: window.advanced(by: 1), &runtime)
			native = subscripted.kind == .positional ? runtime.bindingIntrinsics.bindPositionSlice : runtime.bindingIntrinsics.bindKeySlice
		} else {
			try emitValue(index, into: window.advanced(by: 1), &runtime)
			native = subscripted.kind == .positional ? runtime.intrinsics.bindPosition : runtime.intrinsics.bindKey
		}
		try emitExpression(value, into: window.advanced(by: 2), &runtime)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// The digits of a number literal as digit values, most significant
	// first: the form in which a constant too long for a machine integer
	// goes into the constant pool.
	func digitValues(_ text: String, radix: Int, at position: Int) throws -> [UInt8] {
		var values: [UInt8] = []
		for character in text {
			// Letters are digits above nine; a decimal digit of any script
			// counts by its value.
			guard let value = character.hexDigitValue ?? character.wholeNumberValue, value >= 0, value < radix else {
				throw internalError("A number literal has the digit '\(character)', which its radix \(radix) does not have", at: position)
			}
			values.append(UInt8(value))
		}
		return values
	}

	// MARK: Assignment operators

	// `target op= value`: the operator applied to the content of the
	// target and to the value, and the result assigned to the target.
	//
	// The order is the language's: the target is evaluated once, to its
	// container; then the right side; only then is the content of the
	// target read. A target that is undefined at that point is replaced by
	// what the operator means without operands. The result of the whole
	// expression is the container, which is why it stays in `target`.
	//
	// A target that is no container is not an error here: the read gives
	// the value itself, and the final assignment reports it when it runs.
	mutating func emitCompoundAssignment(_ compound: CompoundAssignment, into target: Register, _ runtime: inout Runtime) throws {
		let reference = compound.baseOperator
		let symbol = reference.canonicalSymbol
		let position = compound.operatorRange.lowerBound
		let row = OperatorLowering.infix[symbol]

		if row == .and || row == .or || row == .definedOr {
			// The assignment happens only when the operator would go on to
			// its right operand; otherwise the right side is not evaluated
			// and the target keeps its content.
			let end = builder.newLabel()
			try emitAssignmentTarget(compound.target, into: target, &runtime)
			setLine(position)
			let skip: Opcode = row == .and ? .jumpIfFalse : (row == .or ? .jumpIfTrue : .jumpIfDefined)
			builder.emitJump(skip, target, to: end)
			let mark = nextRegister
			let value = try allocate(at: position)
			if row == .definedOr {
				// Asked and found undefined: a `Failure` is handled by
				// that, which the test of its truth sees to.
				builder.emit(.toBool, value, target)
			}
			try emitValue(compound.value, into: value, &runtime)
			setLine(position)
			try emitStore(value, into: target, of: compound.target, at: position, &runtime)
			release(to: mark)
			builder.bind(end)
			return
		}
		if try emitSpecialAssignmentForm(compound, into: target, &runtime) {
			return
		}
		if OperatorLowering.withoutAssignmentForm.contains(symbol) {
			throw notYetImplemented("The assignment operator \(reference.symbol)=", at: position)
		}
		if isReadonlyTarget(compound.target) {
			try emitValue(compound.value, into: target, &runtime)
			setLine(position)
			builder.emitCallNative(runtime.intrinsics.readonlyAssignment, target, argumentCount: 0)
			return
		}

		// What applies the operator: its instruction if it has one, else
		// its routine. The routine is looked up either way, because the
		// operator's identity is registered with it.
		var opcode: Opcode? = nil
		if let row, case .instruction(let instruction) = row {
			opcode = instruction
		}
		// A routine the program declares for the operator comes first; a
		// routine of the core prelude stands in where Swift has none.
		var code = reference.isDeclaredInProgram ? operatorCode(of: reference, declaredOnly: true, runtime) : nil
		if code != nil {
			opcode = nil
		}
		let native = code == nil ? routine(of: reference, runtime) : nil
		if opcode == nil && native == nil && code == nil {
			code = operatorCode(of: reference, declaredOnly: false, runtime)
			if code == nil {
				throw unknownOperator(reference)
			}
		}
		var identity: OperatorIdentity? = nil
		if let native {
			identity = runtime.identity(of: native)
		}

		try emitAssignmentTarget(compound.target, into: target, &runtime)
		let mark = nextRegister
		// The two operands in consecutive registers on top, as a call of
		// the routine takes them; an instruction is content with that too.
		let left = try allocate(2, at: position)
		let right = left.advanced(by: 1)
		selfItemIsReadNext = opcode != nil
		try emitValue(compound.value, into: right, &runtime)
		setLine(position)
		builder.emit(.decont, left, target)
		let ready = builder.newLabel()
		builder.emitJump(.jumpIfDefined, left, to: ready)
		// Undefined, which a failure is too: one nobody has handled is
		// used here, and thrown. This runs only for an undefined target.
		builder.emitCallNative(runtime.intrinsics.undefinedOperand, left, argumentCount: 1)
		switch identity {
		case .int(let value)?:
			builder.emitLoadInt(left, value)
		case .num(let value)?:
			let pooled = builder.constant(num: value)
			builder.emit(.loadConst, left, pooled)
		case .string(let text)?:
			let pooled = builder.constant(string: text)
			builder.emit(.loadConst, left, pooled)
		case nil:
			if let code {
				// Code of the language says itself what it means without
				// operands: it is called with none.
				try emitOperatorCode(code, registers: [], at: position, into: left)
			} else {
				// No meaning without operands: a call that fails and names
				// the operator. It runs only when the target is undefined.
				let name = builder.constant(string: reference.routineName)
				builder.emit(.loadConst, left, name)
				builder.emitCallNative(runtime.noZeroArgumentMeaning, left, argumentCount: 1)
			}
		}
		builder.bind(ready)
		if let opcode {
			builder.emit(opcode, left, left, right)
		} else if let native {
			builder.emitCallNative(native, left, argumentCount: 2)
		} else if let code {
			try emitOperatorCode(code, registers: [left, right], at: position, into: left)
		}
		if CodeGenerator.wrappingOperators.contains(symbol) && wrapsTogether(compound.target, compound.value) {
			// A native integer updated with a native integer or a literal
			// wraps around; with anything else the result is the exact
			// one, which the store refuses when it does not fit.
			emitWrap(left, &runtime)
		}
		try emitStore(left, into: target, of: compound.target, at: position, &runtime)
		release(to: mark)
	}

	// MARK: Stores

	// Tells whether the target of an assignment is a name that may stand
	// for a value instead of a container: a variable the program binds, a
	// parameter declared `is raw`, or the `$_` a loop or a smartmatch has
	// given its meaning.
	func mayNameAValue(_ expression: Expr) -> Bool {
		guard case .variable(let variable) = expression.kind else {
			return false
		}
		if isBoxed(variable.text) {
			// An array or a hash variable that was bound stands for an
			// object, and a store into one that takes none fails as a
			// store into that object, which the instruction reports.
			return variable.sigil != .array && variable.sigil != .hash
		}
		if variable.text == "$_", let scope = CodeGenerator.declaringScope("$_", scopeChain, variableRegisters) {
			// The topic of a handler block is what was thrown, in the
			// register of the block's one parameter.
			if functionKind == .handler, variableRegisters[scope]?["$_"]?.index == 0 {
				return true
			}
			return scope.rawValue < 0
		}
		return !rawParameters.isEmpty && isParameter(variable.text, in: rawParameters)
	}

	// Emits the store of an assignment: the value in `value` into what
	// `target` holds, which the expression `expression` gave.
	//
	// An assignment to something that is no container fails in two ways.
	// When the target is the result of an expression, the failure names
	// the value that cannot be modified, and the instruction reports it.
	// When the target is a name that stands for a value, the failure is
	// that of the name. Only the kinds of name that can stand for a
	// value take the second way, through a native call; every other store
	// is the instruction with its inline path.
	//
	// `written` is the right side as the program has it, when the value
	// is that of one expression nothing was done to since.
	mutating func emitStore(
		_ value: Register, into target: Register, of expression: Expr, at position: Int, _ runtime: inout Runtime, storing written: Expr? = nil
	) throws {
		if let name = CodeGenerator.codeVariableName(expression) {
			try emitCallableCheck(value, named: name, at: position, &runtime, storing: written)
		}
		guard mayNameAValue(expression) else {
			builder.emit(.assign, target, value)
			return
		}
		let routine = storeRoutine(forName: expression, runtime)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, target)
		builder.emit(.move, window.advanced(by: 1), value)
		builder.emitCallNative(routine, window, argumentCount: 2)
		release(to: mark)
	}

	func positionalArguments(_ list: ArgumentList) throws -> [Expr] {
		var expressions: [Expr] = []
		for argument in list.arguments {
			switch argument {
			case .positional(let expression):
				expressions.append(expression)
			case .named(let named):
				throw notYetImplemented("Arguments passed by name", at: named.nameRange.lowerBound)
			case .flattened(let expression):
				throw notYetImplemented("Arguments flattened with |", at: expression.range.lowerBound)
			}
		}
		return expressions
	}

	// MARK: Calls of routines

	func routine(of reference: OperatorReference, _ runtime: borrowing Runtime) -> NativeID? {
		for name in OperatorLowering.routineNames(for: reference) {
			if let native = runtime.findRoutine(name) {
				return native
			}
		}
		return nil
	}

	// Never inlined: the text it makes stays out of the frames of the
	// operator functions, which every nested operator pays for.
	@inline(never)
	func unknownOperator(_ reference: OperatorReference) -> SyntaxError {
		notYetImplemented("The operator \(reference.routineName)", at: reference.range.lowerBound)
	}

	// The code written in the language that stands behind an operator:
	// a routine the program declares for it in a scope around the use,
	// which comes before everything the generator knows about the
	// operator, or, for an operator without a routine written in Swift,
	// a routine of the core prelude. Nil for every other operator.
	@inline(never)
	mutating func operatorCode(of reference: OperatorReference, declaredOnly: Bool, _ runtime: borrowing Runtime) -> Location? {
		let names = OperatorLowering.routineNames(for: reference)
		if reference.isDeclaredInProgram {
			for name in names {
				if let location = locate("&" + name) {
					return location
				}
			}
		}
		if declaredOnly {
			return nil
		}
		for name in names where runtime.findRoutine(name) == nil {
			if let routine = coreRoutine(named: name, runtime) {
				return .constant(routine)
			}
		}
		return nil
	}

	// A call of the code behind an operator with the operands as they
	// are: one call, however many operands there are.
	@inline(never)
	mutating func emitOperatorCode(_ code: Location, _ operands: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let list = ArgumentList(arguments: operands.map { Argument.positional($0) }, range: SourceRange(position, position))
		try emitCall(.located(code), list, at: position, into: target, &runtime)
	}

	// The same for operands that already lie in registers, which are
	// left as they are.
	@inline(never)
	mutating func emitOperatorCode(_ code: Location, registers: [Register], at position: Int, into target: Register) throws {
		let mark = nextRegister
		let window = try allocate(registers.count + 1, at: position)
		emitLoad(code, into: window)
		for (index, register) in registers.enumerated() {
			builder.emit(.move, window.advanced(by: index + 1), register)
		}
		setLine(position)
		builder.emitCall(window, argumentCount: registers.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// Compiles a native call: the arguments go, as they are, into a window
	// of consecutive registers, and the result comes back in its first.
	mutating func emitRoutineCall(_ native: NativeID, _ arguments: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(max(arguments.count, 1), at: position)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index), &runtime)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: arguments.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Operators

	mutating func emitUnary(_ reference: OperatorReference, _ operand: Expr, rows: [String: OperatorLowering.Unary], into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		if reference.isDeclaredInProgram, let code = operatorCode(of: reference, declaredOnly: true, runtime) {
			try emitOperatorCode(code, [operand], at: position, into: target, &runtime)
			return
		}
		if let row = rows[reference.canonicalSymbol] {
			switch row {
			case .instruction(let opcode):
				selfItemIsReadNext = true
				try emitValue(operand, into: target, &runtime)
				setLine(position)
				builder.emit(opcode, target, target)
				if reference.canonicalSymbol == "-" && isNativeInteger(operand) {
					// The negation of the smallest native integer is itself.
					emitWrap(target, &runtime)
				}
			case .containerInstruction(let opcode):
				let mark = nextRegister
				let container = try allocate(at: position)
				try emitExpression(operand, into: container, &runtime)
				setLine(position)
				builder.emit(opcode, target, container)
				release(to: mark)
			}
			return
		}
		guard let native = routine(of: reference, runtime) else {
			guard let code = operatorCode(of: reference, declaredOnly: false, runtime) else {
				throw unknownOperator(reference)
			}
			try emitOperatorCode(code, [operand], at: position, into: target, &runtime)
			return
		}
		if try emitOperatorOnSelfItem(reference, native, [operand], into: target, &runtime) {
			return
		}
		try emitRoutineCall(native, [operand], at: position, into: target, &runtime)
	}

	mutating func emitInfix(_ reference: OperatorReference, _ left: Expr, _ right: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		if reference.canonicalSymbol == "does" || reference.canonicalSymbol == "but" {
			try emitMixin(left, right, inPlace: reference.canonicalSymbol == "does", at: position, into: target, &runtime)
			return
		}
		if reference.isDeclaredInProgram, let code = operatorCode(of: reference, declaredOnly: true, runtime) {
			try emitOperatorCode(code, [left, right], at: position, into: target, &runtime)
			return
		}
		if OperatorLowering.flipFlops.contains(reference.canonicalSymbol) {
			try emitFlipFlop(reference, left, right, into: target, &runtime)
			return
		}
		if reference.canonicalSymbol == "xx", try emitRepetition(reference, left, right, into: target, &runtime) {
			return
		}
		// Arithmetic on native integers wraps around at 64 bits: the
		// operation is the ordinary one, and its exact result is cut off
		// afterwards.
		let wraps = CodeGenerator.wrappingOperators.contains(reference.canonicalSymbol) && wrapsTogether(left, right)
		if let row = OperatorLowering.infix[reference.canonicalSymbol] {
			switch row {
			case .instruction(let opcode):
				selfItemIsReadNext = true
				try emitValue(left, into: target, &runtime)
				let mark = nextRegister
				let operand = try allocate(at: position)
				selfItemIsReadNext = true
				try emitValue(right, into: operand, &runtime)
				setLine(position)
				builder.emit(opcode, target, target, operand)
				release(to: mark)
				if wraps {
					emitWrap(target, &runtime)
				}
			case .and, .or:
				// The result is the operand itself, not its truth, so the
				// left operand stays in the target unless the right one
				// replaces it.
				let end = builder.newLabel()
				fatalExemptPosition = left.range.lowerBound
				try emitExpression(left, into: target, &runtime)
				builder.emitJump(row == .and ? .jumpIfFalse : .jumpIfTrue, target, to: end)
				try emitExpression(right, into: target, &runtime)
				builder.bind(end)
			case .definedOr:
				// As above, with definedness in the place of truth. The
				// test reads through a container, and the operand stays
				// what it is: a variable on the left comes out as the
				// variable.
				let end = builder.newLabel()
				fatalExemptPosition = left.range.lowerBound
				try emitExpression(left, into: target, &runtime)
				setLine(position)
				builder.emitJump(.jumpIfDefined, target, to: end)
				// Asked and found undefined: a `Failure` is handled by
				// that, which the test of its truth sees to. The side
				// that is defined pays nothing.
				builder.emit(.toBool, target, target)
				try emitExpression(right, into: target, &runtime)
				builder.bind(end)
			}
			return
		}
		guard let native = routine(of: reference, runtime) else {
			guard let code = operatorCode(of: reference, declaredOnly: false, runtime) else {
				throw unknownOperator(reference)
			}
			try emitOperatorCode(code, [left, right], at: position, into: target, &runtime)
			return
		}
		if try emitOperatorOnSelfItem(reference, native, [left, right], into: target, &runtime) {
			// Never native arithmetic: a call is no native operand.
			return
		}
		try emitRoutineCall(native, [left, right], at: position, into: target, &runtime)
		if wraps {
			emitWrap(target, &runtime)
		}
	}

	mutating func emitListInfix(_ reference: OperatorReference, _ operands: [Expr], into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		if reference.isDeclaredInProgram, let code = operatorCode(of: reference, declaredOnly: true, runtime) {
			try emitOperatorCode(code, operands, at: position, into: target, &runtime)
			return
		}
		if CodeGenerator.definednessOperators.contains(reference.canonicalSymbol) {
			try emitDefinednessChain(reference, operands, into: target, &runtime)
			return
		}
		if let row = OperatorLowering.listInfix[reference.canonicalSymbol] {
			switch row {
			case .exclusiveOr:
				try emitExclusiveOr(operands, at: position, into: target, &runtime)
			}
			return
		}
		// The comma is one of these: its routine makes the list, and gets
		// the operands as they are, so that a variable in a list is the
		// variable.
		guard let native = routine(of: reference, runtime) else {
			guard let code = operatorCode(of: reference, declaredOnly: false, runtime) else {
				throw unknownOperator(reference)
			}
			try emitOperatorCode(code, operands, at: position, into: target, &runtime)
			return
		}
		if reference.canonicalSymbol == ",", operands.contains(where: CodeGenerator.isSlipPart),
			let part = runtime.findRoutine(Runtime.slipPartRoutineName)
		{
			try emitListWithSlipParts(native, part, operands, at: position, into: target, &runtime)
			return
		}
		try emitRoutineCall(native, operands, at: position, into: target, &runtime)
	}

	// Tells whether an operand of the comma is `|value` with the `|` of
	// the language.
	static func isSlipPart(_ operand: Expr) -> Bool {
		if case .prefix(let reference, _) = operand.kind {
			return reference.canonicalSymbol == "|" && !reference.isDeclaredInProgram
		}
		return false
	}

	// A list written with `|value` among its elements. Such an element
	// is made by a routine of its own, which computes nothing of a value
	// whose elements are still to come: the list takes them when it is
	// asked. Every other operand goes as it is, like those of any list.
	@inline(never)
	mutating func emitListWithSlipParts(_ list: NativeID, _ part: NativeID, _ operands: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let mark = nextRegister
		let window = try allocate(max(operands.count, 1), at: position)
		for (index, operand) in operands.enumerated() {
			let slot = window.advanced(by: index)
			if case .prefix(let reference, let inner) = operand.kind, CodeGenerator.isSlipPart(operand) {
				try emitRoutineCall(part, [inner], at: reference.range.lowerBound, into: slot, &runtime)
			} else {
				try emitExpression(operand, into: slot, &runtime)
			}
		}
		setLine(position)
		builder.emitCallNative(list, window, argumentCount: operands.count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// Exclusive or over a list of operands. The result is the one true
	// operand; when all are false, the last operand; when a second true
	// operand turns up, `Nil`, and the operands after it are not evaluated.
	mutating func emitExclusiveOr(_ operands: [Expr], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let first = operands.first else {
			throw internalError("An operator without operands", at: position)
		}
		let mark = nextRegister
		// Whether a true operand has been seen; the target holds it then.
		let found = try allocate(at: position)
		let candidate = try allocate(at: position)
		let end = builder.newLabel()
		let secondTrue = builder.newLabel()
		try emitExpression(first, into: target, &runtime)
		builder.emit(.toBool, found, target)
		for operand in operands.dropFirst() {
			let isFalse = builder.newLabel()
			let next = builder.newLabel()
			try emitExpression(operand, into: candidate, &runtime)
			builder.emitJump(.jumpIfFalse, candidate, to: isFalse)
			builder.emitJump(.jumpIfTrue, found, to: secondTrue)
			builder.emit(.move, target, candidate)
			builder.emitLoadBool(found, true)
			builder.emitJump(to: next)
			builder.bind(isFalse)
			// A false operand is the result only as long as no true one
			// has been seen: the last of them wins.
			builder.emitJump(.jumpIfTrue, found, to: next)
			builder.emit(.move, target, candidate)
			builder.bind(next)
		}
		builder.emitJump(to: end)
		builder.bind(secondTrue)
		builder.emit(.loadNil, target)
		builder.bind(end)
		release(to: mark)
	}

	// Chained comparisons: every operand is evaluated at most once, and the
	// first comparison that fails ends the chain with its `False`.
	@inline(never)
	mutating func emitChain(_ chain: Chain, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard chain.operands.count == chain.operators.count + 1, !chain.operators.isEmpty else {
			throw internalError("A malformed comparison chain", at: position)
		}
		let mark = nextRegister
		var left = try allocate(at: position)
		var right = try allocate(at: position)
		let end = builder.newLabel()
		// `=:=` asks about the containers, so its operands go as they are;
		// every other comparison gets values.
		// The left side of a smartmatch is the topic of the right side as
		// the variable it is: a right side that assigns to `$_`, and a
		// block that is handed the topic, change the variable. The value
		// goes on to the comparisons behind it.
		var matched: Register? = nil
		if chain.operators[0].canonicalSymbol == "=:=" {
			try emitExpression(chain.operands[0], into: left, &runtime)
		} else if chain.operators[0].canonicalSymbol == "~~" || chain.operators[0].canonicalSymbol == "!~~" {
			let holder = try allocate(at: position)
			try emitExpression(chain.operands[0], into: holder, &runtime)
			// The value is read once the right side has run: what the
			// right side assigned to the topic is what it is asked about.
			matched = holder
		} else {
			noteChainOperand(chain, 0)
			try emitValue(chain.operands[0], into: left, &runtime)
		}
		for (index, reference) in chain.operators.enumerated() {
			if reference.canonicalSymbol == "~~" || reference.canonicalSymbol == "!~~" {
				// The right side is computed with the left one as the topic,
				// and then asked whether it accepts it. A regex written
				// with `m` is here the regex, not its match against the
				// topic: the smartmatch does the matching.
				let pattern = CodeGenerator.patternOperand(chain.operands[index + 1])
				let topic = index == 0 ? (matched ?? left) : left
				try emitSmartmatchOperand(pattern, topic: topic, into: right, &runtime)
				if index == 0, let matched {
					builder.emit(.decont, left, matched)
				}
				// A subset is no type a value has: a match against one is
				// the check of its base type and of its condition.
				if !(try emitSubsetSmartmatch(pattern, left, negated: reference.canonicalSymbol == "!~~", at: reference.range.lowerBound, into: target, &runtime)) {
					// Code written in place is handed the variable; every
					// other right side is asked about the value.
					let asked = CodeGenerator.isCodeWrittenInPlace(pattern) ? topic : left
					try emitSmartmatch(negated: reference.canonicalSymbol == "!~~", asked, right, at: reference.range.lowerBound, into: target, &runtime)
					if reference.canonicalSymbol == "~~" {
						try emitSmartmatchValue(of: pattern, right, at: reference.range.lowerBound, into: target, &runtime)
						if case .match = chain.operands[index + 1].kind {
							// A match written with `m` that fails gives
							// `False`, where a regex gives `Nil`.
							let matchedIt = builder.newLabel()
							builder.emitJump(.jumpIfDefined, target, to: matchedIt)
							builder.emitLoadBool(target, false)
							builder.bind(matchedIt)
						}
					}
				}
			} else if reference.canonicalSymbol == "=:=" {
				try emitExpression(chain.operands[index + 1], into: right, &runtime)
				// The misuse is one that can be read off the program: both
				// operands written as values. What a call or a variable
				// gives is compared by identity.
				let misused = CodeGenerator.isWrittenValue(chain.operands[index]) && CodeGenerator.isWrittenValue(chain.operands[index + 1])
				try emitComparison(reference, left, right, into: target, knowsMisuse: misused, runtime)
			} else {
				noteChainOperand(chain, index + 1)
				try emitValue(chain.operands[index + 1], into: right, &runtime)
				try emitComparison(reference, left, right, into: target, runtime)
			}
			if index + 1 < chain.operators.count {
				builder.emitJump(.jumpIfFalse, target, to: end)
				// The right operand of this comparison is the left one of
				// the next; its register is kept, the other is reused.
				swap(&left, &right)
				if reference.canonicalSymbol == "=:=" && chain.operators[index + 1].canonicalSymbol != "=:=" {
					// The next comparison is one of values.
					builder.emit(.decont, left, left)
				}
			}
		}
		builder.bind(end)
		release(to: mark)
	}

	// One comparison of two values already in registers.
	// An operand of `=:=` that is a value where it is written: a literal
	// or the name of a type. Two of them have no container to be the same.
	static func isWrittenValue(_ operand: Expr) -> Bool {
		switch operand.kind {
		case .integer, .decimal, .floating, .string, .typeName:
			return true
		default:
			return false
		}
	}

	mutating func emitComparison(
		_ reference: OperatorReference,
		_ left: Register,
		_ right: Register,
		into target: Register,
		knowsMisuse: Bool = false,
		_ runtime: borrowing Runtime
	) throws {
		let position = reference.range.lowerBound
		setLine(position)
		if reference.isDeclaredInProgram, let code = operatorCode(of: reference, declaredOnly: true, runtime) {
			try emitOperatorCode(code, registers: [left, right], at: position, into: target)
			return
		}
		if let row = OperatorLowering.comparisons[reference.canonicalSymbol] {
			builder.emit(row.value, target, left, right)
			return
		}
		// `=:=` written between its operands is more than its routine: it
		// knows a misuse the routine, which is handed values, cannot see.
		guard let native = knowsMisuse ? runtime.intrinsics.sameContainer : routine(of: reference, runtime) else {
			guard let code = operatorCode(of: reference, declaredOnly: false, runtime) else {
				throw unknownOperator(reference)
			}
			try emitOperatorCode(code, registers: [left, right], at: position, into: target)
			return
		}
		// The call overwrites the first register of its window, and the
		// operands are still needed, so they are copied.
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, left)
		builder.emit(.move, window.advanced(by: 1), right)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// An interpolating string: its parts concatenated from left to right.
	mutating func emitInterpolation(_ segments: [StringSegment], at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		var started = false
		if let first = segments.first, case .literal = first {
			// The first part is text and starts the result.
		} else {
			// Concatenation is what turns an interpolated value into a
			// string, so a string that starts with one starts from "".
			let empty = builder.constant(string: "")
			builder.emit(.loadConst, target, empty)
			started = true
		}
		let mark = nextRegister
		let piece = try allocate(at: position)
		for segment in segments {
			switch segment {
			case .literal(let text):
				let pooled = builder.constant(string: text)
				if started {
					builder.emit(.loadConst, piece, pooled)
					builder.emit(.concat, target, target, piece)
				} else {
					builder.emit(.loadConst, target, pooled)
					started = true
				}
			case .expression(let inner):
				selfItemIsReadNext = true
				try emitValue(inner, into: piece, &runtime)
				setLine(position)
				builder.emit(.concat, target, target, piece)
			case .block(let block):
				// The block runs here, in this frame; an empty one adds
				// nothing.
				if block.statements.isEmpty {
					continue
				}
				// The value of the block is read: by the string. What the
				// statement around says about its own blocks (the body
				// of a loop, a statement nobody reads) is not meant for
				// a block inside one of its expressions; taken for
				// unread, the value would be looked at before the string
				// gets it, and a sequence in it would be run and spent.
				let outerBlockIsUnread = blockValueIsUnread
				blockValueIsUnread = false
				defer { blockValueIsUnread = outerBlockIsUnread }
				try emitBlock(block, into: piece, &runtime)
				setLine(position)
				builder.emit(.concat, target, target, piece)
			}
		}
		release(to: mark)
	}
}
