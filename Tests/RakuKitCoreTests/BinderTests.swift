// Tests of the binder of signatures, with code assembled by hand: which
// argument goes to which parameter, what a parameter that was left out
// holds, the arrays and hashes that collect the rest, arguments passed by
// name and flattened, native parameters, and the messages of every error.
// Everything that allocates runs in both heap modes.
//
// Expected values are written out by hand from the rules of the language
// (the last of two arguments with one name wins, a named argument is checked
// after the number of positional ones), not computed by the code under test.

import RakuKitCore
import Testing

// MARK: Helpers

private func scalar(_ name: String, type: TypeID = .any) -> ParameterInfo {
	ParameterInfo(name: name, type: type)
}

private func optional(_ name: String, type: TypeID = .any) -> ParameterInfo {
	var info = ParameterInfo(name: name, type: type)
	info.isOptional = true
	info.absentType = type
	return info
}

private func named(_ runtime: inout Runtime, _ name: String, required: Bool = false, type: TypeID = .any) -> ParameterInfo {
	var info = ParameterInfo(name: "$" + name, type: type)
	info.kind = .named
	info.names = [runtime.symbols.intern(name)]
	info.isOptional = !required
	info.absentType = type
	info.shown = required ? ":$\(name)!" : ":$\(name)"
	return info
}

private func slurpyArray(_ name: String) -> ParameterInfo {
	var info = ParameterInfo(name: "@" + name)
	info.kind = .slurpyPositional
	info.sigil = .array
	return info
}

private func slurpyHash(_ name: String) -> ParameterInfo {
	var info = ParameterInfo(name: "%" + name)
	info.kind = .slurpyNamed
	info.sigil = .hash
	return info
}

/// A routine that binds the signature and returns the parameter in the
/// register `returning`.
private func assembleRoutine(_ runtime: inout Runtime, _ parameters: [ParameterInfo], returning index: Int) throws -> Value {
	var builder = CodeBuilder(name: "routine", parameterCount: parameters.count)
	builder.bindsSignature = true
	for (position, info) in parameters.enumerated() {
		builder.declareParameter(position, info)
	}
	builder.emit(.ret, builder.parameter(index))
	return try assembleCode(&runtime, builder)
}

/// A caller that calls `callee` with whole numbers as the arguments, some
/// passed by name, and returns what it returns.
private func assembleNamedCaller(_ runtime: inout Runtime, callee: Value, _ arguments: [(CallSiteArgument, Int)]) throws -> Value {
	var builder = CodeBuilder(name: "caller", parameterCount: 0)
	let function = builder.constant(rooted: callee)
	let window = builder.newRegisters(arguments.count + 1)
	builder.emit(.loadConst, window, function)
	for (position, argument) in arguments.enumerated() {
		builder.emitLoadInt(window.advanced(by: position + 1), Int64(argument.1))
	}
	let site = builder.constant(callSite: arguments.map { $0.0 })
	builder.emitCallWith(window, argumentCount: arguments.count, callSite: site)
	builder.emit(.ret, window)
	return try assembleCode(&runtime, builder)
}

private func hashKeys(_ runtime: inout Runtime, _ value: Value) -> [String] {
	let content = runtime.heap.decont(value)
	var keys: [String] = []
	var entry = 0
	while entry < runtime.heap.hashEntryCount(content.ref) {
		let key = runtime.heap.hashEntryKey(content.ref, entry)
		if !key.isAbsent {
			keys.append(runtime.heap.string(of: key))
		}
		entry += 1
	}
	return keys
}

private func ints(_ runtime: inout Runtime, _ list: Value) -> [Int64] {
	listElements(&runtime, runtime.heap.decont(list)).map { runtime.heap.decont($0).intValue }
}

// MARK: Positional parameters

@Suite("Binder: positional parameters")
struct PositionalBinderTests {
	@Test("a required parameter takes its argument", arguments: HeapMode.allCases)
	func required(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$x"), scalar("$y")], returning: 1)
		#expect(runCode(&runtime, code, [.int(1), .int(2)]).returned == .int(2))
	}

