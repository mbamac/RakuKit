// Looking ahead in the syntax tree.
//
// The generator emits code in one pass, but a few things have to be known at
// the entry of a scope or of a function, before the code that needs them is
// reached: which routines the scope declares (they exist from the entry on,
// so that a call can stand in front of the declaration), which blocks run at
// the end of the program, whether the function catches or rethrows
// exceptions, and which variables the program binds.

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
		/// Everything a `return` in the surveyed statements would return
		/// from the same routine as they do: blocks used as values and
		/// blocks that run at the end of the program are entered, nested
		/// routines are not.
		case routine
		/// Everything, the bodies of nested routines and blocks included.
		case unit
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

	/// The types the variables of a scope are declared with, by the name
	/// of the variable with its sigil. The type of a declaration is written
	/// in the tree only, and the storage of a variable is made when its
	/// scope is entered, before the declaration is reached.
	static func declaredTypes(in statements: [Statement]) -> [String: TypeConstraint] {
		var found: [String: TypeConstraint] = [:]
		visit(statements, reach: .scope) { expression in
			if case .declaration(let declaration) = expression.kind, let type = declaration.type {
				found[declaration.variable.text] = type
			}
		}
		return found
	}

	/// Tells whether a `return` stands in a block nested in the routine
	/// whose body the statements are: a block used as a value, which runs
	/// in a frame of its own. Such a `return` has to find the frame of the
	/// routine, which then keeps a token for it.
	static func returnsFromNestedBlock(_ statements: [Statement]) -> Bool {
		func count(_ reach: Reach) -> Int {
			var found = 0
			visit(statements, reach: reach) { expression in
				if case .call(let call) = expression.kind, call.name.text == "return" {
					found += 1
				}
			}
			return found
		}
		// What the frame of the routine does not account for is nested.
		return count(.routine) > count(.frame)
	}

	/// The names, with sigil, of the variables the statements bind with
	/// `:=` anywhere, in whatever scope or nested function. A variable that
	/// is bound has to be reachable by everything that captured it before
	/// the binding, so its storage is made differently from the start.
	static func boundVariables(in statements: [Statement]) -> Set<String> {
		var names: Set<String> = []
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .binding(let binding):
				if case .variable(let variable) = binding.target.kind {
					names.insert(variable.text)
				}
			case .declaration(let declaration):
				if case .bind(_)? = declaration.initializer {
					names.insert(declaration.variable.text)
				}
			default:
				break
			}
		}
		return names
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
			if reach != .scope {
				visit(block.statements, reach: reach, body)
			}
		case .conditional(let conditional):
			for branch in conditional.branches {
				// A condition belongs to the scope around the statement.
				visit(branch.condition, reach: reach, body)
				if reach != .scope {
					visit(branch.body.statements, reach: reach, body)
				}
			}
			if reach != .scope, let elseBlock = conditional.elseBlock {
				visit(elseBlock.statements, reach: reach, body)
			}
		case .whileLoop(let loop):
			visit(loop.condition, reach: reach, body)
			if reach != .scope {
				visit(loop.body.statements, reach: reach, body)
			}
		case .forLoop(let loop):
			visit(loop.source, reach: reach, body)
			if reach != .scope {
				// The default values of the block's parameters run in the
				// frame of the loop.
				if let signature = loop.signature {
					visit(signature, reach: reach, body)
				}
				visit(loop.body.statements, reach: reach, body)
			}
		case .modified(let modified):
			// A modifier opens no scope: the statement and the expressions
			// of its modifiers belong to the scope around them.
			visit(modified.body, reach: reach, body)
			if let condition = modified.condition {
				visit(condition.expression, reach: reach, body)
			}
			if let loop = modified.loop {
				visit(loop.expression, reach: reach, body)
			}
		case .use:
			break
		}
	}

	// The default values of the parameters of a signature.
	static func visit(_ signature: Signature, reach: Reach, _ body: (Expr) -> Void) {
		for parameter in signature.parameters {
			if let value = parameter.defaultValue {
				visit(value, reach: reach, body)
			}
		}
	}

	static func visit(_ arguments: ArgumentList, reach: Reach, _ body: (Expr) -> Void) {
		for argument in arguments.arguments {
			switch argument {
			case .positional(let expression), .flattened(let expression):
				visit(expression, reach: reach, body)
			case .named(let named):
				visit(named.value, reach: reach, body)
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
				switch segment {
				case .literal:
					break
				case .expression(let inner):
					visit(inner, reach: reach, body)
				case .block(let block):
					// Runs where the string stands, in a scope of its own.
					if reach != .scope {
						visit(block.statements, reach: reach, body)
					}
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
				case .assign(let initial), .bind(let initial):
					visit(initial, reach: reach, body)
				}
			}
		case .binding(let binding):
			visit(binding.target, reach: reach, body)
			visit(binding.value, reach: reach, body)
		case .pair(let pair):
			visit(pair.value, reach: reach, body)
		case .hashComposer(let composer):
			// The braces of a hash declare nothing: what stands between
			// them belongs to the scope around.
			if let content = composer.content {
				visit(content, reach: reach, body)
			}
		case .subscripted(let subscripted):
			visit(subscripted.base, reach: reach, body)
			if let index = subscripted.index {
				visit(index, reach: reach, body)
			}
			for adverb in subscripted.adverbs {
				visit(adverb.value, reach: reach, body)
			}
		case .invocation(let invocation):
			visit(invocation.callee, reach: reach, body)
			visit(invocation.arguments, reach: reach, body)
		case .statementPrefix(let prefix):
			// What `END` governs runs in a frame of its own. What `try`
			// governs runs where it stands: a statement in the scope
			// around it, a block in a scope of its own.
			guard prefix.keyword == .try || reach == .unit || reach == .routine else {
				break
			}
			switch prefix.body {
			case .statement(let statement):
				visit(statement, reach: reach, body)
			case .block(let block):
				if reach != .scope {
					visit(block.statements, reach: reach, body)
				}
			}
		case .block(let block):
			// A frame of its own.
			if reach == .unit || reach == .routine {
				visit(block.statements, reach: reach, body)
			}
		case .routine(let declaration):
			if reach == .unit {
				if let signature = declaration.signature {
					visit(signature, reach: reach, body)
				}
				visit(declaration.body.statements, reach: reach, body)
			}
		case .arrowBlock(let block):
			// A frame of its own.
			if reach == .unit || reach == .routine {
				visit(block.signature, reach: reach, body)
				visit(block.body.statements, reach: reach, body)
			}
		case .indirectMethodCall(let call):
			visit(call.name, reach: reach, body)
			visit(call.invocant, reach: reach, body)
			visit(call.arguments, reach: reach, body)
		case .package(let package):
			// The block of a package runs where it stands, in a scope of its own.
			if reach != .scope {
				visit(package.body.statements, reach: reach, body)
			}
		case .regex, .protoDispatch:
			break
		}
	}
}
