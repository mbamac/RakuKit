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
}