	@Test("a container passed as an argument reaches the routine as it is, so that writing to it writes to the caller's variable", arguments: HeapMode.allCases)
	func containerIsPassedAsItIs(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$x")], returning: 0)
		let variable = try makeContainer(&runtime, holding: .int(1))
		let outcome = runCodeKeepingResult(&runtime, code, [variable])
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(value == variable)
		try runtime.assign(.int(6), to: value)
		#expect(runtime.heap.decont(variable) == .int(6))
	}

	@Test("a parameter that was left out holds the type object of its type", arguments: HeapMode.allCases)
	func optionalLeftOut(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var left = optional("$y")
		left.absentType = .str
		let code = try assembleRoutine(&runtime, [scalar("$x"), left], returning: 1)
		let outcome = runCodeKeepingResult(&runtime, code, [.int(1)])
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(runtime.typeName(of: value) == "Str")
		#expect(runCode(&runtime, code, [.int(1), .int(7)]).returned == .int(7))
	}

	@Test("an array parameter that was left out is an empty array, and a hash parameter an empty hash", arguments: HeapMode.allCases)
	func collectionsLeftOut(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var array = optional("@a")
		array.sigil = .array
		let arrayCode = try assembleRoutine(&runtime, [array], returning: 0)
		let arrayOutcome = runCodeKeepingResult(&runtime, arrayCode)
		let arrayValue = try #require(arrayOutcome.returned, "\(arrayOutcome)")
		#expect(runtime.typeName(of: arrayValue) == "Array")
		#expect(listElements(&runtime, runtime.heap.decont(arrayValue)).isEmpty)
		var hash = optional("%h")
		hash.sigil = .hash
		let hashCode = try assembleRoutine(&runtime, [hash], returning: 0)
		let hashOutcome = runCodeKeepingResult(&runtime, hashCode)
		let hashValue = try #require(hashOutcome.returned, "\(hashOutcome)")
		#expect(runtime.typeName(of: hashValue) == "Hash")
		#expect(hashKeys(&runtime, hashValue).isEmpty)
	}

	@Test("the number of arguments is checked, and the message says how many were expected", arguments: HeapMode.allCases)
	func counts(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let one = try assembleRoutine(&runtime, [scalar("$x")], returning: 0)
		#expect(runCode(&runtime, one, []).failure?.message == "Too few positionals passed; expected 1 argument but got 0")
		#expect(runCode(&runtime, one, [.int(1), .int(2)]).failure?.message == "Too many positionals passed; expected 1 argument but got 2")
		let two = try assembleRoutine(&runtime, [scalar("$x"), scalar("$y")], returning: 0)
		#expect(runCode(&runtime, two, [.int(1)]).failure?.message == "Too few positionals passed; expected 2 arguments but got 1")
	}

	@Test("with optional parameters the message gives the range", arguments: HeapMode.allCases)
	func ranges(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let oneOrTwo = try assembleRoutine(&runtime, [scalar("$x"), optional("$y")], returning: 0)
		#expect(runCode(&runtime, oneOrTwo, []).failure?.message == "Too few positionals passed; expected 1 or 2 arguments but got 0")
		#expect(runCode(&runtime, oneOrTwo, [.int(1), .int(2), .int(3)]).failure?.message == "Too many positionals passed; expected 1 or 2 arguments but got 3")
		let oneToThree = try assembleRoutine(&runtime, [scalar("$x"), optional("$y"), optional("$z")], returning: 0)
		#expect(runCode(&runtime, oneToThree, [.int(1), .int(2), .int(3), .int(4)]).failure?.message == "Too many positionals passed; expected 1 to 3 arguments but got 4")
	}

	@Test("a type is checked, and the message names the parameter, the type and the value", arguments: HeapMode.allCases)
	func typeCheck(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$x", type: .int)], returning: 0)
		#expect(runCode(&runtime, code, [.int(1)]).returned == .int(1))
		let outcome = runCode(&runtime, code, [.num(1.5)])
		// The text of the value that follows the type comes from the library.
		#expect(outcome.failure?.message.hasPrefix("Type check failed in binding to parameter '$x'; expected Int but got Num") == true, "\(outcome)")
	}

	@Test("an argument that is not an array cannot be bound to an array parameter", arguments: HeapMode.allCases)
	func sigil(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var array = scalar("@a")
		array.sigil = .array
		let code = try assembleRoutine(&runtime, [array], returning: 0)
		let outcome = runCode(&runtime, code, [.int(1)])
		#expect(outcome.failure?.message == "Type check failed in binding to parameter '@a'; expected Positional but got Int (1)", "\(outcome)")
	}
}

