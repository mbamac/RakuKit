// Names whose parts are known only when the program runs (`::($name)`,
// `$::($a)::b`, `MY::{$key}`), and the packages that stand for a scope or
// a frame as values (`MY::`, `OUTER::`).
//
// The place such a name is written in hands over what it can see: the
// names visible there with what each stands for (the same list a text
// compiled while the program runs gets), and the view of its scope, which
// leads to the views of the scopes around it. The parts are then taken one
// after the other, in a loop: each starts where the one before it ended,
// at a scope, at a frame of the callers, at a package or in the library.
// The last part is the name looked up there.
//
// Only code in which such a name is written pays for any of this.

extension Runtime {
	/// The name of the type of a package that stands for a scope or a
	/// frame, as a value.
	public static let pseudoStashTypeName = "PseudoStash"

	/// The name of the routine that looks up a name whose parts are given
	/// when the program runs. No program can write the name.
	///
	/// The arguments, in this order:
	/// - the names visible at the place with what each stands for, as the
	///   list a text compiled at run time is given, or `Nil`;
	/// - the cell the scope of the place keeps its view in, or `Nil`;
	/// - what is asked, a letter: `r` the value, `w` the value for a
	///   store (a variable of a package is made when it is missing), `b`
	///   a binding, `e` whether the name exists, `d` the removal of the
	///   name, `s` the package itself, with no name looked up in it. A
	///   `k` behind the letter says that the last part is a key, taken as
	///   it is; without it the parts are joined and cut at every `::`;
	/// - the sigil and the twigil written in front of the name, or an
	///   empty string;
	/// - the full name of the package the place stands in;
	/// - the value to bind, or `Nil`;
	/// - the parts, each a string or a value that gives one.
	///
	/// A name without a sigil that stands for nothing gives a `Failure`
	/// with `X::NoSuchSymbol`, and so does any name that is given as a
	/// whole by a text and names no package of the language. Every other
	/// name that stands for nothing gives `Nil`.
	public static let walkedNameRoutineName = "name walked through packages"

	// The name of the variable of `GLOBAL` that keeps what a program has
	// bound to names of the library through names given at run time. No
	// program can write the name, and no package shows it.
	static let libraryBindingsName = "%CORE bindings"

	/// What stands in front of a name of the library, with its sigil, in
	/// the view of the scope of a unit that keeps a cell for the name:
	/// the unit binds the name, and reads it through the cell. No
	/// variable has a space in its name.
	public static let libraryCellMark = "CORE "

	/// The name of the module the routines of the library written in the
	/// language are exported from.
	public static let libraryModuleName = "RakuKit core"

	/// The name of the routine that gives what a program has bound to a
	/// name of the library through a name given at run time. No program
	/// can write the name.
	///
	/// Two arguments: the name with its sigil, a string, and what the
	/// library has under the name, which is the answer when the program
	/// has bound nothing to it.
	public static let boundLibraryNameRoutineName = "name of the library as bound"

	// Registers the type and the routines of this file.
	mutating func installWalkedNames() {
		if findType(named: Runtime.pseudoStashTypeName) == nil {
			_ = try? defineType(name: Runtime.pseudoStashTypeName, parents: [.map])
		}
		registerRoutine(Runtime.walkedNameRoutineName, CoreWalkedNames.walkedName)
		registerRoutine(Runtime.boundLibraryNameRoutineName, CoreWalkedNames.boundLibraryName)
		registerRoutine(Runtime.contextPackageRoutineName, CoreWalkedNames.contextPackage)
		registerRoutine(Runtime.packageWordRoutineName, CoreWalkedNames.packageWord)
		registerRoutine(Runtime.packageWordWhoRoutineName, CoreWalkedNames.packageWordWho)
	}

	/// The name of the routine that makes the context a calling place
	/// handed over a package: the variables of the place under their
	/// names, and the context itself under ``contextPackageKey``, so that
	/// a text compiled while the program runs can still be given it. One
	/// argument, the context; any other value comes back as it is. No
	/// program can write the name.
	public static let contextPackageRoutineName = "caller context as a package"

	/// The key such a package keeps the context it was made from under.
	/// No variable has a space in its name.
	public static let contextPackageKey = "caller context"

	/// The name of the routine behind a package of the language written
	/// as a bare word (`MY`): the type of that name, which answers `WHO`
	/// with the package of the place the word was last written at. Two
	/// arguments: the word, a string, and that package. No program can
	/// write the name.
	public static let packageWordRoutineName = "package of the language as a word"

	// The name of the method `WHO` of such a type.
	static let packageWordWhoRoutineName = "WHO of a package of the language"

	// The name of the variable of `GLOBAL` that keeps, for each such
	// word, the package of the place it was last written at. No program
	// can write the name, and no package shows it.
	static let packageWordsName = "%pseudo package words"

	// What a program has bound to a name of the library, with its sigil,
	// through a name given at run time; absent when it has bound nothing.
	mutating func boundLibraryValue(named key: String) -> Value {
		guard let bindings = existingGlobalVariable(Runtime.libraryBindingsName), bindings.isObject, heap.isHash(bindings) else {
			return .absent
		}
		return hashFind(bindings.ref, key)
	}

	// An empty package of the kind that stands for a scope. Not rooted.
	mutating func makePseudoStash() -> Value {
		makeHash(type: findType(named: Runtime.pseudoStashTypeName) ?? .map)
	}

	// The first character of the description of a view: the kind of its
	// scope.
	func scopeViewKind(_ view: Value) -> Character {
		scopeViewLines(view).first?.first ?? "B"
	}

	// The view of the innermost scope a frame below the running one waits
	// in; absent for a frame of code that keeps no views.
	func scopeView(ofFrame depth: Int) -> Value {
		guard depth >= 0, depth < task.pointee.frameCount - 1,
			let viewName = symbols.lookup(Runtime.scopeViewVariableName),
			let listed = listedVariable(viewName.id, inFrame: depth, dynamicOnly: false)
		else {
			return .absent
		}
		let view = heap.decont(task.pointee.registers[listed.slot])
		return isScopeView(view) ? view : .absent
	}

	/// Whether a name with its sigil has the twigil of a dynamic
	/// variable, as `$*x` has: a star after the sigil and a name after it.
	/// - Parameter name: The name as a scope keeps it, sigil included.
	public static func isDynamicName(_ name: String) -> Bool {
		name.dropFirst().first == "*" && name.count > 2
	}

