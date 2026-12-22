// The code generator: phasers of blocks and loops.
//
// A scope in which a phaser is written is emitted by
// `emitLeavingScopeBody`, like a scope with `temp` or `will leave`; a scope
// without one is its statements and nothing else. The phasers are laid out
// around the statements:
//
//         PRE checks, in the order written
//     start:                          the range of the leave actions
//         closures of LEAVE, KEEP, UNDO and POST
//         FIRST, when no turn of the loop has started yet
//         ENTER, in the order written
//         statements                  the range of CATCH and CONTROL
//     next:
//         NEXT, the one written last first
//         leave to end
//     end:
//         LAST, out of line, the one written last first
//
// **In line.** `PRE`, `FIRST`, `ENTER`, `NEXT` and `LAST` are code of the
// frame of their scope: they see its registers and allocate nothing. They
// stand outside of the range of the scope's own `CATCH`, so what they
// throw is not that block's to catch. A failed `PRE` stands in front of
// the range of leave actions too: nothing of the scope has happened.
//
// **Closures.** `LEAVE`, `KEEP`, `UNDO` and `POST` are leave actions
// (`LeaveInfo`), each a closure made at the entry of the scope, so that
// whatever ends the scope finds it. The machine picks `KEEP` or `UNDO` by
// how the scope ended and hands `KEEP` and `POST` the value it ended with.
// A `POST` is a function that runs the condition and fails when it is not
// true.
//
// **Loops.** `NEXT` stands in front of the end of the body's scope, so it
// runs before the leave actions of the turn; a `next` written in the body
// jumps there, and one thrown from further in arrives there through a
// handler of the body's range. `last`, `redo`, a return and an exception
// pass it by. `FIRST` and `LAST` ask whether a turn of the loop has
// started: a register of the loop, cleared in front of the loop
// (`beginLoopValues`) and set by the body, only in a unit that writes one
// of the two. `LAST` is emitted in the scope of the body, out of the way
// of its turns, and the code behind the loop goes there and back when a
// turn has run (`emitFinishedLoopPhases`): a `last`, however it arrives,
// and the end of the loop both pass that place.
//
// In a block that is not the body of a loop, `FIRST` runs the first time
// the code object is entered, and `NEXT` and `LAST` never.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	/// The phasers of one scope, by when they run.
	struct PhaserPlan {
		var pre: [Phaser] = []
		var enter: [TreeSurvey.PhaserSite] = []
		var first: [Phaser] = []
		/// Empty in a scope that is not the body of a loop.
		var next: [Phaser] = []
		var last: [Phaser] = []
		/// `LEAVE`, `KEEP`, `UNDO` and `POST`, in source order.
		var exits: [Phaser] = []
		let isLoopBody: Bool

		init(_ sites: [TreeSurvey.PhaserSite], isLoopBody: Bool) {
			self.isLoopBody = isLoopBody
			for site in sites {
				switch site.phaser.phase {
				case .pre:
					pre.append(site.phaser)
				case .enter:
					enter.append(site)
				case .first:
					first.append(site.phaser)
				case .next:
					if isLoopBody {
						next.append(site.phaser)
					}
				case .last:
					if isLoopBody {
						last.append(site.phaser)
					}
				case .leave, .keep, .undo, .post:
					exits.append(site.phaser)
				}
			}
		}

		/// The checks made after the scope.
		var post: [Phaser] {
			exits.filter { $0.phase == .post }
		}

		/// Whether a closure of the scope depends on how the scope ended.
		var asksOutcome: Bool {
			exits.contains { $0.phase != .leave }
		}
	}

	/// A phaser that runs when its scope is left: the register of its
	/// closure and what the machine is told about it.
	struct ExitPhaser {
		let phaser: Phaser
		let closure: Register
		let flags: LeaveInfo.Flags
	}

	// The name the value of the `ENTER` phaser at a position is kept
	// under in its scope. No variable of a program has a space in its
	// name.
	static func phaserValueName(at position: Int) -> String {
		"phaser value \(position)"
	}

	// MARK: The parts of a scope

	// The registers of the closures that run when the scope is left, each
	// cleared, and a cell for the value of every `ENTER` that is read
	// where it stands. The cell is a container and not a bare register:
	// the term may stand in a closure that is made before the phaser has
	// run.
	@inline(never)
	mutating func emitPhaserHomes(_ phases: PhaserPlan, at position: Int, _ runtime: inout Runtime) throws -> [ExitPhaser] {
		var exits: [ExitPhaser] = []
		for phaser in phases.exits {
			let closure = try allocate(at: position)
			// A scope is entered again and again; a closure left from an
			// earlier time must not run for this one.
			builder.emit(.loadNil, closure)
			var flags: LeaveInfo.Flags = []
			switch phaser.phase {
			case .keep:
				flags = [.onSuccess, .passesOutcome]
			case .undo:
				flags = [.onFailure]
			case .post:
				flags = [.isPost, .passesOutcome]
			default:
				break
			}
			exits.append(ExitPhaser(phaser: phaser, closure: closure, flags: flags))
		}
		// Also for a phaser that is a statement by itself: as the last
		// statement of its block it is the value of the block.
		for site in phases.enter {
			guard let scope = innermostProgramScope else {
				continue
			}
			let cell = try allocate(at: position)
			let descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: "")
			builder.emit(.newScalar, cell, descriptor)
			let name = CodeGenerator.phaserValueName(at: site.phaser.keywordRange.lowerBound)
			variableRegisters[scope, default: [:]][name] = cell
		}
		return exits
	}

	// Makes the closures of the phasers that run when the scope is left.
	@inline(never)
	mutating func emitExitClosures(_ exits: [ExitPhaser], _ runtime: inout Runtime) throws {
		for exit in exits {
			let position = exit.phaser.keywordRange.lowerBound
			let function: CompiledFunction
			switch exit.phaser.body {
			case .block(let block):
				// A block without a signature: called without an
				// argument, its topic is that of the code around it.
				function = try compileFunction(kind: .block, name: "", body: block, signature: nil, closureType: .block, &runtime)
			case .statement(let statement):
				function = try compileDetachedStatement(statement, name: exit.phaser.phase.rawValue, at: position, &runtime)
			case .topicBlock(let arrow):
				if exit.phaser.phase == .post {
					function = try compilePostCheck(exit.phaser, arrow, &runtime)
				} else {
					function = try compileFunction(
						kind: .block, name: "", body: arrow.body, signature: arrow.signature, closureType: .block, &runtime)
				}
			}
			setLine(position)
			emitClosure(function, into: exit.closure)
		}
	}

	// A `POST` as a function of one argument, the value its scope ended
	// with: the condition runs with that value as its topic, and the
	// function fails when the condition is not true.
	@inline(never)
	mutating func compilePostCheck(_ phaser: Phaser, _ arrow: ArrowBlock, _ runtime: inout Runtime) throws -> CompiledFunction {
		let position = phaser.keywordRange.lowerBound
		beginFunction(kind: .block, name: phaser.phase.rawValue, parameterCount: 1, closureType: .block, at: position)
		defer { endFunction() }
		builder.declareParameter(0, ParameterInfo(name: "$_", type: .mu))
		let result = try allocate(at: position)
		try emitDetachedEntry(arrow.body.statements, at: position, &runtime)
		builder.emit(.loadNil, result)
		// The topic is the argument itself, as it was handed over.
		try emitBlock(arrow.body, placing: ["$_": Register(0)], into: result, &runtime)
		try emitCheckFailure(phaser, unless: result, at: position, &runtime)
		builder.emit(.decont, result, result)
		builder.emit(.ret, result)
		let made = try builder.finish(&runtime)
		runtime.heap.protect(.object(made))
		return CompiledFunction(code: made, captureNames: captureNames)
	}

	// The code of a phaser that runs in the frame of its scope, where the
	// generator stands; its value goes to `target`.
	@inline(never)
	mutating func emitInlinePhaser(_ phaser: Phaser, into target: Register, _ runtime: inout Runtime) throws {
		let outerBlockIsUnread = blockValueIsUnread
		defer { blockValueIsUnread = outerBlockIsUnread }
		setLine(phaser.keywordRange.lowerBound)
		switch phaser.body {
		case .block(let block):
			blockValueIsUnread = false
			try emitBlock(block, into: target, &runtime)
		case .topicBlock(let arrow):
			blockValueIsUnread = false
			try emitBlock(arrow.body, into: target, &runtime)
		case .statement(let statement):
			// The statement is not one of a list: nobody has said yet
			// what becomes of the value of the blocks it runs.
			blockValueIsUnread = blocksAreUnread(in: statement, unread: false, listIsUnread: false)
			builder.emit(.loadNil, target)
			try emitStatement(statement, into: target, &runtime)
		}
	}

	// Emits the call that fails a check (`PRE`, `POST`) unless the value
	// in a register is true.
	@inline(never)
	mutating func emitCheckFailure(_ phaser: Phaser, unless value: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.phaserCheckRoutineName) else {
			throw notYetImplemented("The phaser '\(phaser.phase.rawValue)'", at: position)
		}
		let passed = builder.newLabel()
		builder.emitJump(.jumpIfTrue, value, to: passed)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		let word = builder.constant(string: phaser.phase.rawValue)
		builder.emit(.loadConst, window, word)
		let text = builder.constant(string: phaser.conditionText ?? "")
		builder.emit(.loadConst, window.advanced(by: 1), text)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
		builder.bind(passed)
	}

	// A `PRE`: the condition where the scope starts, and the failure when
	// it is not true.
	@inline(never)
	mutating func emitPhaserCheck(_ phaser: Phaser, _ runtime: inout Runtime) throws {
		let position = phaser.keywordRange.lowerBound
		let mark = nextRegister
		let value = try allocate(at: position)
		try emitInlinePhaser(phaser, into: value, &runtime)
		try emitCheckFailure(phaser, unless: value, at: position, &runtime)
		release(to: mark)
	}

	// `FIRST` and `ENTER`, in front of the statements of the scope.
	@inline(never)
	mutating func emitEntryPhasers(_ phases: PhaserPlan, at position: Int, _ runtime: inout Runtime) throws {
		var flag: Register?
		if phases.isLoopBody {
			flag = loops.last?.phaseFlag
		}
		if !phases.first.isEmpty || (flag != nil && !phases.last.isEmpty) {
			var skip: Label?
			if let flag {
				if !phases.first.isEmpty {
					let label = builder.newLabel()
					builder.emitJump(.jumpIfTrue, flag, to: label)
					skip = label
				}
				// A turn has started: what `LAST` asks about.
				builder.emitLoadBool(flag, true)
			} else if let first = phases.first.first {
				// No loop to ask: once for the code object.
				skip = try emitOnceGuard(at: first.keywordRange.lowerBound, &runtime)
			}
			for phaser in phases.first {
				let firstPosition = phaser.keywordRange.lowerBound
				let mark = nextRegister
				let scratch = try allocate(2, at: firstPosition)
				try emitInlinePhaser(phaser, into: scratch, &runtime)
				// The value outlives the turn it was computed in: it is
				// kept in a cell the code holds as a constant, for the
				// term to read wherever it stands.
				let cell = runtime.makeScalar(descriptor: runtime.core.defaultDescriptor)
				runtime.heap.protect(cell)
				firstValueCells[firstPosition] = cell
				let pooled = builder.constant(rooted: cell)
				builder.emit(.decont, scratch, scratch)
				builder.emit(.loadConst, scratch.advanced(by: 1), pooled)
				builder.emit(.assign, scratch.advanced(by: 1), scratch)
				release(to: mark)
			}
			if let skip {
				builder.bind(skip)
			}
		}
		for site in phases.enter {
			let enterPosition = site.phaser.keywordRange.lowerBound
			let mark = nextRegister
			let value = try allocate(at: enterPosition)
			try emitInlinePhaser(site.phaser, into: value, &runtime)
			let name = CodeGenerator.phaserValueName(at: enterPosition)
			if let cell = CodeGenerator.localRegister(name, scopeChain, variableRegisters) {
				// The value, without its container, for the term to read.
				builder.emit(.decont, value, value)
				builder.emit(.assign, cell, value)
			}
			release(to: mark)
		}
	}

	// The statements of the body of a loop that has `NEXT` phasers, and
	// the phasers behind them. While the statements are emitted, a `next`
	// written among them goes to the phasers; one thrown from a frame
	// further in gets there through a handler of the range.
	@inline(never)
	mutating func emitBodyWithNextPhasers(
		_ statements: [Statement],
		_ phases: PhaserPlan,
		into target: Register,
		succeedAt: Label?,
		_ runtime: inout Runtime
	) throws {
		let index = loops.count - 1
		guard index >= 0 else {
			try emitPlainScopeBody(statements, into: target, succeedAt: succeedAt, &runtime)
			return
		}
		let nextLabel = builder.newLabel()
		let bodyStart = builder.newLabel()
		let bodyEnd = builder.newLabel()
		loops[index].nextPhase = (label: nextLabel, leavingDepth: leavingScopes.count)
		builder.bind(bodyStart)
		try emitPlainScopeBody(statements, into: target, succeedAt: succeedAt, &runtime)
		builder.bind(bodyEnd)
		loops[index].nextPhase = nil
		builder.bind(nextLabel)
		for phaser in phases.next.reversed() {
			let mark = nextRegister
			let scratch = try allocate(at: phaser.keywordRange.lowerBound)
			try emitInlinePhaser(phaser, into: scratch, &runtime)
			release(to: mark)
		}
		// In front of the handlers of the loop itself, which are added
		// when the loop is complete.
		var label: Constant?
		if let object = loops[index].label {
			label = builder.constant(rooted: object)
		}
		builder.addLoopHandler(from: bodyStart, to: bodyEnd, target: nextLabel, categories: .next, label: label)
	}

	// The `LAST` phasers of the body of a loop: emitted here, in the
	// scope of the body, where its names mean what they mean in the body,
	// and out of the way of the turns. The code behind the loop comes
	// here when a turn has run.
	@inline(never)
	mutating func emitLastPhasers(_ phases: PhaserPlan, _ runtime: inout Runtime) throws {
		let index = loops.count - 1
		guard index >= 0, loops[index].phaseFlag != nil, loops[index].lastPhase == nil else {
			return
		}
		let over = builder.newLabel()
		let section = builder.newLabel()
		let resume = builder.newLabel()
		builder.emitJump(to: over)
		builder.bind(section)
		for phaser in phases.last.reversed() {
			let mark = nextRegister
			let scratch = try allocate(at: phaser.keywordRange.lowerBound)
			try emitInlinePhaser(phaser, into: scratch, &runtime)
			release(to: mark)
		}
		builder.emitJump(to: resume)
		builder.bind(over)
		loops[index].lastPhase = (section: section, resume: resume)
	}

	// Behind a loop: when a turn of it has run, its `LAST` phasers run
	// now. Every way out of the loop passes here, the end of its turns
	// and a `last` alike. A loop without such phasers emits nothing.
	mutating func emitFinishedLoopPhases() {
		guard let finished = finishedLoopPhases.last, finished.depth == enclosing.count else {
			return
		}
		finishedLoopPhases.removeLast()
		builder.emitJump(.jumpIfTrue, finished.flag, to: finished.section)
		builder.bind(finished.resume)
	}

	// MARK: use fatal

	// Behind a call that stands where a `Failure` counts as thrown
	// (`use fatal` in force, or a `try` around it in the text): when the
	// value is not defined, a routine looks at it and throws the exception
	// of an unhandled `Failure`. A defined value passes with one test.
	//
	// The operand of a test of truth or definedness is left alone: the
	// test is what handles a `Failure`. The pragma is asked once per
	// call, here, while compiling; code outside of its reach gets nothing.
	@inline(never)
	mutating func emitFatalCheck(_ expression: Expr, _ value: Register, _ runtime: inout Runtime) throws {
		switch expression.kind {
		case .call, .methodCall, .invocation:
			break
		case .subscripted:
			// A subscript answers an index that points at no element with
			// a `Failure`, and with adverbs it is a call of the routine of
			// the brackets, which answers adverbs that do not go together
			// the same way. The target of an assignment does not come
			// past here: it is read by code of its own.
			break
		case .infix(let reference, _, _):
			// The operators that answer a division by zero with a
			// `Failure`.
			guard CodeGenerator.failingOperators.contains(reference.canonicalSymbol) else {
				return
			}
		default:
			return
		}
		let position = expression.range.lowerBound
		if position == fatalExemptPosition {
			return
		}
		let said = environment.usesFatal ? environment.fatalState(from: lexicalScope, at: position) : nil
		guard said ?? (tryDepth > 0), let native = runtime.findRoutine(Runtime.fatalRoutineName) else {
			return
		}
		let passed = builder.newLabel()
		builder.emitJump(.jumpIfDefined, value, to: passed)
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, value)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		release(to: mark)
		builder.bind(passed)
	}

	static let failingOperators: Set<String> = ["div", "mod", "%"]

	// The words and operators that only ask whether their operand is true
	// or defined: a `Failure` there counts as looked at, not as thrown.
	static let truthPrefixes: Set<String> = ["?", "!", "so", "not"]

	// Notes the operand of an expression that only asks about truth or
	// definedness, so that the check of `use fatal` passes it by
	// (`emitFatalCheck`). The operand is named by where it starts, like
	// the condition of `if`.
	@inline(never)
	mutating func noteFatalExemption(_ expression: Expr) {
		switch expression.kind {
		case .prefix(let reference, let operand):
			if CodeGenerator.truthPrefixes.contains(reference.canonicalSymbol) {
				fatalExemptPosition = operand.range.lowerBound
			}
		case .ternary(let ternary):
			fatalExemptPosition = ternary.condition.range.lowerBound
		case .call(let call):
			let name = call.name.text
			if name == "defined" || name == "so" || name == "not", call.arguments.arguments.count == 1,
				case .positional(let operand) = call.arguments.arguments[0]
			{
				fatalExemptPosition = operand.range.lowerBound
			}
		default:
			break
		}
	}

	// `Failure.new` written without arguments: the `Failure` carries the
	// exception in the `$!` of the code it stands in, when that holds one.
	// Returns false, having emitted nothing, for any other call.
	@inline(never)
	mutating func emitFailureFromError(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard case .typeName(let name) = call.invocant.kind, name.text == "Failure",
			let native = runtime.findRoutine(Runtime.failureFromErrorRoutineName),
			let location = locateRoutineVariable("$!")
		else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		emitLoad(location, into: window)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// MARK: A phaser where it stands

	// The value of a phaser as a term. An `ENTER` gives what it gave when
	// its scope was entered; every other phaser has done, or will do,
	// what it does elsewhere, and gives `Nil` here.
	@inline(never)
	mutating func emitPhaserTerm(_ phaser: Phaser, into target: Register) {
		let name = CodeGenerator.phaserValueName(at: phaser.keywordRange.lowerBound)
		if phaser.phase == .enter, let location = locate(name) {
			emitLoad(location, into: target)
			builder.emit(.decont, target, target)
		} else if phaser.phase == .first, let cell = firstValueCells[phaser.keywordRange.lowerBound] {
			let pooled = builder.constant(rooted: cell)
			builder.emit(.loadConst, target, pooled)
			builder.emit(.decont, target, target)
		} else {
			builder.emit(.loadNil, target)
		}
	}
}
