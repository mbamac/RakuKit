// The code generator: operators whose routine the program declares.
//
// The parser marks a use of an operator when a routine for it has been
// declared by then in a scope around the use. A routine holds for the
// whole scope it is declared in, though, like every routine: a use that
// stands in front of the declaration means it too. The parser cannot know
// that when it reads the use; the generator, which works on the finished
// scopes, puts the mark on such a use before it compiles it. A unit that
// declares and imports no operator is never asked.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// MARK: Traits of the program

	// The traits the parser keeps as data whose effect nothing gives yet:
	// a routine with one is refused, where one that lost the trait
	// without a word would behave differently. The other traits kept that
	// way only add a method that tells of the trait.
	static let refusedBuiltinTraits: Set<String> = ["hidden-from-USAGE"]

	// Refuses a declaration that carries traits a routine of the program
	// (`trait_mod:<is>`) is to be called for: nothing calls it yet, and a
	// trait must not be dropped without a word. `what` names the kind of
	// declaration in the message.
	func refuseCustomTraits(_ traits: [CustomTrait], on what: String) throws {
		if let first = traits.first {
			throw notYetImplemented("The trait '\(first.name.text)' of the program on \(what)", at: first.range.lowerBound)
		}
	}

	// The same for the traits of the language the parser hands over as
	// data.
	func refuseBuiltinTraits(_ traits: [CustomTrait], on what: String) throws {
		for trait in traits where CodeGenerator.refusedBuiltinTraits.contains(trait.name.text) {
			throw notYetImplemented("The trait '\(trait.name.text)' on \(what)", at: trait.range.lowerBound)
		}
	}

	// MARK: Native parameters

	// An assignment to a parameter of a native type that is neither a
	// copy nor the variable of the caller can never work, from the body
	// of the routine or from a closure in it: it is refused while the
	// program is compiled.
	@inline(never)
	func checkNativeParameterAssignment(to target: Expr) throws {
		guard case .variable(let variable) = target.kind, variable.sigil == .scalar, variable.twigil == nil else {
			return
		}
		let name = variable.text
		let scope = lexicalScope
		guard environment.role(of: name, from: scope) == .parameter,
			let declaring = environment.declaringScope(of: name, from: scope),
			readonlyNativeParameters[declaring]?.contains(name) ?? false
		else {
			return
		}
		throw SyntaxError(
			.custom(
				typeName: "X::Assignment::RO::Comp",
				fields: [SyntaxError.Field("variable", .string(name))],
				message: "Cannot assign to readonly variable \(name)"
			),
			at: target.range.lowerBound,
			in: source
		)
	}

	// MARK: Operators declared further down

	// Marks a reference when a scope around the place being generated
	// declares or imports a routine for the operator and the parser has
	// not marked it. Returns true when the mark was put on.
	//
	// The units of the library are left as the parser read them: their
	// operators are compiled the same way wherever a routine for one of
	// them is written.
	func markIfDeclaredLater(_ reference: inout OperatorReference) -> Bool {
		guard !reference.isDeclaredInProgram, !extendsCoreTypes else {
			return false
		}
		// Another spelling of an operator of the language (`×` for `*`)
		// goes by the name of the usual one, and a routine the program
		// declares under that name stands behind the spelling it is
		// declared with only: the other one stays the operator of the
		// language.
		guard reference.symbol == reference.canonicalSymbol else {
			return false
		}
		for name in OperatorLowering.routineNames(for: reference)
		where environment.role(of: "&" + name, from: lexicalScope) == .routine {
			reference.isDeclaredInProgram = true
			return true
		}
		return false
	}

	// The expression with the mark on every operator of its outermost
	// node that a routine declared further down stands behind; nil when
	// there is none, which is nearly always.
	@inline(never)
	func markingLaterRoutines(_ expression: Expr) -> Expr? {
		switch expression.kind {
		case .prefix(var reference, let operand):
			guard markIfDeclaredLater(&reference) else {
				return nil
			}
			return Expr(kind: .prefix(reference, operand), range: expression.range)
		case .postfix(var reference, let operand):
			guard markIfDeclaredLater(&reference) else {
				return nil
			}
			return Expr(kind: .postfix(reference, operand), range: expression.range)
		case .infix(var reference, let left, let right):
			guard markIfDeclaredLater(&reference) else {
				return nil
			}
			return Expr(kind: .infix(reference, left, right), range: expression.range)
		case .listInfix(var reference, let operands):
			guard markIfDeclaredLater(&reference) else {
				return nil
			}
			return Expr(kind: .listInfix(reference, operands), range: expression.range)
		case .chain(var chain):
			var changed = false
			var index = 0
			while index < chain.operators.count {
				var reference = chain.operators[index]
				if markIfDeclaredLater(&reference) {
					chain.operators[index] = reference
					changed = true
				}
				index += 1
			}
			return changed ? Expr(kind: .chain(chain), range: expression.range) : nil
		case .compoundAssignment(var compound):
			guard markIfDeclaredLater(&compound.baseOperator) else {
				return nil
			}
			return Expr(kind: .compoundAssignment(compound), range: expression.range)
		default:
			return nil
		}
	}
}
