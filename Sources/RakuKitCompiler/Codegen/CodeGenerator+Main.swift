// The code generator: what a program does besides its statements because
// of what it declares: the call of `MAIN` at the end of a script, and the
// routines an `import` makes of the methods of a class.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: MAIN

	// The name of the call that stands for the entry into `MAIN` among the
	// statements of a unit. No routine of a program has a space in its
	// name.
	static let mainEntryName = "MAIN entry"

	// The routine that enters `MAIN`: it reads the arguments of the
	// program, calls `MAIN` with them or writes how the program is used.
	static let mainRunnerName = "RUN-MAIN"

	// The statement that enters `MAIN`, to stand behind the last statement
	// of a unit that is run as a script and declares `MAIN`. As a statement
	// of the unit it runs inside of everything the scope of the unit sets
	// up: its dynamic variables are in sight, and what the scope does when
	// it is left comes after it.
	func mainEntryStatement(at position: Int) -> Statement {
		let range = SourceRange(position, position)
		let call = Call(name: Name(CodeGenerator.mainEntryName), nameRange: range, arguments: ArgumentList(arguments: [], range: range))
		return Statement(kind: .expression(Expr(kind: .call(call), range: range)), range: range)
	}

	// The entry into `MAIN`: a call of the routine that runs it, with
	// `MAIN` as the scope of the unit sees it, `Nil` for the value of the
	// statements before (a script keeps none) and `:in-as-argsfiles`.
	//
	// A program that declares that routine itself has its own called, with
	// exactly these arguments. Otherwise the one of the library is called,
	// and gets the scope of the unit as one more named argument, `scope`:
	// the names of the program it has to look at (the routines a program
	// may declare to take part, the values of its enumerations) are found
	// there, see `Compiler.mainScopeLookupRoutineName`.
	//
	// Nothing is emitted in a runtime that has no such routine.
	@inline(never)
	mutating func emitMainEntry(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		builder.emit(.loadNil, target)
		guard let main = locate("&MAIN") else {
			return
		}
		var runner: Location?
		let isOwn = environment.declaresOwnMainRunner
		if isOwn {
			runner = locate("&" + CodeGenerator.mainRunnerName)
		} else if let library = runtime.exports(ofModule: Compiler.mainModule, tags: []).first(where: { $0.name == "&" + CodeGenerator.mainRunnerName }) {
			runner = .constant(library.value)
		}
		guard let runner else {
			return
		}
		let mark = nextRegister
		let argumentCount = isOwn ? 3 : 4
		let window = try allocate(argumentCount + 1, at: position)
		emitLoad(runner, into: window)
		builder.emit(.decont, window, window)
		emitLoad(main, into: window.advanced(by: 1))
		builder.emit(.decont, window.advanced(by: 1), window.advanced(by: 1))
		builder.emit(.loadNil, window.advanced(by: 2))
		builder.emitLoadBool(window.advanced(by: 3), true)
		var site: [CallSiteArgument] = [.positional, .positional, .named(runtime.symbols.intern("in-as-argsfiles"))]
		if !isOwn {
			try emitContext(into: window.advanced(by: 4), at: position, &runtime)
			site.append(.named(runtime.symbols.intern("scope")))
		}
		let described = builder.constant(callSite: site, callee: .value)
		setLine(position)
		builder.emitCallWith(window, argumentCount: argumentCount, callSite: described)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Methods as routines

	// `import` of a class of the same unit: every method the class
	// exports becomes a routine of the scope the statement stands in,
	// which takes the invocant as its first argument. The method is found
	// on the class here, where the statement stands: the class is whole by
	// then.
	@inline(never)
	mutating func emitImportedMethods(of statement: UseStatement, _ runtime: inout Runtime) throws {
		let position = statement.targetRange.lowerBound
		let methods = environment.methodsImported(at: position)
		if methods.isEmpty {
			return
		}
		for method in methods {
			guard let home = CodeGenerator.localRegister("&" + method.name, scopeChain, variableRegisters) else {
				continue
			}
			let subject = Expr(kind: .typeName(method.type), range: statement.targetRange)
			let name = Expr(kind: .string(method.name), range: statement.targetRange)
			try emitCall(
				.metaMethod(subject: subject, name: "find_method"),
				ArgumentList(arguments: [.positional(name)], range: statement.targetRange),
				at: position, into: home, &runtime)
		}
	}
}
