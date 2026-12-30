// The compilation driver: source text in, code object out.

import RakuKitCore
import RakuKitSyntax

/// The result of compiling one unit.
public struct CompiledUnit {
	/// The code object of the unit: it takes no arguments and returns the
	/// value of the last statement. It is not rooted; whoever compiled the
	/// unit calls it or roots it before anything else allocates.
	public let code: ObjRef

	/// Warnings of the parser and of the declarations, none of which makes
	/// the program invalid.
	public let worries: [SyntaxError]
}

/// The source of a module, as whoever provides modules hands it over.
public struct ModuleSource: Sendable {
	/// The source code.
	public let text: String
	/// The name shown in diagnostics and told to code that asks where it
	/// was called from: usually the path of the file.
	public let name: String

	/// Wraps the source of a module.
	public init(text: String, name: String) {
		self.text = text
		self.name = name
	}
}

/// Finds the source of a module by the name a `use` statement gives it;
/// `nil` when there is no such module.
///
/// The compiler knows nothing about where modules are kept. Whoever
/// compiles a program hands it a provider: the embedding layer one that
/// reads the modules shipped with the library, a test one that answers from
/// strings.
public typealias ModuleProvider = (_ name: String) -> ModuleSource?

/// Thrown out of a compilation when code that runs while the unit is being
/// read (`BEGIN`) calls `exit`.
///
/// It is no failure of the program: the status is in the runtime
/// (`Runtime.exitStatus`), and nothing of the unit has been compiled.
/// Whoever runs programs ends the program with that status.
public struct CompileTimeExit: Error, Sendable {
	/// Creates the error.
	public init() {
	}
}

/// Compiles Raku source for a runtime.
public enum Compiler {
	/// Compiles one unit.
	///
	/// A unit sees the types and built-in routines the runtime has while
	/// the unit is being read, including what the unit itself has defined
	/// in it by then. Its `my` variables and its routines are its own; its
	/// `our` variables are the package variables of the runtime, which
	/// outlive it. The `END` blocks of a unit that compiled are queued in
	/// the runtime; a unit that failed to compile queues nothing.
	///
	/// - Parameters:
	///   - text: The source code.
	///   - name: The name shown in diagnostics: a file path, or `-e`. Code
	///     that asks where it was called from is told this name.
	///   - runtime: The runtime the code will run in.
	///   - modules: Where the source of a module named by `use` comes from.
	///     Without a provider there are no modules.
	/// - Returns: The code object and the warnings.
	/// - Throws: ``ParseFailure`` for every error in the program: a syntax
	///   error, an undeclared name, a construct that is not implemented yet,
	///   a program beyond the limits of the instruction format, a module
	///   that cannot be loaded, a `BEGIN` that throws. ``CompileTimeExit``
	///   when a `BEGIN` calls `exit`.
	public static func compile(
		_ text: String,
		name: String = "-e",
		in runtime: inout Runtime,
		modules: ModuleProvider? = nil
	) throws -> CompiledUnit {
		try compile(text, name: name, asModule: nil, isProgram: true, in: &runtime, modules: ModuleSources(bundled: modules))
	}

	/// Compiles one unit of a program whose modules come from directories
	/// as well as from a provider: like ``compile(_:name:in:modules:)``,
	/// with everything ``ModuleSources`` describes.
	///
	/// - Parameters:
	///   - text: The source code.
	///   - name: The name shown in diagnostics.
	///   - runtime: The runtime the code will run in.
	///   - sources: Where the source of a module named by `use` comes from.
	///   - asScript: Whether nobody reads the value of the last statement;
	///     see ``compileScript(_:name:in:modules:)``.
	/// - Returns: The code object and the warnings.
	/// - Throws: As ``compile(_:name:in:modules:)``.
	public static func compile(
		_ text: String,
		name: String = "-e",
		in runtime: inout Runtime,
		sources: ModuleSources,
		asScript: Bool = false
	) throws -> CompiledUnit {
		try compile(text, name: name, asModule: nil, valueIsUnread: asScript, isProgram: true, in: &runtime, modules: sources)
	}

