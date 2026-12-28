// The type `Capture`: the arguments of a call kept as a value, positional
// ones in a `List`, named ones in a `Map`. `\(…)` and a parameter `|c`
// make one; `Capture.new(:list, :hash)` and `.Capture` of a list or a hash
// make one too.
//
// The type, the layout of its two fields (`CaptureObjectLayout`) and the
// making of a capture belong to the core (`Runtime.makeCapture`), which
// makes captures for `\(…)` and `|c`; this file gives the type its methods.
// `Captures.make` is the library's way to make one from Swift values.

import RakuKitCore

enum Captures {
	static let typeName = Runtime.captureTypeName

	static func install(into runtime: inout Runtime) {
		// The core may have made the bare type already.
		let type = runtime.captureType()
		runtime.addMethod("new", to: type, captureNew)
		runtime.addMethod("list", to: type, captureList)
		runtime.addMethod("List", to: type, captureList)
		runtime.addMethod("hash", to: type, captureHash)
		runtime.addMethod("Capture", to: type, captureCapture)
		runtime.addMethod("elems", to: type, captureElems)
		runtime.addMethod("Numeric", to: type, captureNumeric)
		runtime.addMethod("Bool", to: type, captureBool)
		runtime.addMethod("Str", to: type, captureStr)
		runtime.addMethod("gist", to: type, captureGist)
		runtime.addMethod("raku", to: type, captureRaku)
		runtime.addMethod("Capture", to: .list, listCapture)
		runtime.addMethod("Capture", to: .map, mapCapture)
	}

	// MARK: Making and reading captures

	static func captureType(_ runtime: borrowing Runtime) -> TypeID? {
		runtime.findType(named: typeName)
	}

	/// Tells whether a value is a `Capture` that is not a type object.
	static func isCapture(_ runtime: inout Runtime, _ value: Value) -> Bool {
		// Asked here and not of the runtime, whose question costs a copy
		// of the whole of it.
		guard value.isObject, !runtime.heap.header(of: value.ref).isTypeObject, !runtime.heap.isList(value) else {
			return false
		}
		let capture = runtime.captureType()
		let type = runtime.heap.typeID(of: value)
		return runtime.types.isSubtype(type, of: capture)
	}