	// Whether what a scope keeps under a name is a dynamic variable: one
	// with the twigil, the match and the error of a routine, or one
	// declared so. The variable itself is asked, so a name bound to a
	// dynamic variable is one too.
	func isDynamicEntry(_ name: String, _ value: Value) -> Bool {
		Runtime.isDynamicName(name) || name == "$/" || name == "$!" || isMarkedDynamic(value)
	}

	// Whether the code a frame called may take a variable the frame
	// lists: one listed as dynamic, or one that is dynamic by what it
	// holds or by its name.
	func isOpenToCallees(_ listed: ListedVariable, named name: String) -> Bool {
		if listed.isDynamic {
			return true
		}
		let held = task.pointee.registers[listed.slot]
		return isDynamicEntry(name, listed.isBoxed ? heap.decont(held) : held)
	}

	// What a list of visible names has under a name; absent when the
	// value is no such list and when the list has no such name.
	func visibleValue(_ name: String, in context: Value) -> Value {
		let list = heap.decont(context)
		guard list.isObject, heap.isList(list), heap.isDefined(list), heap.listCount(list.ref) >= 1 else {
			return .absent
		}
		let first = heap.listSlot(list.ref, 0)
		guard first.isObject, heap.isStr(first) else {
			return .absent
		}
		var index = 1
		let count = heap.listCount(list.ref)
		for entry in heap.string(of: first).split(separator: "\n", omittingEmptySubsequences: false) {
			if index >= count {
				break
			}
			if entry == name[...] {
				return heap.listSlot(list.ref, Int64(index))
			}
			index += 1
		}
		return .absent
	}

	// What the library has under a name with its sigil, or without one for
	// a type; absent when it has nothing. What the program has bound to
	// the name through a name given at run time comes first.
	mutating func libraryValue(named key: String) -> Value {
		let bound = boundLibraryValue(named: key)
		if !bound.isAbsent {
			return bound
		}
		if key.hasPrefix("&") {
			// In the order a routine named without any package is looked
			// for when no scope declares it, so that both ways give the
			// same object.
			let name = String(key.dropFirst())
			if let found = operatorValue(named: name) {
				return found
			}
			if let found = exportedRoutine(named: name, ofModule: Runtime.libraryModuleName) {
				return found
			}
			if let found = routineValue(named: name) {
				return found
			}
			return .absent
		}
		guard let first = key.unicodeScalars.first, first != "$", first != "@", first != "%" else {
			return .absent
		}
		if let type = findType(named: key) {
			return .object(types.typeObject(of: type))
		}
		// The numbers the language has a word for.
		switch key {
		case "pi", "π":
			return .num(Double.pi)
		case "tau", "τ":
			return .num(2 * Double.pi)
		case "e", "𝑒":
			return .num(2.718281828459045)
		default:
			return .absent
		}
	}

	// A dynamic variable by its name with sigil and twigil, as the code
	// that asks sees it: in its own frame, in the frames that called, and
	// then in the packages a dynamic lookup ends in. Absent when there is
	// none; nothing is made.
	mutating func dynamicValue(named key: String) throws(Raise) -> Value {
		guard let symbol = symbols.lookup(key) else {
			return try processValue(named: key)
		}
		if let found = dynamicVariableSeenByNative(named: symbol) {
			return found
		}
		return try processValue(named: key)
	}

	// Where a dynamic lookup ends when no frame has the name: the
	// environment, the arguments, a variable of `GLOBAL` under the name
	// without the twigil, a variable of the process. Absent when there is
	// none.
	mutating func processValue(named key: String) throws(Raise) -> Value {
		var plain = key
		if plain.count >= 2 {
			plain.remove(at: plain.index(after: plain.startIndex))
		}
		if plain == "%ENV" {
			return environmentHash()
		}
		if plain == "@ARGS" {
			return argumentsArray()
		}
		if let known = existingGlobalVariable(plain) {
			return known
		}
		return try processPackageVariable(plain, dynamic: symbols.intern(key).id, makes: false)
	}

	// The failure of a name that stands for nothing.
	mutating func noSuchSymbol(_ name: String) -> Raise {
		asFailure(raise(ExceptionName("X::NoSuchSymbol"), "No such symbol '\(name)'", fields: [FaultField("symbol", .string(name))]))
	}

	// The same as an exception thrown at once: a name that stands for
	// nothing cannot be stored into or bound.
	mutating func noSuchSymbol(_ name: String, thrown: Bool) -> Raise {
		guard thrown else {
			return noSuchSymbol(name)
		}
		return raise(ExceptionName("X::NoSuchSymbol"), "No such symbol '\(name)'", fields: [FaultField("symbol", .string(name))])
	}
}

// Where the parts of a name taken so far have led.
struct WalkedPlace {
	enum Kind {
		// A scope of the program, known by its view or, at the place the
		// name is written in, by the names visible there.
		case scope
		// The library: what lies around every program.
		case library
		// A frame of the callers.
		case frame
		// A package with variables of its own.
		case package
		// A step led out of everything: no name stands for anything.
		case nowhere
	}

	var kind = Kind.scope
	// The view of the scope; absent when the code keeps none.
	var view = Value.absent
	// True until a part moves away from the place the name is written
	// in: the names visible there answer a search through every scope.
	var isAtSite = true
	// The frame the scope belongs to, or the frame itself; below zero
	// when a step out of a function has left the frames behind.
	var depth = 0
	// The search goes on through the scopes around.
	var searchesOutwards = true
	// A name with the twigil of a dynamic variable is looked for through
	// the callers.
	var starIsDynamic = true
	// The nearest dynamic variable is looked for, through the blocks of
	// the frame and then through every frame that called.
	var searchesCallers = false
	// The scope was reached from a block that runs where it stands, by a
	// step to its caller: only a dynamic variable may be taken.
	var isCallingBlock = false
	// The full name of the package.
	var package = ""
	// A part named a package of the language itself.
	var hasPseudoStep = false
	// The view of the scope of the unit the name is written in, which
	// lists the cells of the names of the library that unit binds;
	// absent when the code keeps no views.
	var unit = Value.absent
	// A step to the caller has left code that a routine of the library
	// called: the place is that routine, which has no names, and `depth`
	// is the frame that called it.
	var isInLibraryRoutine = false
	// The name is only asked about (whether it exists, its key): a
	// variable of a caller need not be dynamic for that.
	var asksOnly = false
	// The name is stored into or bound: a package it names that does
	// not exist is an exception at once, not a failure handed back.
	var throwsUnknown = false
}

