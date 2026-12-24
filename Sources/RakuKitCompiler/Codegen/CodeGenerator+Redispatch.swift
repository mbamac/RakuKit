// The code generator: the words that go on to the next routine in line
// (`callsame`, `callwith`, `nextsame`, `nextwith`, `nextcallee`, `lastcall`,
// `samewith`), and `&?ROUTINE`.
//
// A word asks the runtime for what is next, which answers with something to
// call, or with `Nil` when nothing is left; the call of the answer is an
// ordinary call, emitted here. `nextsame` and `nextwith` then return what
// the call gave from the routine around them, as `return` does, with the
// container it sits in.
//
// `samewith` and `&?ROUTINE` are about the routine the word is written in,
// which a block nested in it reaches like a variable of that routine: a
// routine whose text holds either keeps itself in a register from its start
// on (`emitRunningRoutine`).

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The names a routine keeps itself, and the record of its call, under
	// for the blocks nested in it. No variable of a program has a space in
	// its name.
	static let runningRoutineName = "running routine"
	static let callRecordName = "call record"

	// What the native function behind a word is told: the raw values of
	// `RedispatchWord`.
	static let redispatchWords: [String: RedispatchWord] = [
		"callsame": .callsame,
		"callwith": .callwith,
		"nextsame": .nextsame,
		"nextwith": .nextwith,
		"nextcallee": .nextcallee,
		"lastcall": .lastcall,
	]

	// At the start of a routine that asks for itself: the routine goes
	// into a register of its own, and the register gets a name the blocks
	// nested in the routine find it under. `record` is the register of
	// the hidden parameter that keeps the record of the call, when the
	// routine has one.
	@inline(never)
	mutating func emitRunningRoutine(scope: ScopeID, record: Register?, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.runningRoutineName) else {
			throw internalError("The routine that tells which routine is running is missing", at: position)
		}
		let holder = try allocate(at: position)
		builder.emitCallNative(native, holder, argumentCount: 0)
		variableRegisters[scope, default: [:]][CodeGenerator.runningRoutineName] = holder
		if let record {
			variableRegisters[scope, default: [:]][CodeGenerator.callRecordName] = record
		}
	}

	// Tells whether a body only says that it is still to be written: it is
	// one of the terms `...`, `!!!` and `???` alone, with or without a
	// text.
	static func isStubBody(_ body: Block) -> Bool {
		guard body.statements.count == 1, case .expression(let expression) = body.statements[0].kind else {
			return false
		}
		switch expression.kind {
		case .stub, .stubWithMessage:
			return true
		default:
			return false
		}
	}

	// In code that runs while the program is read: where a routine the
	// program has declared so far is kept for such code, by its name with
	// the sigil. Nil in any other code, for a name that is no routine, and
	// for a routine that has not been read to its end.
	@inline(never)
	mutating func compileTimeRoutineLocation(_ name: String, _ runtime: inout Runtime) throws -> Location? {
		guard let scope = compileTimeScope, name.hasPrefix("&"), environment.role(of: name, from: scope) == .routine else {
			return nil
		}
		guard let container = try compileTimeRoutine(String(name.dropFirst()), from: scope, &runtime) else {
			return nil
		}
		return .constant(container)
	}

	// `&?ROUTINE` and `&?BLOCK`.
	@inline(never)
	mutating func emitEnclosingCodeTerm(_ symbol: String, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard symbol == Parser.enclosingRoutineTerm else {
			// The block is the code whose frame the term stands in: a
			// block used as a value, or the body of the routine. A block
			// that runs where it stands has no frame of its own, and the
			// term in it means the code around it.
			guard let native = runtime.findRoutine(Runtime.runningRoutineName) else {
				throw internalError("The routine that tells which routine is running is missing", at: position)
			}
			let mark = nextRegister
			let window = try allocate(at: position)
			setLine(position)
			builder.emitCallNative(native, window, argumentCount: 0)
			builder.emit(.move, target, window)
			release(to: mark)
			return
		}
		guard let routine = locateRoutineVariable(CodeGenerator.runningRoutineName) else {
			// No routine is around the term.
			throw undeclaredName(symbol, hasArguments: false, at: position)
		}
		emitLoad(routine, into: target)
	}

	// A call written with one of the words. Returns false, having emitted
	// nothing, for any other name.
	@inline(never)
	mutating func emitRedispatchCall(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		let name = call.name.text
		if name == "samewith" {
			try emitSamewith(call, at: position, into: target, &runtime)
			return true
		}
		if name == "return-rw" {
			try emitReturnWithContainer(call, at: position, into: target, &runtime)
			return true
		}
		if name == "callframe", try emitCallframe(call, at: position, into: target, &runtime) {
			return true
		}
		guard let word = CodeGenerator.redispatchWords[name], let native = runtime.findRoutine(Runtime.redispatchRoutineName) else {
			return false
		}
		let takesArguments = word == .callwith || word == .nextwith
		if !takesArguments && !call.arguments.arguments.isEmpty {
			let message = "Calling \(name)(...) will never work with declared signature ()"
			throw SyntaxError(.adHoc(payload: message), at: position, in: source)
		}
		let mark = nextRegister
		let next = try allocate(at: position)
		setLine(position)
		builder.emitLoadInt(next, word.rawValue)
		builder.emitCallNative(native, next, argumentCount: 1)
		if word == .nextcallee || word == .lastcall {
			// The answer is the value of the word.
			builder.emit(.move, target, next)
			release(to: mark)
			return true
		}
		// `Nil` says that nothing is left: the word then gives `Nil`.
		let found = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfDefined, next, to: found)
		builder.emit(.loadNil, target)
		builder.emitJump(to: done)
		builder.bind(found)
		let passed = takesArguments ? call.arguments : ArgumentList(arguments: [], range: call.arguments.range)
		try emitCall(.located(.register(next)), passed, at: position, into: target, &runtime)
		builder.bind(done)
		release(to: mark)
		if word == .nextsame || word == .nextwith {
			try emitReturnOfValue(at: position, into: target, keepingContainer: true, &runtime)
		}
		return true
	}

	// `callframe(…)` written by name: the running frame does not know the
	// line it stands at, so the call hands its own line over in front of
	// its arguments. Returns false, having emitted nothing, for a call
	// with an argument passed by name or flattened, which goes the
	// ordinary way and knows no line.
	@inline(never)
	mutating func emitCallframe(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let native = runtime.findRoutine(Runtime.callFrameRoutineName) else {
			return false
		}
		var arguments: [Expr] = []
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				return false
			}
			arguments.append(expression)
		}
		let mark = nextRegister
		let window = try allocate(arguments.count + 1, at: position)
		builder.emitLoadInt(window, Int64(source.line(at: position)))
		for (index, argument) in arguments.enumerated() {
			try emitValue(argument, into: window.advanced(by: index + 1), &runtime)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: arguments.count + 1)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// `return-rw value`: what `return` does, with the value as it is: a
	// variable goes out as the variable, whatever the routine is declared
	// with. Several values go out as a list of what they are; none is
	// `Nil`.
	@inline(never)
	mutating func emitReturnWithContainer(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let arguments = try positionalArguments(call.arguments)
		if arguments.isEmpty {
			builder.emit(.loadNil, target)
		} else if arguments.count == 1 {
			try emitExpression(arguments[0], into: target, &runtime)
		} else {
			guard let list = runtime.findRoutine("infix:<,>") else {
				throw internalError("The list constructor is missing", at: position)
			}
			try emitRoutineCall(list, arguments, at: position, into: target, &runtime)
		}
		try emitReturnOfValue(at: position, into: target, keepingContainer: true, &runtime)
	}

	// `samewith(…)`: the routine the word is written in is called again;
	// a candidate of a `multi` through its dispatcher, which chooses anew.
	// The runtime answers with what to call for the routine and the record
	// of its call; without a routine around the word it fails.
	@inline(never)
	mutating func emitSamewith(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.sameRoutineName) else {
			throw internalError("The routine behind samewith is missing", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		if let routine = locateRoutineVariable(CodeGenerator.runningRoutineName) {
			emitLoad(routine, into: window)
		} else {
			builder.emit(.loadNil, window)
		}
		if let record = locateRoutineVariable(CodeGenerator.callRecordName) {
			emitLoad(record, into: window.advanced(by: 1))
		} else {
			builder.emit(.loadNil, window.advanced(by: 1))
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		try emitCall(.located(.register(window)), call.arguments, at: position, into: target, &runtime)
		// The result goes without its container.
		builder.emit(.decont, target, target)
		release(to: mark)
	}
}
