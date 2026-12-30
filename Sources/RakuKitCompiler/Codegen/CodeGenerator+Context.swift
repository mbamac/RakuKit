// The code generator: what the code at one place of a program can see, as a
// value, and the two constructs that need it: a text compiled while the
// program runs (`EVAL`) and a routine that asks about its caller
// (`CALLER::`).
//
// Frames know no names, and nothing here changes that. A place that needs
// the names makes a context where it stands: a list that starts with the
// names visible there, in one string, followed by what each of them stands
// for at that moment, as it is: the container of a variable, a routine, the
// value of a parameter. Only such a place pays for it, and the functions
// around it, which capture everything it can see.
//
// The text is then compiled as a block of that place: its environment gets
// a scope around the scope of the unit that declares those names, and its
// code holds what they stand for as constants (`compileTimeLocation`). The
// code is called where the `EVAL` stands, by an ordinary call, so a
// `return`, a `next` or an exception goes through it like through any
// block.
//
// A routine in whose body `CALLER::` stands is marked
// (`RoutineMarks.usesCallerContext`), and a call of it by name keeps the
// context of the calling place in a register for as long as the call lasts,
// declared like a dynamic variable under a name no program can write. The
// routine finds it the way a dynamic variable is found. A call that does
// not know what it calls (a routine held in a variable, a method) hands
// nothing over.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name the context of a calling place is declared under for the
	// routine that is called. No variable of a program has a space in its
	// name.
	static let callerContextName = "caller context"

	// What separates the names in the first element of a context.
	static let contextNameSeparator: Character = "\n"

	// MARK: The context of a place

	// Makes the context of the place the generator is at, in a register.
	//
	// The names are those of every scope around the place, the nearest
	// declaration of a name first: variables whether declared above the
	// place or below it (their containers exist from the entry of their
	// scope), parameters, routines. `$_`, `$/` and `$!` are those of the
	// routine the place stands in, and the topic of a loop or a `given`
	// around it; the token of that routine and `self` come along, so that
	// the text can `return` and call methods.
	@inline(never)
	mutating func emitContext(into target: Register, at position: Int, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Compiler.contextRoutineName) else {
			builder.emit(.loadNil, target)
			return
		}
		var names: [String] = []
		var locations: [Location] = []
		var seen: Set<String> = []
		for name in ["$_", "$/", "$!"] {
			seen.insert(name)
			if let location = locateRoutineVariable(name) {
				names.append(name)
				locations.append(location)
			} else if name == "$!", let hiddenError {
				// Code that catches exceptions without ever writing `$!`
				// keeps them in a container of the function all the same:
				// that container is `$!` for whoever names the variable
				// in a text or by a name computed when the program runs.
				names.append(name)
				locations.append(.register(hiddenError))
			}
		}
		seen.insert(CodeGenerator.returnTokenName)
		// The token is looked for like the variables of the routine: the
		// search ends at the routine the place stands in, so the token of
		// a routine further out is never taken for it.
		if let token = locateRoutineVariable(CodeGenerator.returnTokenName) {
			names.append(CodeGenerator.returnTokenName)
			locations.append(token)
		}
		// The invocant of the method the place stands in, and the class
		// the method is written in: with them the text can say `self` and
		// name the attributes of that class. In a method of a role no
		// class is known here; the text then goes by the class of the
		// invocant.
		seen.insert(CompilerEnvironment.contextSelfName)
		seen.insert(CompilerEnvironment.contextClassName)
		if let invocant = locate(CodeGenerator.selfName) {
			names.append(CompilerEnvironment.contextSelfName)
			locations.append(invocant)
			if let type = currentClass {
				names.append(CompilerEnvironment.contextClassName)
				locations.append(.constant(.object(runtime.types.typeObject(of: type))))
			}
		} else if let type = currentClass {
			// In the body of a class, outside of its methods: there is no
			// object, but a method the text declares is one of the class.
			names.append(CompilerEnvironment.contextClassName)
			locations.append(.constant(.object(runtime.types.typeObject(of: type))))
		}
		// What `use Test` allows reaches the texts compiled from here.
		seen.insert(CompilerEnvironment.contextEvalConsentName)
		if environment.handsEvalConsentOn(from: lexicalScope) {
			names.append(CompilerEnvironment.contextEvalConsentName)
			locations.append(.constant(runtime.nilValue))
		}
		// A text compiled from a unit that keeps views of its scopes keeps
		// them too: a lookup through one of its frames can then step to
		// the scopes around that frame.
		seen.insert(CompilerEnvironment.contextScopeViewsName)
		if keepsScopeViews {
			names.append(CompilerEnvironment.contextScopeViewsName)
			locations.append(.constant(runtime.nilValue))
		}
		// `no strict` holds in the text as it holds at this place.
		seen.insert(CompilerEnvironment.contextLaxNamesName)
		if environment.allowsUndeclaredVariables(from: lexicalScope, at: position) {
			names.append(CompilerEnvironment.contextLaxNamesName)
			locations.append(.constant(runtime.nilValue))
		}
		// A text compiled by the code of a module sees the names of that
		// module, not the packages of the program that called it: a type
		// it declares clashes with none of the program's.
		seen.insert(CompilerEnvironment.contextModuleName)
		if exportingModule != nil {
			names.append(CompilerEnvironment.contextModuleName)
			locations.append(.constant(runtime.nilValue))
		}
		// The module the place stands in, so that the text can name it
		// the way the place can. A type object is kept alive by the table
		// of types.
		seen.insert(CompilerEnvironment.contextModuleTypeName)
		if let module = try enclosingModuleType(&runtime) {
			names.append(CompilerEnvironment.contextModuleTypeName)
			locations.append(.constant(.object(runtime.types.typeObject(of: module))))
		}
		// The operators the program has declared or imported around the
		// place, for the parser of a text compiled from here. A unit of
		// the library carries none: the numbers mean nothing in another
		// process, and the state such a unit leaves may be kept for one.
		seen.insert(CompilerEnvironment.contextOperatorsName)
		if !extendsCoreTypes {
			let operators = environment.operators(visibleFrom: lexicalScope)
			if !operators.isEmpty {
				// Held by the scope of roots of the whole generation.
				let listed = runtime.heap.makeStr(OperatorRegistry.shared.text(of: operators))
				runtime.heap.protect(listed)
				names.append(CompilerEnvironment.contextOperatorsName)
				locations.append(.constant(listed))
			}
		}
		// The words that declare a package the way a module asked for,
		// each with its metaclass: a text compiled from here declares
		// with them too. The one nearest the place counts. A type object
		// is kept alive by the table of types.
		for declarator in environment.declarators(visibleFrom: lexicalScope).reversed() where !seen.contains(declarator.name) {
			seen.insert(declarator.name)
			names.append(declarator.name)
			locations.append(.constant(declarator.metaclass))
		}
		var scope: ScopeID? = lexicalScope
		while let current = scope {
			for declared in environment.declarations(in: current) where !seen.contains(declared.name) {
				seen.insert(declared.name)
				// A name with the separator in it cannot be told from two.
				guard !declared.name.contains(CodeGenerator.contextNameSeparator) else {
					continue
				}
				if let location = locate(declared.name) {
					names.append(declared.name)
					locations.append(location)
				} else if let routine = try compileTimeRoutineLocation(declared.name, &runtime) {
					// Code that runs while the program is read: a routine
					// of the program read so far is one a text compiled
					// from here can call.
					names.append(declared.name)
					locations.append(routine)
				}
			}
			// A type the place knows under another name than the runtime
			// does (an imported class, a class of a package) goes along
			// under the name of the place.
			for known in environment.typesKnown(in: current) {
				let entry = CompilerEnvironment.contextTypePrefix + known.name
				guard !seen.contains(entry) else {
					continue
				}
				seen.insert(entry)
				if runtime.findType(named: known.name) != known.type {
					names.append(entry)
					locations.append(.constant(.object(runtime.types.typeObject(of: known.type))))
				}
			}
			scope = environment.parent(of: current)
		}
		let mark = nextRegister
		let window = try allocate(names.count + 1, at: position)
		let joined = builder.constant(string: names.joined(separator: String(CodeGenerator.contextNameSeparator)))
		builder.emit(.loadConst, window, joined)
		for (index, location) in locations.enumerated() {
			// A variable kept in a cell goes as what the cell holds now.
			emitLoadVariable(names[index], location, into: window.advanced(by: index + 1))
		}
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: names.count + 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: EVAL

	// A text that is not written out in the program may be anything by
	// the time it is compiled. A call of `EVAL` with such a text does not
	// compile unless the code around it has said that this is meant
	// (`CompilerEnvironment.allowsEval`). A text compiled while a program
	// runs is asked like any unit. The modules shipped with the library
	// are not asked.
	func checkEvalPolicy(_ call: Call, at position: Int) throws {
		var isWrittenOut = true
		for argument in call.arguments.arguments {
			if case .positional(let expression) = argument {
				if case .string = expression.kind {
					continue
				}
				isWrittenOut = false
			}
		}
		if isWrittenOut || exportingModule != nil || environment.allowsEval(from: lexicalScope) {
			return
		}
		let words = "EVAL is a very dangerous function!!! (use the MONKEY-SEE-NO-EVAL pragma to override this error but only if you're VERY sure your data contains no injection attacks)."
			.split(separator: " ")
		// One sentence broken into lines of at most 72 characters at the
		// spaces between its words.
		var text = ""
		var lineLength = 0
		for word in words {
			if lineLength == 0 {
				text += word
				lineLength = word.count
			} else if lineLength + 1 + word.count > 72 {
				text += "\n" + word
				lineLength = word.count
			} else {
				text += " " + word
				lineLength += 1 + word.count
			}
		}
		throw SyntaxError(.custom(typeName: "X::SecurityPolicy::Eval", fields: [], message: text), at: position, in: source)
	}

	// Refuses a program whose text nests deeper than the native stack has
	// room for: the generator follows the tree by calling itself, and
	// running off the end of the stack would take the process down.
	// `emitExpression` and `emitStatement` ask, which every cycle of the
	// emission passes through; the node at `position` is the one named.
	//
	// A function of its own, never inlined: the test and the error it
	// makes stay out of the frames of the two callers, which every level
	// of a nested program pays for.
	@inline(never)
	mutating func requireNestingRoom(at position: Int, _ runtime: inout Runtime) throws {
		if runtime.nativeStackIsExhausted() {
			throw SyntaxError(.nestedTooDeep, at: position, in: source)
		}
	}

	// Whether an error of the compilation says that the text nests too
	// deep. Code that takes a failed compilation of a part for "this part
	// has no code of its own" asks, and passes that error on: it is about
	// the whole unit.
	static func isNestedTooDeep(_ error: any Error) -> Bool {
		if let error = error as? SyntaxError {
			return error.kind == .nestedTooDeep
		}
		if let failure = error as? ParseFailure {
			return failure.primary.kind == .nestedTooDeep
		}
		return false
	}

	// A call of `EVAL` by name with one text: the text is compiled where
	// the call stands, as a block of this place, and the code it gave is
	// called by the instruction that calls any code. `context` names
	// another place than this one, `lang` the language, `check` asks for
	// the compilation alone.
	//
	// Returns false, having emitted nothing, for a call this is not: more
	// or fewer texts than one, an argument it does not know, a runtime
	// that has no compiler. Such a call goes the way of every call of a
	// built-in routine.
	@inline(never)
	mutating func emitEval(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let compiler = runtime.findRoutine(Compiler.evalCompileRoutineName) else {
			return false
		}
		var text: Expr?
		var context: Expr?
		var language: Expr?
		var check: Expr?
		for argument in call.arguments.arguments {
			switch argument {
			case .positional(let expression):
				if text != nil {
					return false
				}
				text = expression
			case .named(let named):
				switch named.name {
				case "context":
					context = named.value
				case "lang":
					language = named.value
				case "check":
					check = named.value
				default:
					return false
				}
			case .flattened:
				return false
			}
		}
		guard let text else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(4, at: position)
		try emitExpression(text, into: window, &runtime)
		if let context {
			try emitExpression(context, into: window.advanced(by: 1), &runtime)
		} else {
			try emitContext(into: window.advanced(by: 1), at: position, &runtime)
		}
		if let language {
			try emitExpression(language, into: window.advanced(by: 2), &runtime)
		} else {
			builder.emit(.loadNil, window.advanced(by: 2))
		}
		if let check {
			try emitExpression(check, into: window.advanced(by: 3), &runtime)
		} else {
			builder.emit(.loadNil, window.advanced(by: 3))
		}
		setLine(position)
		builder.emitCallNative(compiler, window, argumentCount: 4)
		// The compiler gives the code of the text, or nothing when only
		// the compilation was asked for.
		let run = builder.newLabel()
		let end = builder.newLabel()
		builder.emitJump(.jumpIfDefined, window, to: run)
		builder.emit(.loadNil, target)
		builder.emitJump(to: end)
		builder.bind(run)
		builder.emitCall(window, argumentCount: 0)
		builder.emit(.move, target, window)
		builder.bind(end)
		release(to: mark)
		return true
	}

	// MARK: An invocant that holds nothing yet

	// Tells whether the invocant of a method call may be a variable that
	// holds nothing yet, with its container at hand: a scalar variable
	// by its name, one declared where it is used (`(my $x).push(1)`),
	// one without a name (`$ .push(1)`), an element, and any of them in
	// parentheses. A method that adds elements turns such a variable
	// into an array first. An array or a hash variable is never empty in
	// that sense.
	static func mayBeEmptyVariable(_ invocant: Expr) -> Bool {
		var written = invocant
		while case .parentheses(let statements) = written.kind, statements.count == 1,
			case .expression(let inner) = statements[0].kind
		{
			written = inner
		}
		switch written.kind {
		case .variable(let variable):
			return variable.sigil == .scalar
		case .declaration(let declaration):
			return declaration.variable.sigil == .scalar
		case .anonymousVariable(let declaration):
			return declaration.sigil == .scalar
		case .pseudoPackage(let term):
			return term.sigil == .scalar
		case .termName, .subscripted, .dimensionSubscript:
			// A name without a sigil may stand for a variable that
			// holds nothing yet (`sub f(\target) { target.push(1) }`).
			return true
		default:
			return false
		}
	}

	// MARK: fail and values nobody reads

	// `fail`: in a routine, the failure is made (with the line it is
	// written at, which the code that makes it cannot find out) and
	// returned from the routine like the value of a `return`. Outside of
	// any routine there is nobody to return it to: it is thrown, as `die`
	// throws.
	//
	// Returns false, having emitted nothing, for a call with arguments
	// passed by name or flattened, and in a runtime without the routine.
	@inline(never)
	mutating func emitFail(_ call: Call, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let maker = runtime.findRoutine(Runtime.failRoutineName), let die = runtime.findRoutine("die") else {
			return false
		}
		var arguments: [Expr] = []
		for argument in call.arguments.arguments {
			guard case .positional(let expression) = argument else {
				return false
			}
			arguments.append(expression)
		}
		let inRoutine = functionKind == .routine || (functionKind != .unit && isNestedInRoutine())
			|| (isEvaluatedText && locateRoutineVariable(CodeGenerator.returnTokenName) != nil)
		let mark = nextRegister
		let window = try allocate(arguments.count + 1, at: position)
		for (index, argument) in arguments.enumerated() {
			try emitExpression(argument, into: window.advanced(by: index), &runtime)
		}
		setLine(position)
		guard inRoutine else {
			if arguments.isEmpty {
				let text = builder.constant(string: "Failed")
				builder.emit(.loadConst, window, text)
			}
			builder.emitCallNative(die, window, argumentCount: max(arguments.count, 1))
			builder.emit(.move, target, window)
			release(to: mark)
			return true
		}
		builder.emitLoadInt(window.advanced(by: arguments.count), Int64(source.line(at: position)))
		builder.emitCallNative(maker, window, argumentCount: arguments.count + 1)
		builder.emit(.move, target, window)
		release(to: mark)
		try emitReturnOfValue(at: position, into: target, &runtime)
		return true
	}

	// The names of the routines whose call, as a statement, never leaves
	// a failure behind: the words that are no calls at all, and the
	// built-in routines that write. See `mayLeaveFailure`: a routine of
	// the program under one of these names is not one of them.
	static let neverFailing: Set<String> = [
		"return", "next", "last", "redo", "die", "fail", "exit", "take", "take-rw", "say", "print", "put", "note", "succeed", "proceed",
		Runtime.produceRoutineName, Runtime.produceRWRoutineName,
	]

	// The names of the routines whose result, left unread, is asked what
	// it thinks of that even when it is defined: the ones that start a
	// process, whose result throws when the process ended badly.
	static let sinkingResults: Set<String> = ["run", "shell"]

	// Tells whether a statement is the call of one of `sinkingResults`:
	// of the built-in routine, not of a routine the program declared or
	// imported under the same name, whose result is whatever it is.
	func resultSpeaksWhenUnread(_ statement: Statement) -> Bool {
		if case .modified(let modified) = statement.kind, modified.loop == nil {
			return resultSpeaksWhenUnread(modified.body)
		}
		guard case .expression(let expression) = statement.kind, case .call(let call) = expression.kind else {
			return false
		}
		let name = call.name.text
		guard CodeGenerator.sinkingResults.contains(name) else {
			return false
		}
		if let scope = innermostProgramScope, environment.declaringScope(of: "&" + name, from: scope) != nil {
			return false
		}
		return true
	}

	// Tells whether the value of a statement nobody reads has to be
	// looked at: whether the statement is a call or an operation, which
	// can give a failure. A declaration, an assignment and a literal
	// cannot leave one unread: what they give is in a variable, or was
	// written by the program.
	//
	// The same statements, and a `gather`, can give a sequence, whose
	// values nobody would ever ask for: unread, it is run for what its
	// producer does.
	func mayLeaveFailure(_ statement: Statement) -> Bool {
		if case .modified(let modified) = statement.kind, modified.loop == nil {
			// The value of a statement with a condition is that of the
			// statement, when it ran.
			return mayLeaveFailure(modified.body)
		}
		guard case .expression(let expression) = statement.kind else {
			return false
		}
		switch expression.kind {
		case .call(let call):
			let name = call.name.text
			guard CodeGenerator.neverFailing.contains(name) else {
				return true
			}
			// The words and the built-in routines are meant, not a routine
			// the program declared or imported under one of their names,
			// whose result is whatever it is.
			return environment.declaringScope(of: "&" + name, from: lexicalScope) != nil
		case .methodCall, .invocation, .indirectMethodCall, .infix, .prefix:
			return true
		case .listInfix(let reference, _):
			// An operator that gives a sequence (`1, { … } ... *`): left
			// unread it is run for what its producer does.
			return CodeGenerator.sequenceInfixes.contains(reference.canonicalSymbol)
		case .statementPrefix(let prefix):
			return prefix.keyword == .gather
		case .binding:
			// A binding to an element gives a failure for an index that
			// points at no element.
			return CodeGenerator.bindsElement(statement)
		case .subscripted(let subscripted):
			// A subscript with adverbs is a call of the routine of the
			// brackets, which answers an index that points at no element,
			// or adverbs that do not go together, with a failure. A plain
			// subscript as a statement does nothing and is not looked at.
			return !subscripted.adverbs.isEmpty
		case .variable(let variable):
			// A dynamic variable nobody declared is a failure; any other
			// variable as a statement does nothing.
			return variable.twigil == .dynamic
		case .pseudoPackage(let term):
			// A name looked up when the code runs that stands for
			// nothing is a failure.
			return CodeGenerator.walksAtRunTime(term)
		default:
			return false
		}
	}

	// The list operators whose result is a sequence made on demand.
	static let sequenceInfixes: Set<String> = ["...", "...^", "^...", "^...^"]

	// Tells whether a statement is a sequence operator among whose
	// operands a block is written that ends a loop (`1, { …; last } ... *`):
	// a sequence that may have no end of its own and still ends, by its
	// code.
	static func sequenceEndsByCode(_ statement: Statement) -> Bool {
		if case .modified(let modified) = statement.kind, modified.loop == nil {
			return sequenceEndsByCode(modified.body)
		}
		guard case .expression(let expression) = statement.kind, case .listInfix(let reference, let operands) = expression.kind,
			sequenceInfixes.contains(reference.canonicalSymbol)
		else {
			return false
		}
		for operand in operands where holdsEndingBlock(operand) {
			return true
		}
		return false
	}

	// Tells whether an operand of a list operator is, or lists, a block
	// with a `last` in it.
	static func holdsEndingBlock(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .block(let block):
			return TreeSurvey.calls("last", in: block.statements)
		case .arrowBlock(let arrow):
			return TreeSurvey.calls("last", in: arrow.body.statements)
		case .listInfix(_, let operands):
			for operand in operands where holdsEndingBlock(operand) {
				return true
			}
			return false
		case .infix(_, let left, let right):
			return holdsEndingBlock(left) || holdsEndingBlock(right)
		default:
			return false
		}
	}

	// Tells whether a statement is a binding to a subscript
	// (`@a[$i] := 9`), with or without a condition behind it. What such a
	// statement leaves unread is what was bound, which is looked at only
	// for a failure: a sequence that was bound is not run, it belongs to
	// the element now.
	static func bindsElement(_ statement: Statement) -> Bool {
		if case .modified(let modified) = statement.kind, modified.loop == nil {
			return bindsElement(modified.body)
		}
		guard case .expression(let expression) = statement.kind, case .binding(let binding) = expression.kind,
			case .subscripted = binding.target.kind
		else {
			return false
		}
		return true
	}

	// Looks at the value of a statement nobody reads: a failure that has
	// not been handled is thrown, and a sequence outside of a container
	// is run to its end. Only an undefined value can be a failure, so
	// every value that is neither passes with one test and no call of a
	// routine. The test is a control instruction: it leaves the code of
	// the machine's loop as it is, at the price of one call out of it.
	//
	// The result of a few routines has something to say about being
	// unread although it is defined; see `sinkingResults`. After a call of
	// one of them the value is always handed over.
	//
	// An object whose class has a method `sink` written in the program
	// does not pass the test either, and the routine says so: the method
	// is then called by an instruction of this code, in a frame of the
	// machine, so that it can do what any code can (a `take`, for one).
	// The call has registers of its own above everything in use, and the
	// value stays where it is.
	mutating func emitSink(_ value: Register, of statement: Statement, _ runtime: inout Runtime) throws {
		let position = statement.range.lowerBound
		if resultSpeaksWhenUnread(statement), let sink = runtime.findRoutine(Runtime.sinkResultRoutineName) {
			setLine(position)
			builder.emitCallNative(sink, value, argumentCount: 1)
			return
		}
		if CodeGenerator.bindsElement(statement) {
			// Only a failure has something to say here, and only an
			// undefined value can be one.
			let defined = builder.newLabel()
			builder.emitJump(.jumpIfDefined, value, to: defined)
			setLine(position)
			let mark = nextRegister
			let window = try allocate(at: position)
			builder.emit(.move, window, value)
			builder.emitCallNative(runtime.intrinsics.undefinedOperand, window, argumentCount: 1)
			release(to: mark)
			builder.bind(defined)
			return
		}
		guard let sink = runtime.findRoutine(Runtime.sinkRoutineName) else {
			return
		}
		if CodeGenerator.sequenceEndsByCode(statement), let marker = runtime.findRoutine(Runtime.lazyLikeRoutineName) {
			// A sequence without an end is not run when nobody reads it,
			// unless the code that makes its values is what the statement
			// was written for and can end it: the sequence is told so.
			setLine(position)
			let mark = nextRegister
			let window = try allocate(3, at: position)
			builder.emit(.move, window, value)
			builder.emit(.move, window.advanced(by: 1), value)
			builder.emitLoadBool(window.advanced(by: 2), true)
			builder.emitCallNative(marker, window, argumentCount: 3)
			release(to: mark)
		}
		let read = builder.newLabel()
		builder.emitJumpIfSunk(value, to: read)
		setLine(position)
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, value)
		builder.emitCallNative(sink, window, argumentCount: 1)
		builder.emitJump(.jumpIfFalse, window, to: read)
		builder.emit(.move, window, value)
		let name = builder.constant(symbol: runtime.symbols.intern("sink"))
		builder.emitCallMethod(name, window, argumentCount: 1)
		release(to: mark)
		builder.bind(read)
	}

	// MARK: gather

	// `gather`: what it governs becomes code of its own, the producer of
	// a sequence, and the value of the construct is that sequence. None of
	// the code runs here: it runs when a value is asked for, on a task of
	// its own, and a `take` in it, or in anything it calls, hands a value
	// over and suspends it.
	//
	// A block is a block used as a value; a statement is a function made
	// of that statement, whose names all belong to the code around it.
	//
	// The sequence has the values handed over and nothing else: what the
	// code gives at its end is a value nobody reads. A sequence left
	// there is run for what its producer does, so a `take` in the block
	// of a `map` or in the body of a `lazy for` that ends the code still
	// hands its values over; a failure left there is thrown.
	@inline(never)
	mutating func emitGather(_ prefix: StatementPrefix, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let maker = runtime.findRoutine(Runtime.gatherRoutineName) else {
			throw notYetImplemented("gather", at: position)
		}
		let function: CompiledFunction
		switch prefix.body {
		case .block(let block):
			function = try compileFunction(
				kind: .block, name: "", body: block, signature: nil, closureType: .block, bodyIsUnread: true, &runtime)
		case .statement(let statement):
			function = try compileDetachedStatement(statement, name: "", valueIsUnread: true, at: position, &runtime)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		emitClosure(function, into: window)
		builder.emitCallNative(maker, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `lazy for …`, `lazy while …`, `lazy loop …`: the loop does not run
	// where it stands. It becomes the producer of a sequence that says it
	// is lazy, and each turn runs when its value is asked for. False,
	// with nothing emitted, for anything else.
	//
	// The prefix is written in the tree as the method `lazy` called on a
	// `do` construct, with the name standing in front of its invocant;
	// that is what tells it from a method call the program wrote.
	// The name the producer of `lazy for` finds the source of its loop
	// under. No variable of a program has a space in its name.
	static let lazySourceName = " lazy source"

	@inline(never)
	mutating func emitLazyLoop(_ call: MethodCall, at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard call.name == "lazy", call.arguments.arguments.isEmpty,
			call.nameRange.lowerBound <= call.invocant.range.lowerBound,
			case .statementPrefix(let prefix) = call.invocant.kind, prefix.keyword == .do,
			case .statement(let statement) = prefix.body
		else {
			return false
		}
		switch statement.kind {
		case .forLoop, .whileLoop, .loop:
			break
		default:
			return false
		}
		guard let maker = runtime.findRoutine(Runtime.lazyGatherRoutineName), runtime.findRoutine("take-rw") != nil,
			runtime.findRoutine(Runtime.loopCollectRoutineName) != nil
		else {
			return false
		}
		let mark = nextRegister
		var detached = statement
		var holdsSource = false
		if case .forLoop(var loop) = statement.kind {
			// What a `for` loop goes through is computed here and now;
			// only its turns wait. The producer reads it under a name no
			// program can write, which it captures like a variable.
			let holder = try allocate(at: position)
			try emitExpression(loop.source, into: holder, &runtime)
			let alias = Variable(sigil: .scalar, name: CodeGenerator.lazySourceName, range: loop.source.range)
			// The name is looked for as the variable is written, sigil
			// included.
			pushName(alias.text, holder)
			holdsSource = true
			loop.source = Expr(kind: .variable(alias), range: loop.source.range)
			detached.kind = .forLoop(loop)
		}
		let function = try compileDetachedStatement(detached, name: "", takingTurns: true, at: position, &runtime)
		if holdsSource {
			popTopic()
		}
		let window = try allocate(at: position)
		setLine(position)
		emitClosure(function, into: window)
		builder.emitCallNative(maker, window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}

	// MARK: CALLER::

	// `CALLER::`: the context the calling place handed over, `Nil` when
	// it handed none.
	@inline(never)
	mutating func emitCallerContext(at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		guard let native = runtime.findRoutine(Compiler.callerContextRoutineName) else {
			builder.emit(.loadNil, target)
			return
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 0)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// Tells whether a routine needs the context of the place that calls
	// it: `CALLER::` as a value stands in it. The parser says whether a
	// name in the routine steps to the caller at all; most such names
	// (`$CALLER::x`) are looked up in the frame of the caller, and a call
	// of a routine with only those makes no context.
	mutating func readsCallerContext(_ declaration: RoutineDeclaration) -> Bool {
		guard declaration.usesCallerContext else {
			return false
		}
		let place = declaration.body.range.lowerBound
		if let known = callerContextReaders[place] {
			return known
		}
		let reads = TreeSurvey.readsCallerContext(signature: declaration.signature, body: declaration.body.statements)
		callerContextReaders[place] = reads
		return reads
	}

	// Tells whether the routine a name means at this place asks about its
	// caller: a routine of the program by its declarations, one a `use`
	// brought in by the marks of its code.
	mutating func calleeWantsContext(_ name: String, _ location: Location, _ runtime: borrowing Runtime) -> Bool {
		if let declaring = environment.declaringScope(of: "&" + name, from: lexicalScope) {
			if let declarations = routineDeclarations[declaring]?[name] {
				for declaration in declarations where readsCallerContext(declaration) {
					return true
				}
				return false
			}
			if let imported = environment.importedRoutines(in: declaring).first(where: { $0.name == name }) {
				return runtime.marks(ofCallable: imported.routine).contains(.usesCallerContext)
			}
		}
		if case .constant(let value) = location {
			return runtime.marks(ofCallable: value).contains(.usesCallerContext)
		}
		return false
	}

	// A call, by name, of a routine that asks about its caller. The
	// context of this place lies in a register of this frame while the
	// call runs, declared under `callerContextName` for exactly the
	// instructions of the call.
	//
	// When the first argument is code written in place, the routine has
	// its code and no text to compile: the register then holds `Nil`,
	// which still tells the routine that this call, and not one further
	// out, is its caller.
	@inline(never)
	mutating func emitCallHandingContext(
		_ routine: Location,
		_ arguments: ArgumentList,
		at position: Int,
		into target: Register,
		_ runtime: inout Runtime
	) throws {
		let mark = nextRegister
		let context = try allocate(at: position)
		var firstIsCode = false
		for argument in arguments.arguments {
			if case .positional(let expression) = argument {
				switch expression.kind {
				case .block, .arrowBlock, .routine:
					firstIsCode = true
				default:
					break
				}
				break
			}
		}
		if firstIsCode {
			builder.emit(.loadNil, context)
		} else {
			try emitContext(into: context, at: position, &runtime)
		}
		let start = builder.newLabel()
		builder.bind(start)
		try emitCall(.located(routine), arguments, at: position, into: target, &runtime)
		let end = builder.newLabel()
		builder.bind(end)
		builder.addDynamicVariable(runtime.symbols.intern(CodeGenerator.callerContextName), in: context, from: start, to: end)
		release(to: mark)
	}
}
