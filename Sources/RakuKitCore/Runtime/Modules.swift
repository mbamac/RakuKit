// The modules of one interpreter: what has been loaded, what each of them
// exports, and where modules are looked for.
//
// The runtime knows nothing about files or about source code. A module is,
// to it, a record under the name a `use` statement gives: the compiler
// opens the record before the unit of the module runs, the unit fills it
// while it runs, and every later `use` of the name reads it. A module is
// loaded once for the whole life of the runtime and never unloaded, so
// what its record holds is kept alive by permanent roots.
//
// What a module exports is told by the code of its unit, at the entry of
// the scope a declaration stands in (`export-symbol`): at that moment the
// routine, the container or the value exists. Nothing is recorded while
// the unit is compiled, so a unit that does not compile leaves nothing.
//
// The `END` blocks of a module belong to every program that uses the
// module, not to the one that happened to load it: they stay with the
// record, and a program that uses the module puts them into the queue of
// what runs at its end (`armModule`), once.

/// How far a module has got.
public enum ModuleState: Sendable, Equatable {
	/// The unit of the module is being compiled or is running. A `use` of
	/// the module that finds this state closes a circle.
	case loading
	/// The unit ran to its end.
	case loaded
	/// The unit did not compile or failed while it ran. The module is not
	/// tried again: every later `use` gets the same answer.
	case failed(typeName: String, message: String)
	/// The unit ran before any program, for a `use` that may come: the
	/// record holds what the module exports and its `END` blocks, and no
	/// program sees any of it. A `use` of the name that finds a source
	/// with this text takes the record over
	/// (``Runtime/adoptParkedModule(_:)``); one that finds another text
	/// drops it (``Runtime/discardParkedModule(_:)``) and loads what it
	/// found.
	///
	/// A unit that did not compile or failed is parked too, with the
	/// message every `use` of that text is to fail with.
	case parked(text: TextDigest, failure: String?)
}

/// What kind of thing a module exports under a name.
public enum ExportKind: Int, Sendable, Equatable {
	/// A routine: a closure or a dispatcher, under `&` and its name.
	case routine = 0
	/// A variable: its container, array or hash, under the name with its
	/// sigil.
	case variable = 1
	/// A value under a name without a sigil.
	case constant = 2
	/// A type, under its name.
	case type = 3
}

/// One thing a module exports.
public struct ModuleExport {
	/// The package the declaration stands in, as the prefix of a
	/// qualified name without the trailing `::`; empty outside of any
	/// package.
	public var package: String
	/// The name as an importing scope declares it: with its sigil, `&`
	/// for a routine, and without one for a constant or a type.
	public var name: String
	/// What the name stands for.
	public var kind: ExportKind
	/// The tags the declaration is exported under: `DEFAULT`,
	/// `MANDATORY`, or names of the module's own. Every export answers to
	/// `ALL`, which is not listed.
	public var tags: [String]
	/// The routine, the container or the value. In a record the runtime
	/// keeps it alive.
	public var value: Value

	/// Describes one export.
	public init(package: String, name: String, kind: ExportKind, tags: [String], value: Value) {
		self.package = package
		self.name = name
		self.kind = kind
		self.tags = tags
		self.value = value
	}
}

/// The native functions compiled code calls for modules and for the parts
/// of a signature the binder leaves to the code.
public struct ModuleIntrinsics: Sendable {
	/// Adds a declaration to what a module exports. Six arguments: the
	/// name of the module, the package, the name with its sigil, the kind
	/// (``ExportKind`` as an `Int`), the tags joined by commas, the value
	/// as it is.
	public var exportSymbol = NativeID(raw: 0)
	/// Takes one named part out of a value a sub-signature unpacks. Two
	/// arguments: the value and the name of the part. A `Pair` has `key`
	/// and `value`. The generator no longer calls it: a sub-signature is
	/// bound as a whole (``BindingIntrinsics/bindSignature``). It stays
	/// registered so that the numbers of the native functions behind it
	/// stay what they are.
	public var unpackNamed = NativeID(raw: 0)

	/// Creates the table with every entry unset.
	public init() {}
}

// What the runtime keeps of one module.
struct ModuleRecord {
	struct Entry {
		var package: String
		var name: String
		var kind: ExportKind
		var tags: [String]
		var root: RootIndex
	}