// MARK: Parameters that collect the rest

@Suite("Binder: parameters that collect the rest")
struct SlurpyBinderTests {
	@Test("an array that collects takes every argument that no parameter took", arguments: HeapMode.allCases)
	func collectsPositional(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$x"), slurpyArray("a")], returning: 1)
		let outcome = runCodeKeepingResult(&runtime, code, [.int(1), .int(2), .int(3)])
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(ints(&runtime, value) == [2, 3])
		let empty = runCodeKeepingResult(&runtime, code, [.int(1)])
		let emptyValue = try #require(empty.returned, "\(empty)")
		#expect(ints(&runtime, emptyValue).isEmpty)
	}

	@Test("a list among the arguments is flattened, and one of its elements that is a list too", arguments: HeapMode.allCases)
	func flattens(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [slurpyArray("a")], returning: 0)
		let inner = keepValue(&runtime, runtime.makeList([.int(2), .int(3)]))
		let outer = keepValue(&runtime, runtime.makeList([.int(1), inner]))
		let outcome = runCodeKeepingResult(&runtime, code, [outer, .int(4)])
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(ints(&runtime, value) == [1, 2, 3, 4])
	}

	@Test("an array that collects is new, so that adding to it leaves the array that was passed", arguments: HeapMode.allCases)
	func collectedArrayIsNew(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [slurpyArray("a")], returning: 0)
		let argument = keepValue(&runtime, runtime.makeList([.int(1), .int(2)], type: .array))
		let outcome = runCodeKeepingResult(&runtime, code, [argument])
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(runtime.heap.decont(value) != argument)
		#expect(ints(&runtime, argument) == [1, 2])
	}

	@Test("a signature that collects says at least how many arguments it needs", arguments: HeapMode.allCases)
	func atLeast(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$a"), scalar("$b"), slurpyArray("r")], returning: 0)
		#expect(runCode(&runtime, code, [.int(1)]).failure?.message == "Too few positionals passed; expected at least 2 arguments but got only 1")
	}

	@Test("an argument passed by name is taken by the hash that collects, and the hash keeps the order of the arguments", arguments: HeapMode.allCases)
	func collectsNamed(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [slurpyHash("h")], returning: 0)
		let a = runtime.symbols.intern("a")
		let b = runtime.symbols.intern("b")
		let caller = try assembleNamedCaller(&runtime, callee: code, [(.named(a), 1), (.named(b), 2)])
		let outcome = runCodeKeepingResult(&runtime, caller)
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(hashKeys(&runtime, value) == ["a", "b"])
	}

	@Test("a named parameter is not taken by the hash that collects", arguments: HeapMode.allCases)
	func declaredNameIsNotCollected(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let n = named(&runtime, "n")
		let code = try assembleRoutine(&runtime, [n, slurpyHash("h")], returning: 1)
		let nName = runtime.symbols.intern("n")
		let mName = runtime.symbols.intern("m")
		let caller = try assembleNamedCaller(&runtime, callee: code, [(.named(nName), 4), (.named(mName), 5)])
		let outcome = runCodeKeepingResult(&runtime, caller)
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(hashKeys(&runtime, value) == ["m"])
	}
}

// MARK: Arguments passed by name

@Suite("Binder: arguments passed by name")
struct NamedBinderTests {
	@Test("a named parameter takes the argument of its name, whatever the place of the argument", arguments: HeapMode.allCases)
	func byName(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y")
		let z = named(&runtime, "z")
		let code = try assembleRoutine(&runtime, [scalar("$x"), y, z], returning: 2)
		let yName = runtime.symbols.intern("y")
		let zName = runtime.symbols.intern("z")
		let first = try assembleNamedCaller(&runtime, callee: code, [(.positional, 9), (.named(zName), 2), (.named(yName), 1)])
		#expect(runCode(&runtime, first).returned == .int(2))
		let second = try assembleNamedCaller(&runtime, callee: code, [(.positional, 9), (.named(yName), 1), (.named(zName), 3)])
		#expect(runCode(&runtime, second).returned == .int(3))
	}

