// The code generator: expressions.
//
// Every expression is compiled into a register chosen by its user. That
// register is never one a variable lives in and never one the expression's
// own operands can read, so an operator may compute its left operand
// straight into it.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	mutating func setLine(_ position: Int) {
		builder.currentLine = source.line(at: position)
	}

	// MARK: Values and containers

	// True when the expression can leave a reference to a container in its
	// register: a variable, or something that hands one of its operands on.
	func mayYieldContainer(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .variable, .declaration, .assignment, .parentheses, .ternary, .listInfix:
			return true
		case .infix(let reference, _, _):
			let row = OperatorLowering.infix[reference.canonicalSymbol]
			return row == .and || row == .or
		default:
			return false
		}
	}

	// Compiles an expression for its value: a container it may yield is
	// read, so that instructions find their operands in the form their
	// inline paths handle.
	mutating func emitValue(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		try emitExpression(expression, into: target, &runtime)
		if mayYieldContainer(expression) {
			builder.emit(.decont, target, target)
		}
	}

	// MARK: Expressions

	// Compiles an expression as it is: a variable yields its container.
	mutating func emitExpression(_ expression: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = expression.range.lowerBound
		setLine(position)
		switch expression.kind {
		case .integer(let literal):
			guard let value = literal.value else {
				throw notYetImplemented("Integer literals that do not fit in 64 bits", at: position)
			}
			builder.emitLoadInt(target, Int64(value))

		case .decimal:
			throw notYetImplemented("Rational number literals", at: position)

		case .floating(let literal):
			let pooled = builder.constant(num: literal.value)
			builder.emit(.loadConst, target, pooled)

		case .string(let text):
			let pooled = builder.constant(string: text)
			builder.emit(.loadConst, target, pooled)

		case .interpolated(let segments):
			try emitInterpolation(segments, at: position, into: target, &runtime)

		case .variable(let variable):
			let home = try register(of: variable)
			builder.emit(.move, target, home)

		case .typeName(let name):
			guard let type = environment.typeID(named: name.text) else {
				throw notYetImplemented("The type '\(name.text)'", at: position)
			}
			let pooled = builder.constant(typeObject: type)
			builder.emit(.loadConst, target, pooled)

		case .termName(let name):
			switch name.text {
			case "True":
				builder.emitLoadBool(target, true)
			case "False":
				builder.emitLoadBool(target, false)
			default:
				throw notYetImplemented("The term '\(name.text)'", at: position)
			}

		case .term(let symbol):
			throw notYetImplemented("The term '\(symbol)'", at: position)

		case .parentheses(let statements):
			guard !statements.isEmpty else {
				throw notYetImplemented("The empty list ()", at: position)
			}
			try emitStatements(statements, into: target, &runtime)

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

		case .assignment(let assignment):
			guard assignment.kind == .item else {
				throw notYetImplemented("List assignment", at: assignment.operatorRange.lowerBound)
			}
			// The target register holds the container while the value is
			// computed, and afterwards is the result: an assignment yields
			// the variable it assigned to.
			try emitExpression(assignment.target, into: target, &runtime)
			let mark = nextRegister
			let value = try allocate(at: position)
			try emitValue(assignment.value, into: value, &runtime)
			setLine(assignment.operatorRange.lowerBound)
			builder.emit(.assign, target, value)
			release(to: mark)

		case .call(let call):
			guard let native = runtime.findRoutine(call.name.text) else {
				throw undeclaredRoutine(call.name.text, at: call.nameRange.lowerBound)
			}
			try emitRoutineCall(native, positionalArguments(call.arguments), at: position, into: target, &runtime)

		case .methodCall(let call):
			let arguments = positionalArguments(call.arguments)
			let mark = nextRegister
			// The invocant, then the arguments, in one window.
			let window = try allocate(arguments.count + 1, at: position)
			try emitExpression(call.invocant, into: window, &runtime)
			for (index, argument) in arguments.enumerated() {
				try emitExpression(argument, into: window.advanced(by: index + 1), &runtime)
			}
			setLine(call.nameRange.lowerBound)
			let symbol = runtime.symbols.intern(call.name)
			let name = builder.constant(symbol: symbol)
			builder.emitCallMethod(name, window, argumentCount: arguments.count + 1)
			builder.emit(.move, target, window)
			release(to: mark)

		case .declaration(let declaration):
			// The container was made when the scope was entered; the
			// declaration only names it and runs the initializer.
			let variable = try register(of: declaration.variable)
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let initial):
					let mark = nextRegister
					let value = try allocate(at: position)
					try emitValue(initial, into: value, &runtime)
					setLine(position)
					builder.emit(.assign, variable, value)
					release(to: mark)
				}
			}
			builder.emit(.move, target, variable)
		}
	}

	func positionalArguments(_ list: ArgumentList) -> [Expr] {
		var expressions: [Expr] = []
		for argument in list.arguments {
			switch argument {
			case .positional(let expression):
				expressions.append(expression)
			}
		}
		return expressions
	}

	func undeclaredRoutine(_ name: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Undeclared::Symbols",
				fields: [SyntaxError.Field("routine", .string(name))],
				message: "Undeclared routine:\n    \(name) used at line \(source.line(at: position))"
			),
			at: position,
			in: source
		)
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

	func unknownOperator(_ reference: OperatorReference) -> SyntaxError {
		notYetImplemented("The operator \(reference.routineName)", at: reference.range.lowerBound)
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
		if let row = rows[reference.canonicalSymbol] {
			switch row {
			case .instruction(let opcode):
				try emitValue(operand, into: target, &runtime)
				setLine(position)
				builder.emit(opcode, target, target)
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
			throw unknownOperator(reference)
		}
		try emitRoutineCall(native, [operand], at: position, into: target, &runtime)
	}

	mutating func emitInfix(_ reference: OperatorReference, _ left: Expr, _ right: Expr, into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		if let row = OperatorLowering.infix[reference.canonicalSymbol] {
			switch row {
			case .instruction(let opcode):
				try emitValue(left, into: target, &runtime)
				let mark = nextRegister
				let operand = try allocate(at: position)
				try emitValue(right, into: operand, &runtime)
				setLine(position)
				builder.emit(opcode, target, target, operand)
				release(to: mark)
			case .and, .or:
				// The result is the operand itself, not its truth, so the
				// left operand stays in the target unless the right one
				// replaces it.
				let end = builder.newLabel()
				try emitExpression(left, into: target, &runtime)
				builder.emitJump(row == .and ? .jumpIfFalse : .jumpIfTrue, target, to: end)
				try emitExpression(right, into: target, &runtime)
				builder.bind(end)
			}
			return
		}
		guard let native = routine(of: reference, runtime) else {
			throw unknownOperator(reference)
		}
		try emitRoutineCall(native, [left, right], at: position, into: target, &runtime)
	}

	mutating func emitListInfix(_ reference: OperatorReference, _ operands: [Expr], into target: Register, _ runtime: inout Runtime) throws {
		let position = reference.range.lowerBound
		if let row = OperatorLowering.listInfix[reference.canonicalSymbol] {
			switch row {
			case .exclusiveOr:
				try emitExclusiveOr(operands, at: position, into: target, &runtime)
			}
			return
		}
		if reference.canonicalSymbol == "," {
			throw notYetImplemented("Lists", at: position)
		}
		guard let native = routine(of: reference, runtime) else {
			throw unknownOperator(reference)
		}
		try emitRoutineCall(native, operands, at: position, into: target, &runtime)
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
	mutating func emitChain(_ chain: Chain, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard chain.operands.count == chain.operators.count + 1, !chain.operators.isEmpty else {
			throw internalError("A malformed comparison chain", at: position)
		}
		let mark = nextRegister
		var left = try allocate(at: position)
		var right = try allocate(at: position)
		let end = builder.newLabel()
		try emitValue(chain.operands[0], into: left, &runtime)
		for (index, reference) in chain.operators.enumerated() {
			try emitValue(chain.operands[index + 1], into: right, &runtime)
			try emitComparison(reference, left, right, into: target, runtime)
			if index + 1 < chain.operators.count {
				builder.emitJump(.jumpIfFalse, target, to: end)
				// The right operand of this comparison is the left one of
				// the next; its register is kept, the other is reused.
				swap(&left, &right)
			}
		}
		builder.bind(end)
		release(to: mark)
	}

	// One comparison of two values already in registers.
	mutating func emitComparison(_ reference: OperatorReference, _ left: Register, _ right: Register, into target: Register, _ runtime: borrowing Runtime) throws {
		let position = reference.range.lowerBound
		setLine(position)
		if let row = OperatorLowering.comparisons[reference.canonicalSymbol] {
			builder.emit(row.value, target, left, right)
			return
		}
		guard let native = routine(of: reference, runtime) else {
			throw unknownOperator(reference)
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
				try emitValue(inner, into: piece, &runtime)
				setLine(position)
				builder.emit(.concat, target, target, piece)
			}
		}
		release(to: mark)
	}
}
