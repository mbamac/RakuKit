// The code generator: method calls with a mark (`.?name`, `.*name`,
// `.+name`), with a name, with a name computed when the call runs, and
// with code in the place of the name.
//
// `.?name` is the usual call of a method by name with one question in
// front of the call instruction: the arguments are computed either way,
// and without a method the call is skipped (`Callee.maybeMethod`). `.*`
// and `.+` hand the invocant and the arguments to a native function that
// calls what every class of the invocant declares
// (`Runtime.callEveryMethodRoutineName`). Code in the place of the name is
// called with the invocant as its first argument, like `.$code`.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	@inline(never)
	mutating func emitDispatchCall(_ call: DispatchCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let namePosition = call.nameRange.lowerBound
		// `.*` and `.+` give a list, whatever stands for the method.
		let givesList = call.mode == .all || call.mode == .some
		switch call.method {
		case .code(let code):
			if case .variable(let variable) = code.kind, variable.sigil == .array {
				// A list of methods: the mark, the list, the invocant
				// and the arguments go to the native function that
				// chooses among them.
				let mark: Int
				switch call.mode {
				case .first:
					mark = 0
				case .maybe:
					mark = 1
				case .all:
					mark = 2
				case .some:
					mark = 3
				}
				try emitFormCall(
					Runtime.callMethodListRoutineName, leading: [integerExpression(mark, at: call.nameRange), code, call.invocant],
					call.arguments, at: namePosition, into: target, &runtime)
				return
			}
			guard call.mode != .first else {
				throw internalError("A method call through code without a mark", at: namePosition)
			}
			// One piece of code: called with the invocant in front of
			// the arguments. Nothing is looked up, so there is nothing
			// that could be missing.
			var list = call.arguments
			list.arguments.insert(.positional(call.invocant), at: 0)
			try emitCall(.value(code), list, at: namePosition, into: target, &runtime)
			if givesList {
				try emitListOfOne(target, at: namePosition, &runtime)
			}
		case .name(let name):
			if let qualifier = call.qualifier {
				// A qualified name is one method, and a missing one fails
				// with every mark.
				try emitQualifiedMethodCall(
					invocant: call.invocant, qualifier: qualifier, name: name, call.arguments, at: namePosition, into: target, &runtime)
				if givesList {
					try emitListOfOne(target, at: namePosition, &runtime)
				}
				return
			}
			switch call.mode {
			case .maybe:
				try emitCall(.maybeMethod(invocant: call.invocant, name: name), call.arguments, at: namePosition, into: target, &runtime)
			case .all, .some:
				try emitCallOfEveryMethod(call, at: namePosition, into: target, &runtime)
			case .first:
				throw internalError("A method call by name without a mark", at: namePosition)
			}
		case .text:
			switch call.mode {
			case .maybe:
				try emitMaybeCallByText(call, at: namePosition, into: target, &runtime)
			case .all, .some:
				try emitCallOfEveryMethod(call, at: namePosition, into: target, &runtime)
			case .first:
				throw internalError("A method call by name without a mark", at: namePosition)
			}
		}
	}

	// `Role.?name`, `Role.*name`: a role used as a class stands for the
	// class that is made of it, as in front of a plain dot. Nothing is
	// emitted for any other invocant. `name` is nil for one computed when
	// the call runs; `register` holds the invocant.
	@inline(never)
	mutating func emitPunOfWrittenRole(
		_ invocant: Expr, named name: String?, in register: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		guard isWrittenAsRole(invocant, runtime), !(name.map { CodeGenerator.methodsOfRoleItself.contains($0) } ?? false) else {
			return
		}
		try emitPunIfRole(register, at: position, forCall: true, &runtime)
	}

	// The question `.?name` asks in front of its call instruction: the
	// window holds the name and the invocant, and the arguments are
	// computed. With a method the call below runs; without one the first
	// register of the window gets `Nil` and the call is jumped over, to
	// the label returned, which the caller binds behind the call.
	@inline(never)
	mutating func emitMethodQuestion(_ window: Register, at position: Int, _ runtime: inout Runtime) throws -> Label {
		guard let native = runtime.findRoutine(Runtime.methodAnswersRoutineName) else {
			throw internalError("The runtime cannot tell whether a method exists", at: position)
		}
		let skipped = builder.newLabel()
		let answered = builder.newLabel()
		let mark = nextRegister
		let probe = try allocate(2, at: position)
		builder.emit(.move, probe, window.advanced(by: 1))
		builder.emit(.move, probe.advanced(by: 1), window)
		builder.emitCallNative(native, probe, argumentCount: 2)
		builder.emitJump(.jumpIfTrue, probe, to: answered)
		builder.emit(.loadNil, window)
		builder.emitJump(to: skipped)
		builder.bind(answered)
		release(to: mark)
		return skipped
	}

	// `invocant.?"text"(…)`: the name is computed once, in front of the
	// arguments, and the method is called by it when there is one.
	@inline(never)
	mutating func emitMaybeCallByText(_ call: DispatchCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard case .text(let text) = call.method else {
			throw internalError("A method call without a computed name", at: position)
		}
		if !CodeGenerator.isAllPositional(call.arguments) {
			// Arguments passed by name or flattened: the question and
			// the call are one native function.
			try emitFormCall(
				Runtime.callMethodIfAnyRoutineName, leading: [text, call.invocant], call.arguments, at: position, into: target, &runtime)
			return
		}
		let arguments = try positionalArguments(call.arguments)
		let mark = nextRegister
		// The name, the invocant, the arguments.
		let window = try allocate(arguments.count + 2, at: position)
		try emitValue(call.invocant, into: window.advanced(by: 1), &runtime)
		builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		try emitValue(text, into: window, &runtime)
		builder.emit(.decont, window, window)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 2), &runtime)
		}
		setLine(position)
		let skipped = try emitMethodQuestion(window, at: position, &runtime)
		builder.emitCallNative(runtime.intrinsics.callMethodNamed, window, argumentCount: arguments.count + 2)
		builder.bind(skipped)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `invocant.*name(…)`, `invocant.+name(…)`, also with a computed
	// name: the mode, the name, the invocant and the arguments go to the
	// native function that calls every method.
	@inline(never)
	mutating func emitCallOfEveryMethod(_ call: DispatchCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.callEveryMethodRoutineName) else {
			throw internalError("The runtime cannot call every method of a name", at: position)
		}
		if !CodeGenerator.isAllPositional(call.arguments) {
			// Arguments passed by name or flattened: the same native
			// function, called with a description of its arguments.
			let name: Expr
			switch call.method {
			case .name(let written):
				name = Expr(kind: .string(written), range: call.nameRange)
			case .text(let text):
				name = text
			case .code(let code):
				throw internalError("Every method of a name is called by the name", at: code.range.lowerBound)
			}
			try emitFormCall(
				Runtime.callEveryMethodRoutineName,
				leading: [integerExpression(call.mode == .some ? 1 : 0, at: call.nameRange), name, call.invocant],
				call.arguments, at: position, into: target, &runtime)
			return
		}
		let arguments = try positionalArguments(call.arguments)
		let mark = nextRegister
		let window = try allocate(arguments.count + 3, at: position)
		builder.emitLoadInt(window, call.mode == .some ? 1 : 0)
		try emitValue(call.invocant, into: window.advanced(by: 2), &runtime)
		builder.emit(.decont, window.advanced(by: 2), window.advanced(by: 2))
		var written: String? = nil
		if case .name(let name) = call.method {
			written = name
		}
		try emitPunOfWrittenRole(call.invocant, named: written, in: window.advanced(by: 2), at: position, &runtime)
		switch call.method {
		case .name(let name):
			builder.emitLoadInt(window.advanced(by: 1), Int64(runtime.symbols.intern(name).id))
		case .text(let text):
			try emitValue(text, into: window.advanced(by: 1), &runtime)
			builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		case .code(let code):
			throw internalError("Every method of a name is called by the name", at: code.range.lowerBound)
		}
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index + 3), &runtime)
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: arguments.count + 3)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// Tells whether every argument of a list is passed by position.
	static func isAllPositional(_ list: ArgumentList) -> Bool {
		for argument in list.arguments {
			if case .positional = argument {
				continue
			}
			return false
		}
		return true
	}

	// A whole number as an expression, for an argument the generator
	// writes itself.
	func integerExpression(_ value: Int, at range: SourceRange) -> Expr {
		Expr(kind: .integer(IntegerLiteral(digits: String(value), radix: 10)), range: range)
	}

	// A call of one of the native functions of the forms, by its name,
	// with arguments of the generator's own in front of those of the
	// call: an ordinary call of a built-in routine, so arguments passed
	// by name and flattened go the way they always do.
	@inline(never)
	mutating func emitFormCall(
		_ routine: String,
		leading: [Expr],
		_ arguments: ArgumentList,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		guard let native = runtime.findRoutine(routine) else {
			throw internalError("The runtime has no native function '\(routine)'", at: position)
		}
		var list = arguments
		list.arguments.insert(contentsOf: leading.map { Argument.positional($0) }, at: 0)
		try emitCall(.native(native), list, at: position, into: target, &runtime)
	}

	// Makes a list of the one value a register holds, kept as it is.
	@inline(never)
	mutating func emitListOfOne(_ register: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.listOfOneRoutineName) else {
			throw internalError("The runtime cannot make a list of one result", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, register)
		builder.emitCallNative(native, window, argumentCount: 1)
		builder.emit(.move, register, window)
		release(to: mark)
	}
}