	@Test("the last of two arguments with one name is the one that counts", arguments: HeapMode.allCases)
	func lastWins(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y")
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		let yName = runtime.symbols.intern("y")
		let caller = try assembleNamedCaller(&runtime, callee: code, [(.named(yName), 1), (.named(yName), 2), (.named(yName), 3)])
		#expect(runCode(&runtime, caller).returned == .int(3))
	}

	@Test("a named parameter that was left out holds the type object of its type", arguments: HeapMode.allCases)
	func leftOut(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y", type: .int)
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		let outcome = runCodeKeepingResult(&runtime, code)
		let value = try #require(outcome.returned, "\(outcome)")
		#expect(runtime.typeName(of: value) == "Int")
	}

	@Test("a parameter that is passed under more than one name takes any of them", arguments: HeapMode.allCases)
	func severalNames(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var info = ParameterInfo(name: "$z")
		info.kind = .named
		info.names = [runtime.symbols.intern("y"), runtime.symbols.intern("z")]
		info.isOptional = true
		let code = try assembleRoutine(&runtime, [info], returning: 0)
		let y = runtime.symbols.intern("y")
		let z = runtime.symbols.intern("z")
		#expect(runCode(&runtime, try assembleNamedCaller(&runtime, callee: code, [(.named(y), 1)])).returned == .int(1))
		#expect(runCode(&runtime, try assembleNamedCaller(&runtime, callee: code, [(.named(z), 2)])).returned == .int(2))
	}

	@Test("a type of a named parameter is checked, and the message names the parameter", arguments: HeapMode.allCases)
	func typeOfNamed(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y", type: .int)
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		let yName = runtime.symbols.intern("y")
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let function = builder.constant(rooted: code)
		let window = builder.newRegisters(2)
		builder.emit(.loadConst, window, function)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(num: 2.5))
		let site = builder.constant(callSite: [.named(yName)])
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		let caller = try assembleCode(&runtime, builder)
		let outcome = runCode(&runtime, caller)
		#expect(outcome.failure?.message.hasPrefix("Type check failed in binding to parameter '$y'; expected Int but got Num") == true, "\(outcome)")
	}

	@Test("an argument that no parameter takes names itself, the first of them when there are several", arguments: HeapMode.allCases)
	func unexpected(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y")
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		let yName = runtime.symbols.intern("y")
		let zName = runtime.symbols.intern("z")
		let wName = runtime.symbols.intern("w")
		let one = try assembleNamedCaller(&runtime, callee: code, [(.named(yName), 1), (.named(zName), 2)])
		#expect(runCode(&runtime, one).failure?.message == "Unexpected named argument 'z' passed")
		let two = try assembleNamedCaller(&runtime, callee: code, [(.named(zName), 2), (.named(wName), 3)])
		#expect(runCode(&runtime, two).failure?.message == "Unexpected named argument 'z' passed")
	}

	@Test("a named parameter that is required and was left out is named in the message", arguments: HeapMode.allCases)
	func required(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y", required: true)
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		#expect(runCode(&runtime, code).failure?.message == "Required named parameter 'y' not passed")
		let yName = runtime.symbols.intern("y")
		let caller = try assembleNamedCaller(&runtime, callee: code, [(.named(yName), 6)])
		#expect(runCode(&runtime, caller).returned == .int(6))
	}

	@Test("the number of positional arguments is checked before the names", arguments: HeapMode.allCases)
	func positionalFirst(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let y = named(&runtime, "y", required: true)
		let code = try assembleRoutine(&runtime, [y], returning: 0)
		let zName = runtime.symbols.intern("z")
		#expect(runCode(&runtime, code, [.int(1)]).failure?.message == "Too many positionals passed; expected 0 arguments but got 1")
		let wrongName = try assembleNamedCaller(&runtime, callee: code, [(.named(zName), 1)])
		#expect(runCode(&runtime, wrongName).failure?.message == "Required named parameter 'y' not passed")
		// Too few positional arguments and an argument no parameter takes:
		// the language reports the positional ones.
		let x = scalar("$x")
		let positional = try assembleRoutine(&runtime, [x], returning: 0)
		let both = try assembleNamedCaller(&runtime, callee: positional, [(.named(zName), 1)])
		#expect(runCode(&runtime, both).failure?.message == "Too few positionals passed; expected 1 argument but got 0")
	}
}

