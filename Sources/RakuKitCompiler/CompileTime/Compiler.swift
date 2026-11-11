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
	///   - name: The name shown in diagnostics: a file path, or `-e`.
	///   - runtime: The runtime the code will run in.
	/// - Returns: The code object and the warnings.
	/// - Throws: ``ParseFailure`` for every error in the program: a syntax
	///   error, an undeclared name, a construct that is not implemented yet,
	///   a program beyond the limits of the instruction format.
	public static func compile(_ text: String, name: String = "-e", in runtime: inout Runtime) throws -> CompiledUnit {
		let source = Source(text, name: name)
		// For the whole compilation the runtime is reached through one
		// pointer. While the program is read, the environment asks it what
		// a name means; while code is generated, the generator has it to
		// itself. The two never overlap, and nothing else can touch the
		// runtime in between: the caller has handed it over exclusively.
		return try withUnsafeMutablePointer(to: &runtime) { (live: UnsafeMutablePointer<Runtime>) throws -> CompiledUnit in
			let environment = CompilerEnvironment(source: source, liveRuntime: live)
			var parser = Parser(source: source, environment: environment)
			let program = try parser.parseProgram()
			let worries = parser.worries + environment.worries

			var generator = CodeGenerator(source: source, environment: environment)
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