	/// Makes a `Capture` of the arguments given.
	///
	/// - Parameters:
	///   - positional: The positional arguments, stored as they are.
	///   - named: The named arguments, in order, stored as they are: one
	///     that is a container stays that variable. A name given twice
	///     keeps the last value.
	///   - type: The type to make, `Capture` when left out.
	/// - Returns: The capture; not rooted.
	static func make(
		_ runtime: inout Runtime,
		positional: [Value],
		named: [(name: String, value: Value)],
		type: TypeID? = nil
	) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		for argument in named {
			runtime.heap.protect(argument.value)
		}
		let list = runtime.heap.keep(runtime.makeList(positional))
		let hash = runtime.heap.keep(runtime.makeHash(type: .map))
		for argument in named {
			runtime.hashBind(hash.ref, key: argument.name, argument.value)
		}
		guard let type, type != runtime.captureType() else {
			return runtime.makeCapture(positional: list, named: hash)
		}
		// A type derived from `Capture`: the same fields, its own type.
		let object = runtime.heap.allocate(type: type, fieldCount: CaptureObjectLayout.fieldCount)
		runtime.heap.setField(object, CaptureObjectLayout.positional, list)
		runtime.heap.setField(object, CaptureObjectLayout.named, hash)
		return .object(object)
	}

	// The positional arguments of a capture, a `List`.
	static func positional(_ runtime: borrowing Runtime, _ capture: Value) -> Value {
		runtime.heap.field(capture.ref, CaptureObjectLayout.positional)
	}

	// The named arguments of a capture, a `Map`.
	static func named(_ runtime: borrowing Runtime, _ capture: Value) -> Value {
		runtime.heap.field(capture.ref, CaptureObjectLayout.named)
	}

	/// Tells whether two captures are equivalent (`eqv`): of the same type,
	/// with equivalent positional arguments and equivalent named ones,
	/// whatever their order.
	static func equivalent(_ runtime: inout Runtime, _ lhs: Value, _ rhs: Value) throws(Raise) -> Bool {
		guard runtime.heap.typeID(of: lhs) == runtime.heap.typeID(of: rhs) else {
			return false
		}
		let leftList = positional(runtime, lhs)
		let rightList = positional(runtime, rhs)
		if !(try TypeAndEquivalence.equivalent(&runtime, leftList, rightList)) {
			return false
		}
		let leftHash = named(runtime, lhs)
		let rightHash = named(runtime, rhs)
		return try TypeAndEquivalence.equivalent(&runtime, leftHash, rightHash)
	}

	// The invocant of a method that needs an instance.
	static func invocant(_ runtime: inout Runtime, _ arguments: Arguments, _ method: String) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			throw Support.typeObjectInvocant(&runtime, method, typeName, value)
		}
		return value
	}

	// The elements of a value given as the positional arguments of a new
	// capture, which has to be positional.
	static func elements(_ runtime: inout Runtime, of given: Value) throws(Raise) -> [Value] {
		let value = runtime.heap.decont(given)
		guard runtime.heap.isList(value) else {
			let shown = try TextForms.gist(&runtime, value)
			throw runtime.raise(.typeCheck, "Type check failed in binding to parameter '@list'; expected Positional but got \(runtime.typeName(of: value)) (\(shown))")
		}
		return ListOrdering.values(runtime, of: value)
	}

	// The keys and values of a hash, in its order.
	static func entries(_ runtime: borrowing Runtime, of hash: Value) -> [(name: String, value: Value)] {
		var result: [(name: String, value: Value)] = []
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				result.append((name: runtime.heap.string(of: key), value: runtime.heap.decont(runtime.heap.hashEntrySlot(hash.ref, entry))))
			}
			entry += 1
		}
		return result
	}

	// MARK: Methods

	// `Capture.new(:list(POSITIONAL), :hash(NAMED))`. The elements of the
	// hash are the arguments as they are: one that is a variable, or was
	// bound to one, stays that variable. This is also how an object hands
	// out an attribute that can be assigned to from outside when it is
	// taken apart.
	static func captureNew(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var positional: [Value] = []
		let list = runtime.namedArgument("list", of: arguments)
		if !list.isAbsent {
			positional = try elements(&runtime, of: list)
		}
		var named: [(name: String, value: Value)] = []
		let hash = runtime.heap.decont(runtime.namedArgument("hash", of: arguments))
		if runtime.heap.isHash(hash) {
			named = givenEntries(runtime, of: hash)
		}
		return make(&runtime, positional: positional, named: named, type: type)
	}

	// The entries of a hash as named arguments, each as its slot holds it.
	// An element bound to a plain value lies in a read-only container of
	// the hash's own, which is no variable of anybody: its value is the
	// argument.
	static func givenEntries(_ runtime: borrowing Runtime, of hash: Value) -> [(name: String, value: Value)] {
		var result: [(name: String, value: Value)] = []
		var entry = 0
		while entry < runtime.heap.hashEntryCount(hash.ref) {
			let key = runtime.heap.hashEntryKey(hash.ref, entry)
			if !key.isAbsent {
				var slot = runtime.heap.hashEntrySlot(hash.ref, entry)
				if slot.isContainer, runtime.heap.field(slot.ref, ScalarLayout.descriptor) == .object(runtime.core.boundValueDescriptor) {
					slot = runtime.heap.decont(slot)
				}
				result.append((name: runtime.heap.string(of: key), value: slot))
			}
			entry += 1
		}
		return result
	}

	// `.list`: the positional arguments.
	static func captureList(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "list")
		return positional(runtime, value)
	}

	// `.hash`: the named arguments.
	static func captureHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "hash")
		return named(runtime, value)
	}

	static func captureCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try invocant(&runtime, arguments, "Capture")
	}

	// `.Numeric`: the number of positional arguments. The type object is a
	// value without a number, as for `Mu`.
	static func captureNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			return try Numification.muNumeric(&runtime, arguments)
		}
		return try captureElems(&runtime, arguments)
	}

	// `.elems`: the number of positional arguments.
	static func captureElems(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1, Support.isTypeObject(runtime, runtime.heap.decont(arguments[0])) {
			// A type object is one value, as for every other type.
			return .int(1)
		}
		let value = try invocant(&runtime, arguments, "elems")
		return .int(Int64(runtime.heap.listCount(positional(runtime, value).ref)))
	}

	// `.Bool`: whether there is an argument of either kind.
	static func captureBool(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			return .bool(false)
		}
		return .bool(runtime.heap.listCount(positional(runtime, value).ref) > 0 || runtime.heap.hashCount(named(runtime, value).ref) > 0)
	}

	// `.Str`: the texts of the positional arguments, then a key and the
	// text of its value, separated by a tab, for each named one in the
	// order of the keys; all separated by spaces.
	static func captureStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			return try TextForms.undefinedStr(&runtime, value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		var parts: [String] = []
		for element in ListOrdering.values(runtime, of: positional(runtime, value)) {
			parts.append(try runtime.stringify(element))
		}
		let result = try HashMethods.sortedTexts(&runtime, named(runtime, value), limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			runtime.heap.string(of: key) + "\t" + (try runtime.stringify(slot))
		}
		parts.append(contentsOf: result.texts)
		return runtime.heap.makeStr(parts.joined(separator: " "))
	}

	// `.gist`: what `.raku` gives; `(Capture)` for the type object.
	static func captureGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, value))
		}
		return try captureRaku(&runtime, arguments)
	}

	// `.raku`: `\(…)` with the positional arguments as they
	// read in an argument list, then the named ones as pairs in the order
	// of the keys. A type derived from `Capture` shows as the call of its
	// `new`.
	static func captureRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			return runtime.heap.makeStr(runtime.typeName(of: value))
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		var list: [String] = []
		let arguments = positional(runtime, value)
		var index = 0
		while index < runtime.heap.listCount(arguments.ref) {
			// An argument held in a container shows as one item.
			let slot = runtime.heap.listSlot(arguments.ref, Int64(index))
			let element = slot.isAbsent ? runtime.listValue(arguments.ref, index) : slot
			list.append(try argumentText(&runtime, element, itemized: slot.isContainer))
			index += 1
		}
		// So does a named one: `\(:foo(Bool::True))` for the value of a
		// variable, `\(:foo)` for one that was written as a value.
		let pairs = try HashMethods.sortedTexts(&runtime, named(runtime, value), limit: nil) { (runtime: inout Runtime, key: Value, slot: Value) throws(Raise) -> String in
			try ObjectForms.pairText(&runtime, key: key, runtime.heap.decont(slot), itemized: ObjectForms.isHeld(runtime, slot))
		}.texts
		let type = runtime.heap.typeID(of: value)
		if type == captureType(runtime) {
			return runtime.heap.makeStr("\\(" + (list + pairs).joined(separator: ", ") + ")")
		}
		var parts: [String] = []
		if !list.isEmpty {
			parts.append("list => (" + list.joined(separator: ", ") + ")")
		}
		if !pairs.isEmpty {
			parts.append("hash => {" + pairs.joined(separator: ", ") + "}")
		}
		let name = runtime.typeName(of: value)
		return runtime.heap.makeStr(parts.isEmpty ? "\(name).new" : "\(name).new(" + parts.joined(separator: ", ") + ")")
	}

	// A positional argument as it reads in an argument list: a pair with
	// a text key is quoted, so it does not read as a named argument.
	static func argumentText(_ runtime: inout Runtime, _ element: Value, itemized: Bool = false) throws(Raise) -> String {
		let value = runtime.heap.decont(element)
		if runtime.heap.isPair(value) {
			let key = runtime.heap.decont(runtime.heap.pairKey(value.ref))
			if runtime.heap.isStr(key) {
				let content = runtime.heap.decont(runtime.heap.pairValue(value.ref))
				return StringMethods.quoted(runtime.heap.string(of: key)) + " => " + (try ObjectForms.rakuText(&runtime, content, itemized: false))
			}
		}
		return try ObjectForms.rakuText(&runtime, value, itemized: itemized)
	}

	// `.Capture` of a list: its elements as positional arguments, except
	// a pair, which is a named one under the text of its key.
	static func listCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isList(value) else {
			throw Support.typeObjectInvocant(&runtime, "Capture", "List", value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		try runtime.refuseLazy(value, "create a Capture from")
		return try capture(ofList: value, &runtime)
	}

	// The capture of the elements of a list that lies in rooted memory.
	static func capture(ofList value: Value, _ runtime: inout Runtime) throws(Raise) -> Value {
		var positional: [Value] = []
		var named: [(name: String, value: Value)] = []
		for element in ListOrdering.values(runtime, of: value) {
			if runtime.heap.isPair(element) {
				let key = runtime.heap.decont(runtime.heap.pairKey(element.ref))
				let name = runtime.heap.isStr(key) ? runtime.heap.string(of: key) : try runtime.stringify(key)
				named.append((name: name, value: runtime.heap.pairValue(element.ref)))
				continue
			}
			positional.append(element)
		}
		return make(&runtime, positional: positional, named: named)
	}

	// Installed last, so that the native functions registered before keep
	// their numbers.
	static func installLateForms(into runtime: inout Runtime) {
		runtime.addMethod("Capture", to: .pair, pairCapture)
		runtime.addMethod("antipairs", to: runtime.captureType(), captureAntipairs)
		// A match is a capture of what it caught already.
		runtime.addMethod("Capture", to: .match, ObjectForms.muSelf)
		runtime.addMethod("Hash", to: runtime.captureType(), captureHashCopy)
		runtime.addMethod("Capture", to: .seq, seqCapture)
		runtime.addMethod("Capture", to: .failure, failureCapture)
		// Types made in Swift have no attributes `Mu.Capture` could read;
		// their accessors stand in for them, in the order of their names.
		let accessors: [(type: String, names: [String])] = [
			(Paths.typeName, ["CWD", "path"]),
			(Processes.typeName, ["command", "err", "exitcode", "in", "out", "pid", "signal"]),
		]
		for entry in accessors {
			guard let type = runtime.findType(named: entry.type) else {
				continue
			}
			let names = entry.names
			runtime.addMethod("Capture", to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try accessorCapture(&runtime, arguments, names)
			}
		}
	}

	// Installed after the other built-ins, so that the native functions
	// registered before keep their numbers.
	static func installViews(into runtime: inout Runtime) {
		let type = runtime.captureType()
		let views: [(name: String, view: View)] = [("keys", .keys), ("values", .values), ("kv", .keysAndValues), ("pairs", .pairs)]
		for entry in views {
			let (name, view) = entry
			runtime.addMethod(name, to: type) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try captureView(&runtime, arguments, name, view)
			}
		}
	}

	// What a view of a capture gives of each argument.
	enum View {
		case keys
		case values
		case keysAndValues
		case pairs
	}

	// `.keys`, `.values`, `.kv` and `.pairs` of a capture: the positional
	// arguments under their positions, then the named ones under their
	// names, as a `Seq`. The type object has none, and gives an empty list.
	static func captureView(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, _ view: View
	) throws(Raise) -> Value {
		try Support.expect(1, arguments, method, &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard isCapture(&runtime, value) else {
			return runtime.makeEmptyList(type: .list)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		let list = positional(runtime, value)
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			add(runtime.heap.decont(runtime.listValue(list.ref, index)), under: .int(Int64(index)), view, to: result, &runtime)
			index += 1
		}
		for entry in entries(runtime, of: named(runtime, value)) {
			let name = runtime.heap.keep(runtime.heap.makeStr(entry.name))
			add(entry.value, under: name, view, to: result, &runtime)
		}
		return runtime.makeSeq(of: result)
	}

	// Puts what a view gives of one argument at the end of a rooted list.
	// The argument and its key lie in rooted memory.
	private static func add(_ value: Value, under key: Value, _ view: View, to result: Value, _ runtime: inout Runtime) {
		switch view {
		case .keys:
			runtime.listPush(result, key)
		case .values:
			runtime.listPush(result, value)
		case .keysAndValues:
			runtime.listPush(result, key)
			runtime.listPush(result, value)
		case .pairs:
			runtime.listPush(result, runtime.makePair(key: key, value: value))
		}
	}

	// `.Capture` of an object whose attributes are read through methods:
	// each as a named argument. The type object has no attributes to give.
	static func accessorCapture(_ runtime: inout Runtime, _ arguments: Arguments, _ names: [String]) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isDefined(value) else {
			throw Rationals.noAttributes(&runtime, value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var named: [(name: String, value: Value)] = []
		for name in names {
			let answer = runtime.heap.keep(runtime.heap.decont(try runtime.callMethod(runtime.symbols.intern(name), on: value)))
			named.append((name: name, value: answer))
		}
		return make(&runtime, positional: [], named: named)
	}

	// `.Hash` of a capture: its named arguments as a new `Hash`.
	static func captureHashCopy(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "Hash")
		return try runtime.callMethod(runtime.symbols.intern("Hash"), on: named(runtime, value))
	}

	// `.Capture` of a `Seq`: that of the list of its values, which uses
	// the sequence up.
	static func seqCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.isSeq(value), runtime.heap.isDefined(value) else {
			throw Support.typeObjectInvocant(&runtime, "Capture", "Seq", value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		try runtime.refuseLazy(value, "create a Capture from")
		let list = runtime.heap.keep(try runtime.reify(value))
		return try capture(ofList: list, &runtime)
	}

	// `.Capture` of a `Failure`: one that nobody handled throws its
	// exception, as every use of it does; the type object and a handled
	// one cannot be taken apart.
	static func failureCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if runtime.isFailure(value) && !runtime.isHandled(value) {
			throw runtime.raise(failure: value)
		}
		let shown = try runtime.stringify(runtime.callMethod(runtime.symbols.intern("gist"), on: value))
		throw runtime.raise(
			.cannotCapture,
			"Cannot unpack or Capture `\(shown)`.\n"
				+ "To create a Capture, add parentheses: \\(...)\n"
				+ "If unpacking in a signature, perhaps you needlessly used parentheses? -> ($x) {} vs. -> $x {}\n"
				+ "or missed `:` in signature unpacking? -> &c:(Int) {}")
	}

	// `.antipairs` of a capture: each positional argument with its
	// position as the value, then each named one with its name as the
	// value, as a `Seq`.
	static func captureAntipairs(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = try invocant(&runtime, arguments, "antipairs")
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		let list = positional(runtime, value)
		let result = runtime.heap.keep(runtime.makeEmptyList(type: .list))
		var index = 0
		while index < runtime.heap.listCount(list.ref) {
			let element = runtime.heap.decont(runtime.listValue(list.ref, index))
			runtime.listPush(result, runtime.makePair(key: element, value: .int(Int64(index))))
			index += 1
		}
		for entry in entries(runtime, of: named(runtime, value)) {
			let name = runtime.heap.keep(runtime.heap.makeStr(entry.name))
			runtime.listPush(result, runtime.makePair(key: entry.value, value: name))
		}
		return runtime.makeSeq(of: result)
	}

	// `.Capture` of a `Pair`: its two attributes, `key` and `value`, as
	// named arguments. The type object has no attributes to give.
	static func pairCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isPair(value), runtime.heap.isDefined(value) else {
			throw Rationals.noAttributes(&runtime, value)
		}
		let key = runtime.heap.decont(runtime.heap.pairKey(value.ref))
		let content = runtime.heap.pairValue(value.ref)
		return make(&runtime, positional: [], named: [(name: "key", value: key), (name: "value", value: content)])
	}

	// `.Capture` of a `Map` or a `Hash`: its pairs as named arguments.
	static func mapCapture(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isHash(value) else {
			throw Support.typeObjectInvocant(&runtime, "Capture", "Map", value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(value)
		if runtime.isObjectHash(value.ref) {
			// The keys are objects: each named argument is under the text
			// of its key.
			let pairs = runtime.heap.keep(runtime.hashPairs(value.ref))
			return try capture(ofList: pairs, &runtime)
		}
		return make(&runtime, positional: [], named: givenEntries(runtime, of: value))
	}
}