enum CoreWalkedNames {
	static let sigils: Set<Character> = ["$", "@", "%", "&"]
	// The packages of the language that stand for a scope, a frame or a
	// package found from the place a name is written in.
	static let pseudoPackages: Set<String> = [
		"MY", "LEXICAL", "OUTER", "OUTERS", "UNIT", "SETTING", "CORE", "CALLER", "CALLERS", "CLIENT", "DYNAMIC", "OUR", "GLOBAL",
		"PROCESS",
	]

	// See `Runtime.walkedNameRoutineName`. The arguments lie in registers
	// of the caller.
	static func walkedName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 6 else {
			throw runtime.fail(.invalidOperand, "A name walked through packages needs the place, what is asked and the parts")
		}
		let asked = runtime.heap.decont(arguments[2])
		let prefixed = runtime.heap.decont(arguments[3])
		let current = runtime.heap.decont(arguments[4])
		guard runtime.heap.isStr(asked), runtime.heap.isStr(prefixed), runtime.heap.isStr(current) else {
			throw runtime.fail(.invalidOperand, "A name walked through packages needs the place, what is asked and the parts")
		}
		// The letters, then how the answer is shaped, then how many keys
		// the last parts are.
		let fields = runtime.heap.string(of: asked).split(separator: "/", omittingEmptySubsequences: false)
		let request = fields.first.map { String($0) } ?? "r"
		let shape = fields.count > 1 ? String(fields[1]) : ""
		let keyCount = fields.count > 2 ? max(Int(fields[2]) ?? 1, 1) : 1
		let operation = request.first ?? "r"
		let endsInKey = request.dropFirst().first == "k"
		var sigil = runtime.heap.string(of: prefixed)
		let currentPackage = runtime.heap.string(of: current)

		// The parts as texts. A part that holds nothing names nothing.
		var texts: [String] = []
		var index = 6
		while index < arguments.count {
			let part = runtime.heap.decont(arguments[index])
			index += 1
			if part.isObject, runtime.heap.isStr(part) {
				texts.append(runtime.heap.string(of: part))
			} else if part.isObject, !runtime.heap.isDefined(part) {
				texts.append("")
			} else {
				texts.append(try runtime.stringify(part))
			}
		}
		var key: String? = nil
		// The keys behind the first, when several are asked for at once.
		var furtherKeys: [String] = []
		if endsInKey, operation != "s" {
			if keyCount > 1, texts.count >= keyCount {
				furtherKeys = Array(texts.suffix(keyCount - 1))
				texts.removeLast(keyCount - 1)
			}
			key = texts.popLast()
		}
		var steps = parts(of: texts.joined(separator: "::"))
		if !endsInKey, sigil.isEmpty, let first = steps.first, let mark = first.first, sigils.contains(mark), first.count > 1 {
			// `::('$Foo::v')`: the sigil stands in front of the whole.
			var body = first
			body.removeFirst()
			if body.first == "*" && body.count > 1 && steps.count > 1 {
				body.removeFirst()
				sigil = String(mark) + "*"
			} else {
				sigil = String(mark)
			}
			steps[0] = body
		} else if !endsInKey, !sigil.isEmpty, let first = steps.first, first.hasPrefix(sigil), first.count > sigil.count {
			// `$::('$x')` asks for `$x`.
			steps[0] = String(first.dropFirst(sigil.count))
		}
		if operation != "s" && !endsInKey {
			if let last = steps.popLast() {
				if let mark = last.first, sigils.contains(mark) {
					// `::('Foo::$v')`: the sigil stands with the name.
					key = last
				} else {
					key = sigil + last
				}
			}
		} else if let written = key, !sigil.isEmpty, !(written.first.map { sigils.contains($0) } ?? false) {
			key = sigil + written
		}
		// The name as a whole, for a failure.
		var full = steps.joined(separator: "::")
		if let key {
			full = full.isEmpty ? key : full + "::" + key
		}
		if operation != "s" && (key == nil || key == "" || (key == sigil && !sigil.isEmpty)) {
			// Nothing was named at all.
			throw runtime.noSuchSymbol("")
		}

