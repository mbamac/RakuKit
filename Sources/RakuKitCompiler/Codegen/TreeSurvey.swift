// Looking ahead in the syntax tree.
//
// The generator emits code in one pass, but a few things have to be known at
// the entry of a scope or of a function, before the code that needs them is
// reached: which routines the scope declares (they exist from the entry on,
// so that a call can stand in front of the declaration), which blocks run at
// the end of the program, and whether the function catches or rethrows
// exceptions.

import RakuKitSyntax

enum TreeSurvey {
	/// How far a survey goes.
	enum Reach {
		/// One lexical scope: no block is entered, because every block is a
		/// scope of its own.
		case scope
		/// Everything that runs in the frame of the surveyed statements:
		/// blocks that run where they stand are entered; routines, blocks
		/// used as values and blocks that run at the end of the program,
		/// which get frames of their own, are not.
		case frame
	}

	// MARK: Questions

	/// The named routines a scope declares, in source order.
	static func routines(in statements: [Statement]) -> [RoutineDeclaration] {
		var found: [RoutineDeclaration] = []
		visit(statements, reach: .scope) { expression in
			if case .routine(let declaration) = expression.kind, declaration.name != nil {
				found.append(declaration)
			}
		}
		return found
	}

	/// The `END` blocks written directly in a scope, in source order.
	static func endPhasers(in statements: [Statement]) -> [StatementPrefix] {
		var found: [StatementPrefix] = []
		visit(statements, reach: .scope) { expression in
			if case .statementPrefix(let prefix) = expression.kind, prefix.keyword == .end {
				found.append(prefix)
			}
		}
		return found
	}

	/// Tells whether the frame of the statements needs the variable `$!`:
	/// whether it holds a `try`, which stores into it, or a `die` without
	/// arguments, which reads it.
	static func touchesErrorVariable(_ statements: [Statement]) -> Bool {
		var touches = false
		visit(statements, reach: .frame) { expression in
			switch expression.kind {
			case .statementPrefix(let prefix):
				if prefix.keyword == .try {
					touches = true
				}
			case .call(let call):
				if call.name.text == "die" && call.arguments.arguments.isEmpty {
					touches = true
				}
			default:
				break
			}
		}
		return touches
	}

	// MARK: The walk

	/// Calls `body` for every expression of the statements within reach,
	/// each before the expressions it contains.
	static func visit(_ statements: [Statement], reach: Reach, _ body: (Expr) -> Void) {
		for statement in statements {
			visit(statement, reach: reach, body)
		}
	}

	static func visit(_ statement: Statement, reach: Reach, _ body: (Expr) -> Void) {
		switch statement.kind {
		case .expression(let expression):
			visit(expression, reach: reach, body)
		case .block(let block):
			if reach == .frame {
				visit(block.statements, reach: reach, body)
			}
		case .conditional(let conditional):
			for branch in conditional.branches {
				// A condition belongs to the scope around the statement.
				visit(branch.condition, reach: reach, body)
				if reach == .frame {
					visit(branch.body.statements, reach: reach, body)
				}
			}
			if reach == .frame, let elseBlock = conditional.elseBlock {
				visit(elseBlock.statements, reach: reach, body)
			}
		}
	}

	static func visit(_ arguments: ArgumentList, reach: Reach, _ body: (Expr) -> Void) {
		for argument in arguments.arguments {
			switch argument {
			case .positional(let expression):
				visit(expression, reach: reach, body)
			}
		}
	}

	static func visit(_ expression: Expr, reach: Reach, _ body: (Expr) -> Void) {
		body(expression)
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .variable, .typeName, .termName, .term, .wordList:
			break
		case .interpolated(let segments):
			for segment in segments {
				if case .expression(let inner) = segment {
					visit(inner, reach: reach, body)
				}
			}
		case .parentheses(let statements), .arrayComposer(let statements):
			// Parentheses and brackets open no scope.
			visit(statements, reach: reach, body)
		case .prefix(_, let operand), .postfix(_, let operand):
			visit(operand, reach: reach, body)
		case .infix(_, let left, let right):
			visit(left, reach: reach, body)
			visit(right, reach: reach, body)
		case .listInfix(_, let operands):
			for operand in operands {
				visit(operand, reach: reach, body)
			}
		case .chain(let chain):
			for operand in chain.operands {
				visit(operand, reach: reach, body)
			}
		case .ternary(let ternary):
			visit(ternary.condition, reach: reach, body)
			visit(ternary.whenTrue, reach: reach, body)
			visit(ternary.whenFalse, reach: reach, body)
		case .assignment(let assignment):
			visit(assignment.target, reach: reach, body)
			visit(assignment.value, reach: reach, body)
		case .compoundAssignment(let compound):
			visit(compound.target, reach: reach, body)
			visit(compound.value, reach: reach, body)
		case .call(let call):
			visit(call.arguments, reach: reach, body)
		case .methodCall(let call):
			visit(call.invocant, reach: reach, body)
			visit(call.arguments, reach: reach, body)
		case .declaration(let declaration):
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let initial):
					visit(initial, reach: reach, body)
				}
			}
		case .subscripted(let subscripted):
			visit(subscripted.base, reach: reach, body)
			if let index = subscripted.index {
				visit(index, reach: reach, body)
			}
		case .invocation(let invocation):
			visit(invocation.callee, reach: reach, body)
			visit(invocation.arguments, reach: reach, body)
		case .statementPrefix(let prefix):
			// What `END` governs runs in a frame of its own. What `try`
			// governs runs where it stands: a statement in the scope
			// around it, a block in a scope of its own.
			guard prefix.keyword == .try else {
				break
			}
			switch prefix.body {
			case .statement(let statement):
				visit(statement, reach: reach, body)
			case .block(let block):
				if reach == .frame {
					visit(block.statements, reach: reach, body)
				}
			}
		case .block, .routine, .regex:
			// Frames of their own.
			break
		}
	}
}