	var state = ModuleState.loading
	// The path of the file or the name of the resource the source came
	// from.
	var sourceName: String
	var exports: [Entry] = []
	// The permanent root slot of `sub EXPORT`, when the unit declares one.
	var exportRoutine: RootIndex?
	// The `END` blocks of the unit, in the order they are written; each
	// in a permanent root slot.
	var endPhasers: [RootIndex] = []
	// The modules the unit of this one used or needed.
	var dependencies: [String] = []
	// Whether the `END` blocks are in the queue of the program that runs.
	var isArmed = false
}

// The modules of a runtime and where more are looked for.
struct ModuleRegistry {
	var records: [String: ModuleRecord] = [:]
	// The directories `use lib` named, the one named last first.
	var libraries: [String] = []
}

enum CoreModules {
	// What the code of a module's unit calls for each declaration it
	// exports; see `ModuleIntrinsics.exportSymbol`.
	static func exportSymbol(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(6, arguments, "export-symbol", &runtime)
		let module = runtime.heap.decont(arguments[0])
		let package = runtime.heap.decont(arguments[1])
		let name = runtime.heap.decont(arguments[2])
		let kind = runtime.heap.decont(arguments[3])
		let tags = runtime.heap.decont(arguments[4])
		guard runtime.heap.isStr(module), runtime.heap.isStr(package), runtime.heap.isStr(name), kind.isInt,
			let exportKind = ExportKind(rawValue: Int(kind.intValue)), runtime.heap.isStr(tags)
		else {
			throw runtime.fail(.invalidOperand, "export-symbol needs a module, a package, a name, a kind and tags")
		}
		var tagNames: [String] = []
		for tag in runtime.heap.string(of: tags).split(separator: ",", omittingEmptySubsequences: true) {
			tagNames.append(String(tag))
		}
		// A routine and a constant are exported as values; a variable is
		// the container itself, which the importing code shares.
		var value = arguments[5]
		if exportKind != .variable {
			value = runtime.heap.decont(value)
		}
		if exportKind == .routine, tagNames.isEmpty, runtime.heap.string(of: name) == "&EXPORT" {
			// Exported under no tag: the routine the module computes its
			// exports with.
			runtime.setExportRoutine(value, ofModule: runtime.heap.string(of: module))
			return runtime.nilValue
		}
		// Recording allocates Swift memory only: the value in the
		// register is alive until the root holds it.
		runtime.addExport(
			ModuleExport(
				package: runtime.heap.string(of: package),
				name: runtime.heap.string(of: name),
				kind: exportKind,
				tags: tagNames,
				value: value
			),
			toModule: runtime.heap.string(of: module)
		)
		return runtime.nilValue
	}

	// One named part of a value a sub-signature takes apart; see
	// `ModuleIntrinsics.unpackNamed`. The part is returned as the value
	// holds it.
	static func unpackNamed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "unpack-named", &runtime)
		let value = runtime.heap.decont(arguments[0])
		let name = runtime.heap.decont(arguments[1])
		guard runtime.heap.isStr(name) else {
			throw runtime.fail(.invalidOperand, "unpack-named needs the name of a part")
		}
		let part = runtime.heap.string(of: name)
		guard runtime.heap.isPair(value) else {
			let shown = runtime.typeName(of: value)
			throw runtime.raise(
				.notYetImplemented,
				"Unpacking a value of type \(shown) in a signature not yet implemented. Sorry.",
				fields: [FaultField("feature", .string("Unpacking a value of type \(shown) in a signature"))]
			)
		}
		switch part {
		case "key":
			return runtime.heap.field(value.ref, PairLayout.key)
		case "value":
			return runtime.heap.field(value.ref, PairLayout.value)
		default:
			throw runtime.raise(.adHoc, "Required named parameter '\(part)' not passed in sub-signature")
		}
	}
}

extension Runtime {
	/// How many modules may be in the middle of loading at once, one
	/// used by the next: each level waits on the native stack with a
	/// parser and a loop of the virtual machine.
	public static let maximumModuleDepth = 64

	// MARK: The record of a module

	/// How far the module of a name has got; `nil` for a module nothing
	/// has tried to load.
	public func moduleState(_ name: String) -> ModuleState? {
		moduleRegistry.records[name]?.state
	}

	/// Number of modules whose unit is being compiled or is running right
	/// now.
	public var moduleLoadingDepth: Int {
		var depth = 0
		for record in moduleRegistry.records.values where record.state == .loading {
			depth += 1
		}
		return depth
	}

	/// Opens the record of a module, in the state ``ModuleState/loading``.
	/// Call it before the unit of the module is compiled: a `use` of the
	/// same name from inside that unit then finds the circle. A record
	/// that exists is left as it is.
	///
	/// - Parameters:
	///   - name: The name a `use` statement gives the module.
	///   - sourceName: Where the source came from, for diagnostics.
	public mutating func beginModule(_ name: String, sourceName: String) {
		if moduleRegistry.records[name] == nil {
			moduleRegistry.records[name] = ModuleRecord(sourceName: sourceName)
		}
	}