	/// Compiles one unit that is run as a script: like
	/// ``compile(_:name:in:modules:)``, except that nobody reads the value
	/// of the last statement. A failure left there that nothing has
	/// handled is thrown by the code of the unit, where the statement
	/// stands, as it is for every statement before the last.
	public static func compileScript(
		_ text: String,
		name: String = "-e",
		in runtime: inout Runtime,
		modules: ModuleProvider? = nil
	) throws -> CompiledUnit {
		try compile(
			text, name: name, asModule: nil, valueIsUnread: true, isProgram: true, in: &runtime,
			modules: ModuleSources(bundled: modules))
	}

	// The associativity of the grammar as the runtime keeps it with a
	// routine. An operator of one operand groups nothing.
	static func routineAssociativity(of associativity: Associativity) -> RoutineAssociativity? {
		switch associativity {
		case .left:
			return .left
		case .right:
			return .right
		case .non:
			return .non
		case .chain:
			return .chain
		case .list:
			return .list
		case .unary:
			return nil
		}
	}

	// Compiles a unit; with a module name, the unit of that module, whose
	// code hands the routines the module exports to the runtime when it
	// runs. A unit of a program that does not keep its routines sees the
	// routines the units before it left with the runtime and leaves none
	// itself. A unit that is a program by itself (`isProgram`), as opposed
	// to a module, a text compiled while a program runs or a part of the
	// library, first imports the modules the host names for every program.
	static func compile(
		_ text: String,
		name: String,
		asModule module: String?,
		keepingRoutines: Bool = true,
		asRegexPattern: Bool = false,
		context: [(name: String, value: Value)]? = nil,
		valueIsUnread: Bool = false,
		isProgram: Bool = false,
		asCorePrelude: Bool = false,
		in runtime: inout Runtime,
		modules: ModuleSources
	) throws -> CompiledUnit {
		let source = Source(text, name: name)
		if runtime.infixAssociativity == nil {
			// How an operator of the library groups its operands is
			// written in the operator table of the grammar and nowhere
			// else; code that runs asks through the runtime.
			runtime.infixAssociativity = { (symbol: String) -> RoutineAssociativity? in
				OperatorTable.standard.entry(.infix, symbol).flatMap { Compiler.routineAssociativity(of: $0.associativity) }
			}
		}
		// For the whole compilation the runtime is reached through one
		// pointer. While the program is read, the environment asks it what
		// a name means; while code is generated, the generator has it to
		// itself. The two never overlap, and nothing else can touch the
		// runtime in between: the caller has handed it over exclusively.
		return try withUnsafeMutablePointer(to: &runtime) { (live: UnsafeMutablePointer<Runtime>) throws -> CompiledUnit in
			let environment = CompilerEnvironment(source: source, liveRuntime: live, sources: modules)
			environment.moduleName = module
			// What ran while the unit was read left values the environment
			// keeps alive; once the unit has its code, the code holds what
			// it uses.
			defer { environment.releaseCompileTimeRoots() }
			// The `END` blocks of code that ran while the unit was read
			// are queued by the code generator, among those of the unit;
			// when the unit does not get that far, they are queued here.
			defer { environment.queueLeftEndPhasers() }
			if let context {
				// A text compiled as a block of code that is running: what
				// that code can see, the routines earlier units left
				// behind among it, is what the text sees. The caller keeps
				// the values alive.
				environment.adoptContext(context)
			} else if module == nil {
				// A unit of a program sees the routines the units before
				// it declared; a module starts from nothing.
				environment.importSessionRoutines(from: Compiler.sessionModule)
			}
			if isProgram {
				// What the host has every program import: as if the program
				// started with a `use` of each, written in a source of its
				// own, which is what a module that is not there is reported
				// against.
				for preloaded in live.pointee.host.preloadedModules {
					do {
						try environment.preload(preloaded)
					} catch let error as SyntaxError {
						throw ParseFailure(panic: error, sorrows: [], worries: environment.worries)
					}
				}
			}
			var parser = Parser(source: source, environment: environment)
			// A text compiled where `no strict` holds declares a variable
			// by its first use, like the code around it.
			parser.allowsUndeclaredVariables = environment.contextAllowsUndeclaredVariables
			// Only a script leaves the value of its last statement unread;
			// a unit whose value is asked for, a text compiled while a
			// program runs and a pattern do not.
			parser.sinksFinalStatement = valueIsUnread && isProgram && !asRegexPattern
			// The library writes each of its operators once, for all of
			// the operator's spellings.
			parser.sharesOperatorSpellings = asCorePrelude
			// A text that is a pattern is one regex from its first
			// character to its last; any other text is statements.
			let program = try asRegexPattern ? parser.parseRegexProgram() : parser.parseProgram()
			let worries = parser.worries + environment.worries
			// The unit has been read: what waits for that moment runs
			// now, before any code of the unit exists.
			do {
				// A class that was announced and never defined ends the
				// compilation before anything else runs.
				try environment.checkAnnouncedTypes()
				try environment.runCheckPhasers()
			} catch let error as SyntaxError {
				throw ParseFailure(panic: error, sorrows: [], worries: worries)
			}

			// A script that declares `MAIN` in its outermost scope enters
			// it when its statements have run. What enters it comes from
			// the library, in a unit that is loaded here, the first time
			// a program needs it, while the runtime is still free.
			let entersMain = valueIsUnread && isProgram && !asRegexPattern && module == nil && context == nil
				&& environment.declaresMain
			if entersMain {
				do {
					try environment.loadMainSupport()
				} catch let error as SyntaxError {
					throw ParseFailure(panic: error, sorrows: [], worries: worries)
				}
			}
			var generator = CodeGenerator(source: source, environment: environment)
			generator.exportingModule = module
			generator.leavesRoutinesToSession = keepingRoutines
			generator.unitValueIsUnread = valueIsUnread
			generator.entersMain = entersMain
			if asCorePrelude {
				// A unit of the core prelude leaves its routines to every
				// unit, modules included, and may add methods to the
				// types of the runtime.
				generator.sessionModuleName = Compiler.coreModule
				generator.extendsCoreTypes = true
			}
			if context != nil {
				generator.isEvaluatedText = true
				generator.compileTimeScope = environment.unitScope
				// A text compiled by a method belongs to the class of
				// that method, as a block of the method does.
				generator.currentClass = environment.contextClass
			}
			do {
				let code = try generator.generateUnit(program, &live.pointee)
				return CompiledUnit(code: code, worries: worries)
			} catch let error as SyntaxError {
				throw ParseFailure(panic: error, sorrows: [], worries: worries)
			} catch let error as CodeBuilderError {
				let problem = SyntaxError(.adHoc(payload: Compiler.describe(error)), at: 0, in: source)
				throw ParseFailure(panic: problem, sorrows: [], worries: worries)
			}
		}
	}

