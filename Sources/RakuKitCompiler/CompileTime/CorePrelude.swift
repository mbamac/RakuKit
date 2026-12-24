// The part of the core library that is written in Raku and loaded when an
// interpreter starts: at this point the classes of exceptions.
//
// A unit of the core prelude is compiled and run like a unit of a program,
// before any program: its classes are types of the runtime from then on,
// and the routines of its outermost scope are left with the runtime, where
// every later unit finds them. Nothing marks such a unit as special while
// it runs; what it may use is what the runtime and the units before it
// provide.
//
// An exception class declared here under the name of a class the runtime
// defined for itself takes that name over. Native code goes on throwing
// under the name and does not notice: the object is made of whatever type
// has the name when the program catches the failure.

import Darwin
import RakuKitCore
import RakuKitSyntax

/// Thrown when the core prelude cannot be loaded. An interpreter without
/// it would run programs wrongly rather than not at all, so whoever sets
/// the interpreter up gives up.
public struct CorePreludeFailure: Error, Sendable, CustomStringConvertible {
	/// The unit that failed, as it is named in ``Compiler/corePreludeUnits``.
	public let unit: String
	/// What went wrong, with the place when there is one.
	public let problem: String

	public var description: String {
		"The core prelude unit '\(unit)' could not be loaded: \(problem)"
	}
}

extension Compiler {
	/// The units of the core prelude, in the order they are loaded. Each
	/// is asked of the module provider under this name, as a module named
	/// by `use` would be. A unit sees what the units before it declared.
	///
	/// The named routines of the outermost scope of a unit are routines
	/// of the library from then on: every unit compiled later, a module
	/// included, calls them by name (``coreModule``). A class a unit
	/// declares under a name that starts with ``coreExtensionPrefix``
	/// gives its methods to the type named behind the prefix.
	public static let corePreludeUnits = [
		"core::Exception",
		"core::Types",
		// The roles that bring the methods of `Numeric`, `Real` and
		// `Rational` to a class that does one of them: before any unit
		// that could declare such a class.
		"core::Numeric",
		// The reductions before the methods of lists, which fold with them.
		"core::Metaops",
		// The buffer of iterators, and which types do the roles of
		// iterators (the roles themselves come with `core::Types`), before
		// the methods that walk with them.
		"core::Iterators",
		"core::Lists",
		// Priming (`.assuming`) walks the parameters of a routine with the
		// methods of lists.
		"core::Priming",
		"core::Sets",
		// After the sets: grouping into a bag or a mix extends their types.
		"core::Grouping",
	]

	/// Loads the core prelude into a runtime: compiles and runs every
	/// unit of ``corePreludeUnits``, then puts the exception classes the
	/// runtime defined for itself below the classes the units declared
	/// (``Runtime/adoptExceptionParents()``).
	///
	/// Call it once, after the built-in routines are installed and before
	/// any program is compiled.
	///
	/// - Parameters:
	///   - runtime: The runtime to extend.
	///   - modules: Where the source of a unit comes from; also what a
	///     `use` inside a unit is answered by.
	/// - Throws: ``CorePreludeFailure`` when a unit is missing, does not
	///   compile, or fails while it runs.
	public static func loadCorePrelude(into runtime: inout Runtime, modules provider: @escaping ModuleProvider) throws {
		let modules = ModuleSources(bundled: provider)
		for name in corePreludeUnits {
			guard let source = provider(name) else {
				throw CorePreludeFailure(unit: name, problem: "no source")
			}
			try loadCorePreludeUnit(name, source, into: &runtime, modules: modules)
		}
		runtime.adoptExceptionParents()
	}

	/// The modules that are compiled and run right after the core prelude,
	/// ahead of any `use`, so that their state is part of the snapshot a
	/// started runtime leaves
	/// (``startRuntime(_:modules:store:cacheDirectory:)``). Each
	/// is asked of the module provider under this name.
	///
	/// Such a module is parked (``ModuleState/parked(text:failure:)``): no
	/// program sees it before it says `use`, and a program that finds
	/// another source under the name gets that one. What changes for the
	/// module is the moment its unit runs: before every program instead of
	/// at the first `use`. So the body of its unit, like the body of a
	/// unit of the core prelude, must not read what belongs to one run of
	/// the process: the environment, the arguments, the time, the working
	/// directory, random numbers, the standard streams.
	public static let snapshotModules = [
		"Test"
	]