		var place = WalkedPlace()
		place.depth = runtime.task.pointee.frameCount - 1
		place.asksOnly = operation == "e" || shape == "k"
		place.throwsUnknown = operation == "w" || operation == "b"
		if arguments[1].isContainer {
			let view = runtime.heap.decont(arguments[1])
			if runtime.isScopeView(view) {
				place.view = view
				place.unit = runtime.unitScopeView(from: view)
			}
		}
		// A package that is stored into, asked for as a value or asked
		// for a key exists by being named; one a text names as part of a
		// name has to exist.
		// A store and a binding make packages only below a package with
		// variables of its own that the name starts at; any other
		// package they name has to exist.
		let startsAtPackage = steps.first.map { $0 == "OUR" || $0 == "GLOBAL" || $0 == "PROCESS" } ?? false
		// A name behind a sigil comes with its last part as the key
		// (`$::('Nope')::x`): stored into or bound, it is held to the
		// same rule, where a key asked of the table of a package
		// (`Foo::<$x>`) names that package into being.
		let storesBehindSigil = (operation == "w" || operation == "b") && endsInKey && !sigil.isEmpty
		let namesPackages =
			((operation == "w" || operation == "b") && startsAtPackage) || operation == "s" || (endsInKey && !storesBehindSigil)
		// A name without a sigil that nothing else knows may be a module
		// loaded while the program runs, under its whole name.
		let mayBeModule = operation == "r" && !endsInKey && sigil.isEmpty && !(key?.first.map { sigils.contains($0) } ?? true)
		do throws(Raise) {
			for step in steps {
				try take(
					step, from: &place, context: arguments[0], currentPackage: currentPackage, makesPackages: namesPackages, full: full,
					&runtime)
			}
		} catch {
			if mayBeModule, let module = runtime.loadedModulePackage(named: full) {
				return module
			}
			throw error
		}

		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		guard let key else {
			return try packageValue(at: place, context: arguments[0], &runtime)
		}
		if !shape.isEmpty || keyCount > 1 {
			return try answers(
				to: [key] + furtherKeys, shape: shape, asksExistence: operation == "e", severally: keyCount > 1, at: place,
				context: arguments[0], &runtime)
		}
		if operation == "r", pseudoPackages.contains(key) {
			// `::.<MY>`: a package of the language asked for by name is
			// the package, as where it is written as a part.
			try take(key, from: &place, context: arguments[0], currentPackage: currentPackage, makesPackages: false, full: full, &runtime)
			return try packageValue(at: place, context: arguments[0], &runtime)
		}
		let hasSigil = key.first.map { sigils.contains($0) } ?? false
		switch operation {
		case "b":
			return try bind(key, at: place, to: arguments[5], context: arguments[0], &runtime)
		case "d":
			guard place.kind == .package else {
				throw runtime.asFailure(runtime.raise(.adHoc, "Can not remove values from a PseudoStash"))
			}
			let removed = runtime.removePackageVariable(Runtime.variableName(key, inPackage: place.package))
			return removed.isAbsent ? runtime.nilValue : removed
		case "e":
			let found = try find(key, at: place, context: arguments[0], makes: false, &runtime)
			return .bool(!found.isAbsent)
		default:
			let found = try find(key, at: place, context: arguments[0], makes: operation == "w", &runtime)
			if !found.isAbsent {
				return found
			}
			if endsInKey, place.kind == .package {
				// The table of a package has nothing under a key it
				// does not know.
				return .object(runtime.core.anyObject)
			}
			if mayBeModule, !place.hasPseudoStep, let module = runtime.loadedModulePackage(named: full) {
				return module
			}
			if place.kind == .frame {
				// A name a calling frame does not have gives no value.
				return runtime.nilValue
			}
			if !hasSigil || (!endsInKey && !place.hasPseudoStep) {
				throw runtime.noSuchSymbol(full, thrown: operation == "w")
			}
			return runtime.nilValue
		}
	}

	// The name of the package a type keeps its variables in: its own
	// name, and for a class declared without one the name all such
	// classes share, which is their name without what tells them apart.
	static func packageName(ofType type: TypeID, _ runtime: inout Runtime) -> String {
		let name = runtime.types.name(of: type)
		return name.hasPrefix("<anon|") ? "<anon>" : name
	}

	// See `Runtime.contextPackageRoutineName`. The argument lies in a
	// register of the caller.
	static func contextPackage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 1 else {
			throw runtime.fail(.invalidOperand, "The context of a caller as a package needs the context")
		}
		let list = runtime.heap.decont(arguments[0])
		guard list.isObject, runtime.heap.isList(list), runtime.heap.isDefined(list), runtime.heap.listCount(list.ref) >= 1 else {
			return arguments[0]
		}
		let first = runtime.heap.listSlot(list.ref, 0)
		guard first.isObject, runtime.heap.isStr(first) else {
			return arguments[0]
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let made = runtime.heap.keep(runtime.makePseudoStash())
		runtime.hashBind(made.ref, key: Runtime.contextPackageKey, list)
		var index = 1
		let count = runtime.heap.listCount(list.ref)
		for entry in runtime.heap.string(of: first).split(separator: "\n", omittingEmptySubsequences: false) {
			if index >= count {
				break
			}
			let name = String(entry)
			let held = runtime.heap.listSlot(list.ref, Int64(index))
			index += 1
			// The words a context carries about the code have no sigil
			// or a space in them.
			if let mark = name.first, sigils.contains(mark), !name.contains(" "), !Runtime.isUnwrittenName(name), !held.isAbsent {
				runtime.hashBind(made.ref, key: name, held)
			}
		}
		return made
	}

	// See `Runtime.packageWordRoutineName`.
	static func packageWord(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "A package of the language as a word needs the word and the package")
		}
		let named = runtime.heap.decont(arguments[0])
		guard named.isObject, runtime.heap.isStr(named) else {
			throw runtime.fail(.invalidOperand, "A package of the language as a word needs the word and the package")
		}
		let name = runtime.heap.string(of: named)
		let isNew = runtime.findType(named: Runtime.packageObjectPrefix + name) == nil
		let type = try runtime.packageObjectType(named: name, isModule: true)
		if isNew, let who = runtime.findRoutine(Runtime.packageWordWhoRoutineName) {
			runtime.types.addMethod(.nativeFunction(who), named: runtime.symbols.intern("WHO"), to: type)
		}
		// The table is kept alive by the runtime, and keeps the package.
		let holder = runtime.globalVariable(Runtime.packageWordsName)
		if holder.isObject, runtime.heap.isHash(holder) {
			runtime.hashBind(holder.ref, key: name, runtime.heap.decont(arguments[1]))
		}
		return .object(runtime.types.typeObject(of: type))
	}

	// `WHO` of the type a package of the language written as a word is:
	// the package of the place the word was last written at.
	static func packageWordWho(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "WHO")
		if let holder = runtime.existingGlobalVariable(Runtime.packageWordsName), holder.isObject, runtime.heap.isHash(holder) {
			let kept = runtime.hashFind(holder.ref, runtime.types.name(of: type))
			if !kept.isAbsent {
				return runtime.heap.decont(kept)
			}
		}
		return runtime.makePseudoStash()
	}

	// What several keys asked for at once stand for at a place, and what
	// a key stands for in the shape an adverb asks for: the key, the
	// value, both, or a pair, each only for a key that stands for
	// something. Without a shape a key that stands for nothing gives
	// what one asked for alone gives. One key gives its answer, or an
	// empty list; several give a list. Called with a scope of roots
	// open.
	static func answers(
		to keys: [String],
		shape: String,
		asksExistence: Bool,
		severally: Bool,
		at place: WalkedPlace,
		context: Value,
		_ runtime: inout Runtime
	) throws(Raise) -> Value {
		var results: [Value] = []
		for key in keys {
			let found = try find(key, at: place, context: context, makes: false, &runtime)
			if asksExistence {
				results.append(.bool(!found.isAbsent))
				continue
			}
			if shape.isEmpty {
				if !found.isAbsent {
					results.append(found)
				} else {
					results.append(place.kind == .package ? .object(runtime.core.anyObject) : runtime.nilValue)
				}
				continue
			}
			guard !found.isAbsent else {
				continue
			}
			// What is made here lives through the scope of roots.
			switch shape {
			case "k":
				results.append(runtime.heap.keep(runtime.heap.makeStr(key)))
			case "v":
				results.append(found)
			case "kv":
				results.append(runtime.heap.keep(runtime.heap.makeStr(key)))
				results.append(found)
			default:
				let name = runtime.heap.keep(runtime.heap.makeStr(key))
				results.append(runtime.heap.keep(runtime.makePair(key: name, value: found)))
			}
		}
		if !severally && shape != "kv", let only = results.first {
			return only
		}
		return runtime.makeList(results)
	}

	// The parts of a name, cut wherever two colons stand; a single colon
	// belongs to its part (`infix:<+>`), and nothing stands between two
	// cuts in a row.
	static func parts(of name: String) -> [String] {
		var found: [String] = []
		var part = ""
		var pending = false
		for character in name {
			if character == ":" {
				if pending {
					if !part.isEmpty {
						found.append(part)
					}
					part = ""
					pending = false
				} else {
					pending = true
				}
				continue
			}
			if pending {
				part.append(":")
				pending = false
			}
			part.append(character)
		}
		if pending {
			part.append(":")
		}
		if !part.isEmpty {
			found.append(part)
		}
		return found
	}

	// Takes one part of a name: moves the place, or changes how the name
	// is looked for there.
	static func take(
		_ step: String,
		from place: inout WalkedPlace,
		context: Value,
		currentPackage: String,
		makesPackages: Bool,
		full: String,
		_ runtime: inout Runtime
	) throws(Raise) {
		if place.kind == .nowhere {
			return
		}
		if place.isInLibraryRoutine, ["MY", "LEXICAL", "OUTER", "OUTERS", "UNIT", "SETTING"].contains(step) {
			// A routine of the library shows no scopes.
			place.kind = .nowhere
			return
		}
		switch step {
		case "MY", "LEXICAL":
			place.hasPseudoStep = true
			if place.kind == .frame {
				// The scope that frame waits in.
				place.view = runtime.scopeView(ofFrame: place.depth)
				place.kind = .scope
			} else if place.kind == .package {
				place.kind = .nowhere
				return
			}
			place.searchesOutwards = true
			place.starIsDynamic = step == "MY" && place.isAtSite
			place.searchesCallers = false
			place.isCallingBlock = false
		case "OUTER", "OUTERS", "UNIT", "SETTING":
			place.hasPseudoStep = true
			if place.kind == .frame {
				place.view = runtime.scopeView(ofFrame: place.depth)
				place.kind = .scope
			}
			guard place.kind == .scope, !place.view.isAbsent else {
				// Nothing lies around the library, a package has no
				// scope, and code that keeps no views cannot tell.
				place.kind = .nowhere
				return
			}
			place.isAtSite = false
			place.starIsDynamic = false
			place.searchesCallers = false
			place.isCallingBlock = false
			if step == "OUTER" || step == "OUTERS" {
				if runtime.scopeViewKind(place.view) != "B" {
					// Out of the function: the scope around belongs to
					// no frame that is known here.
					place.depth = -1
				}
				let outer = runtime.outerScopeView(place.view)
				if outer.isAbsent {
					place.kind = .library
				} else {
					place.view = outer
				}
				place.searchesOutwards = step == "OUTERS"
				return
			}
			let unit = runtime.unitScopeView(from: place.view)
			guard !unit.isAbsent else {
				place.kind = .nowhere
				return
			}
			place.depth = -1
			if step == "UNIT" {
				place.view = unit
				place.searchesOutwards = false
				return
			}
			let around = runtime.outerScopeView(unit)
			if around.isAbsent {
				place.kind = .library
			} else {
				place.view = around
			}
			place.searchesOutwards = true
		case "CORE":
			place.hasPseudoStep = true
			place.kind = .library
			place.isAtSite = false
			place.searchesOutwards = false
			place.starIsDynamic = false
			place.searchesCallers = false
			place.isCallingBlock = false
		case "CALLER", "CALLERS", "CLIENT":
			// `CLIENT` is taken for the nearest caller: the package a
			// frame was written in is not known to the frames.
			place.hasPseudoStep = true
			guard place.kind == .scope || place.kind == .frame, place.depth >= 0 else {
				place.kind = .nowhere
				return
			}
			place.isAtSite = false
			place.starIsDynamic = false
			place.searchesOutwards = false
			place.searchesCallers = step == "CALLERS"
			if place.kind == .scope, !place.view.isAbsent, runtime.scopeViewKind(place.view) == "B" {
				// A block that runs where it stands is called by the
				// block around it, in the same frame.
				let outer = runtime.outerScopeView(place.view)
				if !outer.isAbsent {
					place.view = outer
					place.isCallingBlock = true
					return
				}
			}
			if place.kind == .frame, place.isInLibraryRoutine {
				// Out of the routine of the library, to the frame that
				// called it.
				place.isInLibraryRoutine = false
				return
			}
			guard place.depth >= 1 else {
				// The outermost frame.
				place.kind = .nowhere
				return
			}
			// Code a routine of the library called (a text it compiled,
			// a block it was handed) has that routine as its caller,
			// which has no names; the frame below called the routine.
			place.isInLibraryRoutine =
				runtime.task.pointee.frames[place.depth].returnPC == nil || runtime.isEvaluatedTextFrame(place.depth)
			place.depth -= 1
			place.kind = .frame
			place.view = .absent
			place.isCallingBlock = false
		case "DYNAMIC":
			place.hasPseudoStep = true
			guard place.kind == .scope || place.kind == .frame else {
				place.kind = .nowhere
				return
			}
			place.searchesCallers = true
			place.starIsDynamic = true
		case "OUR":
			place.hasPseudoStep = true
			place.kind = .package
			place.package = currentPackage.isEmpty ? Runtime.globalPackageName : currentPackage
		case "GLOBAL", "PROCESS":
			place.hasPseudoStep = true
			place.kind = .package
			place.package = step
		case "COMPILING":
			throw runtime.raise(.notYetImplemented, "The pseudo-package 'COMPILING' is not yet implemented. Sorry.")
		default:
			if place.kind == .package {
				// What the package keeps under the name may be another
				// package under a name of its own.
				let table = runtime.stash(ofPackage: place.package)
				let kept = runtime.heap.decont(runtime.hashFind(table.ref, step))
				if !kept.isAbsent, kept.isObject, runtime.heap.header(of: kept.ref).isTypeObject,
					!runtime.isPackageObjectType(runtime.heap.typeID(of: kept))
				{
					place.package = packageName(ofType: runtime.heap.typeID(of: kept), &runtime)
				} else {
					place.package = place.package == Runtime.globalPackageName ? step : place.package + "::" + step
				}
				return
			}
			guard place.kind == .scope || place.kind == .library else {
				place.kind = .nowhere
				return
			}
			// The first part of a name that is no package of the
			// language. The names a `require` brought into the scope
			// come first: this is where they are to be asked for, before
			// the scopes.
			//
			// Then a package by its name: one the scopes know, then one
			// everybody knows.
			var known = Value.absent
			if place.kind == .scope {
				known = try find(step, at: place, context: context, makes: false, &runtime)
			}
			if !known.isAbsent, known.isObject, runtime.heap.header(of: known.ref).isTypeObject {
				// A package that is no class keeps its things under the
				// name it is written with.
				let type = runtime.heap.typeID(of: known)
				place.package = runtime.isPackageObjectType(type) ? step : packageName(ofType: type, &runtime)
			} else if runtime.findType(named: step) != nil || runtime.isKnownPackage(step) || makesPackages {
				place.package = step
			} else {
				throw runtime.noSuchSymbol(full, thrown: place.throwsUnknown)
			}
			place.kind = .package
		}
	}

	// What a name stands for at a place, as it is; absent when it stands
	// for nothing there. With `makes`, a variable of a package that is
	// missing is made.
	static func find(_ key: String, at place: WalkedPlace, context: Value, makes: Bool, _ runtime: inout Runtime) throws(Raise) -> Value {
		switch place.kind {
		case .nowhere:
			return .absent
		case .library:
			return libraryMember(key, at: place, &runtime)
		case .package:
			return try packageMember(key, of: place.package, makes: makes, &runtime)
		case .frame:
			guard let symbol = runtime.symbols.lookup(key) else {
				if place.searchesCallers && Runtime.isDynamicName(key) {
					return try runtime.processValue(named: key)
				}
				return .absent
			}
			if place.searchesCallers {
				if let listed = callerVariable(symbol.id, from: place.depth, runtime) {
					return held(listed, runtime)
				}
				return try lastResort(key, &runtime)
			}
			if place.isInLibraryRoutine {
				return .absent
			}
			if key == "$_" {
				return try unlistedName(key, at: place, &runtime)
			}
			guard let listed = runtime.listedVariable(symbol.id, inFrame: place.depth, dynamicOnly: false) else {
				return try unlistedName(key, at: place, &runtime)
			}
			guard place.asksOnly || runtime.isOpenToCallees(listed, named: key) else {
				throw runtime.callerNotDynamic(key)
			}
			return held(listed, runtime)
		case .scope:
			break
		}
		if place.isCallingBlock || place.searchesCallers {
			// The blocks of the frame, nearest first: a dynamic variable
			// one of them declares.
			var view = place.view
			while !view.isAbsent {
				if let entry = runtime.scopeViewEntry(key, in: view) {
					var value = runtime.scopeViewSlot(view, entry.slot)
					if entry.isBoxed {
						value = runtime.heap.decont(value)
					}
					if runtime.isDynamicEntry(key, value) || (place.asksOnly && !place.searchesCallers) {
						return value
					}
					if !place.searchesCallers {
						throw runtime.callerNotDynamic(key)
					}
				}
				guard runtime.scopeViewKind(view) == "B" else {
					break
				}
				view = runtime.outerScopeView(view)
			}
			guard place.searchesCallers else {
				return .absent
			}
			if place.view.isAbsent, place.isAtSite, Runtime.isDynamicName(key) {
				return try runtime.dynamicValue(named: key)
			}
			if place.depth >= 1, let symbol = runtime.symbols.lookup(key), let listed = callerVariable(symbol.id, from: place.depth - 1, runtime) {
				return held(listed, runtime)
			}
			return try lastResort(key, &runtime)
		}
		if place.starIsDynamic && Runtime.isDynamicName(key) {
			return try runtime.dynamicValue(named: key)
		}
		if place.isAtSite && place.searchesOutwards {
			// The names visible at the place, each with what it stands
			// for now.
			let seen = runtime.visibleValue(key, in: context)
			if !seen.isAbsent {
				return seen
			}
		}
		var view = place.view
		while !view.isAbsent {
			if let entry = runtime.scopeViewEntry(key, in: view) {
				let value = runtime.scopeViewSlot(view, entry.slot)
				return entry.isBoxed ? runtime.heap.decont(value) : value
			}
			guard place.searchesOutwards else {
				return .absent
			}
			view = runtime.outerScopeView(view)
		}
		guard place.searchesOutwards else {
			return .absent
		}
		// A search through every scope ends in the library, and then in
		// the package everything without a package belongs to.
		let library = libraryMember(key, at: place, &runtime)
		if !library.isAbsent {
			return library
		}
		return try packageMember(key, of: Runtime.globalPackageName, makes: false, &runtime)
	}

	// The cell the unit a name is written in keeps for a name of the
	// library it binds; nil when the unit keeps none for the name.
	static func libraryCell(_ key: String, at place: WalkedPlace, _ runtime: inout Runtime) -> Value? {
		guard !place.unit.isAbsent, let entry = runtime.scopeViewEntry(Runtime.libraryCellMark + key, in: place.unit) else {
			return nil
		}
		let cell = runtime.scopeViewSlot(place.unit, entry.slot)
		return entry.isBoxed && cell.isContainer ? cell : nil
	}

	// What a name stands for in the library, as the unit the name is
	// written in sees it: what that unit has bound to the name first.
	// Absent when the library has nothing under the name.
	static func libraryMember(_ key: String, at place: WalkedPlace, _ runtime: inout Runtime) -> Value {
		if let cell = libraryCell(key, at: place, &runtime) {
			return runtime.heap.decont(cell)
		}
		return runtime.libraryValue(named: key)
	}

	// See `Runtime.boundLibraryNameRoutineName`. Nothing is allocated.
	static func boundLibraryName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "A name of the library as bound needs the name and what the library has")
		}
		let key = runtime.heap.decont(arguments[0])
		if key.isObject, runtime.heap.isStr(key) {
			let bound = runtime.boundLibraryValue(named: runtime.heap.string(of: key))
			if !bound.isAbsent {
				return bound
			}
		}
		return arguments[1]
	}

	// A name a calling frame does not list. The topic is a variable of
	// every frame, and it is not dynamic. A name without a sigil (a
	// constant, a type) is looked for in the scopes the frame waits in
	// and in the library: one that is there is not dynamic either.
	// Absent for a name that stands for nothing there.
	static func unlistedName(_ key: String, at place: WalkedPlace, _ runtime: inout Runtime) throws(Raise) -> Value {
		if key == "$_" {
			if place.asksOnly {
				return runtime.nilValue
			}
			throw runtime.callerNotDynamic(key)
		}
		guard let first = key.first, !sigils.contains(first) else {
			return .absent
		}
		var found = Value.absent
		var view = runtime.scopeView(ofFrame: place.depth)
		while !view.isAbsent && found.isAbsent {
			if let entry = runtime.scopeViewEntry(key, in: view) {
				let value = runtime.scopeViewSlot(view, entry.slot)
				found = entry.isBoxed ? runtime.heap.decont(value) : value
			}
			view = runtime.outerScopeView(view)
		}
		if found.isAbsent {
			found = runtime.libraryValue(named: key)
		}
		if found.isAbsent || place.asksOnly {
			return found
		}
		throw runtime.callerNotDynamic(key)
	}

	// Where a search through the callers ends: only a name with the
	// twigil of a dynamic variable is looked for in the packages.
	static func lastResort(_ key: String, _ runtime: inout Runtime) throws(Raise) -> Value {
		guard Runtime.isDynamicName(key) else {
			return .absent
		}
		return try runtime.processValue(named: key)
	}

	// The nearest dynamic variable of a name in a frame and the frames
	// that called it.
	static func callerVariable(_ name: UInt32, from depth: Int, _ runtime: borrowing Runtime) -> Runtime.ListedVariable? {
		var walked = min(depth, runtime.task.pointee.frameCount - 2)
		while walked >= 0 {
			if let found = runtime.listedVariable(name, inFrame: walked, dynamicOnly: true) {
				return found
			}
			walked -= 1
		}
		return nil
	}

	// What a frame holds for a variable it lists.
	static func held(_ listed: Runtime.ListedVariable, _ runtime: borrowing Runtime) -> Value {
		let value = runtime.task.pointee.registers[listed.slot]
		return listed.isBoxed ? runtime.heap.decont(value) : value
	}

	// What a package keeps under a name: a variable for a name with a
	// sigil, a type, a constant or a package inside for one without.
	// Absent when it keeps nothing; with `makes`, a missing variable is
	// made.
	static func packageMember(_ key: String, of package: String, makes: Bool, _ runtime: inout Runtime) throws(Raise) -> Value {
		let hasSigil = key.first.map { sigils.contains($0) } ?? false
		if package == "PROCESS" {
			guard hasSigil, let native = runtime.findRoutine(Runtime.processPackageVariableRoutineName) else {
				return .absent
			}
			var dynamic = key
			if !Runtime.isDynamicName(key) {
				dynamic.insert("*", at: dynamic.index(after: dynamic.startIndex))
			}
			if !makes {
				return try runtime.processValue(named: dynamic)
			}
			return try runtime.callNative(native, [.int(Int64(runtime.symbols.intern(dynamic).id))])
		}
		let full = Runtime.variableName(key, inPackage: package)
		if hasSigil {
			if makes || runtime.hasPackageVariable(full) {
				return runtime.globalVariable(full)
			}
			// What the table of the package shows under the key, and,
			// for a routine, under the name alone (a value of an
			// enumeration, a constant that holds code).
			let table = runtime.stash(ofPackage: package)
			let kept = runtime.hashFind(table.ref, key)
			if !kept.isAbsent || !key.hasPrefix("&") {
				return kept
			}
			let plain = runtime.hashFind(table.ref, String(key.dropFirst()))
			return plain.isAbsent ? .absent : runtime.heap.decont(plain)
		}
		if let type = runtime.findType(named: full) {
			return .object(runtime.types.typeObject(of: type))
		}
		if let constant = runtime.existingGlobalVariable(full) {
			// A constant of the package, kept under its bare name. A
			// name that was only asked about holds nothing.
			let value = runtime.heap.decont(constant)
			if runtime.heap.isDefined(value) {
				return value
			}
		}
		let table = runtime.stash(ofPackage: package)
		let kept = runtime.hashFind(table.ref, key)
		if !kept.isAbsent {
			return runtime.heap.decont(kept)
		}
		if runtime.isKnownPackage(full) || makes {
			// A package that exists through what is in it.
			return .object(runtime.types.typeObject(of: try runtime.packageObjectType(named: full)))
		}
		return .absent
	}

	// Binds a name at a place: the variable found there stands for the
	// value from now on, for everybody who shares it. No variable is made
	// in a scope or a frame.
	static func bind(_ key: String, at place: WalkedPlace, to value: Value, context: Value, _ runtime: inout Runtime) throws(Raise) -> Value {
		let hasSigil = key.first.map { sigils.contains($0) } ?? false
		switch place.kind {
		case .nowhere:
			throw runtime.raise(.adHoc, "Lexical with name '\(key)' does not exist in this frame")
		case .library:
			if let cell = libraryCell(key, at: place, &runtime) {
				// The unit reads the name through this cell wherever it
				// names or calls it.
				runtime.heap.setField(cell.ref, ScalarLayout.value, value)
				return value
			}
			guard !runtime.libraryValue(named: key).isAbsent || key == "$_" else {
				throw runtime.raise(.adHoc, "Lexical with name '\(key)' does not exist in this frame")
			}
			let holder = runtime.globalVariable(Runtime.libraryBindingsName)
			guard holder.isObject, runtime.heap.isHash(holder) else {
				throw runtime.raise(.notYetImplemented, "Binding a name of 'CORE' given at run time is not yet implemented. Sorry.")
			}
			runtime.hashBind(holder.ref, key: key, value)
			return value
		case .package:
			if place.package == "PROCESS" {
				throw runtime.raise(.notYetImplemented, "Binding a name of 'PROCESS' given at run time is not yet implemented. Sorry.")
			}
			if hasSigil {
				runtime.bindPackageVariable(Runtime.variableName(key, inPackage: place.package), to: value)
			} else {
				let table = runtime.stash(ofPackage: place.package)
				runtime.hashBind(table.ref, key: key, runtime.heap.decont(value))
			}
			return value
		case .frame:
			guard let symbol = runtime.symbols.lookup(key) else {
				throw runtime.raise(.adHoc, "Lexical with name '\(key)' does not exist in this frame")
			}
			var listed: Runtime.ListedVariable? = nil
			if place.searchesCallers {
				listed = callerVariable(symbol.id, from: place.depth, runtime)
			} else if !place.isInLibraryRoutine {
				listed = runtime.listedVariable(symbol.id, inFrame: place.depth, dynamicOnly: false)
				if let listed, !runtime.isOpenToCallees(listed, named: key) {
					throw runtime.callerNotDynamic(key)
				}
			}
			guard let listed else {
				throw runtime.raise(.adHoc, "Lexical with name '\(key)' does not exist in this frame")
			}
			store(value, in: listed, &runtime)
			return value
		case .scope:
			break
		}
		// The scopes, as far as the search goes: a variable kept in a
		// cell changes what it stands for.
		var view = place.view
		let staysInFrame = place.isCallingBlock || place.searchesCallers
		while !view.isAbsent {
			if let entry = runtime.scopeViewEntry(key, in: view) {
				let cell = runtime.scopeViewSlot(view, entry.slot)
				let isWanted = !staysInFrame || runtime.isDynamicEntry(key, entry.isBoxed ? runtime.heap.decont(cell) : cell)
				if isWanted {
					guard entry.isBoxed, cell.isContainer else {
						if staysInFrame, place.depth == runtime.task.pointee.frameCount - 1, let slot = ownDynamicSlot(key, &runtime) {
							// A dynamic variable of the running frame
							// that no cell holds: the frame reads it in
							// its register.
							runtime.task.pointee.registers[slot] = value
							return value
						}
						throw runtime.raise(.notYetImplemented, "Binding to the variable '\(key)' through a name given at run time is not yet implemented. Sorry.")
					}
					runtime.heap.setField(cell.ref, ScalarLayout.value, value)
					return value
				}
				if !place.searchesCallers {
					throw runtime.callerNotDynamic(key)
				}
			}
			if staysInFrame {
				guard runtime.scopeViewKind(view) == "B" else {
					break
				}
			} else if !place.searchesOutwards {
				break
			}
			view = runtime.outerScopeView(view)
		}
		if place.searchesCallers || (place.starIsDynamic && Runtime.isDynamicName(key)), place.depth >= 1,
			let symbol = runtime.symbols.lookup(key), let listed = callerVariable(symbol.id, from: place.depth - 1, runtime)
		{
			store(value, in: listed, &runtime)
			return value
		}
		throw runtime.raise(.adHoc, "Lexical with name '\(key)' does not exist in this frame")
	}

	// The register the running frame keeps a dynamic variable in that it
	// declares, holds outside of a cell and has entered the scope of; nil
	// when it has none. The frame does not say where it is: the register
	// tells, as it does for a lookup by name.
	static func ownDynamicSlot(_ key: String, _ runtime: inout Runtime) -> Int? {
		let top = runtime.task.pointee.frameCount - 1
		guard top >= 0, let name = runtime.symbols.lookup(key) else {
			return nil
		}
		let record = runtime.task.pointee.frames[top]
		let info = runtime.heap.codePayload(runtime.heap.codeObject(of: record.callee))
		var index = 0
		while index < Int(info.pointee.dynamicCount) {
			let entry = info.pointee.dynamics[index]
			index += 1
			guard entry.name == name.id, entry.isBoxed == 0 else {
				continue
			}
			let slot = Int(record.base) + Int(entry.register)
			let value = runtime.task.pointee.registers[slot]
			if !value.isAbsent && (entry.isAlways != 0 || runtime.isVariable(value, named: key)) {
				return slot
			}
		}
		return nil
	}

	// Makes a variable a frame lists stand for a value: through its cell
	// when it has one, in its register otherwise.
	static func store(_ value: Value, in listed: Runtime.ListedVariable, _ runtime: inout Runtime) {
		let old = runtime.task.pointee.registers[listed.slot]
		if listed.isBoxed && old.isContainer {
			runtime.heap.setField(old.ref, ScalarLayout.value, value)
		} else {
			runtime.task.pointee.registers[listed.slot] = value
		}
	}

	// The package a place is, as a value: the names of that one scope or
	// frame, each bound to its variable, so that the value shows what the
	// variables hold for as long as it lives. A package with variables of
	// its own is its table. Called with a scope of roots open.
	static func packageValue(at place: WalkedPlace, context: Value, _ runtime: inout Runtime) throws(Raise) -> Value {
		if place.kind == .package {
			return runtime.stash(ofPackage: place.package)
		}
		let made = runtime.heap.keep(runtime.makePseudoStash())
		switch place.kind {
		case .scope:
			if !place.view.isAbsent {
				var row = 0
				for line in runtime.scopeViewLines(place.view) {
					row += 1
					let name = String(line.dropFirst())
					guard row > 1, !name.isEmpty, !Runtime.isUnwrittenName(name), !name.contains(" ") else {
						continue
					}
					var value = runtime.scopeViewSlot(place.view, row)
					if line.first == "b" {
						value = runtime.heap.decont(value)
					}
					if !value.isAbsent {
						runtime.hashBind(made.ref, key: name, value)
					}
				}
			} else if place.isAtSite {
				// Code that keeps no views: everything visible.
				let list = runtime.heap.decont(context)
				if list.isObject, runtime.heap.isList(list), runtime.heap.isDefined(list), runtime.heap.listCount(list.ref) >= 1 {
					let first = runtime.heap.listSlot(list.ref, 0)
					if first.isObject, runtime.heap.isStr(first) {
						var index = 1
						let count = runtime.heap.listCount(list.ref)
						for entry in runtime.heap.string(of: first).split(separator: "\n", omittingEmptySubsequences: false) {
							if index >= count {
								break
							}
							let name = String(entry)
							if !name.contains(" "), !Runtime.isUnwrittenName(name), let mark = name.first, sigils.contains(mark) {
								runtime.hashBind(made.ref, key: name, runtime.heap.listSlot(list.ref, Int64(index)))
							}
							index += 1
						}
					}
				}
			}
		case .frame:
			// What the frame lists and has in scope where it waits, the
			// nearest declaration of a name first. A routine of the
			// library shows nothing.
			if place.isInLibraryRoutine {
				break
			}
			let record = runtime.task.pointee.frames[place.depth]
			let info = runtime.heap.codePayload(runtime.heap.codeObject(of: record.callee))
			let count = Int(info.pointee.dynamicCount) + info.pointee.owner.lexicalCount
			var seen: Set<UInt32> = []
			var index = 0
			while index < count {
				let name = info.pointee.dynamics[index].name
				index += 1
				guard seen.insert(name).inserted else {
					continue
				}
				let text = runtime.symbols.name(of: Symbol(id: name))
				guard !Runtime.isUnwrittenName(text), !text.contains(" "),
					let listed = runtime.listedVariable(name, inFrame: place.depth, dynamicOnly: false)
				else {
					continue
				}
				let value = held(listed, runtime)
				if !value.isAbsent {
					runtime.hashBind(made.ref, key: text, value)
				}
			}
		case .library:
			// The routines of the library that are written in the
			// language, and the types everybody knows by a plain name.
			// Each is kept alive by the runtime.
			for exported in runtime.moduleExports[Runtime.libraryModuleName] ?? [] where !exported.name.contains(" ") {
				runtime.hashBind(made.ref, key: "&" + exported.name, runtime.heap.permanentRoot(exported.root))
			}
			for known in runtime.types.namedTypes where !known.name.isEmpty && !known.name.contains(" ") && !known.name.contains(":") {
				let object = runtime.types.typeObject(of: known.id)
				if !object.isNull, runtime.findType(named: known.name) == known.id {
					runtime.hashBind(made.ref, key: known.name, .object(object))
				}
			}
		default:
			// A place no step leads to shows no names.
			break
		}
		return made
	}
}
