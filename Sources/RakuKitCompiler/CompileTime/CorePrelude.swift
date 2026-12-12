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
		// The reductions before the methods of lists, which fold with them.
		"core::Metaops",
		"core::Lists",
		"core::Sets",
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
