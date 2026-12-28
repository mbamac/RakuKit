// The code generator: what a scope does when it is left, and what lives as
// long as one entry of a scope.
//
// **Scopes with leave actions.** A scope in which `temp` or `let` is
// applied to something, or a variable is declared with `will leave`, gets
// a range of instructions with leave actions in its code object
// (`CodeBuilder.addRestoreAction`, `addLeaveAction`). The machine runs them
// whenever a frame leaves the range by being given up or cut back; code
// that leaves the range itself has to say so. The generator therefore keeps
// the open scopes of this kind (`leavingScopes`): a jump to a place that was
// made under fewer of them is `leaveTo` (`emitJumpLeaving`), and a return
// from under any is `leaveReturn` (`emitReturnLeaving`). The scope itself
// ends with `leaveTo` to the instruction behind it. A unit without any such
// scope emits none of this.
//
// What was localized is put back before any `will leave` block runs; those
// run last declared first.
//
// **Whether a scope succeeded** decides what `let` puts back. A scope has
// succeeded when it ran to its end and its last statement gave a defined
// value, which the code leaves in a register for the machine to see; the
// body of a routine or a block has also succeeded when the frame returns a
// defined value. Left any other way, by an exception, by `next` or `last`,
// by a `return` that passes through, the scope has failed.
//
// **state.** A `state` variable belongs to one clone of the block it is
// declared in, and the blocks written in a scope are cloned anew every
// time that scope is entered. So the storage of such a variable is made at
// the entry of the scope around its block, under a name no program can
// write (`emitStateHomes`), and the block finds it there like any variable
// of the code around it: in a register when the block runs in the same
// frame, as a capture when it is a closure. A block that runs many times
// during one entry of the scope around it, the body of a loop, keeps its
// variable for all of them; a closure made in a loop gets a new one in
// every turn.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Leaving

	// A jump to a place that belongs where `depth` scopes with leave
	// actions were open: from under more of them it leaves those. The
	// ranges of handlers for warnings that the jump leaves on its way lose
	// their marks first; they need nothing else.
	mutating func emitJumpLeaving(to label: Label, from depth: Int) {
		var leaves = false
		var index = leavingScopes.count - 1
		while index >= depth && index >= 0 {
			if let mark = leavingScopes[index].warningMark {
				builder.emit(.loadNil, mark)
			} else {
				leaves = true
			}
			index -= 1
		}
		if leaves {
			builder.emitLeave(to: label)
		} else {
			builder.emitJump(to: label)
		}
	}

	// The end of the frame with a value, where the code stands: from under
	// a scope with leave actions those run first. A mark needs no care:
	// it goes with the frame.
	mutating func emitReturnLeaving(_ value: Register) {
		if innermostLeavingScope == nil {
			builder.emit(.ret, value)
		} else {
			builder.emitLeaveReturn(value)
		}
	}

	// The innermost open scope with leave actions, as an index of
	// `leavingScopes`; nil when there is none. The entries that only keep
	// the mark of a handler for warnings are passed over.
	var innermostLeavingScope: Int? {
		leavingScopes.lastIndex(where: { $0.warningMark == nil })
	}

	// MARK: Handlers for warnings

	// Starts the range of a handler for warnings, `quietly` or a scope
	// with a `CONTROL` block: a register of the frame gets the mark that
	// tells native code the handler is in force
	// (`Runtime.warningScopeMark`). Native code does not know which
	// instruction of the frame called it, so the range of the handler
	// alone tells it nothing.
	//
	// The first instruction emitted here belongs to the range: bind the
	// label of its start before the call. The mark is taken out by
	// `closeWarningRange` at the end of the range, by `emitJumpLeaving`
	// for a jump out of it, and by the machine when the frame is cut back
	// to a place outside of it.
	//
	// The register is one no other range of the function has had for its
	// mark. Registers are reused once a scope is over, and native code
	// tells the ranges by the register alone: a range that is over, with
	// the same register, would be found in force as well, and its handler
	// stands in front of those of later ranges. Every range that is over
	// has its handler in the table by now; the registers passed over are
	// given back with the rest of the scope's.
	mutating func openWarningRange(at position: Int, _ runtime: inout Runtime) throws -> Register {
		var mark = try allocate(at: position)
		while builder.isWarningMark(mark) {
			mark = try allocate(at: position)
		}
		let pooled = builder.constant(rooted: runtime.warningScopeMark)
		builder.emit(.loadConst, mark, pooled)
		leavingScopes.append(LeavingScope(list: mark, phasers: mark, phaserCount: 0, warningMark: mark))
		return mark
	}

	// Ends the range `openWarningRange` started. The instruction emitted
	// here lies behind the range: bind the label of its end before the
	// call.
	mutating func closeWarningRange(_ mark: Register) {
		leavingScopes.removeLast()
		builder.emit(.loadNil, mark)
	}

	// The statements of a scope that has something to do when it is left;
	// see the head of this file. The registers taken here are given back
	// by whoever entered the scope, with everything else of it.
	//
	// The phasers of the scope are laid out around its statements; see
	// the head of `CodeGenerator+Phasers.swift`.
	@inline(never)
	mutating func emitLeavingScopeBody(
		_ statements: [Statement],
		_ needs: TreeSurvey.LeavingNeeds,
		isLoopBody: Bool,
		into target: Register,
		succeedAt: Label?,
		_ runtime: inout Runtime
	) throws {
		let position = statements.first?.range.lowerBound ?? 0
		// What the caller said about the value of the scope, before the
		// phasers emitted in front of the statements use the word up.
		let valueWasUnread = valueIsUnread
		// A jump out of the statements would pass the leave actions by.
		handlerCaughtTarget = nil
		let phases = PhaserPlan(needs.phasers, isLoopBody: isLoopBody && !loops.isEmpty)
		// A check made before the scope stands in front of everything of
		// it: when it fails, nothing of the scope has happened.
		for phaser in phases.pre {
			try emitPhaserCheck(phaser, &runtime)
		}
		let list = try allocate(at: position)
		builder.emit(.loadNil, list)
		var outcome: Register?
		if needs.usesLet || phases.asksOutcome || needs.leavePhasers > 0 {
			// Nothing defined until the scope has run to its end. A check
			// made after the scope is handed this when the scope did not
			// get there.
			let register = try allocate(at: position)
			if phases.post.isEmpty {
				builder.emit(.loadNil, register)
			} else {
				let undefined = builder.constant(typeObject: .mu)
				builder.emit(.loadConst, register, undefined)
			}
			outcome = register
		}
		// A scope is entered again and again, in a loop for one; a closure
		// left from an earlier time must not run for this one.
		var phasers = list
		if needs.leavePhasers > 0 {
			phasers = try allocate(needs.leavePhasers, at: position)
			var index = 0
			while index < needs.leavePhasers {
				builder.emit(.loadNil, phasers.advanced(by: index))
				index += 1
			}
		}
		// The body of the code object is the one program scope open in
		// this function.
		var programScopes = 0
		for scope in scopeChain where scope.rawValue >= 0 {
			programScopes += 1
		}
		// The registers of the closures that run when the scope is left,
		// and the cells of the values `ENTER` phasers give.
		let exits = try emitPhaserHomes(phases, at: position, &runtime)
		let start = builder.newLabel()
		let end = builder.newLabel()
		builder.bind(start)
		// The closures exist from the entry on: whatever ends the scope,
		// an exception at its entry included, finds them.
		try emitExitClosures(exits, &runtime)
		leavingScopes.append(LeavingScope(list: list, phasers: phasers, phaserCount: needs.leavePhasers))
		try emitEntryPhasers(phases, at: position, &runtime)
		// A place the caller wants a `when` of the scope to go on at lies
		// outside of the range: the `when` goes to a place inside, which
		// leaves the scope for it.
		var inner: Label?
		if succeedAt != nil {
			inner = builder.newLabel()
		}
		// A closure that asks how the scope ended looks at its value
		// before anybody else does: a `Failure` nobody reads is thrown
		// behind the scope, when the closures have run, and not by the
		// last statement.
		let sinksBehind = valueWasUnread && outcome != nil
		valueIsUnread = valueWasUnread && !sinksBehind
		if phases.next.isEmpty {
			try emitPlainScopeBody(statements, into: target, succeedAt: inner, &runtime)
		} else {
			try emitBodyWithNextPhasers(statements, phases, into: target, succeedAt: inner, &runtime)
		}
		valueIsUnread = false
		let scope = leavingScopes.removeLast()
		// The value of a unit is no value for its own scope, whoever
		// reads it afterwards: the scope ends like one that gave nothing
		// defined. A text compiled while a program runs is a block of
		// that program and ends like one.
		let endsWithoutValue = !isEvaluatedText && compileTimeScope == nil && enclosing.isEmpty && programScopes == 1
		if let outcome, !endsWithoutValue {
			builder.emit(.move, outcome, target)
		}
		builder.emitLeave(to: end)
		if let inner, let succeedAt {
			builder.bind(inner)
			if let outcome {
				builder.emit(.move, outcome, target)
			}
			builder.emitLeave(to: succeedAt)
		}
		builder.bind(end)
		// What a leave action throws when the scope runs off its end is
		// thrown at the instruction the scope ends in front of. That has
		// to be one of the code around the scope, so that a handler
		// whose range ends right behind the scope still covers it; this
		// one does nothing else.
		builder.emit(.move, target, target)
		if sinksBehind, let last = statements.last, mayLeaveFailure(last) {
			try emitSink(target, of: last, &runtime)
		}
		if !phases.last.isEmpty {
			try emitLastPhasers(phases, &runtime)
		}
		// In the order they run: what was localized is put back, then the
		// closures, the one written last first, then the checks made
		// after the scope, the same way.
		let isFrameScope = programScopes == 1
		if needs.localizes {
			builder.addRestoreAction(from: start, to: end, list: list, outcome: outcome, isFrameScope: isFrameScope)
		}
		var actions: [(closure: Register, argument: Register?, flags: LeaveInfo.Flags, position: Int)] = []
		for action in scope.actions {
			actions.append((closure: action.closure, argument: action.argument, flags: action.flags, position: action.position))
		}
		for exit in exits where exit.phaser.phase != .post {
			actions.append((closure: exit.closure, argument: nil, flags: exit.flags, position: exit.phaser.keywordRange.lowerBound))
		}
		// One block written after a list of variables stands at one place
		// for all of them; their closures lie in the order of the list.
		actions.sort { $0.position != $1.position ? $0.position > $1.position : $0.closure.index > $1.closure.index }
		for exit in exits.reversed() where exit.phaser.phase == .post {
			actions.append((closure: exit.closure, argument: nil, flags: exit.flags, position: exit.phaser.keywordRange.lowerBound))
		}
		for action in actions {
			var flags = action.flags
			let dependsOnOutcome = !flags.isDisjoint(with: [.onSuccess, .onFailure, .passesOutcome])
			if dependsOnOutcome && isFrameScope {
				flags.insert(.frameScope)
			}
			builder.addLeaveAction(
				from: start,
				to: end,
				running: action.closure,
				passing: action.argument,
				outcome: dependsOnOutcome ? outcome : nil,
				flags: flags
			)
		}
	}

	// MARK: temp and let

	// `temp target`, `let target`: what the target holds now is noted in
	// the list of the innermost scope, and put back when that scope is
	// left. The value of the term is the target itself.
	//
	// An element named by one index is handed over as what is indexed and
	// the index, so that an element that does not exist yet can be taken
	// away again; everything else as what the expression gives.
	@inline(never)
	mutating func emitLocalized(_ localized: Localized, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let innermost = innermostLeavingScope else {
			throw notYetImplemented("'\(localized.keyword.rawValue)' outside of the statements of a block", at: position)
		}
		let scope = leavingScopes[innermost]
		let isLet = localized.keyword == .let
		let mark = nextRegister
		var element: (subscripted: Subscript, index: Expr)?
		if case .subscripted(let subscripted) = localized.target.kind, let index = subscripted.index, subscripted.adverbs.isEmpty {
			element = (subscripted: subscripted, index: index)
			if case .wordList(let list) = index.kind, list.words.isEmpty {
				// Empty angle brackets stand for the whole thing.
				element = nil
			}
		}
		// The list of the scope, then the arguments.
		let window = try allocate(element == nil ? 3 : 4, at: position)
		setLine(position)
		builder.emit(.move, window, scope.list)
		builder.emitCallNative(runtime.intrinsics.restoreList, window, argumentCount: 1)
		builder.emit(.move, scope.list, window)
		if let element {
			try emitExpression(element.subscripted.base, into: window.advanced(by: 1), &runtime)
			let isPositional = element.subscripted.kind == .positional
			if isPositional {
				try emitValue(element.index, into: window.advanced(by: 2), &runtime)
			} else {
				// As it is: a list of keys asks for a list of elements,
				// which is no container.
				try emitExpression(element.index, into: window.advanced(by: 2), &runtime)
			}
			builder.emitLoadBool(window.advanced(by: 3), isLet)
			setLine(position)
			builder.emit(.move, window, scope.list)
			let native = isPositional ? runtime.intrinsics.localizeAtPosition : runtime.intrinsics.localizeAtKey
			builder.emitCallNative(native, window, argumentCount: 4)
		} else {
			try emitLocalizedTarget(localized.target, into: window.advanced(by: 1), &runtime)
			builder.emitLoadBool(window.advanced(by: 2), isLet)
			setLine(position)
			builder.emit(.move, window, scope.list)
			builder.emitCallNative(runtime.intrinsics.localize, window, argumentCount: 3)
		}
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: will

	// `will leave { … }` on a declared variable: the block becomes a
	// closure in a register of the scope the declaration stands in, and a
	// leave action of that scope, called with the variable itself.
	@inline(never)
	mutating func emitVariablePhaser(_ phaser: VariablePhaser, of variable: Variable, _ runtime: inout Runtime) throws {
		let position = phaser.keywordRange.lowerBound
		// A block that runs when the scope is left, always or by how the
		// scope ended. The phases of the entry and of loops are phasers
		// of the scope, laid out with the ones written as statements
		// (`TreeSurvey.scopePhaser`): nothing happens where the
		// declaration stands.
		var flags: LeaveInfo.Flags = []
		switch phaser.phase.blockPhase {
		case .leave?:
			break
		case .keep?:
			flags = [.onSuccess]
		case .undo?:
			flags = [.onFailure]
		case .enter?, .first?, .next?, .last?, .pre?:
			return
		default:
			throw notYetImplemented("Variable trait 'will \(phaser.phase.rawValue) {...}'", at: position)
		}
		guard let index = innermostLeavingScope else {
			throw notYetImplemented("'will leave' outside of the statements of a block", at: position)
		}
		let scope = leavingScopes[index]
		guard scope.usedPhasers < scope.phaserCount else {
			throw internalError("A scope has more 'will leave' blocks than it was entered for", at: position)
		}
		// The action is called with what the register of the variable
		// holds when the scope is left: the register has to be one of
		// this frame, and hold the variable itself.
		guard let home = CodeGenerator.localRegister(variable.text, scopeChain, variableRegisters), !isBoxed(variable.text) else {
			throw notYetImplemented("'will leave' on the variable '\(variable.text)'", at: position)
		}
		let closure = scope.phasers.advanced(by: scope.usedPhasers)
		let function = try compileFunction(
			kind: .block,
			name: "",
			body: phaser.block.body,
			signature: phaser.block.signature,
			closureType: .block,
			&runtime
		)
		setLine(position)
		emitClosure(function, into: closure)
		leavingScopes[index].usedPhasers += 1
		leavingScopes[index].actions.append((closure: closure, argument: home, flags: flags, position: position))
	}

	// MARK: Types narrowed by :D and :U on variables

	// What the type a variable is declared with asks about a value being
	// defined.
	static func descriptorDefinedness(of type: TypeConstraint) -> ParameterInfo.Definedness {
		switch type.definedness {
		case .defined?:
			return .defined
		case .undefined?:
			return .undefined
		case .any?, nil:
			return .any
		}
	}

	// MARK: state

	// The name the storage of a `state` variable is found under in the
	// scope around its block. No variable of a program has a space in its
	// name.
	static func stateHomeName(_ name: String, in scope: ScopeID) -> String {
		"state \(scope.rawValue) \(name)"
	}

	// The same for a `state` variable without a name, which is told from
	// others by where it is declared.
	static func stateHomeName(anonymousAt position: Int) -> String {
		"state at \(position)"
	}

	// The name of the cell that tells whether the initializer of the
	// `state` declaration at a position has run.
	static func stateGuardName(at position: Int) -> String {
		"state once \(position)"
	}

	// Makes, at the entry of a scope, the storage of the `state` variables
	// of the blocks written in it, and the cell that lets an initializer
	// run once; see the head of this file. Each gets a register of the
	// scope under its name, so the blocks reach it like any variable.
	@inline(never)
	mutating func emitStateHomes(
		of statements: [Statement],
		in scope: ScopeID,
		into registers: inout [String: Register],
		at position: Int,
		_ runtime: inout Runtime
	) throws {
		guard stateIsDeclared else {
			return
		}
		if case .constraint? = environment.kind(of: scope) {
			// A condition is entered once for every value it is asked
			// about; what its blocks keep belongs to the scope the
			// condition is written in, which makes it.
			return
		}
		for site in TreeSurvey.stateSites(inBlocksOf: statements) {
			if !site.name.isEmpty {
				if let type = site.type, type.native != nil, site.sigil != .array {
					throw notYetImplemented("A state variable of a native type", at: type.range.lowerBound)
				}
				var key = CodeGenerator.stateHomeName(site.name, in: site.scope)
				if let declared = site.anonymousAt {
					key = CodeGenerator.stateHomeName(anonymousAt: declared)
				}
				if registers[key] == nil {
					let home = try allocate(at: position)
					registers[key] = home
					if let shape = site.shape, site.sigil == .array {
						// `state @a[3]`: one array with the shape for all
						// the times the block is entered.
						try emitShapedArray(type: site.type, name: site.name, shape, into: home, at: position, &runtime)
					} else if let container = site.containerType {
						try emitStateContainerOfType(container, into: home, at: position, &runtime)
					} else if let keyType = site.keyType {
						// `state %h{Any}`: a hash that keeps its keys as
						// objects.
						try emitKeyTypedHash(keyType, values: site.type, name: site.name, into: home, at: position, &runtime)
					} else {
						try emitFreshContainer(sigil: site.sigil, type: site.type, name: site.name, into: home, at: position, &runtime)
					}
				}
			}
			if let guarded = site.initializedAt {
				let key = CodeGenerator.stateGuardName(at: guarded)
				if registers[key] == nil {
					let flag = try allocate(at: position)
					registers[key] = flag
					let cell = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "")
					builder.emit(.newScalar, flag, cell)
				}
			}
		}
	}

	// The home of a `state` variable, or the cell that tells whether its
	// initializer has run, as the code that declares the variable reaches
	// it. When that code is a closure and the home lies in the code around
	// it, the home is one of the values the closure captured: it is marked
	// as belonging to the closure, so that a clone of the closure starts
	// with a home of its own. Only the list of captures of a code object
	// that declares a `state` variable is touched; no instruction differs,
	// and no other code object changes.
	mutating func renewOnClone(_ location: Location) {
		if case .capture(let index) = location {
			builder.renewCaptureOnClone(index)
		}
	}

	// Emits the test that lets the code up to the label it returns run
	// once for the clone of the block the `state` declaration at
	// `position` stands in: the first time it is reached.
	mutating func emitStateOnceGuard(at position: Int, _ runtime: inout Runtime) throws -> Label {
		guard let location = locate(CodeGenerator.stateGuardName(at: position)) else {
			// No scope around the block: once for the code object.
			return try emitOnceGuard(at: position, &runtime)
		}
		renewOnClone(location)
		let mark = nextRegister
		let holder = try allocate(at: position)
		let seen = try allocate(at: position)
		let skip = builder.newLabel()
		emitLoad(location, into: holder)
		builder.emit(.decont, seen, holder)
		builder.emitJump(.jumpIfTrue, seen, to: skip)
		builder.emitLoadBool(seen, true)
		builder.emit(.assign, holder, seen)
		release(to: mark)
		return skip
	}

	// MARK: A block under a statement modifier

	// The statement a block under a modifier stands for: `{ … } if $x` is
	// `if $x { … }`, `-> $i { … } for @a` is `for @a -> $i { … }`. The
	// block runs where it stands, and is handed what the statement hands
	// its block: the value of the condition, the topic, the elements.
	//
	// Nil for a statement that is no block, and under a modifier that
	// does not run a block (`StatementModifierKeyword.runsBlockBody`).
	func statementRunningBlock(of modified: ModifiedStatement) -> Statement? {
		var signature: Signature?
		let block: Block
		switch modified.body.kind {
		case .block(let bare):
			block = bare
		case .expression(let expression):
			guard case .arrowBlock(let arrow) = expression.kind else {
				return nil
			}
			block = arrow.body
			signature = arrow.signature
		default:
			return nil
		}
		let range = modified.body.range
		if let condition = modified.condition {
			guard condition.keyword.runsBlockBody else {
				return nil
			}
			let keyword: ConditionalKeyword
			switch condition.keyword {
			case .if:
				keyword = .if
			case .unless:
				keyword = .unless
			case .with:
				keyword = .with
			case .without:
				keyword = .without
			case .while, .until, .for, .given, .when:
				return nil
			}
			let branch = ConditionalBranch(keyword: keyword, condition: condition.expression, signature: signature, body: block, range: range)
			let conditional = Statement(kind: .conditional(Conditional(branches: [branch], elseBlock: nil)), range: range)
			guard let loop = modified.loop else {
				return conditional
			}
			// The loop goes on governing the statement, turn by turn.
			return Statement(kind: .modified(ModifiedStatement(body: conditional, condition: nil, loop: loop)), range: range)
		}
		guard let loop = modified.loop, loop.keyword.runsBlockBody else {
			return nil
		}
		switch loop.keyword {
		case .for:
			return Statement(kind: .forLoop(ForLoop(source: loop.expression, signature: signature, body: block)), range: range)
		case .while, .until:
			let keyword: LoopKeyword = loop.keyword == .while ? .while : .until
			return Statement(
				kind: .whileLoop(
					WhileLoop(keyword: keyword, condition: loop.expression, testsAfterBody: false, signature: signature, body: block)),
				range: range)
		case .given:
			return Statement(
				kind: .given(GivenStatement(topic: loop.expression, signature: signature, body: block, keywordRange: loop.keywordRange)),
				range: range)
		case .if, .unless, .with, .without, .when:
			return nil
		}
	}
}