	/// Marks a module as loaded: its unit ran to its end.
	public mutating func finishModule(_ name: String) {
		moduleRegistry.records[name]?.state = .loaded
	}

	/// Marks a module as failed. What its unit exported before it failed
	/// stays in the record and is never handed out.
	///
	/// - Parameters:
	///   - name: The name of the module.
	///   - typeName: The class of the error every later `use` reports.
	///   - message: Its message.
	public mutating func failModule(_ name: String, typeName: String, message: String) {
		moduleRegistry.records[name]?.state = .failed(typeName: typeName, message: message)
	}

	/// Where the source of a module came from; `nil` for a module without
	/// a record.
	public func moduleSourceName(_ name: String) -> String? {
		moduleRegistry.records[name]?.sourceName
	}

	/// The names of the modules that have a record, whatever their state,
	/// in the order of the names.
	public var moduleNames: [String] {
		moduleRegistry.records.keys.sorted()
	}

	// MARK: Modules run ahead of a `use`

	/// Parks a module whose unit has just been compiled and run, or has
	/// failed on the way: the record stays, in the state
	/// ``ModuleState/parked(text:failure:)``. Nothing happens for a module
	/// without a record.
	///
	/// - Parameters:
	///   - name: The name of the module.
	///   - text: The digest of the source the unit was compiled from.
	///   - failure: The message of the failure, for a unit that did not
	///     get to its end.
	public mutating func parkModule(_ name: String, text: TextDigest, failure: String? = nil) {
		moduleRegistry.records[name]?.state = .parked(text: text, failure: failure)
	}

	/// Makes a parked module a loaded one: a `use` has found the source
	/// the module was parked with. Nothing happens for a module in any
	/// other state, and for one that was parked with a failure.
	public mutating func adoptParkedModule(_ name: String) {
		guard case .parked(_, .none)? = moduleRegistry.records[name]?.state else {
			return
		}
		moduleRegistry.records[name]?.state = .loaded
	}

	/// Forgets a parked module: a `use` has found another source under
	/// the name. The record goes, with the roots of what it held; the
	/// name is that of a module nothing has tried to load. Nothing
	/// happens for a module in any other state.
	public mutating func discardParkedModule(_ name: String) {
		guard let record = moduleRegistry.records[name], case .parked = record.state else {
			return
		}
		for entry in record.exports {
			heap.removePermanentRoot(entry.root)
		}
		if let root = record.exportRoutine {
			heap.removePermanentRoot(root)
		}
		for root in record.endPhasers {
			heap.removePermanentRoot(root)
		}
		moduleRegistry.records[name] = nil
	}

	// MARK: Exports

	/// Adds a declaration to what a module exports. The value is kept
	/// alive for as long as the runtime lives. Nothing happens for a
	/// module without a record.
	///
	/// - Parameters:
	///   - export: The declaration; its value does not have to be rooted.
	///   - module: The name of the module.
	public mutating func addExport(_ export: ModuleExport, toModule module: String) {
		guard moduleRegistry.records[module] != nil else {
			return
		}
		let root = heap.addPermanentRoot(export.value)
		moduleRegistry.records[module]?.exports.append(
			ModuleRecord.Entry(package: export.package, name: export.name, kind: export.kind, tags: export.tags, root: root))
	}

	/// What a loaded module hands to a scope that imports from it, in the
	/// order the module declared it.
	///
	/// An export marked `MANDATORY` is always among the answer. Without
	/// tags the exports marked `DEFAULT` are added; with tags, those
	/// marked with any of them, where `ALL` stands for every export. Of
	/// several exports under one name the first counts.
	///
	/// - Parameters:
	///   - name: The name of the module.
	///   - tags: The tags the importing statement names.
	/// - Returns: The exports; empty for a module that is not loaded.
	public func exports(ofModule name: String, tags: [String]) -> [ModuleExport] {
		guard let record = moduleRegistry.records[name], record.state == .loaded else {
			return []
		}
		let wanted = tags.isEmpty ? ["DEFAULT"] : tags
		let all = wanted.contains("ALL")
		var result: [ModuleExport] = []
		var seen: Set<String> = []
		for entry in record.exports {
			var chosen = all || entry.tags.contains("MANDATORY")
			if !chosen {
				for tag in wanted where entry.tags.contains(tag) {
					chosen = true
				}
			}
			if !chosen || seen.contains(entry.name) {
				continue
			}
			seen.insert(entry.name)
			result.append(
				ModuleExport(
					package: entry.package, name: entry.name, kind: entry.kind, tags: entry.tags,
					value: heap.permanentRoot(entry.root)))
		}
		return result
	}

