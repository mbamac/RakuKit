// A regex literal in the code generator.
//
// The regex compiler makes the code of a regex on its own; what the regex
// needs of the program around it (blocks of code, variables, regexes it
// calls by name) reaches it as captures of the closure. The generator
// evaluates each of these where the regex is written, into registers that
// live until the closure is made, and tells the regex compiler which.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// Compiles a regex literal: the closure of its code, of type `Regex`.
	//
	// Kept out of `emitExpression`, which the walk passes through at every
	// level: what this needs would lie in its frame.
	@inline(never)
	mutating func emitRegexLiteral(_ literal: RegexLiteral, at position: Int, into target: Register, _ runtime: inout Runtime) throws {
		let thunks = RegexCompiler.thunks(of: literal)
		let mark = nextRegister
		var registers: [Register] = []
		for thunk in thunks {
			// As it is: a variable gives its container, so the regex reads
			// the value the variable has when the match runs.
			let register = try allocate(at: position)
			try emitExpression(thunk.expression, into: register, &runtime)
			registers.append(register)
		}
		let code = try RegexCompiler.compile(literal, source: source, captures: registers, in: &runtime)
		runtime.heap.protect(.object(code))
		let pooled = builder.constant(rooted: .object(code))
		setLine(position)
		builder.emit(.closure, target, pooled)
		release(to: mark)
	}

	// Gives a class, or the class a role is being composed into, the
	// regexes its body declares as methods, in source order: the closure
	// of each is made here, at the entry of the scope around the class,
	// like those of its other methods. Returns the names that are taken.
	//
	// - Parameter type: The class; nil in the body of a role, where the
	//   class is known only when the role is composed.
	@inline(never)
	mutating func emitRegexMethods(_ statements: [Statement], _ type: TypeID?, _ runtime: inout Runtime) throws -> Set<String> {
		var names: Set<String> = []
		for declaration in TreeSurvey.regexMethods(in: statements) {
			let position = declaration.nameRange.lowerBound
			names.insert(declaration.name)
			if let method = declaration.method {
				// A regex with parameters, or one that needs values of
				// the program: the class gets a method that makes the
				// regex for every call, see `emitRegexMethodBody`.
				let function = try compileMethod(method, &runtime)
				setLine(position)
				try emitClassCall(runtime.classIntrinsics.addMethod, type, name: declaration.name, function: function, at: position)
				continue
			}
			let mark = nextRegister
			var registers: [Register] = []
			if let literal = declaration.regex {
				for thunk in RegexCompiler.thunks(of: literal) {
					let register = try allocate(at: position)
					try emitExpression(thunk.expression, into: register, &runtime)
					registers.append(register)
				}
			}
			let code = try RegexCompiler.compileMethod(declaration, source: source, captures: registers, in: &runtime)
			runtime.heap.protect(.object(code))
			let pooled = builder.constant(rooted: .object(code))
			setLine(position)
			// The class, the name and the closure, as the native that
			// adds a method takes them.
			let window = try allocate(3, at: position)
			try emitClassObject(type, into: window, at: position)
			let text = builder.constant(string: declaration.name)
			builder.emit(.loadConst, window.advanced(by: 1), text)
			builder.emit(.closure, window.advanced(by: 2), pooled)
			builder.emitCallNative(runtime.classIntrinsics.addMethod, window, argumentCount: 3)
			release(to: mark)
		}
		return names
	}

	// The one statement of the method made for a regex that has
	// parameters or needs values of the program: makes the closure of the
	// regex over the variables of this call (the parameters, `self`, the
	// `$/` of the method, which the code inside the pattern sees as the
	// match so far) and calls it on the object the method was called on.
	// The result, a match or `Nil`, is the value of the statement and so
	// of the method.
	@inline(never)
	mutating func emitRegexMethodBody(
		_ declaration: RegexMethodDeclaration, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		guard let literal = declaration.regex else {
			throw internalError("A proto regex has no pattern to match", at: position)
		}
		let mark = nextRegister
		var registers: [Register] = []
		for thunk in RegexCompiler.thunks(of: literal) {
			let register = try allocate(at: position)
			try emitExpression(thunk.expression, into: register, &runtime)
			registers.append(register)
		}
		let code = try RegexCompiler.compileMethod(declaration, source: source, captures: registers, in: &runtime)
		runtime.heap.protect(.object(code))
		let pooled = builder.constant(rooted: .object(code))
		setLine(position)
		let window = try allocate(2, at: position)
		builder.emit(.closure, window, pooled)
		try emitSelf(at: position, into: window.advanced(by: 1))
		builder.emitCall(window, argumentCount: 1)
		builder.emit(.move, target, window)
		release(to: mark)
	}
}