	/// The name under which a runtime keeps the named routines of the
	/// program units compiled for it, so that a later unit can call what an
	/// earlier one declared (``Runtime/exports(ofModule:)`` lists them). No
	/// module of a program can have this name.
	public static let sessionModule = "RakuKit session"

	/// The name under which a runtime keeps the named routines of the
	/// units of the core prelude: the routines of the library that are
	/// written in the language. Every unit, a module included, calls them
	/// by their names like built-in routines
	/// (``CompilerEnvironment/coreRoutine(named:)``). No module of a
	/// program can have this name.
	public static let coreModule = Runtime.libraryModuleName

	/// The name under which a runtime keeps the unit of the library that
	/// enters `MAIN` (``mainUnit``), once a program has needed it. No
	/// module of a program can have this name.
	public static let mainModule = "RakuKit main"

	/// The unit of the library that enters `MAIN`: asked of the provider
	/// of the modules shipped with the library under this name, and of
	/// nobody else. It exports the routine `RUN-MAIN`; see
	/// ``mainScopeLookupRoutineName`` for what that routine is given.
	public static let mainUnit = "Main"

	/// What the name of a class in a unit of the core prelude starts with
	/// when the class stands for a type of the runtime: the methods of
	/// `class RakuKit::Core::Any { … }` become methods of `Any`.
	public static let coreExtensionPrefix = "RakuKit::Core::"

	static func describe(_ error: CodeBuilderError) -> String {
		switch error {
		case .tooManyRegisters(let count):
			return "The program needs \(count) registers, more than one block of code can have"
		case .methodNameOutOfReach:
			return "The program calls more different methods than one block of code can name"
		case .nativeOutOfReach:
			return "The program calls a built-in routine beyond the reach of a native call"
		}
	}
}
