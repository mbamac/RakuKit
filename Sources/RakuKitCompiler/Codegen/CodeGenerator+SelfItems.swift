// The code generator: `$.name`.
//
// The tree has a call of the method `name` on `self` for it, whose invocant has
// no width because nobody wrote it. What the program sees is that call taken
// as one item (`ControlOpcode.selfItem`), or, where it is assigned to,
// something that says itself whether it can be (`selfTargetRoutineName`). In
// `@.name` and `%.name` the same call stands inside a contextualizer, and
// `&.name` is the call and nothing else.
//
// Making the item costs an instruction each time, and only a value that can
// be walked ever becomes another one by it. So it is left out where whoever
// takes the value cannot tell a list from the same list as one item: an
// operand of arithmetic, of a comparison of numbers or strings and of a
// string, a condition, an invocant, the value of a plain `$` variable. A
// routine that ends in `$.name`, or returns it, makes the item with the
// instruction it ends with anyway.
//
// An argument of a call is never such a place, whatever the generator knows
// of the routine called: code may be put in front of any routine while the
// program runs, and it is handed the arguments of the call as they are.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// Tells whether an expression is written `$.name`.
	func isSelfItem(_ expression: Expr) -> Bool {
		guard case .methodCall(let call) = expression.kind, case .selfReference = call.invocant.kind, call.invocant.range.count == 0 else {
			return false
		}
		let start = expression.range.lowerBound
		return start >= 0 && start + 1 < source.scalars.count && source.scalars[start] == "$" && source.scalars[start + 1] == "."
	}

	// A method call, with `$.name` made an item.
	@inline(never)
	mutating func emitMethodCallOrItem(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		try emitMethodCallExpression(expression, into: target, &runtime)
		guard isSelfItem(expression), expression.range.lowerBound != routineResultStart else {
			return
		}
		builder.emitSelfItem(target, of: target)
	}

	// What `.VAR` is asked of. `$.name` is a container whatever the method
	// gave: its own, or a read-only one around a value, also around one
	// that an assignment would be handed on to.
	@inline(never)
	mutating func emitVariableSubject(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		guard isSelfItem(expression) else {
			try emitAssignmentTarget(expression, into: target, &runtime)
			return
		}
		try emitBareSelfCall(expression, into: target, &runtime)
		// First the values that can be walked, which the function below
		// leaves alone; then every other value.
		builder.emitSelfItem(target, of: target)
		try emitSelfNative(Runtime.selfTargetRoutineName, target, at: expression.range.lowerBound, &runtime)
	}

	// `$.name` for its value: without a container, unless it can be walked.
	// For a user that cannot tell an item from what it holds, the call is
	// all there is (`selfItemIsReadNext`).
	@inline(never)
	mutating func emitSelfItemValue(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let isOnlyRead = selfItemIsReadNext
		selfItemIsReadNext = false
		try emitBareSelfCall(expression, into: target, &runtime)
		if isOnlyRead {
			return
		}
		builder.emit(.decont, target, target)
		builder.emit(.item, target, target, immediate: ItemMode.always)
	}

	// The target of an assignment, as it is.
	@inline(never)
	mutating func emitAssignmentTarget(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		guard isSelfItem(expression) else {
			try emitExpression(expression, into: target, &runtime)
			if case .attributeVariable(let variable) = expression.kind, variable.sigil == .scalar, let type = currentClass,
				runtime.bindsAttribute(named: variable.name, sigil: .scalar, in: type)
			{
				// The constructor bound the attribute, maybe to a value:
				// the error for assigning to one is that of a bound name,
				// not that of a value some expression gave.
				try emitSelfNative(Runtime.boundAttributeTargetRoutineName, target, at: expression.range.lowerBound, &runtime)
			}
			return
		}
		try emitBareSelfCall(expression, into: target, &runtime)
		try emitSelfNative(Runtime.selfTargetRoutineName, target, at: expression.range.lowerBound, &runtime)
	}

	// What `temp` and `let` are given: `$.name` as the method gives it, so
	// that a value without a container is refused as one.
	@inline(never)
	mutating func emitLocalizedTarget(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		guard isSelfItem(expression) else {
			try emitExpression(expression, into: target, &runtime)
			return
		}
		try emitBareSelfCall(expression, into: target, &runtime)
	}

	// The call `$.name` stands for alone, with what `emitExpression` does
	// around every expression.
	@inline(never)
	mutating func emitBareSelfCall(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		setLine(expression.range.lowerBound)
		let mayThrowFailure = tryDepth > 0 || environment.usesFatal
		if mayThrowFailure {
			noteFatalExemption(expression)
		}
		try emitMethodCallExpression(expression, into: target, &runtime)
		if mayThrowFailure {
			try emitFatalCheck(expression, target, &runtime)
		}
	}

	private mutating func emitSelfNative(_ name: String, _ target: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(name) else {
			return
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, target)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Operands

	// The operators without an instruction whose routine takes a number or
	// a string out of each operand, whatever container it is in.
	static let numberAndStringInfixes: Set<String> = ["/", "**", "div", "mod", "%%", "gcd", "lcm", "x"]
	static let numberAndStringPrefixes: Set<String> = ["+", "~"]

	// The comparisons that do.
	static let numberAndStringComparisons: Set<String> = [
		"==", "!=", "<", "<=", ">", ">=", "eq", "ne", "lt", "le", "gt", "ge",
	]

	// Calls the routine of one of the operators above, when `$.name` is
	// among its operands: that one goes without being made an item. False,
	// with nothing emitted, for any other operator and other operands.
	@inline(never)
	mutating func emitOperatorOnSelfItem(
		_ reference: OperatorReference, _ native: NativeID, _ operands: [Expr], into target: Register, _ runtime: inout Runtime
	) throws -> Bool {
		guard operands.contains(where: { isSelfItem($0) }) else {
			return false
		}
		switch reference.category {
		case .infix:
			guard CodeGenerator.numberAndStringInfixes.contains(reference.canonicalSymbol) else {
				return false
			}
		case .prefix:
			guard CodeGenerator.numberAndStringPrefixes.contains(reference.canonicalSymbol) else {
				return false
			}
		default:
			return false
		}
		let position = reference.range.lowerBound
		let mark = nextRegister
		let window = try allocate(operands.count, at: position)
		for (index, operand) in operands.enumerated() {
			if isSelfItem(operand) {
				try emitBareSelfCall(operand, into: window.advanced(by: index), &runtime)
			} else {
				try emitExpression(operand, into: window.advanced(by: index), &runtime)
			}
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: operands.count)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// Says of the operand `index` of a chain, which `emitValue` compiles
	// next, whether every comparison it takes part in only reads a number
	// or a string out of it.
	@inline(never)
	mutating func noteChainOperand(_ chain: Chain, _ index: Int) {
		guard isSelfItem(chain.operands[index]) else {
			return
		}
		var isOnlyRead = true
		for place in [index - 1, index] where place >= 0 && place < chain.operators.count {
			let reference = chain.operators[place]
			if reference.isDeclaredInProgram || !CodeGenerator.numberAndStringComparisons.contains(reference.canonicalSymbol) {
				isOnlyRead = false
			}
		}
		selfItemIsReadNext = isOnlyRead
	}

	// Tells whether the target of an assignment is a variable written with
	// `$` that is a container of its own whatever the program does. Any
	// other target may turn out to be an array, which takes an item for one
	// element and a list for its elements: a parameter that keeps its
	// argument, a variable that is bound somewhere, one of the program
	// around a text compiled while it runs.
	@inline(never)
	func isPlainScalarTarget(_ target: Expr) -> Bool {
		guard case .variable(let variable) = target.kind, variable.sigil == .scalar, variable.twigil == nil, !variable.isQualified,
			!isEvaluatedText, compileTimeScope == nil
		else {
			return false
		}
		let name = variable.text
		if name == "$_" || name == "$/" || name == "$!" || boundNames.contains(name) {
			return false
		}
		return environment.role(of: name, from: lexicalScope) == .variable
	}

	// MARK: Results

	// Where the `$.name` stands that a list of statements ends in, when
	// nothing else can be the value of the list; -1 otherwise.
	@inline(never)
	func endingSelfItem(of statements: [Statement]) -> Int {
		guard let last = statements.last, case .expression(let expression) = last.kind, isSelfItem(expression),
			!TreeSurvey.hasWhen(statements), TreeSurvey.handlers(in: statements).isEmpty,
			!scopesAreLeft || TreeSurvey.leavingNeeds(of: statements).isEmpty
		else {
			return -1
		}
		return expression.range.lowerBound
	}

	// Tells whether the one argument of a `return` is `$.name` that the
	// return itself can make an item: the routine gives back a value, not a
	// container, and no type comes in between.
	@inline(never)
	func returnsSelfItem(_ argument: Expr) -> Bool {
		guard isSelfItem(argument), !(rawReturns.last ?? false) else {
			return false
		}
		if let written = returnTypes.last, written != nil {
			return false
		}
		return true
	}

	// MARK: Stores

	// The native function that stores into a name which may stand for a
	// value: a name written with `$` refuses an array or a hash it was
	// bound to, where a name without a sigil hands the assignment on.
	@inline(never)
	func storeRoutine(forName expression: Expr, _ runtime: borrowing Runtime) -> NativeID {
		guard case .variable(let variable) = expression.kind, variable.sigil == .scalar, variable.twigil == nil, variable.text != "$_",
			let native = runtime.findRoutine(Runtime.assignScalarNameRoutineName)
		else {
			return runtime.intrinsics.assignVariable
		}
		return native
	}
}
