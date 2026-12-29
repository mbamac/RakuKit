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
		// In the place of the method of the runtime, which has no list to
		// give for a method written in Swift.
		if let how = runtime.findType(named: "Perl6::Metamodel::ClassHOW") {
			runtime.addMethod("can", to: how, howCan)
		}
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installGist(into runtime: inout Runtime) {
		runtime.addMethod("gist", to: .routine, routineGist)
		runtime.addMethod("gist", to: .method, methodGist)
		runtime.addMethod("gist", to: .submethod, methodGist)
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installPackage(into runtime: inout Runtime) {
		runtime.addMethod("package", to: .method, methodPackage)
		runtime.addMethod("package", to: .submethod, methodPackage)
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installRaku(into runtime: inout Runtime) {
		runtime.addMethod("raku", to: .block, codeRaku)
		runtime.addMethod("raku", to: .routine, codeRaku)
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installCandidates(into runtime: inout Runtime) {
		runtime.addMethod("candidates", to: .code, codeCandidates)
		runtime.addMethod("is_dispatcher", to: .code, codeIsDispatcher)
		runtime.addMethod("multi", to: .routine, routineIsMulti)
		runtime.addMethod("dispatcher", to: .routine, routineDispatcher)
		let marks: [(name: String, mark: RoutineMarks)] = [("rw", .returnsContainer), ("yada", .stub)]
		for entry in marks {
			let (name, mark) = entry
			runtime.addMethod(name, to: .routine) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try routineHas(&runtime, arguments, name, mark)
			}
		}
		runtime.addMethod("callwith", to: .routine, routineCallWith)
		runtime.addMethod("line", to: .code, codeLine)
		runtime.addMethod("file", to: .code, codeFile)
		runtime.addMethod("new", to: .callFrame, frameNew)
		runtime.addMethod("annotations", to: .callFrame, frameAnnotations)
		runtime.addMethod("inline", to: .callFrame, frameInline)
		runtime.addMethod("gist", to: .callFrame, frameGist)
		runtime.addMethod("raku", to: .callFrame, frameRaku)
	}

	// MARK: Where code was declared

	// `.line`: the line code was declared on; `Nil` when it is not known.
	static func codeLine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let location = try declaration(&runtime, arguments, "line") else {
			return runtime.nilValue
		}
		return .int(Int64(location.line))
	}

	// `.file`: the name of the source code was declared in.
	static func codeFile(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let location = try declaration(&runtime, arguments, "file") else {
			return runtime.nilValue
		}
		return runtime.heap.makeStr(location.file)
	}

	static func declaration(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String
	) throws(Raise) -> (file: String, line: Int)? {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, "Code", invocant)
		}
		return runtime.codeLocation(of: invocant)
	}

	// MARK: Call frames

	// What a `CallFrame` says of the place of the call: the name of the
	// source and the line, both as text.
	static func framePlace(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String
	) throws(Raise) -> (file: String, line: String) {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.heap.isInstance(invocant) else {
			throw Support.typeObjectInvocant(&runtime, method, "CallFrame", invocant)
		}
		let file = try runtime.stringify(runtime.heap.field(invocant.ref, CallFrameLayout.file))
		let number = runtime.heap.field(invocant.ref, CallFrameLayout.line)
		// A frame whose line is not known says 0.
		var line = "0"
		if number != runtime.nilValue {
			line = try runtime.stringify(number)
		}
		return (file, line)
	}

	// `CallFrame.new(LEVEL)`: what `callframe(LEVEL)` gives.
	static func frameNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.refuseDerived(&runtime, arguments[0])
		guard arguments.count <= 2, let routine = runtime.findRoutine("callframe") else {
			try Support.expect(2, arguments, "new", &runtime)
			return runtime.nilValue
		}
		let level = arguments.count == 2 ? arguments[1] : Value.int(0)
		return try runtime.callNative(routine, [level])
	}

	// `.annotations`: a `Map` with the keys `file` and `line`.
	static func frameAnnotations(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let place = try framePlace(&runtime, arguments, "annotations")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let pairs = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		for (name, text) in [("file", place.file), ("line", place.line)] {
			let key = runtime.heap.keep(runtime.heap.makeStr(name))
			let value = runtime.heap.keep(runtime.heap.makeStr(text))
			runtime.listPush(pairs, runtime.makePair(key: key, value: value))
		}
		let type = Value.object(runtime.types.typeObject(of: .map))
		return try runtime.callNative(runtime.bindingIntrinsics.containerOfType, [type, pairs])
	}

	// `.inline`: no frame here belongs to code that was put into its
	// caller.
	static func frameInline(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		_ = try framePlace(&runtime, arguments, "inline")
		return .bool(false)
	}

	// `.gist`: the place of the call.
	static func frameGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, value) {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		let place = try framePlace(&runtime, arguments, "gist")
		return runtime.heap.makeStr("\(place.file) at line \(place.line)")
	}

	// `.raku`: the call of `new` with the annotations of the frame.
	static func frameRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, value) {
			return try StringMethods.muRaku(&runtime, arguments)
		}
		let place = try framePlace(&runtime, arguments, "raku")
		return runtime.heap.makeStr(
			"CallFrame.new(annotations => {:file(\(StringMethods.quoted(place.file))), :line(\"\(place.line)\")})")
	}

	// MARK: Routines

	// `.rw`, whether a routine gives its result in its container, and
	// `.yada`, whether its body is a stub. A routine with several
	// candidates is neither, whatever its candidates are.
	static func routineHas(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, _ mark: RoutineMarks
	) throws(Raise) -> Value {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, "Routine", invocant)
		}
		if runtime.heap.isDispatcher(invocant) {
			return .bool(false)
		}
		let marks = runtime.marks(ofCallable: invocant)
		return .bool(marks.contains(mark))
	}

	// `.callwith(…)`: a call of the routine with these arguments.
	static func routineCallWith(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "callwith", "Routine", invocant)
		}
		// Read before anything is called, which would hide them.
		let named = HashMethods.namedArguments(runtime, arguments)
		var positional: [Value] = []
		var index = 1
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		return try runtime.call(invocant, positional, named: named)
	}

	// MARK: Candidates

	// `.candidates`: the candidates of a routine with several, in the order
	// of their declaration, and of any other code that code alone.
	static func codeCandidates(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "candidates", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "candidates", "Code", invocant)
		}
		let candidates = runtime.candidateValues(of: invocant)
		return runtime.makeList(candidates)
	}

	// `.is_dispatcher`: whether a call of the routine has candidates to
	// choose from.
	static func codeIsDispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "is_dispatcher", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "is_dispatcher", "Code", invocant)
		}
		if runtime.heap.isDispatcher(invocant) {
			return .bool(true)
		}
		let candidates = runtime.candidateValues(of: invocant)
		return .bool(candidates.count > 1)
	}

	// `.multi`: whether the routine is a candidate of a routine with
	// several.
	static func routineIsMulti(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let owner = try ownerOfCandidate(&runtime, arguments, "multi")
		return .bool(owner != nil)
	}

	// `.dispatcher`: the routine a candidate belongs to; the type object
	// `Mu` for any other routine, and `Nil` for a method.
	static func routineDispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if let owner = try ownerOfCandidate(&runtime, arguments, "dispatcher") {
			return owner
		}
		if isMethod(runtime, runtime.heap.decont(arguments[0])) {
			return runtime.nilValue
		}
		return .object(runtime.types.typeObject(of: .mu))
	}

	// Whether a value is a `Method` or a `Submethod`.
	static func isMethod(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		let type = runtime.heap.typeID(of: value)
		return runtime.types.isSubtype(type, of: .method) || runtime.types.isSubtype(type, of: .submethod)
	}

	// `.package` of a method: the class or the role it was declared in.
	static func methodPackage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(1, arguments, "package", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, "package", "Routine", invocant)
		}
		guard let type = runtime.declaringType(ofMethod: invocant) else {
			// A method made as a value belongs to no class, and neither
			// does what a method written in Swift says of itself.
			return .object(runtime.types.typeObject(of: .mu))
		}
		return .object(runtime.types.typeObject(of: type))
	}

	static func ownerOfCandidate(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value? {
		try Support.expect(1, arguments, method, &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			throw Support.typeObjectInvocant(&runtime, method, "Routine", invocant)
		}
		if let owner = runtime.dispatcher(ofCandidate: invocant) {
			return owner
		}
		return runtime.dispatcher(ofMethodCandidate: invocant)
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
			// their `proto`; so it is with a routine written in Swift. A
			// `proto` of a method nobody wrote takes any invocant.
			if parameters == "|" && (kind == "Method" || kind == "Submethod") {
				parameters = "::T  $:: |"
			}
			return runtime.heap.makeStr("proto \(word) \(name) (\(parameters)) {*}")
		}
		let body: String
		if runtime.marks(ofCallable: invocant).contains(.stub) {
			// Nothing to tell one stub from another by.
			body = "{ ... }"
		} else {
			let identity = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("WHICH"), on: invocant))
			let text = runtime.heap.keep(try runtime.callMethod(runtime.symbols.intern("Str"), on: identity))
			body = "{ #`(\(try runtime.stringify(text))) ... }"
		}
		if kind == "Block" {
			return runtime.heap.makeStr("-> \(parameters) \(body)")
		}
		var declared = runtime.dispatcher(ofMethodCandidate: invocant) == nil ? word : "multi " + word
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
		var invocant = runtime.heap.decont(arguments[0])
		// What `nextcallee` gives goes by the name of the routine it calls.
		let target = runtime.deferredTarget(of: invocant)
		if target.isObject {
			invocant = target
		}
		if runtime.heap.isDispatcher(invocant) {
			return runtime.heap.field(invocant.ref, DispatcherLayout.name)
		}
		guard runtime.heap.isClosure(invocant) || runtime.heap.isCode(invocant) else {
			throw runtime.fail(.invalidOperand, "name needs code, not \(runtime.typeName(of: invocant))")
		}
		// A regex that is a method goes by the name of the method.
		if let rule = runtime.ruleName(of: invocant) {
			return runtime.heap.makeStr(rule)
		}
		let code = runtime.heap.code(of: invocant.ref)
		return runtime.heap.makeStr(runtime.heap.name(ofCode: code))
	}

	// `$object.can('name')`, the same list `.^can` gives: the methods a call
	// under the name could reach, the one it would run first.
	static func muCan(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "can", &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		return try methodList(&runtime, arguments[1], of: type)
	}

	// `.^can('name')`: the metaobject, the object asked about, the name.
	static func howCan(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(3, arguments, "can", &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
		return try methodList(&runtime, arguments[2], of: type)
	}

	// One method for every type that has one of the name. A method written
	// in Swift is given as the code `.^lookup` of that type gives for it.
	static func methodList(_ runtime: inout Runtime, _ wanted: Value, of type: TypeID) throws(Raise) -> Value {
		let text = try runtime.stringify(wanted)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		guard let name = runtime.symbols.lookup(text) else {
			return list
		}
		for entry in runtime.methodsAnswering(name, in: type) {
			runtime.listPush(list, try methodValue(&runtime, entry, text))
		}
		return list
	}

	// A method of a type as a value a program can hold, the same one
	// `.^lookup` gives. Code is kept alive by its type, the value of a
	// method written in Swift by the runtime. Asked directly, not by a
	// call of `lookup`: `.can` is asked inside `map` and `grep`.
	static func methodValue(_ runtime: inout Runtime, _ entry: MethodEntry, _ text: String) throws(Raise) -> Value {
		if entry.kind == .code {
			return .object(entry.code)
		}
		guard let value = runtime.callableValue(of: entry.native, named: text, ofMethod: true) else {
			throw runtime.raise(.notYetImplemented, "The built-in method '\(text)' as a value not yet implemented. Sorry.")
		}
		return value
	}
}
