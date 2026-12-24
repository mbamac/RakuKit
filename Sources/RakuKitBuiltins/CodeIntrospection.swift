// `Code.name`, `.gist` of routines and `Mu.can`: what a program asks about
// the methods it finds.

import RakuKitCore

/// Installs `.name` of code and `.can` of any value into a runtime. Called
/// from `installBuiltins(into:)`.
func installCodeIntrospectionBuiltins(into runtime: inout Runtime) {
	CodeIntrospection.install(into: &runtime)
}

enum CodeIntrospection {
	static func install(into runtime: inout Runtime) {
		runtime.addMethod("name", to: .code, codeName)
		runtime.addMethod("ACCEPTS", to: .code, codeAccepts)
		runtime.addMethod("count", to: .code, codeCount)
		runtime.addMethod("arity", to: .code, codeArity)
		runtime.addMethod("can", to: .mu, muCan)
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installGist(into runtime: inout Runtime) {
		runtime.addMethod("gist", to: .routine, routineGist)
		runtime.addMethod("gist", to: .method, methodGist)
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installRaku(into runtime: inout Runtime) {
		runtime.addMethod("raku", to: .block, codeRaku)
		runtime.addMethod("raku", to: .routine, codeRaku)
	}

	// MARK: Text

	// `.raku` of a block or a routine: how it is declared, with its
	// identity in place of the body. Types derived from these that have a
	// form of their own (`WhateverCode`, a regex) keep it.
	static func codeRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		// Without the roles mixed in: code that declares what it returns is
		// a `Sub+{Callable[Int]}`.
		let kind = String(runtime.typeName(of: invocant).prefix(while: { $0 != "+" }))
		guard !Support.isTypeObject(runtime, invocant), ["Block", "Sub", "Method", "Submethod"].contains(kind),
			runtime.heap.isInvocable(invocant) || runtime.heap.isDispatcher(invocant)
		else {
			return try StringMethods.muRaku(&runtime, arguments)
		}
		let name = nameOfCode(&runtime, invocant)
		let word = kind.lowercased()
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The signature as `.signature.raku` writes it, `:(…)`.
		let signature = runtime.heap.keep(
			try runtime.callMethod(runtime.symbols.intern("signature"), on: invocant))
		let form = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("raku"), on: signature))
		var parameters = try runtime.stringify(form)
		if parameters.hasPrefix(":(") && parameters.hasSuffix(")") {
			parameters = String(parameters.dropFirst(2).dropLast())
		}
		if runtime.heap.isDispatcher(invocant) || isBuiltin(&runtime, invocant, named: name) {
			// Several candidates stand behind it, and what is declared is
			// their `proto`; so it is with a routine written in Swift.
			return runtime.heap.makeStr("proto \(word) \(name) (\(parameters)) {*}")
		}
		let identity = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("WHICH"), on: invocant))
		let text = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("Str"), on: identity))
		let body = "{ #`(\(try runtime.stringify(text))) ... }"
		if kind == "Block" {
			return runtime.heap.makeStr("-> \(parameters) \(body)")
		}
		var declared = word
		if !name.isEmpty {
			declared += " " + name
		}
		if !parameters.isEmpty {
			declared += " (\(parameters))"
		}
		return runtime.heap.makeStr("\(declared) \(body)")
	}

	// Whether code is the value of a built-in routine: the one the runtime
	// keeps for the routine of that name. What stands behind `return` and
	// `fail` is registered under names of its own, and only once a program
	// has asked for one of the two as a value.
	static func isBuiltin(_ runtime: inout Runtime, _ callable: Value, named name: String) -> Bool {
		if name == "return" || name == "fail" {
			let registered = name == "return" ? Runtime.returnValueRoutineName : Runtime.failValueRoutineName
			return runtime.findRoutine(registered) != nil && runtime.controlRoutineValue(named: name) == callable
		}
		guard !name.isEmpty, runtime.heap.isClosure(callable), runtime.findRoutine(name) != nil else {
			return false
		}
		return runtime.routineValue(named: name) == callable
	}

	// The name of a routine given as a value; empty for code without one.
	static func nameOfCode(_ runtime: inout Runtime, _ callable: Value) -> String {
		if runtime.heap.isDispatcher(callable) {
			let name = runtime.heap.field(callable.ref, DispatcherLayout.name)
			return runtime.heap.isStr(name) ? runtime.heap.string(of: name) : ""
		}
		guard runtime.heap.isInvocable(callable) else {
			return ""
		}
		return runtime.heap.name(ofCode: runtime.heap.code(of: callable.ref))
	}

	// `.gist` of a routine: its name after `&`, or, for one without a
	// name, the word that declares its kind with an empty body
	// (`sub { }`).
	static func routineGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		let name = nameOfCode(&runtime, invocant)
		if !name.isEmpty {
			return runtime.heap.makeStr("&" + name)
		}
		let word = runtime.typeName(of: invocant).prefix(while: { $0 == "_" || $0.isLetter || $0.isNumber })
		return runtime.heap.makeStr(word.lowercased() + " { }")
	}

	// `.gist` of a method: its name.
	static func methodGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		return runtime.heap.makeStr(nameOfCode(&runtime, invocant))
	}

	// MARK: Signature counts

	// How many positional arguments a piece of code takes: at least
	// (`arity`) and at most (`count`, nil when there is no limit).
	struct PositionalCounts {
		var arity: Int
		var count: Int?

		// What `.count` answers: `Inf` when there is no limit.
		var countValue: Value {
			guard let count else {
				return .num(.infinity)
			}
			return .int(Int64(count))
		}
	}

	// The counts of a closure, a code object or a dispatcher of `multi`
	// candidates; nil for anything else. A block without a signature takes
	// its topic and may be called without it; the invocant of a method
	// counts as a positional parameter. A dispatcher has the counts of its
	// `proto`, and one declared without a `proto` takes anything.
	static func positionalCounts(_ runtime: borrowing Runtime, _ callable: Value) -> PositionalCounts? {
		if runtime.heap.isDispatcher(callable) {
			let proto = runtime.heap.field(callable.ref, DispatcherLayout.proto)
			guard proto.isObject, runtime.heap.isClosure(proto) || runtime.heap.isCode(proto) else {
				return PositionalCounts(arity: 0, count: nil)
			}
			return positionalCounts(runtime, proto)
		}
		guard runtime.heap.isClosure(callable) || runtime.heap.isCode(callable) else {
			return nil
		}
		let code = runtime.heap.code(of: callable.ref)
		let parameters = runtime.heap.parameters(of: code)
		let collects = parameters.contains { $0.kind == .slurpyPositional || $0.kind == .capture }
		let arity = runtime.heap.requiredParameterCount(of: code)
		let count = runtime.heap.parameterCount(of: code)
		return PositionalCounts(arity: arity, count: collects ? nil : count)
	}

	// The counts of the invocant of `.count` or `.arity`, which has to be
	// an instance.
	static func invocantCounts(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> PositionalCounts {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, "Code", invocant)
		}
		if let counts = builtinCounts(&runtime, invocant) {
			return counts
		}
		guard let counts = positionalCounts(runtime, invocant) else {
			throw runtime.fail(.invalidOperand, "\(method) needs code, not \(runtime.typeName(of: invocant))")
		}
		return counts
	}

	// The counts of a built-in routine held as a value (`&log`), from the
	// description of its parameters: the code of the value hands on
	// whatever it is called with, so its own parameters say nothing. Nil
	// for any other code and for a routine nobody described.
	static func builtinCounts(_ runtime: inout Runtime, _ callable: Value) -> PositionalCounts? {
		guard runtime.heap.isClosure(callable) else {
			return nil
		}
		let code = runtime.heap.code(of: callable.ref)
		// Only such code has a record of its arguments, besides a `proto`,
		// which may have the name of a built-in routine; it is told apart
		// below, where the value is compared with that routine's.
		guard runtime.heap.parameters(of: code).contains(where: { $0.kind == .arguments }) else {
			return nil
		}
		let name = runtime.heap.name(ofCode: code)
		guard let native = runtime.findRoutine(name), let signature = runtime.signature(ofRoutine: native),
			runtime.routineValue(named: name) == callable
		else {
			return nil
		}
		return PositionalCounts(arity: signature.required, count: signature.most)
	}

	// `.count`: the most positional arguments the code takes, `Inf` when
	// a parameter collects the rest.
	static func codeCount(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try invocantCounts(&runtime, arguments, "count").countValue
	}

	// `.arity`: the fewest positional arguments the code takes.
	static func codeArity(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let counts = try invocantCounts(&runtime, arguments, "arity")
		return .int(Int64(counts.arity))
	}

	// `.ACCEPTS(TOPIC)`, smartmatch against code: the code called with the
	// topic, or without arguments when it takes no positional one; what it
	// returns is the answer, as it is. The type object accepts as every
	// type does.
	static func codeAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		var takesTopic = true
		if runtime.heap.isClosure(invocant) || runtime.heap.isCode(invocant) {
			let code = runtime.heap.code(of: invocant.ref)
			let count = runtime.heap.parameterCount(of: code)
			let parameters = runtime.heap.parameters(of: code)
			takesTopic = count > 0 || parameters.contains { $0.kind == .slurpyPositional || $0.kind == .capture }
		}
		return try runtime.call(invocant, takesTopic ? [arguments[1]] : [], named: [])
	}

	// The name a routine, a method or a block was declared under; empty for
	// code that has none.
	static func codeName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "name", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.heap.isDispatcher(invocant) {
			return runtime.heap.field(invocant.ref, DispatcherLayout.name)
		}
		guard runtime.heap.isClosure(invocant) || runtime.heap.isCode(invocant) else {
			throw runtime.fail(.invalidOperand, "name needs code, not \(runtime.typeName(of: invocant))")
		}
		let code = runtime.heap.code(of: invocant.ref)
		return runtime.heap.makeStr(runtime.heap.name(ofCode: code))
	}

	// `$object.can('name')`, the same list `.^can` gives: the methods a call
	// under the name could reach, the one it would run first. A method
	// written in Swift is no value a program can hold, so when such methods
	// are all there is the answer is `True`.
	static func muCan(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "can", &runtime)
		let text = try runtime.stringify(arguments[1])
		guard let name = runtime.symbols.lookup(text) else {
			return runtime.makeList([])
		}
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		var methods: [Value] = []
		var native = false
		for entry in runtime.methodsAnswering(name, in: type) {
			if entry.kind == .code {
				methods.append(.object(entry.code))
			} else {
				native = true
			}
		}
		if methods.isEmpty && native {
			return .bool(true)
		}
		return runtime.makeList(methods)
	}
}