	/// The name of the environment variable that turns the snapshots of
	/// started runtimes off for the whole process, with the value `off`
	/// or `0`: every runtime then loads the core prelude from its source,
	/// no module is run ahead of its `use`, and no cache directory is
	/// read or written.
	public static let preludeSnapshotVariable = "RAKUKIT_PRELUDE_SNAPSHOT"

	/// Whether ``startRuntime(_:modules:)`` uses the store of the process.
	/// Read from the environment once.
	public static let usesPreludeSnapshots: Bool = {
		guard let raw = getenv(preludeSnapshotVariable) else {
			return true
		}
		let value = String(cString: raw)
		return value != "off" && value != "0"
	}()

	/// Starts a runtime: brings it to the state every program starts in,
	/// with the core prelude loaded, through the store of the process
	/// unless the environment turns that off
	/// (``preludeSnapshotVariable``). See
	/// ``startRuntime(_:modules:store:cacheDirectory:)``.
	@discardableResult
	public static func startRuntime(
		_ runtime: inout Runtime, modules provider: @escaping ModuleProvider, cacheDirectory: String? = nil
	) throws -> PreludeStart {
		try startRuntime(
			&runtime, modules: provider, store: usesPreludeSnapshots ? PreludeStore.shared : nil, cacheDirectory: cacheDirectory)
	}

	/// Starts a runtime: brings it to the state every program starts in,
	/// with the core prelude loaded.
	///
	/// With a store, the state comes from a snapshot when the store has
	/// one that was made of a runtime set up the same way from the same
	/// texts. Otherwise the units of ``corePreludeUnits`` are loaded from
	/// their source, the modules of ``snapshotModules`` are run and
	/// parked, and the snapshot of the result is left in the store. While
	/// another thread is doing that for the same texts, this call waits
	/// for its snapshot. A snapshot that cannot be made or used is never
	/// an error: the prelude is loaded from its source then.
	///
	/// With a cache directory as well, a snapshot the store does not have
	/// is looked for in a file there first, which an earlier process of
	/// the same build left for the same texts, and a snapshot that is
	/// made is written there for the next process. A file is used only
	/// when it and the directory belong to the user of the process and
	/// nobody else can write them; a file that is cut short or changed is
	/// passed by and replaced. Nothing about the directory is ever an
	/// error, and nothing is reported: without a file that can be used
	/// the prelude is loaded from its source. No file is read or written
	/// for a runtime whose heap collects at every allocation.
	///
	/// Without a store this is ``loadCorePrelude(into:modules:)`` and
	/// nothing else: no module is parked, and the directory is left
	/// alone.
	///
	/// Call it once, after everything that registers native functions
	/// and before the host sets anything in the runtime or runs a
	/// program.
	///
	/// - Parameters:
	///   - runtime: The runtime to start.
	///   - provider: Where the source of a unit and of a module comes
	///     from. It is asked for every text at every start: the texts are
	///     part of what a snapshot is found by.
	///   - store: Where snapshots are kept; `nil` for none.
	///   - cacheDirectory: The absolute path of a directory for snapshot
	///     files; `nil` for none. A directory that is not there is made,
	///     for the user of the process alone. Its content is taken over
	///     as memory of the process: it has to be a directory nobody else
	///     can write to.
	/// - Returns: Which way the runtime was started.
	/// - Throws: ``CorePreludeFailure`` when a unit is missing, does not
	///   compile, or fails while it runs.
	@discardableResult
	public static func startRuntime(
		_ runtime: inout Runtime, modules provider: @escaping ModuleProvider, store: PreludeStore?, cacheDirectory: String? = nil
	) throws -> PreludeStart {
		guard let store else {
			try loadCorePrelude(into: &runtime, modules: provider)
			return .source
		}
		let baseline = runtime.captureBaseline()
		var texts = PreludeTexts()
		for name in corePreludeUnits {
			guard let source = provider(name) else {
				throw CorePreludeFailure(unit: name, problem: "no source")
			}
			texts.units.append((name: name, source: source, digest: TextDigest(of: source.text)))
		}
		for name in snapshotModules {
			// A provider without the module parks nothing; the key says
			// so.
			guard let source = provider(name) else {
				continue
			}
			texts.parked.append((name: name, source: source, digest: TextDigest(of: source.text)))
		}
		let key = texts.key(baseline: baseline)
		// The files of a directory that can be used, by their key; nil
		// when no file is read or written for this start.
		var cache: (directory: String, key: [UInt8])? = nil
		if let cacheDirectory, !runtime.heap.configuration.collectOnEveryAllocation, PreludeCacheFile.prepare(cacheDirectory),
			let fileKey = PreludeCacheFile.key(baseline: baseline, texts: texts)
		{
			cache = (directory: cacheDirectory, key: fileKey)
		}
		switch store.claim(key, eagerly: cache != nil) {
		case .adopt(let snapshot):
			if let refusal = adoptionRefusal(of: snapshot, by: &runtime, baseline: baseline) {
				// The runtime is as it was; the snapshot stays for the
				// runtimes it fits.
				try loadFromSource(texts, into: &runtime, modules: provider)
				return .unpublished(.refused(refusal))
			}
			return .adopted
		case .source(let reason):
			// The first runtime of a store that starts lazily runs no
			// module ahead: nobody takes its state over.
			try loadFromSource(reason == .firstStart ? texts.withoutParked : texts, into: &runtime, modules: provider)
			return .unpublished(reason)
		case .build(let mayPutOff):
			if let files = cache {
				if restore(from: files.directory, key: files.key, into: &runtime, baseline: baseline, settling: key, in: store) {
					return .restored
				}
				if mayPutOff && !PreludeCacheFile.isWritable(files.directory) {
					// No file, and none can be left: this start is like
					// one without a directory.
					cache = nil
				}
			}
			if mayPutOff && cache == nil {
				do {
					try loadFromSource(texts.withoutParked, into: &runtime, modules: provider)
				} catch {
					store.settle(key, nil)
					throw error
				}
				store.settle(key, .seen)
				return .unpublished(.firstStart)
			}
			do {
				try loadFromSource(texts, into: &runtime, modules: provider)
			} catch {
				// Whoever waits for the key tries by itself and learns
				// what went wrong the same way.
				store.settle(key, nil)
				throw error
			}
			switch publish(&runtime, baseline: baseline, texts: texts, key: key, in: store) {
			case .unpublished(let reason):
				return .unpublished(reason)
			case .published(let snapshot):
				if let files = cache, let body = runtime.encodeSnapshot(snapshot) {
					PreludeCacheFile.write(body, to: files.directory, key: files.key)
				}
				return .published
			}
		}
	}