// MARK: Native parameters

@Suite("Binder: native parameters")
struct NativeBinderTests {
	private func native(_ kind: ParameterInfo.Native, _ name: String) -> ParameterInfo {
		var info = ParameterInfo(name: name)
		info.native = kind
		return info
	}

	@Test("a native parameter takes a value of its kind", arguments: HeapMode.allCases)
	func accepts(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let integer = try assembleRoutine(&runtime, [native(.int, "$x")], returning: 0)
		#expect(runCode(&runtime, integer, [.int(5)]).returned == .int(5))
		let number = try assembleRoutine(&runtime, [native(.num, "$x")], returning: 0)
		#expect(runCode(&runtime, number, [.num(1.5)]).returned == .num(1.5))
	}

	@Test("a native parameter turns down a value of another kind, and a number is not an integer", arguments: HeapMode.allCases)
	func refuses(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let integer = try assembleRoutine(&runtime, [native(.int, "$x")], returning: 0)
		#expect(runCode(&runtime, integer, [.num(1.5)]).failure?.message == "This type cannot unbox to a native integer: P6opaque, Num")
		let number = try assembleRoutine(&runtime, [native(.num, "$x")], returning: 0)
		#expect(runCode(&runtime, number, [.int(1)]).failure?.message == "This type cannot unbox to a native number: P6opaque, Int")
		let text = try assembleRoutine(&runtime, [native(.str, "$x")], returning: 0)
		#expect(runCode(&runtime, text, [.int(1)]).failure?.message == "This type cannot unbox to a native string: P6opaque, Int")
	}

	@Test("a native parameter that was left out is the zero of its type", arguments: HeapMode.allCases)
	func leftOut(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		var info = native(.int, "$x")
		info.isOptional = true
		let code = try assembleRoutine(&runtime, [info], returning: 0)
		#expect(runCode(&runtime, code).returned == .int(0))
		var number = native(.num, "$x")
		number.isOptional = true
		let numberCode = try assembleRoutine(&runtime, [number], returning: 0)
		#expect(runCode(&runtime, numberCode).returned == .num(0))
	}
}

// MARK: Arguments that are flattened

@Suite("Binder: arguments that are flattened")
struct FlattenedBinderTests {
	@Test("a list written with a bar gives its elements as arguments, in order", arguments: HeapMode.allCases)
	func list(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$a"), scalar("$b")], returning: 1)
		let list = keepValue(&runtime, runtime.makeList([.int(7), .int(8)]))
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let function = builder.constant(rooted: code)
		let argument = builder.constant(rooted: list)
		let window = builder.newRegisters(2)
		builder.emit(.loadConst, window, function)
		builder.emit(.loadConst, window.advanced(by: 1), argument)
		let site = builder.constant(callSite: [.flattened])
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		let caller = try assembleCode(&runtime, builder)
		#expect(runCode(&runtime, caller).returned == .int(8))
	}

	@Test("an empty list gives no arguments at all", arguments: HeapMode.allCases)
	func empty(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$a")], returning: 0)
		let list = keepValue(&runtime, runtime.makeList([]))
		var builder = CodeBuilder(name: "caller", parameterCount: 0)
		let function = builder.constant(rooted: code)
		let argument = builder.constant(rooted: list)
		let window = builder.newRegisters(2)
		builder.emit(.loadConst, window, function)
		builder.emit(.loadConst, window.advanced(by: 1), argument)
		let site = builder.constant(callSite: [.flattened])
		builder.emitCallWith(window, argumentCount: 1, callSite: site)
		builder.emit(.ret, window)
		let caller = try assembleCode(&runtime, builder)
		#expect(runCode(&runtime, caller).failure?.message == "Too few positionals passed; expected 1 argument but got 0")
	}

	@Test("a value that is not a list is one argument", arguments: HeapMode.allCases)
	func scalarArgument(_ mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let code = try assembleRoutine(&runtime, [scalar("$a")], returning: 0)
		let caller = try assembleNamedCaller(&runtime, callee: code, [(.flattened, 5)])
		#expect(runCode(&runtime, caller).returned == .int(5))
	}
}
