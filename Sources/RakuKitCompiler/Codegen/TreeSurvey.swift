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

	/// Everything the entry of a scope asks about the statements of the
	/// scope itself, gathered in one walk; the lists are in source order.
	/// A scope is entered for every block of a program, so a walk for
	/// each question adds up.
	struct ScopeSurvey {
		/// The named routines the scope declares; what
		/// ``TreeSurvey/routines(in:)`` gives.
		var routines: [RoutineDeclaration] = []
		/// The declarations of constants, each as the expression it is:
		/// its place in the source tells two constants without a name
		/// apart.
		var constants: [Expr] = []
		/// The constants declared by a `BEGIN` that governs the
		/// declaration alone (`BEGIN constant x = 1`), each with the
		/// value the construct gave while the unit was read: the name
		/// belongs to this scope, and its value was computed then.
		var beginConstants: [(declaration: Expr, value: CompileTimeValueID)] = []
		/// The blocks of packages, classes, roles and subsets; what
		/// ``TreeSurvey/packageBlocks(in:)`` gives.
		var packageBlocks: [Expr] = []
		/// The enumerations declared directly in the scope.
		var enums: [EnumDeclaration] = []
		/// The `END` blocks written directly in the scope.
		var endPhasers: [StatementPrefix] = []
		/// The `INIT` constructs written directly in the scope.
		var initPhasers: [StatementPrefix] = []
		/// The names, with their sigils, of the variables declared
		/// `is dynamic`.
		var dynamicTraitNames: Set<String> = []
		/// Where the variables of a native type stand that are declared
		/// with `is default`, which no such variable takes.
		var nativeDefaultPlaces: [Int] = []
		/// The types the variables of the scope are declared with, by the
		/// name of the variable with its sigil. The type of a declaration
		/// is written in the tree only, and the storage of a variable is
		/// made when its scope is entered, before the declaration is
		/// reached.
		var declaredTypes: [String: TypeConstraint] = [:]
	}

	/// Surveys the statements of a scope for its entry; see ``ScopeSurvey``.
	static func scopeSurvey(of statements: [Statement]) -> ScopeSurvey {
		var found = ScopeSurvey()
		visit(statements, reach: .scope) { expression in
			switch expression.kind {
			case .routine(let declaration):
				if declaration.name != nil {
					found.routines.append(declaration)
				}
			case .constantDeclaration:
				found.constants.append(expression)
			case .package, .classDeclaration, .roleDeclaration, .subsetDeclaration, .anonymousClass, .typeAugmentation:
				found.packageBlocks.append(expression)
			case .enumDeclaration(let declaration):
				found.enums.append(declaration)
			case .statementPrefix(let prefix):
				if prefix.keyword == .end {
					found.endPhasers.append(prefix)
				} else if prefix.keyword == .initial {
					found.initPhasers.append(prefix)
				} else if prefix.keyword == .begin, let id = prefix.compileTimeValue, case .statement(let governed) = prefix.body,
					case .expression(let inner) = governed.kind, case .constantDeclaration = inner.kind
				{
					found.beginConstants.append((declaration: inner, value: id))
				}
			case .declaration(let declaration):
				if declaration.traits.isDynamic {
					found.dynamicTraitNames.insert(declaration.variable.text)
				}
				if declaration.traits.defaultValue != nil, declaration.type?.native != nil {
					found.nativeDefaultPlaces.append(declaration.variable.range.lowerBound)
				}
				if let type = declaration.type {
					found.declaredTypes[declaration.variable.text] = type
				}
			case .declarationList(let list):
				for element in list.elements {
					guard let variable = element.variable else {
						continue
					}
					// The trait behind the list, or a pragma that covers
					// this one variable of it.
					if list.traits.isDynamic || element.isDynamic {
						found.dynamicTraitNames.insert(variable.text)
					}
					if let type = element.type {
						found.declaredTypes[variable.text] = type
					}
				}
			default:
				break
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
		/// run when it is left (`will leave`, `will keep`, `will undo`).
		var leavePhasers = 0
		/// The phasers written in the scope, in source order.
		var phasers: [PhaserSite] = []

		var isEmpty: Bool { !localizes && leavePhasers == 0 && phasers.isEmpty }
	}

	/// A phaser written in a scope (`ENTER`, `LEAVE` and their kin).
	struct PhaserSite {
		let phaser: Phaser
		/// Whether the phaser is a statement by itself: nobody reads its
		/// value where it stands.
		var isStatement: Bool
	}

	/// Tells whether a phase of a variable (`will`) is one that runs when
	/// the scope of the variable is left.
	static func runsAtExit(_ phase: VariablePhase) -> Bool {
		switch phase.blockPhase {
		case .leave?, .keep?, .undo?:
			return true
		default:
			return false
		}
	}

	/// A block a variable is declared with to run at the entry of its
	/// scope or with the turns of the loop around it (`will enter`,
	/// `will first`, `will next`, `will last`, `will pre`), as the phaser
	/// of the scope it is: a statement that calls the block. Nil for every
	/// other phase.
	///
	/// The condition of `will pre` has no text of its own for the error
	/// of a check that fails.
	static func scopePhaser(_ phaser: VariablePhaser, of variable: Variable) -> PhaserSite? {
		guard let phase = phaser.phase.blockPhase, !runsAtExit(phase), phase != .post else {
			return nil
		}
		let whole = SourceRange(phaser.keywordRange.lowerBound, phaser.block.body.range.upperBound)
		// The blocks of the entry see the variable, in which nothing has
		// been stored yet; those of the turns of a loop see what the
		// turn has as its topic.
		var seen = variable
		if phase == .next || phase == .last {
			seen = Variable(sigil: .scalar, name: "_", range: variable.range)
		}
		let argument = Expr(kind: .variable(seen), range: variable.range)
		let callee = Expr(kind: .arrowBlock(phaser.block), range: phaser.block.body.range)
		let invocation = Invocation(
			callee: callee, arguments: ArgumentList(arguments: [.positional(argument)], range: variable.range))
		let call = Expr(kind: .invocation(invocation), range: whole)
		let statement = Statement(kind: .expression(call), range: whole)
		return PhaserSite(
			phaser: Phaser(phase: phase, body: .statement(statement), keywordRange: phaser.keywordRange),
			isStatement: true)
	}

	/// What the statements of one scope ask of leaving it, and the phasers
	/// written in the scope.
	static func leavingNeeds(of statements: [Statement]) -> LeavingNeeds {
		var needs = LeavingNeeds()
		// The phasers that are statements by themselves, by where their
		// keywords stand.
		var statementPhasers: Set<Int> = []
		visit(statements, reach: .scope, { expression in
			switch expression.kind {
			case .localized(let localized):
				needs.localizes = true
				if localized.keyword == .let {
					needs.usesLet = true
				}
			case .declaration(let declaration):
				for phaser in declaration.traits.phasers {
					if runsAtExit(phaser.phase) {
						needs.leavePhasers += 1
					} else if let site = scopePhaser(phaser, of: declaration.variable) {
						needs.phasers.append(site)
					}
				}
			case .declarationList(let list):
				// A block written after a list runs once for every
				// variable of it that has a name.
				var named = 0
				for element in list.elements where element.variable != nil {
					named += 1
				}
				for phaser in list.traits.phasers {
					if runsAtExit(phaser.phase) {
						needs.leavePhasers += named
						continue
					}
					for element in list.elements {
						if let variable = element.variable, let site = scopePhaser(phaser, of: variable) {
							needs.phasers.append(site)
						}
					}
				}
			case .phaser(let phaser):
				needs.phasers.append(PhaserSite(phaser: phaser, isStatement: false))
				// A statement after a phaser that runs at the exit has
				// no scope of its own: an `ENTER` written in it is one
				// of this scope, and the statement reads its value.
				if runsAtExit(phaser.phase), case .statement(let statement) = phaser.body {
					visit(statement, reach: .scope) { inner in
						if case .phaser(let nested) = inner.kind, nested.phase == .enter {
							needs.phasers.append(PhaserSite(phaser: nested, isStatement: false))
						}
					}
				}
			default:
				break
			}
		}, each: { statement in
			if case .expression(let expression) = statement.kind, case .phaser(let phaser) = expression.kind {
				statementPhasers.insert(phaser.keywordRange.lowerBound)
			}
		})
		var index = 0
		while index < needs.phasers.count {
			if statementPhasers.contains(needs.phasers[index].phaser.keywordRange.lowerBound) {
				needs.phasers[index].isStatement = true
			}
			index += 1
		}
		needs.phasers.sort { $0.phaser.keywordRange.lowerBound < $1.phaser.keywordRange.lowerBound }
		return needs
	}

	/// Tells whether a phaser of a loop (`FIRST`, `LAST`) is written
	/// anywhere in the statements, however deep. Only then do loops keep
	/// the mark such a phaser asks about.
	static func usesLoopPhasers(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .phaser(let phaser):
				if phaser.phase == .first || phaser.phase == .last {
					found = true
				}
			case .declaration(let declaration):
				// `will first` and `will last` on a variable.
				for phaser in declaration.traits.phasers where phaser.phase == .first || phaser.phase == .last {
					found = true
				}
			case .declarationList(let list):
				for phaser in list.traits.phasers where phaser.phase == .first || phaser.phase == .last {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	/// Tells whether any scope of the statements, however deep, asks
	/// anything of leaving it. A unit in which none does never looks at
	/// its scopes one by one.
	static func leavesScopes(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .localized, .phaser:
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
			case .infix(let reference, _, _):
				// A flip-flop keeps its state like such a variable.
				if OperatorLowering.flipFlops.contains(reference.canonicalSymbol) {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	/// The hash variables declared with a key type, `my %h{Any}`, anywhere,
	/// in whatever scope or nested function: the type, by the position at
	/// which the name of the variable is written in its declaration. The
	/// position tells the declaration apart from every other of the same
	/// name, in another scope or routine, which may have no key type.
	static func keyTypedHashes(in statements: [Statement]) -> [Int: TypeConstraint] {
		var found: [Int: TypeConstraint] = [:]
		visit(statements, reach: .unit) { expression in
			if case .declaration(let declaration) = expression.kind, let keyType = declaration.traits.keyType {
				found[declaration.variable.range.lowerBound] = keyType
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
		/// The type the variable stands for an object of (`is BagHash`),
		/// if it is declared with one.
		var containerType: TypeConstraint? = nil
		/// The type of the keys of a hash declared with one
		/// (`state %h{Any}`), if it is.
		var keyType: TypeConstraint? = nil
		/// The shape an array is declared with (`state @a[3]`), if it is:
		/// the array is made with it where its storage is made.
		var shape: ShapeDeclaration? = nil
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
						type: declaration.type, anonymousAt: nil, initializedAt: needsGuard ? position : nil,
						containerType: declaration.traits.containerType, keyType: declaration.traits.keyType,
						shape: declaration.traits.shape))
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
						anonymousAt: position, initializedAt: declaration.initializer != nil ? position : nil,
						keyType: declaration.keyType))
				case .infix(let reference, _, _):
					// A flip-flop keeps whether it is on the way a variable
					// without a name does, told apart by where the operator
					// stands.
					guard OperatorLowering.flipFlops.contains(reference.canonicalSymbol), !reference.isDeclaredInProgram else {
						break
					}
					found.append(StateSite(
						scope: block.scope, name: Sigil.scalar.rawValue, sigil: .scalar, type: nil,
						anonymousAt: reference.range.lowerBound, initializedAt: nil))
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
			case .package, .classDeclaration, .roleDeclaration, .subsetDeclaration, .anonymousClass, .typeAugmentation:
				found.append(expression)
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

	/// Tells whether a routine in which a name steps to its caller needs
	/// what the calling place can see handed over: `CALLER::` as a value
	/// stands in its signature or its body, blocks nested in them
	/// included. A name that steps to the caller for one thing
	/// (`$CALLER::x`, `CALLER::<$x>`, `CALLER::{$key}`) is looked up in
	/// the frame of the caller and asks nothing of the call.
	///
	/// Asked only about a routine the parser found such a step in. When
	/// the walk meets no name with the step at all, the step stands where
	/// the walk does not go, and the answer is the careful one.
	static func readsCallerContext(signature: Signature?, body: [Statement]) -> Bool {
		var reads = false
		var steps = false
		func note(_ expression: Expr) {
			switch expression.kind {
			case .pseudoPackage(let term):
				if CodeGenerator.callerContextCount(of: term) > 0 {
					reads = true
				} else if CodeGenerator.names(term, package: "CALLER") {
					steps = true
				}
			case .typeName(let name):
				// The word alone is the package as a value too.
				if name.text == "CALLER" {
					reads = true
				}
			default:
				break
			}
		}
		if let signature {
			visit(signature, reach: .routine, note)
		}
		visit(body, reach: .routine, note)
		return reads || !steps
	}

	/// Tells whether `CALLER::` written several times in a row stands in
	/// the routine whose body the statements are, blocks nested in it
	/// included.
	static func usesCallerChain(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .routine) { expression in
			if case .pseudoPackage(let term) = expression.kind, CodeGenerator.callerContextCount(of: term) > 1 {
				found = true
			}
		}
		return found
	}

	/// What a unit has to know about the names in it before any of its
	/// code is generated.
	struct NameFacts {
		/// The names ``noteBoundVariables(of:into:)`` gives.
		var boundVariables: Set<String> = []
		/// The places ``noteStoredPackageVariablePlaces(of:into:)`` gives.
		var storedPackageVariablePlaces: Set<Int> = []
		/// Whether a name anywhere in the unit is looked up when the
		/// program runs, part by part (`::($name)`, `MY::{$key}`, `MY::`
		/// as a value). The scopes of such a unit keep views, which is
		/// what the lookup walks.
		var walksNamesAtRunTime = false
		/// Whether a name anywhere in the unit steps from a calling
		/// frame to a scope around that frame (`$CALLER::OUTER::x`,
		/// `CALLER::UNIT::<$x>`), or to a part that is computed. The
		/// frames of such a unit have to know their scopes by name.
		var stepsFromFrameToScope = false
		/// Whether a binding anywhere in the unit names its target at
		/// run time (`::($name) := …`). Any variable the unit declares
		/// may be the one such a binding means: see
		/// ``variablesBoundByComputedName(in:)``.
		var bindsComputedName = false
		/// What the bindings whose target is named at run time may bind
		/// in the library (`&::($core)::none := …`): the names, with
		/// sigil, that are written out at the end of such a target, and
		/// whether a target ends in a part that is computed, so that any
		/// name may be meant. A target that starts, written out, at a
		/// package with variables of its own never reaches the library.
		var libraryNames: (written: Set<String>, computed: Bool) = (written: [], computed: false)
	}

	/// The facts about the names of a unit, found in one walk: the tree
	/// of a unit is large, and each fact asked for on its own would walk
	/// all of it again. What is costly to collect and seldom needed (the
	/// variables a binding by a computed name may mean) is left to a walk
	/// of its own, made only for a unit with such a binding.
	static func nameFacts(in statements: [Statement]) -> NameFacts {
		var facts = NameFacts()
		visit(statements, reach: .unit) { expression in
			noteBoundVariables(of: expression, into: &facts.boundVariables)
			noteStoredPackageVariablePlaces(of: expression, into: &facts.storedPackageVariablePlaces)
			switch expression.kind {
			case .variable(let variable):
				if !facts.stepsFromFrameToScope, variable.isQualified, let path = CodeGenerator.pseudoPath(ofName: variable.name),
					CodeGenerator.stepsLeaveFrame(path.steps)
				{
					facts.stepsFromFrameToScope = true
				}
			case .pseudoPackage(let term):
				if !facts.stepsFromFrameToScope {
					var packages: [String?] = []
					for step in term.steps {
						if case .name(let part, _) = step {
							packages.append(part)
						} else {
							packages.append(nil)
						}
					}
					if CodeGenerator.stepsLeaveFrame(packages) {
						facts.stepsFromFrameToScope = true
					}
				}
				if !facts.walksNamesAtRunTime, CodeGenerator.walksAtRunTime(term) {
					facts.walksNamesAtRunTime = true
				}
			case .binding(let binding):
				if case .pseudoPackage(let term) = binding.target.kind, CodeGenerator.walksAtRunTime(term) {
					facts.bindsComputedName = true
					noteLibraryName(boundThrough: term, into: &facts.libraryNames)
				}
			default:
				break
			}
		}
		return facts
	}

	/// The names, with sigil, of every variable the statements declare.
	/// Asked for a unit in which a binding names its target at run time
	/// (`NameFacts.bindsComputedName`): any of the variables may be the
	/// one such a binding means, so each is kept the way a variable that
	/// is bound is.
	static func variablesBoundByComputedName(in statements: [Statement]) -> Set<String> {
		var declared: Set<String> = []
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .declaration(let declaration):
				if declaration.scope == .my || declaration.scope == .state, !declaration.variable.isQualified,
					declaration.variable.twigil == nil
				{
					declared.insert(declaration.variable.text)
				}
			case .declarationList(let list):
				if list.scope == .my || list.scope == .state {
					for element in list.elements {
						if let variable = element.variable, variable.twigil == nil {
							declared.insert(variable.text)
						}
					}
				}
			// The parameters of a routine, a method and a block with an
			// arrow: one that may be bound at all is kept in a cell.
			case .routine(let declaration):
				if let signature = declaration.signature {
					collectBoundVariables(of: signature, into: &declared)
				}
			case .method(let declaration):
				if let signature = declaration.signature {
					collectBoundVariables(of: signature, into: &declared)
				}
			case .arrowBlock(let block):
				collectBoundVariables(of: block.signature, into: &declared)
			default:
				break
			}
		}
		return declared
	}

	// What one binding whose target is named at run time may bind in the
	// library: see `NameFacts.libraryNames`. `term` is the target, a name
	// looked up when the program runs.
	static func noteLibraryName(boundThrough term: PseudoPackageTerm, into names: inout (written: Set<String>, computed: Bool)) {
		if case .name(let first, _)? = term.steps.first, CodeGenerator.stashPseudoPackages.contains(first) {
			return
		}
		let prefix = (term.sigil?.rawValue ?? "") + (term.twigil?.rawValue ?? "")
		var last: String? = nil
		switch term.key {
		case .name(let key, _)?:
			last = key
		case nil:
			if case .name(let part, _)? = term.steps.last {
				last = part
			}
		default:
			break
		}
		guard let last, !last.isEmpty else {
			names.computed = true
			return
		}
		if let mark = last.unicodeScalars.first, Sigil(scalar: mark) != nil {
			names.written.insert(last)
		} else if !prefix.isEmpty {
			names.written.insert(prefix + last)
		}
	}

	/// The types a unit declares and adds to, each kind in source order,
	/// a type before the ones declared in its body.
	struct TypeDeclarations {
		var roles: [RoleDeclaration] = []
		/// Those written as a term that declares nothing are among them.
		var classes: [ClassDeclaration] = []
		/// Where the names stand of the classes written as a term that
		/// declares nothing (`class { … }`, `anon class Foo { … }`).
		var undeclaredClassPlaces: Set<Int> = []
		var subsets: [SubsetDeclaration] = []
		/// The bodies written with `augment`.
		var augmentations: [TypeAugmentation] = []
		/// The enumerations, as ``enums(in:everywhere:)`` gives them for
		/// the whole unit.
		var enums: [EnumDeclaration] = []
	}

	/// Everything that declares or adds to a type anywhere in the
	/// statements, found in one walk: the tree of a unit is large, and
	/// each kind asked for on its own would walk all of it again.
	static func typeDeclarations(in statements: [Statement]) -> TypeDeclarations {
		var found = TypeDeclarations()
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .classDeclaration(let declaration):
				found.classes.append(declaration)
			case .anonymousClass(let declaration):
				found.classes.append(declaration)
				found.undeclaredClassPlaces.insert(declaration.nameRange.lowerBound)
			case .roleDeclaration(let declaration):
				found.roles.append(declaration)
			case .subsetDeclaration(let declaration):
				found.subsets.append(declaration)
			case .typeAugmentation(let augmentation):
				found.augmentations.append(augmentation)
			case .enumDeclaration(let declaration):
				found.enums.append(declaration)
			default:
				break
			}
		}
		return found
	}

	/// The attributes of a body that declares `count` of them: the same
	/// list as ``attributes(in:)`` gives. A body nearly always declares
	/// its attributes among its own statements; when that many stand
	/// there, nothing lies deeper, and the blocks and methods of the body
	/// are not walked.
	static func attributes(in statements: [Statement], declaring count: Int) -> [AttributeDeclaration] {
		var found: [AttributeDeclaration] = []
		visit(statements, reach: .scope) { expression in
			switch expression.kind {
			case .attributeDeclaration(let declaration):
				found.append(declaration)
			case .attributeGroup(let declarations):
				found.append(contentsOf: declarations)
			default:
				break
			}
		}
		if found.count == count {
			return found
		}
		return attributes(in: statements)
	}

	/// The attributes of a class, a role or a body that adds to a class,
	/// in source order; those declared several at once (`has ($a, $.b)`)
	/// each on its own.
	///
	/// An attribute belongs to the nearest body around its declaration,
	/// wherever in that body it stands: in a block, in a routine or in a
	/// method as much as among the statements of the body. The ones of a
	/// class or a role declared inside are that one's own.
	static func attributes(in statements: [Statement]) -> [AttributeDeclaration] {
		var found: [AttributeDeclaration] = []
		var innerBodies: [[Statement]] = []
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .attributeDeclaration(let declaration):
				found.append(declaration)
			case .attributeGroup(let declarations):
				found.append(contentsOf: declarations)
			case .classDeclaration(let declaration), .anonymousClass(let declaration):
				innerBodies.append(declaration.body.statements)
			case .roleDeclaration(let declaration):
				innerBodies.append(declaration.body.statements)
			case .typeAugmentation(let augmentation):
				innerBodies.append(augmentation.body.statements)
			default:
				break
			}
		}
		guard !innerBodies.isEmpty, !found.isEmpty else {
			return found
		}
		// The walk has no way to pass a body by, so what the bodies inside
		// declare is taken out afterwards; an attribute is told by where
		// its variable stands.
		var foreign: Set<Int> = []
		for body in innerBodies {
			visit(body, reach: .unit) { expression in
				switch expression.kind {
				case .attributeDeclaration(let declaration):
					foreign.insert(declaration.variable.range.lowerBound)
				case .attributeGroup(let declarations):
					for declaration in declarations {
						foreign.insert(declaration.variable.range.lowerBound)
					}
				default:
					break
				}
			}
		}
		return found.filter { !foreign.contains($0.variable.range.lowerBound) }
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

	/// The names of the variables the `INIT` constructs of the statements
	/// use, in whatever scope or nested function the constructs stand;
	/// empty when there is no such construct.
	static func initVariableNames(in statements: [Statement]) -> Set<String> {
		var names: Set<String> = []
		visit(statements, reach: .unit) { expression in
			guard case .statementPrefix(let prefix) = expression.kind, prefix.keyword == .initial else {
				return
			}
			switch prefix.body {
			case .block(let block):
				names.formUnion(variableNames(in: block.statements))
			case .statement(let statement):
				names.formUnion(variableNames(in: [statement]))
			}
		}
		return names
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

	/// The words that go on to the next routine in line.
	static let redispatchWords: Set<String> = ["callsame", "callwith", "nextsame", "nextwith", "nextcallee", "lastcall", "samewith"]

	/// Tells whether one of the words that go on to the next routine in
	/// line is written anywhere in the statements, in whatever scope or
	/// nested function, as a call or as a value (`&callsame`). The word
	/// finds the call it goes on from on the stack of calls, so a function
	/// has to keep the record of its call when anything nested in it may
	/// ask.
	static func mentionsRedispatch(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .unit) { expression in
			switch expression.kind {
			case .call(let call):
				if redispatchWords.contains(call.name.text) {
					found = true
				}
			case .variable(let variable):
				if variable.sigil == .code, redispatchWords.contains(variable.name) {
					found = true
				}
			default:
				break
			}
		}
		return found
	}

	/// Tells whether the statements, or a block nested in them that
	/// belongs to the same routine, ask for the routine they are written
	/// in: `&?ROUTINE`, or `samewith`, which calls it again.
	static func asksForRoutine(_ statements: [Statement]) -> Bool {
		var found = false
		visit(statements, reach: .routine) { expression in
			switch expression.kind {
			case .call(let call):
				if call.name.text == "samewith" {
					found = true
				}
			case .term(let symbol):
				if symbol == Parser.enclosingRoutineTerm {
					found = true
				}
			default:
				break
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

	/// Tells whether a `return` stands in a block nested in the routine
	/// whose body the statements are: a block used as a value, which runs
	/// in a frame of its own. Such a `return` has to find the frame of the
	/// routine, which then keeps a token for it.
	static func returnsFromNestedBlock(_ statements: [Statement]) -> Bool {
		func count(_ reach: Reach) -> Int {
			var found = 0
			visit(statements, reach: reach) { expression in
				// `fail` returns too: the failure it makes. So do the
				// words that go on to the next routine for good.
				if case .call(let call) = expression.kind,
					call.name.text == "return" || call.name.text == "fail" || call.name.text == "nextsame"
						|| call.name.text == "nextwith" || call.name.text == "return-rw"
				{
					found += 1
				}
				// So does the method: `$x.return`, `$x.return-rw`.
				if case .methodCall(let call) = expression.kind, call.name == "return" || call.name == "return-rw",
					call.arguments.arguments.isEmpty
				{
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
			noteBoundVariables(of: expression, into: &names)
		}
		return names
	}

	// What one expression adds to the names ``boundVariables(in:)`` gives.
	static func noteBoundVariables(of expression: Expr, into names: inout Set<String>) {
		switch expression.kind {
		case .binding(var binding):
			if case .pseudoPackage(let term) = binding.target.kind {
				if case .name(let key, _)? = term.key, !CodeGenerator.names(term, package: CodeGenerator.corePackageName) {
					// The key as the package or the scope knows it: a
					// variable of a package bound here is read anew at
					// every use.
					names.insert(key)
				}
				// A name walked package by package binds what the same
				// name binds in the form it is compiled in.
				switch CodeGenerator.staticForm(of: term) {
				case .variable(let variable)?:
					binding.target = Expr(kind: .variable(variable), range: term.range)
				case .lookup(let lookup)?:
					// `MY::<$x> := …` binds the variable `$x`.
					let isCore = lookup.package.text == CodeGenerator.corePackageName
					names.insert(isCore ? CodeGenerator.coreBindingMark + lookup.symbol : lookup.symbol)
				case nil:
					break
				}
			}
			if case .subscripted(let element) = binding.target.kind {
				// `Foo::<$a> := …`: the table of a package bound by a key
				// written out.
				names.formUnion(writtenVariableKeys(element.index))
			}
			if case .variable(let variable) = binding.target.kind {
				names.insert(variable.text)
				if variable.isQualified, let named = CodeGenerator.nameBoundThroughPseudoPackage(variable) {
					// `$MY::x := …` binds the variable `$x`.
					names.insert(named)
				}
			}
			// `$!x := …` binds the variable of the class when the class
			// has no such attribute and declares `my $.x`.
			if case .attributeVariable(let variable) = binding.target.kind {
				names.insert(variable.classVariable.text)
			}
			// A signature written as a value binds the variables of the
			// names its parameters have.
			if case .signatureLiteral(let literal) = binding.target.kind {
				collectBoundVariables(of: literal.signature, into: &names)
			}
		case .declaration(let declaration):
			if case .bind(_)? = declaration.initializer {
				names.insert(declaration.variable.text)
			}
			// A variable declared with a type of its own stands for an
			// object of that type, which its declaration binds.
			if declaration.traits.containerType != nil {
				names.insert(declaration.variable.text)
			}
			// So does one declared with a shape: the array with the shape
			// is made when the declaration runs. A `state` variable gets
			// its array with its storage.
			if declaration.traits.shape != nil && declaration.scope != .state {
				names.insert(declaration.variable.text)
			}
		case .signatureBinding(let binding):
			collectBoundVariables(of: binding.signature, into: &names)
		case .subscripted(let element):
			// `Foo::<$a>:delete`: the variable leaves its package, and
			// code that named it before must not keep it.
			if element.adverbs.contains(where: { $0.key == "delete" }) {
				names.formUnion(writtenVariableKeys(element.index))
			}
		case .pseudoPackage(let term):
			if term.adverbs.contains(where: { $0.key == "delete" }), case .name(let key, _)? = term.key {
				names.insert(key)
			}
		default:
			break
		}
	}

	/// Where the statements store into a variable named with a package,
	/// as far as the text tells: the target of an assignment, of an
	/// assignment with an operator or of a binding (an element of it
	/// too), what `++` or `--` is applied to, the invocant of `.=`, and
	/// an array or a hash a method is called on or a routine is handed.
	/// Each place is where the name starts. A place where the name is
	/// only read is not among them.
	static func storedPackageVariablePlaces(in statements: [Statement]) -> Set<Int> {
		var places: Set<Int> = []
		visit(statements, reach: .unit) { expression in
			noteStoredPackageVariablePlaces(of: expression, into: &places)
		}
		return places
	}

	// What one expression adds to the places
	// ``storedPackageVariablePlaces(in:)`` gives.
	static func noteStoredPackageVariablePlaces(of expression: Expr, into places: inout Set<Int>) {
		func note(_ target: Expr, aggregateOnly: Bool = false) {
			var base = target
			while case .subscripted(let element) = base.kind {
				base = element.base
			}
			if case .pseudoPackage(let term) = base.kind, case .variable(let named)? = CodeGenerator.staticForm(of: term) {
				// A name walked package by package is the variable it is
				// compiled as (`$OUR::x`).
				base = Expr(kind: .variable(named), range: term.range)
			} else if case .pseudoPackage(let term) = base.kind, case .lookup(let lookup)? = CodeGenerator.staticForm(of: term),
				lookup.package.text == "OUR" || lookup.package.text == "GLOBAL",
				let named = CodeGenerator.variable(named: lookup.symbol, range: term.range), named.twigil == nil
			{
				// `OUR::<$x>`: the variable of the package, named by a key.
				if !aggregateOnly || named.sigil == .array || named.sigil == .hash {
					places.insert(term.range.lowerBound)
				}
				return
			}
			guard case .variable(let variable) = base.kind, variable.isQualified, variable.twigil == nil else {
				return
			}
			if aggregateOnly && variable.sigil != .array && variable.sigil != .hash {
				return
			}
			places.insert(base.range.lowerBound)
		}
		switch expression.kind {
		case .assignment(let assignment):
			note(assignment.target)
		case .compoundAssignment(let assignment):
			note(assignment.target)
		case .binding(let binding):
			note(binding.target)
		case .prefix(let reference, let operand), .postfix(let reference, let operand):
			if reference.symbol == "++" || reference.symbol == "--" {
				note(operand)
			}
		case .methodCallAssignment(let call):
			note(call.invocant)
		case .methodCall(let call):
			note(call.invocant, aggregateOnly: true)
		case .call(let call):
			for argument in call.arguments.arguments {
				if case .positional(let value) = argument {
					note(value, aggregateOnly: true)
				}
			}
		default:
			break
		}
	}

	// The keys with a sigil that are written out in an index, as one text
	// or as words in angle brackets. Such a key may be a variable of
	// the package whose table is indexed. An index without anything in it
	// names none.
	static func writtenVariableKeys(_ index: Expr?) -> [String] {
		var keys: [String] = []
		switch index?.kind {
		case .string(let text)?:
			keys.append(text)
		case .wordList(let list)?:
			keys.append(contentsOf: list.words)
		default:
			break
		}
		return keys.filter { key in
			guard let first = key.unicodeScalars.first else {
				return false
			}
			return Sigil(scalar: first) != nil && key.unicodeScalars.count > 1
		}
	}

	// The variables a signature that is bound where it is declared binds:
	// its own and those of the signatures behind its parameters.
	static func collectBoundVariables(of signature: Signature, into names: inout Set<String>) {
		for parameter in signature.parameters {
			if let variable = parameter.variable {
				names.insert(variable.text)
			}
			if let inner = parameter.subSignature {
				collectBoundVariables(of: inner, into: &names)
			}
		}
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
		case .use(let use):
			// The name of a module given by an expression runs with the
			// statement, in the scope around it.
			if let computed = use.computedName {
				visit(computed, reach: reach, body, each: each)
			}
		case .unit:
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
		case .integer, .decimal, .floating, .imaginary, .string, .variable, .typeName, .termName, .term, .wordList, .label, .stub:
			break
		case .stubWithMessage(_, let message):
			visit(message, reach: reach, body, each: each)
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
		case .hashComposer(let composer), .objectHashComposer(let composer):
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
			if prefix.keyword == .begin || prefix.keyword == .check {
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
		case .protoDispatch, .selfReference, .attributeVariable, .currentClass, .currentRole, .composingClass, .currentPackage, .currentModule:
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
		case .methodCallAssignment, .declarationList, .anonymousVariable, .capture, .definiteType, .coercionType,
			.enumDeclaration, .match, .whateverCode, .whateverParameter, .anonymousClass, .signatureBinding, .signatureLiteral,
			.dimensionSubscript, .typeAugmentation, .alsoTrait, .attributeGroup, .dispatchCall, .privateMethodCall,
			.trustDeclaration:
			// Kept out of this function, like the expressions of roles.
			visitLaterExpression(expression, reach: reach, body, each: each)
		case .phaser(let phaser):
			visitPhaser(phaser, reach: reach, body, each: each)
		case .pseudoPackage(let term):
			visitWalkedName(term, reach: reach, body, each: each)
		}
	}

	// What a name walked package by package contains: the expressions
	// that give its computed parts and its computed key, and the values
	// of its adverbs.
	@inline(never)
	static func visitWalkedName(_ term: PseudoPackageTerm, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		for step in term.steps {
			if case .computed(let part) = step {
				visit(part, reach: reach, body, each: each)
			}
		}
		if case .computed(let key)? = term.key {
			visit(key, reach: reach, body, each: each)
		}
		for adverb in term.adverbs {
			visit(adverb.value, reach: reach, body, each: each)
		}
	}

	/// Tells whether a phase runs when its scope is left, as a closure in
	/// a frame of its own; the others run where the scope stands.
	static func runsAtExit(_ phase: BlockPhase) -> Bool {
		switch phase {
		case .leave, .keep, .undo, .post:
			return true
		case .enter, .first, .next, .last, .pre:
			return false
		}
	}

	// What a phaser contains. One that runs at the entry of its scope or
	// with the turns of a loop runs in the frame of that scope: a
	// statement in the scope itself, a block in a scope of its own. One
	// that runs when the scope is left is a frame of its own, like a block
	// used as a value.
	@inline(never)
	static func visitPhaser(_ phaser: Phaser, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		if runsAtExit(phaser.phase) && reach != .unit && reach != .routine {
			return
		}
		switch phaser.body {
		case .statement(let statement):
			visit(statement, reach: reach, body, each: each)
		case .block(let block):
			if reach != .scope {
				visit(block.statements, reach: reach, body, each: each)
			}
		case .topicBlock(let arrow):
			visit(arrow.signature, reach: reach, body, each: each)
			visit(arrow.body.statements, reach: reach, body, each: each)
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
		if let shape = traits.shape {
			// The sizes are computed where the declaration stands.
			for dimension in shape.dimensions {
				visit(dimension, reach: reach, body, each: each)
			}
		}
		guard reach == .unit || reach == .routine else {
			return
		}
		// A condition after `where` is a function of its own, like the
		// condition of a subset.
		if let clause = traits.constraint {
			visit(clause.expression, reach: reach, body, each: each)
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
			if let shape = declaration.shape {
				for dimension in shape.dimensions {
					visit(dimension, reach: reach, body, each: each)
				}
			}
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let initial), .bind(let initial):
					visit(initial, reach: reach, body, each: each)
				}
			}
		case .dimensionSubscript(let node):
			visit(node.base, reach: reach, body, each: each)
			for dimension in node.dimensions {
				visit(dimension, reach: reach, body, each: each)
			}
			for adverb in node.adverbs {
				visit(adverb.value, reach: reach, body, each: each)
			}
		case .capture(let arguments):
			visit(arguments, reach: reach, body, each: each)
		case .definiteType(let constraint):
			if let arguments = constraint.arguments {
				visit(arguments.list, reach: reach, body, each: each)
			}
		case .coercionType(let constraint):
			// A type written with the type it takes: both are names,
			// and only the arguments of either hold expressions.
			var written: TypeConstraint? = constraint
			while let part = written {
				if let arguments = part.arguments {
					visit(arguments.list, reach: reach, body, each: each)
				}
				written = part.coercionSource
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
		case .typeAugmentation(let augmentation):
			// As for a class: the body runs where it stands, in a scope
			// of its own.
			for role in augmentation.roles {
				if let arguments = role.arguments {
					visit(arguments.list, reach: reach, body, each: each)
				}
			}
			if reach != .scope {
				visit(augmentation.body.statements, reach: reach, body, each: each)
			}
		case .signatureBinding(let binding):
			// The parameters are bound in the frame the declaration
			// stands in.
			visit(binding.signature, reach: reach, body, each: each)
			visit(binding.value, reach: reach, body, each: each)
		case .signatureLiteral(let literal):
			// A frame of its own, like a routine without a body.
			if reach == .unit {
				visit(literal.signature, reach: reach, body, each: each)
			}
		case .dispatchCall(let call):
			visit(call.invocant, reach: reach, body, each: each)
			visitCalledMethod(call.method, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .privateMethodCall(let call):
			visit(call.invocant, reach: reach, body, each: each)
			visitCalledMethod(call.method, reach: reach, body, each: each)
			visit(call.arguments, reach: reach, body, each: each)
		case .attributeGroup(let declarations):
			// `has ($.a = 5, $.b)`: the value of each attribute is a
			// frame of its own, as for an attribute declared alone.
			if reach == .unit {
				for declaration in declarations {
					if let value = declaration.defaultValue {
						visit(value.expression, reach: reach, body, each: each)
					}
				}
			}
		default:
			break
		}
	}

	// What names the method of a call with a mark, when it is computed.
	@inline(never)
	static func visitCalledMethod(_ method: CalledMethod, reach: Reach, _ body: (Expr) -> Void, each: (Statement) -> Void) {
		switch method {
		case .name:
			break
		case .text(let expression), .code(let expression):
			visit(expression, reach: reach, body, each: each)
		}
	}
}