	// Brings a runtime to the state of the snapshot file of a key, and
	// leaves the snapshot in the store. False when there is no file that
	// can be used; the runtime is as it was then, and the key is still
	// the caller's to settle.
	static func restore(
		from directory: String, key fileKey: [UInt8], into runtime: inout Runtime, baseline: RuntimeBaseline, settling key: PreludeKey,
		in store: PreludeStore
	) -> Bool {
		guard let stored = PreludeCacheFile.read(from: directory, key: fileKey),
			let snapshot = runtime.decodeSnapshot(stored.body, baseline: baseline)
		else {
			return false
		}
		guard adoptionRefusal(of: snapshot, by: &runtime, baseline: baseline) == nil else {
			return false
		}
		store.settle(key, .ready(snapshot))
		return true
	}

	// The texts one start loads, as the provider gave them.
	struct PreludeTexts {
		var units: [(name: String, source: ModuleSource, digest: TextDigest)] = []
		var parked: [(name: String, source: ModuleSource, digest: TextDigest)] = []

		// The same texts for a start that runs no module ahead.
		var withoutParked: PreludeTexts {
			var texts = self
			texts.parked = []
			return texts
		}

		func key(baseline: RuntimeBaseline) -> PreludeKey {
			var key = PreludeKey(baseline: baseline, units: [], parked: [])
			for unit in units {
				key.units.append(unit.digest)
			}
			for name in Compiler.snapshotModules {
				key.parked.append(parked.first { $0.name == name }?.digest)
			}
			return key
		}
	}

	// Loads the units of the core prelude and parks the modules, from the
	// texts the key was made of.
	static func loadFromSource(_ texts: PreludeTexts, into runtime: inout Runtime, modules provider: @escaping ModuleProvider) throws {
		let modules = ModuleSources(bundled: provider)
		for unit in texts.units {
			try loadCorePreludeUnit(unit.name, unit.source, into: &runtime, modules: modules)
		}
		runtime.adoptExceptionParents()
		for module in texts.parked {
			park(module.name, module.source, text: module.digest, in: &runtime, modules: modules)
		}
	}

