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

import Darwin
import RakuKitCore
import RakuKitSyntax

// What the routines registered for one runtime share. The routines are
// closures of the runtime's native table, so this lives as long as the
// runtime does.
final class EvalSession {
	// Where the source of a module named by `use` in a compiled text comes
	// from.
	let modules: ModuleSources
	// How many texts are being compiled or run right now, one inside the
	// other.
	var depth = 0
	// How many texts have been compiled; it numbers their names.
	var count = 0
	// The regexes made from patterns so far, by the text of the pattern:
	// the permanent root slot of each.
	var regexes: [String: RootIndex] = [:]
	// The permanent root slot of the routine that mixes the role of
	// compilation errors into an exception, once it has been made.
	var compilationMixer: RootIndex?

	init(modules: ModuleSources) {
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
		installEval(into: &runtime, sources: ModuleSources(bundled: modules))
	}

	/// Gives a runtime the routines that compile text while a program
	/// runs, like ``installEval(into:modules:)``, for texts whose modules
	/// come from directories as well as from a provider.
	///
	/// - Parameters:
	///   - runtime: The runtime to extend.
	///   - sources: Where the source of a module named by `use` in a
	///     compiled text comes from.
	public static func installEval(into runtime: inout Runtime, sources: ModuleSources) {
		let session = EvalSession(modules: sources)
		runtime.registerRoutine(Runtime.evalRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.evalRoutine(&runtime, arguments, session)
		}
		runtime.registerRoutine(Runtime.regexFromSourceRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.regexFromSourceRoutine(&runtime, arguments, session)
		}
		// What the code generated for a call of `EVAL` by name, and for a
		// place that hands its context on, calls. A program cannot write
		// these names.
		runtime.registerRoutine(evalCompileRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.evalCompileRoutine(&runtime, arguments, session)
		}
		runtime.registerRoutine(contextRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			var elements: [Value] = []
			var index = 0
			while index < arguments.count {
				elements.append(arguments[index])
				index += 1
			}
			// The arguments lie in registers until the list holds them.
			return runtime.makeList(elements)
		}
		runtime.registerRoutine(callerContextRoutineName) { (runtime: inout Runtime, _: Arguments) throws(Raise) -> Value in
			let name = runtime.symbols.intern(CodeGenerator.callerContextName)
			return runtime.dynamicVariable(named: name) ?? runtime.nilValue
		}
		// What the routine of the library that enters `MAIN` reads the
		// outermost scope of the program with.
		runtime.registerRoutine(mainScopeLookupRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.mainScopeLookupRoutine(&runtime, arguments)
		}
		runtime.registerRoutine(mainScopeNamesRoutineName) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try Compiler.mainScopeNamesRoutine(&runtime, arguments)
		}
		// A module loaded while the program runs comes from the same
		// sources as one a compiled text names.
		installRequire(into: &runtime, sources: sources)
	}

	/// The name of the routine that tells what a name stands for in the
	/// outermost scope of a program that enters `MAIN`.
	///
	/// Two arguments: the scope, as the routine that enters `MAIN` gets
	/// it under the name `scope`, and the name as a program writes it:
	/// with its sigil for a variable and for a routine (`&USAGE`),
	/// without one for a name declared without (a value of an
	/// enumeration, a constant). The result is what the name stands for
	/// when `MAIN` is entered, without its container; for a name the
	/// scope does not have, the type of that name when the runtime knows
	/// one, and `Nil` otherwise.
	public static let mainScopeLookupRoutineName = "MAIN-SCOPE-LOOKUP"

	/// The name of the routine that lists the names of the outermost
	/// scope of a program that enters `MAIN`: one argument, the scope;
	/// the result is a list of the names, each as
	/// ``mainScopeLookupRoutineName`` takes it.
	public static let mainScopeNamesRoutineName = "MAIN-SCOPE-NAMES"

	static func mainScopeLookupRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 2 else {
			throw runtime.fail(.wrongArgumentCount, "\(mainScopeLookupRoutineName) takes 2 arguments, but got \(arguments.count)")
		}
		// The name is copied out of the heap; the scope stays in its
		// register, which keeps what it holds alive.
		let name = try runtime.stringify(arguments[1])
		if let entries = contextEntries(arguments[0], runtime) {
			for entry in entries where entry.name == name {
				return runtime.heap.decont(entry.value)
			}
		}
		if let type = runtime.findType(named: name) {
			return .object(runtime.types.typeObject(of: type))
		}
		return runtime.nilValue
	}

	static func mainScopeNamesRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.fail(.wrongArgumentCount, "\(mainScopeNamesRoutineName) takes 1 argument, but got \(arguments.count)")
		}
		let entries = contextEntries(arguments[0], runtime) ?? []
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var names: [Value] = []
		for entry in entries {
			// What the generator carries along under names of its own, and
			// the variables every routine has, are no names of the program.
			if entry.name.contains(" ") || entry.name == "$_" || entry.name == "$/" || entry.name == "$!"
				|| entry.name == CompilerEnvironment.contextSelfName
			{
				continue
			}
			names.append(runtime.heap.keep(runtime.heap.makeStr(entry.name)))
		}
		return runtime.makeList(names)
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

	// The routine that compiles the text of an `EVAL` written by name,
	// for the code generated in its place to call (`emitEval`).
	static let evalCompileRoutineName = "EVAL compile"
	// The routine that makes a context of the names and values the code
	// generated by `emitContext` passes it.
	static let contextRoutineName = "EVAL context"
	// The routine that answers `CALLER::`.
	static let callerContextRoutineName = "caller context"

	// The name of the next text compiled for a runtime: `EVAL_` and a
	// number that counts every such text from 0, in the directory the
	// process is in. An error in the text names it as a file there.
	static func nextEvalName(_ session: EvalSession) -> String {
		let number = session.count
		session.count += 1
		// Without a buffer the system allocates one of the right size.
		guard let path = getcwd(nil, 0) else {
			return "EVAL_\(number)"
		}
		defer { free(path) }
		let directory = String(cString: path)
		return directory.hasSuffix("/") ? "\(directory)EVAL_\(number)" : "\(directory)/EVAL_\(number)"
	}

	// What a context holds, as the environment of a compilation takes it:
	// every name with what it stands for. Nil for a value that is no
	// context, which is every value the routine above did not make.
	static func contextEntries(_ value: Value, _ runtime: borrowing Runtime) -> [(name: String, value: Value)]? {
		var list = runtime.heap.decont(value)
		if list.isObject, runtime.heap.isHash(list), runtime.heap.isDefined(list) {
			// The context of a calling place as a package: it keeps the
			// context it was made from.
			let kept = runtime.hashFind(list.ref, Runtime.contextPackageKey)
			guard !kept.isAbsent else {
				return nil
			}
			list = runtime.heap.decont(kept)
		}
		guard runtime.heap.isList(list), runtime.heap.listCount(list.ref) >= 1 else {
			return nil
		}
		let first = runtime.heap.listSlot(list.ref, 0)
		guard runtime.heap.isStr(first) else {
			return nil
		}
		let names = runtime.heap.string(of: first).split(separator: CodeGenerator.contextNameSeparator, omittingEmptySubsequences: true)
		guard names.count == runtime.heap.listCount(list.ref) - 1 else {
			return nil
		}
		var entries: [(name: String, value: Value)] = []
		for (index, name) in names.enumerated() {
			let held = runtime.heap.listSlot(list.ref, Int64(index + 1))
			if !held.isAbsent {
				entries.append((name: String(name), value: held))
			}
		}
		return entries
	}

	// Compiles the text of an `EVAL` for the code that stands in its
	// place. Four arguments: the text; the context of the place, or
	// anything else for none; the language, or `Nil`; `True` when only the
	// compilation is asked for. Returns the code of the text, not rooted,
	// for the caller to call; `Nil` when only the compilation was asked
	// for.
	static func evalCompileRoutine(_ runtime: inout Runtime, _ arguments: Arguments, _ session: EvalSession) throws(Raise) -> Value {
		guard arguments.count == 4 else {
			throw runtime.fail(.wrongArgumentCount, "The compiler of EVAL takes 4 arguments, but got \(arguments.count)")
		}
		if runtime.heap.isDefined(arguments[2]) {
			let language = try runtime.stringify(arguments[2])
			if language != "Raku" && language != "perl6" {
				throw runtime.raise(
					ExceptionName("X::Eval::NoSuchLang"),
					"No compiler available for language '\(language)'",
					fields: [FaultField("lang", .string(language))]
				)
			}
		}
		let source = runtime.heap.decont(arguments[0])
		if runtime.heap.isInvocable(source) || runtime.heap.isDispatcher(source) {
			throw runtime.raise(.adHoc, "EVAL() in Raku is intended to evaluate strings or ASTs, did you mean 'try'?")
		}
		// The text is copied out of the heap here. The context stays in
		// its register, which keeps what it holds alive while the text is
		// compiled.
		let text = try runtime.stringify(arguments[0])
		let entries = contextEntries(arguments[1], runtime)
		let onlyCheck = runtime.heap.decont(arguments[3]) == .bool(true)
		let name = nextEvalName(session)
		let code = try compileForRun(text, name: name, session, &runtime, context: entries)
		return onlyCheck ? runtime.nilValue : .object(code)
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
		let name = nextEvalName(session)
		let code = try compileForRun(text, name: name, session, &runtime, asRegexPattern: asRegexPattern)
		// The code object is called before anything else can allocate,
		// which is all the rooting it needs.
		return try runtime.call(.object(code))
	}

	// Makes a text that did not compile a failure of the running program.
	// One error is thrown as the exception of its class, with what the
	// error says about itself and its place as the attributes of that
	// class; several, or one with warnings, as the group they form, whose
	// message lists them.
	//
	// An error whose class is no error of compilation by itself becomes
	// one here: the exception is that class with the role `X::Comp` mixed
	// in, which gives it the attributes of the place.
	static func raiseCompilationFailure(_ failure: ParseFailure, _ session: EvalSession, _ runtime: inout Runtime) -> Raise {
		let groupName = "X::Comp::Group"
		if failure.typeName == groupName {
			if failure.primary.kind == .nestedTooDeep {
				// With warnings beside it the error is a group; what it
				// stands for is the same, see below.
				return runtime.raiseExhaustion(ExceptionName(groupName), failure.message, fields: [])
			}
			return runtime.raise(ExceptionName(groupName), failure.message)
		}
		var error = failure.primary
		if let wrapped = raiseBeginTimeFailure(error, &runtime) {
			return wrapped
		}
		var tooDeep = false
		if let mixed = raiseWithCompilationRole(error, session, &runtime, tooDeep: &tooDeep) {
			return mixed
		}
		if tooDeep {
			// The native stack has no room left to give the error its
			// role. The program is told that instead.
			error.kind = .nestedTooDeep
		}
		var fields: [FaultField] = []
		for field in error.exceptionFields {
			switch field.value {
			case .string(let text):
				fields.append(FaultField(field.name, .string(text)))
			case .integer(let number):
				fields.append(FaultField(field.name, .integer(number)))
			case .boolean(let flag):
				fields.append(FaultField(field.name, .boolean(flag)))
			case .type(let typeName):
				fields.append(FaultField(field.name, .type(typeName)))
			case .number(let text):
				fields.append(FaultField(field.name, .number(text)))
			case .undefined:
				// The attribute keeps what the class gives it.
				break
			}
		}
		if error.kind == .nestedTooDeep {
			// The text was too deep for the stack that was left, which
			// says nothing about a value: native code that takes a
			// failure for "no" has to pass this one on. The class and
			// the message are those of the error all the same.
			return runtime.raiseExhaustion(ExceptionName(error.typeName), error.message, fields: fields)
		}
		return runtime.raise(ExceptionName(error.typeName), error.message, fields: fields)
	}

	// The class of the error for code that threw while a unit was read.
	static let beginTimeTypeName = "X::Comp::BeginTime"

	// Throws the error of code that threw while the text was read
	// (`BEGIN`, `CHECK`) as an exception that carries what that code
	// threw in its attribute `exception`. Returns nil, having done
	// nothing, for any other error and when the runtime kept no
	// exception or has no such class with attributes.
	@inline(never)
	static func raiseBeginTimeFailure(_ error: SyntaxError, _ runtime: inout Runtime) -> Raise? {
		guard error.typeName == beginTimeTypeName, let cause = runtime.takeCompileTimeException() else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		runtime.heap.protect(cause)
		let made = runtime.heap.keep(runtime.makeException(ExceptionName(beginTimeTypeName), message: error.message))
		var fields: [(name: String, value: Value)] = [(name: "exception", value: cause)]
		for field in error.exceptionFields {
			switch field.value {
			case .string(let text):
				fields.append((name: field.name, value: runtime.heap.keep(runtime.heap.makeStr(text))))
			case .integer(let number):
				fields.append((name: field.name, value: .int(Int64(number))))
			case .boolean(let flag):
				fields.append((name: field.name, value: .bool(flag)))
			case .type(let typeName):
				// A type the runtime does not know leaves the attribute as the class gives it.
				if let type = runtime.findType(written: typeName) {
					fields.append((name: field.name, value: .object(runtime.types.typeObject(of: type))))
				}
			case .number(let text):
				fields.append((name: field.name, value: runtime.heap.keep(runtime.literalNumber(text))))
			case .undefined:
				break
			}
		}
		runtime.setAttributes(of: made, fields)
		return runtime.raise(exception: made)
	}

	// The role every error of a compilation has.
	static let compilationRoleName = "X::Comp"

	// The routine that gives an exception the role of compilation errors:
	// one parameter, the exception; it returns a copy with the role mixed
	// in. It is written in the language, because mixing a role in is what
	// compiled code does, and compiled once for a runtime, when first
	// needed. Nil when it cannot be made: in a runtime without the role,
	// and, with `tooDeep` set, when the native stack has no room left to
	// compile or call it.
	static func compilationMixer(_ session: EvalSession, _ runtime: inout Runtime, tooDeep: inout Bool) -> Value? {
		if let root = session.compilationMixer {
			return runtime.heap.permanentRoot(root)
		}
		let unit: CompiledUnit
		do {
			unit = try compile(
				"sub ($e) { $e but \(compilationRoleName) }", name: compilationRoleName, asModule: nil, keepingRoutines: false,
				in: &runtime, modules: session.modules)
		} catch let failure as ParseFailure {
			tooDeep = failure.primary.kind == .nestedTooDeep
			return nil
		} catch {
			return nil
		}
		let made: Value
		do {
			// The code object is called before anything else can
			// allocate; taking a root slot allocates nothing on the heap.
			made = try runtime.call(.object(unit.code))
		} catch {
			tooDeep = runtime.exhaustionIsPending
			_ = runtime.takeFault()
			return nil
		}
		session.compilationMixer = runtime.heap.addPermanentRoot(made)
		return made
	}

	// Throws an error of a compilation whose class does not have the role
	// of such errors as an exception of that class with the role mixed
	// in, and with what the error says about itself and its place in the
	// attributes of both. Returns nil, having done nothing, for a class
	// that has the role already and when the mixin cannot be made;
	// `tooDeep` is set when what kept it from being made is the native
	// stack running short.
	static func raiseWithCompilationRole(
		_ error: SyntaxError, _ session: EvalSession, _ runtime: inout Runtime, tooDeep: inout Bool
	) -> Raise? {
		guard let role = runtime.findType(named: compilationRoleName) else {
			return nil
		}
		let name = ExceptionName(error.typeName)
		if let type = runtime.findType(named: name.name), runtime.typeConforms(type, to: role) {
			return nil
		}
		guard let mixer = compilationMixer(session, &runtime, tooDeep: &tooDeep) else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let plain = runtime.heap.keep(runtime.makeException(name, message: error.message))
		let mixed: Value
		do {
			mixed = runtime.heap.keep(try runtime.call(mixer, [plain]))
		} catch {
			tooDeep = runtime.exhaustionIsPending
			_ = runtime.takeFault()
			return nil
		}
		var fields: [(name: String, value: Value)] = []
		for field in error.exceptionFields {
			switch field.value {
			case .string(let text):
				fields.append((name: field.name, value: runtime.heap.keep(runtime.heap.makeStr(text))))
			case .integer(let number):
				fields.append((name: field.name, value: .int(Int64(number))))
			case .boolean(let flag):
				fields.append((name: field.name, value: .bool(flag)))
			case .type(let typeName):
				// A type the runtime does not know leaves the attribute as the class gives it.
				if let type = runtime.findType(written: typeName) {
					fields.append((name: field.name, value: .object(runtime.types.typeObject(of: type))))
				}
			case .number(let text):
				fields.append((name: field.name, value: runtime.heap.keep(runtime.literalNumber(text))))
			case .undefined:
				break
			}
		}
		runtime.setAttributes(of: mixed, fields)
		return runtime.raise(exception: mixed)
	}

	// Compiles a text for a running program: what the driver throws for a
	// text that does not compile becomes an exception of the program.
	@inline(never)
	static func compileForRun(
		_ text: String, name: String, _ session: EvalSession, _ runtime: inout Runtime, asRegexPattern: Bool = false,
		context: [(name: String, value: Value)]? = nil
	) throws(Raise) -> ObjRef {
		do {
			let unit = try compile(
				text, name: name, asModule: nil, keepingRoutines: false, asRegexPattern: asRegexPattern, context: context,
				in: &runtime, modules: session.modules)
			// The warnings of a text that compiled go to the standard
			// error, as those of a program do. Writing does not allocate on
			// the heap, so the code needs no root for it.
			if !unit.worries.isEmpty {
				runtime.write(SyntaxError.report(worries: unit.worries, style: .plain), to: .standardError)
			}
			return unit.code
		} catch let failure as ParseFailure {
			throw raiseCompilationFailure(failure, session, &runtime)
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
