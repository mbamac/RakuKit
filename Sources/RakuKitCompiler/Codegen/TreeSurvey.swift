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

	/// The declarations of constants in a scope, in source order, each as
	/// the expression it is: its place in the source tells two constants
	/// without a name apart.
	static func constants(in statements: [Statement]) -> [Expr] {
		var found: [Expr] = []
		visit(statements, reach: .scope) { expression in
			if case .constantDeclaration = expression.kind {
				found.append(expression)
			}
		}
		return found
	}

	/// What leaving a scope has to do beyond ending it.
	struct LeavingNeeds {
		/// `temp` or `let` is applied to something in the scope.
		var localizes = false
		/// `let` is: how the scope ends matters.
		var usesLet = false
		/// Number of blocks variables of the scope are declared with to
		/// run when it is left (`will leave`).
		var leavePhasers = 0

		var isEmpty: Bool { !localizes && leavePhasers == 0 }
	}

	/// What the statements of one scope ask of leaving it.
	static func leavingNeeds(of statements: [Statement]) -> LeavingNeeds {
		var needs = LeavingNeeds()
		visit(statements, reach: .scope) { expression in
			switch expression.kind {
			case .localized(let localized):
				needs.localizes = true
				if localized.keyword == .let {
					needs.usesLet = true
				}
			case .declaration(let declaration):
				for phaser in declaration.traits.phasers where phaser.phase == .leave {
					needs.leavePhasers += 1
				}
			case .declarationList(let list):
				// A block written after a list runs once for every
				// variable of it that has a name.
				var named = 0
				for element in list.elements where element.variable != nil {
					named += 1
				}
				for phaser in list.traits.phasers where phaser.phase == .leave {
					needs.leavePhasers += named
				}
			default:
				break
			}
		}
		return needs
	}

	/// Tells whether any scope of the statements, however deep, asks
	/// anything of leaving it. A unit in which none does never looks at
	/// its scopes one by one.
	static func leavesScopes(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .localized:
				found = true
			case .declaration(let declaration):
				if !declaration.traits.phasers.isEmpty {
					found = true
				}
			case .declarationList(let list):
				if !list.traits.phasers.isEmpty {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	/// Tells whether a variable is declared with `state` anywhere in the
	/// statements, however deep.
	static func declaresState(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .declaration(let declaration):
				if declaration.scope == .state {
					found = true
				}
			case .declarationList(let list):
				if list.scope == .state {
					found = true
				}
			case .anonymousVariable(let declaration):
				if declaration.scope == .state {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	/// A variable declared with `state` in a block.
	struct StateSite {
		/// The scope of the block the declaration stands in.
		var scope: ScopeID
		/// The name with its sigil; for a variable without a name, the
		/// sigil alone.
		var name: String
		/// The sigil.
		var sigil: Sigil
		/// The type the variable is declared with, if any.
		var type: TypeConstraint?
		/// Where the declaration stands, for a variable without a name:
		/// what tells two of them apart. Nil for a variable with a name.
		var anonymousAt: Int?
		/// Where the expression of a declaration with an initializer
		/// stands: what runs once is told apart by it. Nil without one.
		var initializedAt: Int?
	}

	/// The blocks an expression holds itself, not those of the expressions
	/// it contains: a block used as a value, the body of a routine, what a
	/// statement prefix governs, a block in a string.
	static func blocksHeld(by expression: Expr) -> [Block] {
		switch expression.kind {
		case .block(let block):
			return [block]
		case .arrowBlock(let arrow):
			return [arrow.body]
		case .routine(let declaration):
			return [declaration.body]
		case .statementPrefix(let prefix):
			if case .block(let block) = prefix.body, prefix.keyword != .begin {
				return [block]
			}
			return []
		case .interpolated(let segments):
			var held: [Block] = []
			for segment in segments {
				if case .block(let block) = segment {
					held.append(block)
				}
			}
			return held
		default:
			return []
		}
	}

	/// The `state` variables of the blocks written directly in a scope:
	/// those of the blocks one level in, whatever kind of block each is,
	/// and of none further in. Such a variable lives as long as one entry
	/// of the scope around its block does.
	static func stateSites(inBlocksOf statements: [Statement]) -> [StateSite] {
		var blocks: [Block] = []
		// The conditions of the subsets declared in the scope. A condition
		// is code of its own that runs once for every value it is asked
		// about, and what it keeps has to outlast that: the condition and
		// the blocks written in it count as blocks of this scope.
		var conditions: [WhereClause] = []
		visit(
			statements, reach: .scope,
			{ expression in
				blocks.append(contentsOf: blocksHeld(by: expression))
				if case .subsetDeclaration(let declaration) = expression.kind, let constraint = declaration.constraint {
					conditions.append(constraint)
				}
			},
			each: { statement in
				switch statement.kind {
				case .block(let block):
					blocks.append(block)
				case .conditional(let conditional):
					for branch in conditional.branches {
						blocks.append(branch.body)
					}
					if let elseBlock = conditional.elseBlock {
						blocks.append(elseBlock)
					}
				case .whileLoop(let loop):
					blocks.append(loop.body)
				case .forLoop(let loop):
					blocks.append(loop.body)
				case .loop(let loop):
					blocks.append(loop.body)
				case .when(let when):
					blocks.append(when.body)
				case .given(let given):
					blocks.append(given.body)
				case .expression, .modified, .use, .handler, .unit:
					break
				}
			})
		for condition in conditions {
			let expression = condition.expression
			let statement = Statement(kind: .expression(expression), range: expression.range)
			blocks.append(Block(statements: [statement], scope: condition.scope, range: expression.range))
			visit(statement, reach: .scope) { inner in
				blocks.append(contentsOf: blocksHeld(by: inner))
			}
		}
		var found: [StateSite] = []
		for block in blocks {
			visit(block.statements, reach: .scope) { expression in
				let position = expression.range.lowerBound
				switch expression.kind {
				case .declaration(let declaration):
					guard declaration.scope == .state else {
						break
					}
					let needsGuard = declaration.initializer != nil || declaration.traits.defaultValue != nil
					found.append(StateSite(
						scope: block.scope, name: declaration.variable.text, sigil: declaration.variable.sigil,
						type: declaration.type, anonymousAt: nil, initializedAt: needsGuard ? position : nil))
				case .declarationList(let list):
					guard list.scope == .state else {
						break
					}
					var isFirst = true
					for element in list.elements {
						// One guard for the whole list, noted with its
						// first variable.
						let guarded = isFirst && list.initializer != nil ? position : nil
						if let variable = element.variable {
							found.append(StateSite(
								scope: block.scope, name: variable.text, sigil: element.sigil, type: element.type,
								anonymousAt: nil, initializedAt: guarded))
							isFirst = false
						}
					}
					if isFirst, list.initializer != nil {
						// No variable has a name: the guard still needs
						// its place.
						found.append(StateSite(
							scope: block.scope, name: "", sigil: .scalar, type: nil, anonymousAt: nil, initializedAt: position))
					}
				case .anonymousVariable(let declaration):
					guard declaration.scope == .state else {
						break
					}
					found.append(StateSite(
						scope: block.scope, name: declaration.sigil.rawValue, sigil: declaration.sigil, type: declaration.type,
						anonymousAt: position, initializedAt: declaration.initializer != nil ? position : nil))
				default:
					break
				}
			}
		}
		return found
	}

	/// The variables a scope declares for export, in source order.
	static func exportedVariables(in statements: [Statement]) -> [VariableDeclaration] {
		var found: [VariableDeclaration] = []
		visit(statements, reach: .scope) { expression in
			if case .declaration(let declaration) = expression.kind, declaration.export != nil {
				found.append(declaration)
			}
		}
		return found
	}

	/// The blocks of packages and classes written directly in a scope, in
	/// source order: blocks that run where they stand, and whose routines
	/// and methods exist from the entry of the scope around them.
	static func packageBlocks(in statements: [Statement]) -> [Expr] {
		var found: [Expr] = []
		visit(statements, reach: .scope) { expression in
			switch expression.kind {
			case .package, .classDeclaration, .roleDeclaration, .subsetDeclaration, .anonymousClass:
				found.append(expression)
			default:
				break
			}
		}
		return found
	}

	/// The classes declared anywhere in the statements, in source order,
	/// a class before the classes declared in its body.
	static func classes(in statements: [Statement]) -> [ClassDeclaration] {
		var found: [ClassDeclaration] = []
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .classDeclaration(let declaration), .anonymousClass(let declaration):
				found.append(declaration)
			default:
				break
			}
		}
		return found
	}

	/// The enumerations declared in the statements, in source order: with
	/// `everywhere`, in whatever scope or nested function; without it,
	/// directly in the scope of the statements.
	static func enums(in statements: [Statement], everywhere: Bool) -> [EnumDeclaration] {
		var found: [EnumDeclaration] = []
		visit(statements, reach: everywhere ? .unit : .scope) { expression in
			if case .enumDeclaration(let declaration) = expression.kind {
				found.append(declaration)
			}
		}
		return found
	}

	/// Tells whether `CALLER::` written several times in a row stands in
	/// the routine whose body the statements are, blocks nested in it
	/// included.
	static func usesCallerChain(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .routine) { expression in
			if case .callerChain = expression.kind {
				found = true
			}
		}
		return found
	}

	/// The roles declared anywhere in the statements, in source order.
	static func roles(in statements: [Statement]) -> [RoleDeclaration] {
		var found: [RoleDeclaration] = []
		visit(statements, reach: .unit) { expression in
			if case .roleDeclaration(let declaration) = expression.kind {
				found.append(declaration)
			}
		}
		return found
	}

	/// The subsets declared anywhere in the statements, in source order.
	static func subsets(in statements: [Statement]) -> [SubsetDeclaration] {
		var found: [SubsetDeclaration] = []
		visit(statements, reach: .unit) { expression in
			if case .subsetDeclaration(let declaration) = expression.kind {
				found.append(declaration)
			}
		}
		return found
	}

	/// The attributes declared directly in the body of a class, in source
	/// order.
	static func attributes(in statements: [Statement]) -> [AttributeDeclaration] {
		var found: [AttributeDeclaration] = []
		visit(statements, reach: .scope) { expression in
			if case .attributeDeclaration(let declaration) = expression.kind {
				found.append(declaration)
			}
		}
		return found
	}

	/// The methods declared directly in the body of a class, in source
	/// order, anonymous ones left out.
	static func methods(in statements: [Statement]) -> [MethodDeclaration] {
		var found: [MethodDeclaration] = []
		visit(statements, reach: .scope) { expression in
			if case .method(let declaration) = expression.kind, declaration.name != nil {
				found.append(declaration)
			}
		}
		return found
	}

	/// The regexes declared as methods directly in the body of a class or
	/// a role, in source order.
	static func regexMethods(in statements: [Statement]) -> [RegexMethodDeclaration] {
		var found: [RegexMethodDeclaration] = []
		visit(statements, reach: .scope) { expression in
			if case .regexMethod(let declaration) = expression.kind {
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

	/// The `INIT` constructs written directly in a scope, in source order.
	static func initPhasers(in statements: [Statement]) -> [StatementPrefix] {
		var found: [StatementPrefix] = []
		visit(statements, reach: .scope) { expression in
			if case .statementPrefix(let prefix) = expression.kind, prefix.keyword == .initial {
				found.append(prefix)
			}
		}
		return found
	}

	/// Tells whether an `INIT` construct stands anywhere in the statements,
	/// in whatever scope or nested function.
	static func hasInitPhaser(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			if case .statementPrefix(let prefix) = expression.kind, prefix.keyword == .initial {
				found = true
			}
		}
		return found
	}

	/// The `CATCH` and `CONTROL` blocks of a scope, in source order: the
	/// ones among its statements and the ones parentheses or brackets
	/// stand around, which open no scope.
	static func handlers(in statements: [Statement]) -> [HandlerBlock] {
		var found: [HandlerBlock] = []
		visit(statements, reach: .scope, { _ in }, each: { statement in
			if case .handler(let handler) = statement.kind {
				found.append(handler)
			}
		})
		return found
	}

	/// Tells whether a `CONTROL` block stands anywhere in the frame of the
	/// statements: in their scope or in a block that runs where it stands.
	/// A `return` in such a frame has to be shown to the block.
	static func hasControlHandler(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .frame, { _ in }, each: { statement in
			if case .handler(let handler) = statement.kind, handler.kind == .control {
				found = true
			}
		})
		return found
	}

	/// Tells whether a `when` or `default` statement stands directly among
	/// the statements: the block they are the statements of is then one
	/// that can be left early with a value.
	static func hasWhen(_ statements: [Statement]) -> Bool {
		statements.contains { statement in
			if case .when = statement.kind {
				return true
			}
			return false
		}
	}

	/// Tells whether a call of a routine by the given name is written
	/// anywhere in the statements within reach: unless told otherwise, in
	/// whatever scope or nested function.
	static func calls(_ name: String, in statements: [Statement], reach: Reach = .unit) -> Bool {
		var found = false
		visit(statements, reach: reach) { expression in
			if case .call(let call) = expression.kind, call.name.text == name {
				found = true
			}
		}
		return found
	}

	/// The names, with sigil, of the lexical variables the statements name
	/// anywhere, in whatever scope or nested function, whether they use or
	/// declare them.
	static func variableNames(in statements: [Statement]) -> Set<String> {
		var names: Set<String> = []
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .variable(let variable):
				if !variable.isQualified && variable.twigil == nil {
					names.insert(variable.text)
				}
			case .declaration(let declaration):
				if declaration.variable.twigil == nil {
					names.insert(declaration.variable.text)
				}
			case .declarationList(let list):
				for element in list.elements {
					if let variable = element.variable, variable.twigil == nil {
						names.insert(variable.text)
					}
				}
			default:
				break
			}
		}
		return names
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
			switch expression.kind {
			case .declaration(let declaration):
				if let type = declaration.type {
					found[declaration.variable.text] = type
				}
			case .declarationList(let list):
				for element in list.elements {
					if let type = element.type, let variable = element.variable {
						found[variable.text] = type
					}
				}
			default:
				break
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
				// `fail` returns too: the failure it makes.
				if case .call(let call) = expression.kind, call.name.text == "return" || call.name.text == "fail" {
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
	static func visit(_ statements: [Statement], reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void = { _ in }) {
		for statement in statements {
			visit(statement, reach: reach, body, each: each)
		}
	}

	static func visit(_ statement: Statement, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void = { _ in }) {
		each(statement)
		switch statement.kind {
		case .expression(let expression):
			visit(expression, reach: reach, body, each: each)
		case .block(let block):
			if reach != .scope {
				visit(block.statements, reach: reach, body, each: each)
			}
		case .conditional(let conditional):
			for branch in conditional.branches {
				// A condition belongs to the scope around the statement.
				visit(branch.condition, reach: reach, body, each: each)
				if reach != .scope {
					visit(branch.body.statements, reach: reach, body, each: each)
				}
			}
			if reach != .scope, let elseBlock = conditional.elseBlock {
				visit(elseBlock.statements, reach: reach, body, each: each)
			}
		case .whileLoop(let loop):
			visit(loop.condition, reach: reach, body, each: each)
			if reach != .scope {
				visit(loop.body.statements, reach: reach, body, each: each)
			}
		case .forLoop(let loop):
			visit(loop.source, reach: reach, body, each: each)
			if reach != .scope {
				// The default values of the block's parameters run in the
				// frame of the loop.
				if let signature = loop.signature {
					visit(signature, reach: reach, body, each: each)
				}
				visit(loop.body.statements, reach: reach, body, each: each)
			}
		case .loop(let loop):
			// The three expressions belong to the scope around the
			// statement.
			if let initializer = loop.initializer {
				visit(initializer, reach: reach, body, each: each)
			}
			if let condition = loop.condition {
				visit(condition, reach: reach, body, each: each)
			}
			if let step = loop.step {
				visit(step, reach: reach, body, each: each)
			}
			if reach != .scope {
				visit(loop.body.statements, reach: reach, body, each: each)
			}
		case .modified(let modified):
			// A modifier opens no scope: the statement and the expressions
			// of its modifiers belong to the scope around them.
			visit(modified.body, reach: reach, body, each: each)
			if let condition = modified.condition {
				visit(condition.expression, reach: reach, body, each: each)
			}
			if let loop = modified.loop {
				visit(loop.expression, reach: reach, body, each: each)
			}
		case .use, .unit:
			break
		case .handler(let handler):
			// A frame of its own, which belongs to the routine around it.
			if reach == .unit || reach == .routine {
				visit(handler.body.statements, reach: reach, body, each: each)
			}
		case .when(let when):
			// The condition belongs to the scope around the statement.
			if let condition = when.condition {
				visit(condition, reach: reach, body, each: each)
			}
			if reach != .scope {
				visit(when.body.statements, reach: reach, body, each: each)
			}
		case .given(let given):
			// The value belongs to the scope around the statement; the
			// block runs where it stands, in a scope of its own.
			visit(given.topic, reach: reach, body, each: each)
			if reach != .scope {
				if let signature = given.signature {
					visit(signature, reach: reach, body, each: each)
				}
				visit(given.body.statements, reach: reach, body, each: each)
			}
		}
	}

	/// Tells whether the statements, or a block nested in them that
	/// returns from the same routine, compile a text while the program
	/// runs: a call of `EVAL` by name, whose text is a block of the code
	/// it stands in and may `return` from the routine around it.
	static func callsEval(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .routine) { expression in
			switch expression.kind {
			case .call(let call):
				if call.name.text == "EVAL" {
					found = true
				}
			case .methodCall(let call):
				// The method of the name compiles its invocant the same way.
				if call.name == "EVAL" && call.arguments.arguments.isEmpty {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	// The default values of the parameters of a signature.
	static func visit(_ signature: Signature, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void = { _ in }) {
		for parameter in signature.parameters {
			if let value = parameter.defaultValue {
				visit(value, reach: reach, body, each: each)
			}
			// A condition runs in the frame of the signature, in a scope
			// of its own.
			if reach != .scope {
				for constraint in parameter.constraints {
					visit(constraint.expression, reach: reach, body, each: each)
				}
			}
			if let arguments = parameter.type?.arguments {
				visit(arguments.list, reach: reach, body, each: each)
			}
			// The parameters an argument is taken apart into are
			// parameters of the same signature.
			if let inner = parameter.subSignature {
				visit(inner, reach: reach, body, each: each)
			}
		}
	}

	// What a role, a subset and a type with arguments contain.
	@inline(never)
	static func visitRoleExpression(_ expression: Expr, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		switch expression.kind {
		case .roleDeclaration(let declaration):
			// The body of a role is a frame of its own, like a routine:
			// it runs when the role is composed, not where it stands.
			if reach == .unit {
				if let signature = declaration.signature {
					visit(signature, reach: reach, body, each: each)
				}
				for role in declaration.roles {
					if let arguments = role.arguments {
						visit(arguments.list, reach: reach, body, each: each)
					}
				}
				visit(declaration.body.statements, reach: reach, body, each: each)
			}
		case .subsetDeclaration(let declaration):
			// The condition is a frame of its own.
			if reach == .unit, let constraint = declaration.constraint {
				visit(constraint.expression, reach: reach, body, each: each)
			}
		case .parameterizedType(let constraint):
			if let arguments = constraint.arguments {
				visit(arguments.list, reach: reach, body, each: each)
			}
		case .qualifiedMethodCall(let call):
			visit(call.invocant, reach: reach, body, each: each)
			if let arguments = call.qualifier.arguments {
				visit(arguments.list, reach: reach, body, each: each)
			}
			visit(call.arguments, reach: reach, body, each: each)
		default:
			break
		}
	}

	static func visit(_ arguments: ArgumentList, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void = { _ in }) {
		for argument in arguments.arguments {
			switch argument {
			case .positional(let expression), .flattened(let expression):
				visit(expression, reach: reach, body, each: each)
			case .named(let named):
				visit(named.value, reach: reach, body, each: each)
			}
		}
	}

	static func visit(_ expression: Expr, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void = { _ in }) {
		body(expression)
		switch expression.kind {
		case .integer, .decimal, .floating, .string, .variable, .typeName, .termName, .term, .wordList, .label:
			break
		case .interpolated(let segments):
			for segment in segments {
				switch segment {
				case .literal:
					break
				case .expression(let inner):
					visit(inner, reach: reach, body, each: each)
				case .block(let block):
					// Runs where the string stands, in a scope of its own.
					if reach != .scope {
						visit(block.statements, reach: reach, body, each: each)
					}
				}
			}
		case .parentheses(let statements), .arrayComposer(let statements):
			// Parentheses and brackets open no scope.
			visit(statements, reach: reach, body, each: each)
		case .prefix(_, let operand), .postfix(_, let operand):
			visit(operand, reach: reach, body, each: each)
		case .infix(_, let left, let right):
			visit(left, reach: reach, body, each: each)
			visit(right, reach: reach, body, each: each)
		case .listInfix(_, let operands):
			for operand in operands {
				visit(operand, reach: reach, body, each: each)
			}
		case .chain(let chain):
			for operand in chain.operands {
				visit(operand, reach: reach, body, each: each)
			}
		case .ternary(let ternary):
			visit(ternary.condition, reach: reach, body, each: each)
			visit(ternary.whenTrue, reach: reach, body, each: each)
			visit(ternary.whenFalse, reach: reach, body, each: each)
		case .assignment(let assignment):
			visit(assignment.target, reach: reach, body, each: each)
			visit(assignment.value, reach: reach, body, each: each)
		case .compoundAssignment(let compound):
			visit(compound.target, reach: reach, body, each: each)
			visit(compound.value, reach: reach, body, each: each)
		case .call(let call):
			visit(call.arguments, reach: reach, body, each: each)
		case .methodCall(let call):
			visit(call.invocant, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .declaration(let declaration):
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let initial), .bind(let initial):
					visit(initial, reach: reach, body, each: each)
				}
			}
			if !declaration.traits.isEmpty {
				visitTraits(declaration.traits, reach: reach, body, each: each)
			}
		case .localized, .constantDeclaration:
			// Kept out of this function, like the expressions of roles.
			visitLaterExpression(expression, reach: reach, body, each: each)
		case .termDeclaration(let declaration):
			switch declaration.initializer {
			case .assign(let initial), .bind(let initial):
				visit(initial, reach: reach, body, each: each)
			}
		case .binding(let binding):
			visit(binding.target, reach: reach, body, each: each)
			visit(binding.value, reach: reach, body, each: each)
		case .pair(let pair):
			visit(pair.value, reach: reach, body, each: each)
		case .hashComposer(let composer):
			// The braces of a hash declare nothing: what stands between
			// them belongs to the scope around.
			if let content = composer.content {
				visit(content, reach: reach, body, each: each)
			}
		case .subscripted(let subscripted):
			visit(subscripted.base, reach: reach, body, each: each)
			if let index = subscripted.index {
				visit(index, reach: reach, body, each: each)
			}
			for adverb in subscripted.adverbs {
				visit(adverb.value, reach: reach, body, each: each)
			}
		case .invocation(let invocation):
			visit(invocation.callee, reach: reach, body, each: each)
			visit(invocation.arguments, reach: reach, body, each: each)
		case .statementPrefix(let prefix):
			// What `BEGIN` governs ran while the program was read: the
			// code of the unit has nothing of it but its value. What `END`
			// and `INIT` govern runs in a frame of its own. What `try`
			// governs runs where it stands: a statement in the scope
			// around it, a block in a scope of its own.
			if prefix.keyword == .begin {
				break
			}
			// What `do`, `once` and `quietly` govern runs where it stands
			// too.
			let runsInPlace = prefix.keyword == .try || prefix.keyword == .do || prefix.keyword == .once || prefix.keyword == .quietly
			guard runsInPlace || reach == .unit || reach == .routine else {
				break
			}
			switch prefix.body {
			case .statement(let statement):
				visit(statement, reach: reach, body, each: each)
			case .block(let block):
				if reach != .scope {
					visit(block.statements, reach: reach, body, each: each)
				}
			}
		case .block(let block):
			// A frame of its own.
			if reach == .unit || reach == .routine {
				visit(block.statements, reach: reach, body, each: each)
			}
		case .routine(let declaration):
			if reach == .unit {
				if let signature = declaration.signature {
					visit(signature, reach: reach, body, each: each)
				}
				visit(declaration.body.statements, reach: reach, body, each: each)
			}
		case .arrowBlock(let block):
			// A frame of its own.
			if reach == .unit || reach == .routine {
				visit(block.signature, reach: reach, body, each: each)
				visit(block.body.statements, reach: reach, body, each: each)
			}
		case .indirectMethodCall(let call):
			visit(call.name, reach: reach, body, each: each)
			visit(call.invocant, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .package(let package):
			// The block of a package runs where it stands, in a scope of its own.
			if reach != .scope {
				visit(package.body.statements, reach: reach, body, each: each)
			}
		case .regex(let literal):
			// The blocks and variables inside a regex are evaluated where
			// the regex is written, like blocks used as values.
			for thunk in RegexCompiler.thunks(of: literal) {
				visit(thunk.expression, reach: reach, body, each: each)
			}
		case .regexMethod(let declaration):
			if let method = declaration.method {
				// The regex is made in a method of its own, a frame
				// like that of any method.
				if reach == .unit {
					if let signature = method.signature {
						visit(signature, reach: reach, body, each: each)
					}
					visit(method.body.statements, reach: reach, body, each: each)
				}
			} else if let literal = declaration.regex {
				// As for a regex literal: what the pattern needs of the
				// program is evaluated where the regex is made.
				for thunk in RegexCompiler.thunks(of: literal) {
					visit(thunk.expression, reach: reach, body, each: each)
				}
			}
		case .protoDispatch, .selfReference, .attributeVariable, .currentClass, .currentRole, .composingClass, .currentPackage, .callerContext:
			break
		case .roleDeclaration, .subsetDeclaration, .parameterizedType, .qualifiedMethodCall:
			// Kept out of this function, which the walk passes through
			// at every level: what these need would lie in its frame.
			visitRoleExpression(expression, reach: reach, body, each: each)
		case .classDeclaration(let declaration):
			// The arguments of its roles are computed in the scope around
			// the class, at the entry of that scope.
			for role in declaration.roles {
				if let arguments = role.arguments {
					visit(arguments.list, reach: reach, body, each: each)
				}
			}
			// The body of a class runs where it stands, in a scope of its own.
			if reach != .scope {
				visit(declaration.body.statements, reach: reach, body, each: each)
			}
		case .attributeDeclaration(let declaration):
			// A default value is a frame of its own, like a method.
			if reach == .unit, let value = declaration.defaultValue {
				visit(value.expression, reach: reach, body, each: each)
			}
		case .method(let declaration):
			if reach == .unit {
				if let signature = declaration.signature {
					visit(signature, reach: reach, body, each: each)
				}
				visit(declaration.body.statements, reach: reach, body, each: each)
			}
		case .metaMethodCall(let call):
			visit(call.invocant, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .contextualizer(let contextualizer):
			visit(contextualizer.content, reach: reach, body, each: each)
		case .methodCallAssignment, .declarationList, .anonymousVariable, .capture, .definiteType, .packageLookup, .enumDeclaration,
			.match, .callerChain, .whateverCode, .whateverParameter, .anonymousClass:
			// Kept out of this function, like the expressions of roles.
			visitLaterExpression(expression, reach: reach, body, each: each)
		}
	}

	// What the traits of a declared variable contain: the default value
	// belongs to the scope of the declaration; a block after `will` is a
	// frame of its own, like a block used as a value.
	@inline(never)
	static func visitTraits(_ traits: VariableTraits, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		if let value = traits.defaultValue {
			visit(value, reach: reach, body, each: each)
		}
		guard reach == .unit || reach == .routine else {
			return
		}
		for phaser in traits.phasers {
			visit(phaser.block.signature, reach: reach, body, each: each)
			visit(phaser.block.body.statements, reach: reach, body, each: each)
		}
	}

	// What the later kinds of expressions contain.
	@inline(never)
	static func visitLaterExpression(_ expression: Expr, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		switch expression.kind {
		case .methodCallAssignment(let call):
			visit(call.invocant, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .declarationList(let list):
			for element in list.elements {
				if let value = element.defaultValue {
					visit(value, reach: reach, body, each: each)
				}
			}
			if let initializer = list.initializer {
				visit(initializer, reach: reach, body, each: each)
			}
			if !list.traits.isEmpty {
				visitTraits(list.traits, reach: reach, body, each: each)
			}
		case .localized(let localized):
			visit(localized.target, reach: reach, body, each: each)
		case .constantDeclaration(let declaration):
			switch declaration.initializer {
			case .assign(let initial), .bind(let initial):
				visit(initial, reach: reach, body, each: each)
			}
		case .anonymousVariable(let declaration):
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let initial), .bind(let initial):
					visit(initial, reach: reach, body, each: each)
				}
			}
		case .capture(let arguments):
			visit(arguments, reach: reach, body, each: each)
		case .definiteType(let constraint):
			if let arguments = constraint.arguments {
				visit(arguments.list, reach: reach, body, each: each)
			}
		case .enumDeclaration(let declaration):
			// The values are computed in the scope around the declaration.
			visit(declaration.values, reach: reach, body, each: each)
		case .match(let literal):
			// As for a regex literal: what the pattern needs of the
			// program is evaluated where the regex stands.
			for thunk in RegexCompiler.thunks(of: literal) {
				visit(thunk.expression, reach: reach, body, each: each)
			}
		case .whateverCode(let code):
			// A frame of its own, without a scope: its names are those
			// of the code around it.
			if reach == .unit || reach == .routine {
				visit(code.body, reach: reach, body, each: each)
			}
		case .anonymousClass(let declaration):
			// As for a class with a name.
			for role in declaration.roles {
				if let arguments = role.arguments {
					visit(arguments.list, reach: reach, body, each: each)
				}
			}
			if reach != .scope {
				visit(declaration.body.statements, reach: reach, body, each: each)
			}
		default:
			break
		}
	}
}