	// Compiles and runs the unit of a module ahead of any `use` and parks
	// the module. A unit that fails is no failure of the start: the
	// module is parked with the message, and a program that uses it fails
	// the way it would have failed loading the module itself.
	static func park(_ name: String, _ source: ModuleSource, text: TextDigest, in runtime: inout Runtime, modules: ModuleSources) {
		// A unit of the core prelude may have used the module already.
		guard runtime.moduleState(name) == nil else {
			return
		}
		runtime.beginModule(name, sourceName: source.name)
		let unit: CompiledUnit
		do {
			unit = try compile(source.text, name: source.name, asModule: name, in: &runtime, modules: modules)
		} catch let failure as ParseFailure {
			runtime.parkModule(name, text: text, failure: failure.report(style: .plain))
			return
		} catch {
			// Code that ran while the unit was read ended the program;
			// there is no program yet, and its status is nobody's.
			runtime.exitStatus = nil
			runtime.parkModule(name, text: text, failure: "The module '\(name)' ended the program while it was read")
			return
		}
		let root = runtime.heap.addPermanentRoot(.object(unit.code))
		defer { runtime.heap.removePermanentRoot(root) }
		do {
			_ = try runtime.call(.object(unit.code))
		} catch {
			if runtime.takeExit() {
				runtime.parkModule(name, text: text, failure: "The module '\(name)' ended the program while it was loaded")
				return
			}
			let fault = runtime.takeFault()
			runtime.parkModule(name, text: text, failure: fault?.message ?? "no description")
			return
		}
		runtime.parkModule(name, text: text)
	}

	// Takes the state of a snapshot over; the reason when the runtime
	// refuses, having changed nothing.
	static func adoptionRefusal(of snapshot: RuntimeSnapshot, by runtime: inout Runtime, baseline: RuntimeBaseline) -> SnapshotRefusal? {
		do throws(SnapshotRefusal) {
			try runtime.adopt(snapshot, baseline: baseline)
		} catch {
			return error
		}
		if runtime.heap.configuration.collectOnEveryAllocation {
			// A heap that is being tested looks at the new state at once:
			// a reference it leaves dangling is found here and not at
			// some allocation of a program.
			runtime.heap.collect()
		}
		return nil
	}

	// What came of leaving a snapshot in a store.
	enum Publication {
		case published(RuntimeSnapshot)
		case unpublished(PreludeStart.Reason)
	}

	// Leaves the snapshot of a runtime that has just loaded the prelude
	// from its source in the store, and settles the key either way.
	static func publish(
		_ runtime: inout Runtime, baseline: RuntimeBaseline, texts: PreludeTexts, key: PreludeKey, in store: PreludeStore
	) -> Publication {
		// Every module the state holds has to be in the key by its text:
		// one a unit loaded from somewhere else could change without the
		// key noticing.
		for name in runtime.moduleNames where !texts.parked.contains(where: { $0.name == name }) {
			let reason = PreludeStart.Reason.moduleOutsideKey(name)
			store.settle(key, .unusable(reason))
			return .unpublished(reason)
		}
		do throws(SnapshotRefusal) {
			let snapshot = try runtime.captureSnapshot(baseline: baseline)
			store.settle(key, .ready(snapshot))
			return .published(snapshot)
		} catch {
			let reason = PreludeStart.Reason.refused(error)
			store.settle(key, .unusable(reason))
			return .unpublished(reason)
		}
	}

	// Compiles and runs one unit of the core prelude.
	static func loadCorePreludeUnit(_ name: String, _ source: ModuleSource, into runtime: inout Runtime, modules: ModuleSources) throws {
		let unit: CompiledUnit
		do {
			unit = try compile(source.text, name: source.name, asModule: nil, asCorePrelude: true, in: &runtime, modules: modules)
		} catch let failure as ParseFailure {
			let problem = failure.primary
			throw CorePreludeFailure(unit: name, problem: "\(source.name) line \(problem.line): \(problem.message)")
		} catch {
			throw CorePreludeFailure(unit: name, problem: "\(error)")
		}
		do {
			// The code object is called before anything else can
			// allocate, which is all the rooting it needs.
			_ = try runtime.call(.object(unit.code))
		} catch {
			let fault = runtime.takeFault()
			throw CorePreludeFailure(unit: name, problem: fault?.message ?? "no description")
		}
	}
}