	/// Every tag a module exports something under, `ALL` included; empty
	/// for a module without a record.
	public func exportTags(ofModule name: String) -> Set<String> {
		guard let record = moduleRegistry.records[name] else {
			return []
		}
		var tags: Set<String> = ["ALL", "DEFAULT", "MANDATORY"]
		for entry in record.exports {
			tags.formUnion(entry.tags)
		}
		return tags
	}

	/// Keeps the routine a module declares to compute its exports from
	/// the arguments of a `use` statement (`sub EXPORT`).
	///
	/// - Parameters:
	///   - routine: A closure; it does not have to be rooted.
	///   - module: The name of the module.
	public mutating func setExportRoutine(_ routine: Value, ofModule module: String) {
		guard let record = moduleRegistry.records[module] else {
			return
		}
		let value = heap.decont(routine)
		if let root = record.exportRoutine {
			heap.setPermanentRoot(root, to: value)
		} else {
			moduleRegistry.records[module]?.exportRoutine = heap.addPermanentRoot(value)
		}
	}

	/// The routine set by ``setExportRoutine(_:ofModule:)``; `nil` for a
	/// module that declares none.
	public func exportRoutine(ofModule module: String) -> Value? {
		guard let root = moduleRegistry.records[module]?.exportRoutine else {
			return nil
		}
		return heap.permanentRoot(root)
	}

	// MARK: The end of a program

	/// Gives a module a callable to run at the end of every program that
	/// uses the module. The record keeps it alive.
	///
	/// - Parameters:
	///   - callable: A closure or a code object that takes no arguments;
	///     it does not have to be rooted.
	///   - module: The name of the module. Without a record of that name
	///     the callable is queued for the end of the program that runs,
	///     as ``addEndPhaser(_:)`` does.
	public mutating func addModuleEndPhaser(_ callable: Value, module: String) {
		guard moduleRegistry.records[module] != nil else {
			addEndPhaser(callable)
			return
		}
		let root = heap.addPermanentRoot(heap.decont(callable))
		moduleRegistry.records[module]?.endPhasers.append(root)
	}

	/// Records that the unit of one module used another: a program that
	/// uses the first uses the second too.
	public mutating func noteDependency(of module: String, on dependency: String) {
		guard let record = moduleRegistry.records[module], !record.dependencies.contains(dependency) else {
			return
		}
		moduleRegistry.records[module]?.dependencies.append(dependency)
	}

	/// Makes a module part of the program that runs: its `END` blocks,
	/// and those of the modules it used, are queued to run at the end of
	/// the program, unless they are queued already. The blocks of a
	/// module run after those of whatever used it.
	///
	/// Whoever acts on a `use` or `need` calls this, whether or not the
	/// statement had to load the module.
	public mutating func armModule(_ name: String) {
		guard let record = moduleRegistry.records[name], !record.isArmed else {
			return
		}
		moduleRegistry.records[name]?.isArmed = true
		// The queue runs last queued first: what the module used goes in
		// before the module's own blocks.
		for dependency in record.dependencies {
			armModule(dependency)
		}
		for root in record.endPhasers {
			addEndPhaser(heap.permanentRoot(root))
		}
	}

	// The program is over: no module is part of the next one until
	// something in it uses the module.
	mutating func disarmModules() {
		for name in moduleRegistry.records.keys {
			moduleRegistry.records[name]?.isArmed = false
		}
	}

	// MARK: Where modules are looked for

	/// The directories modules are looked for in, in the order they are
	/// asked: those `use lib` named, the one named last first, then those
	/// the host gave (``HostSettings/modulePaths``). The modules shipped
	/// with the library come after all of them; they are no directory.
	public var librarySearchPath: [String] {
		var path = moduleRegistry.libraries
		for directory in host.modulePaths where !path.contains(directory) {
			path.append(directory)
		}
		return path
	}

	/// Puts a directory in front of ``librarySearchPath``, as `use lib`
	/// does. A directory that is in the list already moves to the front.
	/// The effect is not lexical: it holds for every module looked for
	/// from now on.
	///
	/// - Parameter directory: An absolute path.
	public mutating func prependLibrary(_ directory: String) {
		moduleRegistry.libraries.removeAll { $0 == directory }
		moduleRegistry.libraries.insert(directory, at: 0)
	}

