// Compiling text while a program runs: `EVAL` and the regexes made from
// interpolated patterns.
//
// Both are native routines the compiler registers in a runtime. The text is
// compiled as a unit of its own, by the same driver that compiles a program:
// the runtime is free while a native routine runs, exactly as it is while a
// module is loaded in the middle of a compilation. The unit sees the types
// and built-in routines of the runtime and the named routines the units of
// the program have left with it; it sees no variable of the code that
// called, and the routines it declares end with it.

import RakuKitCore
import RakuKitSyntax

// What the routines registered for one runtime share. The routines are
// closures of the runtime's native table, so this lives as long as the
// runtime does.
final class EvalSession {
	// Where the source of a module named by `use` in a compiled text comes
	// from.
	let modules: ModuleProvider?
	// How many texts are being compiled or run right now, one inside the
	// other.
	var depth = 0
	// How many texts have been compiled; it numbers their names.
	var count = 0
	// The regexes made from patterns so far, by the text of the pattern:
	// the permanent root slot of each.
	var regexes: [String: RootIndex] = [:]

	init(modules: ModuleProvider?) {
		self.modules = modules
	}
}

extension Compiler {
	// A text that compiles a text that compiles a text: each level waits
	// on the native stack with a parser, a generator and a loop of the
	// virtual machine. Beyond this depth the program fails instead of
	// overrunning that stack.
	static let maximumEvalDepth = 32

	// How many regexes made from patterns are remembered. A program that
	// builds ever new patterns starts over when the table is full.
	static let regexCacheLimit = 512

	/// Gives a runtime the routines that compile text while a program runs:
	/// `EVAL` (``Runtime/evalRoutineName``) and the maker of regexes from
	/// patterns (``Runtime/regexFromSourceRoutineName``).
	///
	/// `EVAL` takes one argument, the text. The text is compiled as a unit
	/// of its own and run at once; the result is the value of its last
	/// statement. The unit sees the types and built-in routines of the
	/// runtime, the package variables, and the named routines that the
	/// units of the program, the running one included, declare in their
	/// outermost scope. It sees no lexical variable of the code that calls
	/// `EVAL`, and what it declares with `my` and its routines end with it.
	///
	/// A text that does not compile throws an exception in the calling
	/// program: its class is the class of the error (`X::Syntax::Confused`,
	/// `X::Undeclared`, `X::NYI`…), or `X::Comp::Group` for several errors,
	/// and its message is the message of the error, or all messages line by
	/// line. An exception thrown by the code of the text passes to the
	/// caller as it is.
	///
	/// Calling this twice on one runtime stops the process, because a
	/// routine name can be registered only once.
	///
	/// - Parameters:
	///   - runtime: The runtime to extend.
	///   - modules: Where the source of a module named by `use` in a
	///     compiled text comes from.
	public static func installEval(into runtime: inout Runtime, modules: ModuleProvider? = nil) {
		let session = EvalSession(modules: modules)
		runtime.registerRoutine(Runtime.evalRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.evalRoutine(&runtime, arguments, session)
		}
		runtime.registerRoutine(Runtime.regexFromSourceRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.regexFromSourceRoutine(&runtime, arguments, session)
		}
	}

	// `EVAL`: one argument, the text or a value that has one.
	static func evalRoutine(_ runtime: inout Runtime, _ arguments: Arguments, _ session: EvalSession) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "EVAL takes 1 argument, but got \(arguments.count)")
		}
		// The text is copied out of the heap here; nothing of the argument
		// is needed once the compilation starts.
		let text = try runtime.stringify(arguments[0])
		return try run(text, session, &runtime)
	}

	// The maker of regexes: one argument, the text of a pattern.
	static func regexFromSourceRoutine(_ runtime: inout Runtime, _ arguments: Arguments, _ session: EvalSession) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "A regex is made from 1 pattern, but got \(arguments.count)")
		}
		let text = try runtime.stringify(arguments[0])
		if let root = session.regexes[text] {
			return runtime.heap.permanentRoot(root)
		}
		// The pattern is compiled as a unit of its own whose whole text is
		// one regex; the unit gives the regex when it runs.
		let regex = try run(text, session, &runtime, asRegexPattern: true)
		if session.regexes.count >= regexCacheLimit {
			for root in session.regexes.values {
				runtime.heap.removePermanentRoot(root)
			}
			session.regexes.removeAll(keepingCapacity: true)
		}
		// Taking a root slot allocates nothing on the heap, so the regex
		// is safe on the way there.
		session.regexes[text] = runtime.heap.addPermanentRoot(regex)
		return regex
	}

	// Compiles a text as a unit of its own and runs it. The result is not
	// rooted.
	@inline(never)
	static func run(
		_ text: String, _ session: EvalSession, _ runtime: inout Runtime, asRegexPattern: Bool = false
	) throws(Raise) -> Value {
		guard session.depth < maximumEvalDepth else {
			throw runtime.raise(.adHoc, "EVAL is nested more than \(maximumEvalDepth) levels deep")
		}
		session.depth += 1
		defer { session.depth -= 1 }
		let name = "EVAL_\(session.count)"
		session.count += 1
		let code = try compileForRun(text, name: name, session, &runtime, asRegexPattern: asRegexPattern)
		// The code object is called before anything else can allocate,
		// which is all the rooting it needs.
		return try runtime.call(.object(code))
	}

	// Compiles a text for a running program: what the driver throws for a
	// text that does not compile becomes an exception of the program.
	@inline(never)
	static func compileForRun(
		_ text: String, name: String, _ session: EvalSession, _ runtime: inout Runtime, asRegexPattern: Bool = false
	) throws(Raise) -> ObjRef {
		do {
			let unit = try compile(
				text, name: name, asModule: nil, keepingRoutines: false, asRegexPattern: asRegexPattern, in: &runtime,
				modules: session.modules)
			return unit.code
		} catch let failure as ParseFailure {
			var errors = failure.sorrows
			if let panic = failure.panic {
				errors.append(panic)
			}
			var messages: [String] = []
			for error in errors {
				messages.append(error.message)
			}
			let typeName = errors.count > 1 ? "X::Comp::Group" : failure.primary.typeName
			throw runtime.raise(ExceptionName(typeName), messages.joined(separator: "\n"))
		} catch is CompileTimeExit {
			// Code that ran while the text was read ended the program. The
			// status is in the runtime; the exit goes on from here.
			let status = runtime.exitStatus ?? 0
			throw runtime.raiseExit(status: status)
		} catch let raise as Raise {
			// A failure of the runtime itself; its description is pending.
			throw raise
		} catch {
			throw runtime.raise(.internalError, "The compiler failed: \(error)")
		}
	}
}
