// The code generator: a variable or a routine named by a text, as in
// `&::("infix:<times>")` and `$::("x")`.
//
// Such a term is a name walked through packages, looked up when the code
// runs. Where the text is written out and a scope around the place
// declares the name, the term is the variable itself, read or assigned to
// like one written with its name.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The variable such a term names: a sigil and one part, which is a
	// text written out (`&::("infix:<times>")`, `$::("x")`), when a scope
	// around the place declares a variable under the sigil and the text.
	// Nil for every other walked name, and for a name no scope around the
	// place declares, which is looked up when the program runs.
	//
	// In code that runs while the program is read the variable gets its
	// storage here: the survey that makes the storage of the names such
	// code uses reads names, and this one is a text.
	@inline(never)
	mutating func variableNamedByText(_ term: PseudoPackageTerm, _ runtime: inout Runtime) -> Variable? {
		guard let sigil = term.sigil, term.twigil == nil, term.key == nil, term.steps.count == 1,
			case .computed(let written) = term.steps[0], case .string(var name) = written.kind,
			term.adverbs.allSatisfy({ $0.key == CodeGenerator.storeMark })
		else {
			return nil
		}
		if name.hasPrefix(sigil.rawValue) {
			name.removeFirst()
		}
		guard let first = name.unicodeScalars.first, first == "_" || first.properties.isAlphabetic, !name.contains("::") else {
			return nil
		}
		let full = sigil.rawValue + name
		var scope: ScopeID? = lexicalScope
		while let current = scope {
			if environment.declarations(in: current).contains(where: { $0.name == full }) {
				if let compileTimeScope {
					environment.prepareCompileTimeStorage(of: full, from: compileTimeScope, &runtime)
				}
				return Variable(sigil: sigil, name: name, range: term.range)
			}
			scope = environment.parent(of: current)
		}
		return nil
	}

	// The name of the variable written with `&` an assignment stores
	// into, when its target is such a variable or the declaration of one
	// without a type; nil for any other target.
	static func codeVariableName(_ target: Expr) -> String? {
		switch target.kind {
		case .variable(let variable):
			return variable.sigil == .code && variable.twigil == nil ? variable.text : nil
		case .declaration(let declaration):
			return declaration.variable.sigil == .code && declaration.type == nil ? declaration.variable.text : nil
		default:
			return nil
		}
	}

	// Tells whether an expression that was just compiled gives a code
	// object whatever the program does: a block, a block with a signature,
	// a routine without a name, an expression with a star, the name of a
	// routine the program has no storage for (an operator or a routine of
	// the library, loaded as a constant), or two of these composed by the
	// built-in operator.
	//
	// A name the program declares is left out, a routine included: a
	// binding can put anything behind it. So is a routine written with a
	// name, which is read from the storage of that name.
	@inline(never)
	mutating func isWrittenAsCode(_ expression: Expr) -> Bool {
		switch expression.kind {
		case .block, .arrowBlock:
			return true
		case .routine(let declaration):
			return declaration.name == nil && declaration.multiplicity == .single
		case .whateverCode(let code):
			return code.parameterCount > 0
		case .variable(let variable):
			// Without storage the load is that of a constant routine;
			// any other name of the kind has failed to compile already.
			return variable.sigil == .code && variable.twigil == nil && !variable.isQualified && locate(variable.text) == nil
		case .infix(let reference, let left, let right):
			// A program with operators of its own may have one for the
			// composition that the reference is not marked with yet.
			return reference.category == .infix && reference.canonicalSymbol == "o" && !reference.isDeclaredInProgram
				&& !environment.declaresOperators && isWrittenAsCode(left) && isWrittenAsCode(right)
		default:
			return false
		}
	}

	// The check of a value on its way into a variable written with `&`,
	// which takes what can be called. The units of the core library store
	// code only, and so does an assignment whose right side `written` is
	// code as it stands: neither is checked when the program runs.
	@inline(never)
	mutating func emitCallableCheck(
		_ value: Register, named name: String, at position: Int, _ runtime: inout Runtime, storing written: Expr? = nil
	) throws {
		guard !extendsCoreTypes, let check = runtime.findRoutine(Runtime.callableCheckRoutineName) else {
			return
		}
		if let written, isWrittenAsCode(written) {
			return
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		builder.emit(.move, window, value)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: name))
		builder.emitCallNative(check, window, argumentCount: 2)
		release(to: mark)
	}
}