	// MARK: Modules loaded while a program runs

	/// The name of the routine that loads a module where `require`
	/// stands, when the statement is reached. Whoever compiles programs
	/// registers it; a runtime without it has no `require`.
	///
	/// One argument or more: the name of the module, a string or a type
	/// object, and then each name the statement asks the module for, as
	/// a string with its sigil. The module is loaded unless it is
	/// already, which runs its unit once for the runtime. The result is
	/// the module as a value (``loadedModulePackage(named:)``). A module
	/// nobody provides fails with `X::CompUnit::UnsatisfiedDependency`,
	/// and names the module does not export with
	/// `X::Import::MissingSymbols`. No program can write the name.
	public static let requireRoutineName = "require a module"

	/// The name of the routine that hands out one thing a loaded module
	/// exports. Two arguments: the name of the module and the name of
	/// the export with its sigil, both as the routine of
	/// ``requireRoutineName`` took them. The result is what the module
	/// exports under the name, as it is: the routine, the container, the
	/// value or the type object. No program can write the name.
	public static let requiredSymbolRoutineName = "symbol of a required module"

	/// What a loaded module is as a value: the type its unit declares
	/// under its own name (`unit class Foo`), or else the package of
	/// that name, which is made when nothing has asked for it before.
	///
	/// A lookup of a name that is computed while the program runs
	/// (`::('Foo')`) asks here when nothing else has the name: a module
	/// that `require` or `use` loaded is known by its name from then on.
	///
	/// - Parameter name: The name of the module, as `require` gives it.
	/// - Returns: The type object, which the table of types keeps alive;
	///   nil for a name no loaded module has.
	public mutating func loadedModulePackage(named name: String) -> Value? {
		guard case .loaded? = moduleState(name) else {
			return nil
		}
		if let type = findType(named: name), type != .storage {
			return .object(types.typeObject(of: type))
		}
		guard let type = try? packageObjectType(named: name) else {
			return nil
		}
		return .object(types.typeObject(of: type))
	}

	// MARK: Types that are not there yet

	/// Declares a type that stands in for one the library does not have
	/// yet. Code that names the type compiles, and a test against it is
	/// false for every value; making an instance, or calling any method
	/// the type does not inherit from `Any`, fails with `X::NYI`.
	///
	/// - Parameters:
	///   - name: The name of the type.
	///   - feature: What the failure says is not implemented.
	/// - Returns: The type; `nil`, having declared nothing, when a type of
	///   the name exists.
	@discardableResult
	public mutating func declareStubType(name: String, feature: String) -> TypeID? {
		guard findType(named: name) == nil, let type = try? defineType(name: name, parents: [.any]) else {
			return nil
		}
		let refuse: NativeFunction = { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			throw runtime.raise(
				.notYetImplemented,
				"\(feature) not yet implemented. Sorry.",
				fields: [FaultField("feature", .string(feature))]
			)
		}
		setFallbackMethod(of: type, refuse)
		addMethod("new", to: type, refuse)
		return type
	}

	// MARK: Package variables that are made again

	/// Forgets a variable of a package: the next code that names it makes
	/// it anew. Code that holds the old container keeps it. Whoever runs
	/// programs uses this for the variables that describe the program
	/// (`$*PROGRAM`), which are made from the settings of the host the
	/// first time each program names them.
	///
	/// - Parameter name: The name with its sigil and without a twigil.
	public mutating func forgetGlobalVariable(_ name: String) {
		if !name.contains("::") {
			// A variable of the process is kept by the package of the
			// process as well.
			forgetGlobalVariable(Runtime.processVariableName(name))
		}
		guard let symbol = symbols.lookup(name), let slot = globals.removeValue(forKey: symbol) else {
			return
		}
		heap.removePermanentRoot(slot)
		// The `Stash` of the package must not bring the variable back.
		if let parts = Runtime.packageAndKey(ofVariable: name), let package = symbols.lookup(parts.package),
			let held = stashes[package]
		{
			let stash = heap.permanentRoot(held)
			if stash.isObject, heap.isHash(stash) {
				_ = hashDelete(stash.ref, parts.key)
				let shown = shownKeys(ofPackage: parts.package)
				_ = hashDelete(shown.ref, parts.key)
			}
		}
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created.
	mutating func installCoreModules() {
		moduleIntrinsics.exportSymbol = natives.register(name: "export-symbol", CoreModules.exportSymbol)
		moduleIntrinsics.unpackNamed = natives.register(name: "unpack-named", CoreModules.unpackNamed)
	}
}
