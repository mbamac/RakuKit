// What the code generator emits for an operator: plain data, keyed by the
// canonical symbol the parser reports.

import RakuKitCore
import RakuKitSyntax

/// The operators the code generator does not compile as a plain routine
/// call.
///
/// **An operator needs no row here to work.** An operator without a row is
/// compiled as a call of its routine: the generator looks up
/// `infix:<sym>`, `prefix:<sym>` or `postfix:<sym>` among the registered
/// routines (see ``routineNames(for:)``) and emits a native call with the
/// operands as arguments. Registering the routine is all it takes; an
/// operator whose routine is not registered is reported as not yet
/// implemented.
///
/// **A row is added** when an operator has an instruction of its own, or
/// when it does not evaluate all its operands. Adding one is one line in the
/// table of its category:
///
/// ```swift
/// "%": .instruction(.mod),                                                      // in `infix`
/// "<": Comparison(value: .numLt, jumpIf: .jumpIfLt, jumpUnless: .jumpIfNotLt),  // in `comparisons`
/// ```
///
/// The key is ``OperatorReference/canonicalSymbol``, so alternative
/// spellings of one operator share a row.
///
/// **Assignment operators (`+=`, `x=`) need no rows of their own.** `a op= b`
/// is compiled from what is known about `op`: its row in ``infix`` if it
/// has one, else its routine. Two things beyond that:
///
/// - What the operator starts from when the target is undefined is not in
///   this table. It is the `identity` given where the operator's routine is
///   registered (`registerRoutine("infix:<+|>", …, identity: .int(0))`); an
///   operator registered without one fails on an undefined target.
/// - An operator that does not simply take two values and give one cannot
///   be compiled as "apply, then store". Such operators are listed in
///   ``withoutAssignmentForm`` and are reported as not yet implemented,
///   unless they have a short-circuit row in ``infix``.
public enum OperatorLowering {
	/// How an infix operator is compiled.
	public enum Infix: Sendable, Equatable {
		/// `r[a] = r[b] op r[c]` on the values of both operands.
		case instruction(Opcode)
		/// Short circuit: the left operand if it is false, else the right.
		case and
		/// Short circuit: the left operand if it is true, else the right.
		case or
		/// Short circuit: the left operand if it is defined, else the right.
		case definedOr
	}

	/// How a comparison operator is compiled: one instruction where a `Bool`
	/// is needed, and a fused jump for each outcome where the comparison
	/// decides a branch.
	public struct Comparison: Sendable, Equatable {
		/// `r[a] = r[b] op r[c]`.
		public let value: Opcode
		/// Jumps when the comparison holds.
		public let jumpIf: Opcode
		/// Jumps when the comparison does not hold.
		public let jumpUnless: Opcode

		/// Creates a row.
		public init(value: Opcode, jumpIf: Opcode, jumpUnless: Opcode) {
			self.value = value
			self.jumpIf = jumpIf
			self.jumpUnless = jumpUnless
		}
	}

	/// How a prefix or postfix operator is compiled.
	public enum Unary: Sendable, Equatable {
		/// `r[a] = op r[b]` on the value of the operand.
		case instruction(Opcode)
		/// `r[a] = op r[b]` on the operand's container, which the
		/// instruction changes.
		case containerInstruction(Opcode)
	}

	/// How a list-associative operator is compiled.
	public enum ListInfix: Sendable, Equatable {
		/// Exclusive or: the only true operand, the last operand when all
		/// are false, `Nil` as soon as a second one is true.
		case exclusiveOr
	}

	/// Infix operators with a row.
	public static let infix: [String: Infix] = [
		"+": .instruction(.add),
		"-": .instruction(.sub),
		"*": .instruction(.mul),
		"%": .instruction(.mod),
		"~": .instruction(.concat),
		"&&": .and,
		"and": .and,
		"||": .or,
		"or": .or,
		"//": .definedOr,
	]

	/// Chaining comparison operators with a row.
	public static let comparisons: [String: Comparison] = [
		"==": Comparison(value: .numEq, jumpIf: .jumpIfEq, jumpUnless: .jumpIfNe),
		"!=": Comparison(value: .numNe, jumpIf: .jumpIfNe, jumpUnless: .jumpIfEq),
		"<": Comparison(value: .numLt, jumpIf: .jumpIfLt, jumpUnless: .jumpIfNotLt),
		"<=": Comparison(value: .numLe, jumpIf: .jumpIfLe, jumpUnless: .jumpIfNotLe),
		">": Comparison(value: .numGt, jumpIf: .jumpIfGt, jumpUnless: .jumpIfNotGt),
		">=": Comparison(value: .numGe, jumpIf: .jumpIfGe, jumpUnless: .jumpIfNotGe),
	]

	/// Prefix operators with a row.
	public static let prefix: [String: Unary] = [
		"-": .instruction(.neg),
		"!": .instruction(.not),
		"not": .instruction(.not),
		"?": .instruction(.toBool),
		"so": .instruction(.toBool),
		"++": .containerInstruction(.preInc),
		"--": .containerInstruction(.preDec),
	]

	/// Postfix operators with a row.
	public static let postfix: [String: Unary] = [
		"++": .containerInstruction(.postInc),
		"--": .containerInstruction(.postDec),
	]

	/// List-associative operators with a row.
	public static let listInfix: [String: ListInfix] = [
		"^^": .exclusiveOr,
		"xor": .exclusiveOr,
	]

	/// Infix operators whose assignment form (`op=`) is not compiled, even
	/// when the operator has a routine: operators that do not evaluate both
	/// operands as plain values (they skip one, build a structure from
	/// them, or keep state between evaluations), so that "apply the
	/// operator, store the result" is not what their assignment form means.
	///
	/// The short-circuit operators with a row in ``infix`` (`&&`, `||`,
	/// `//`) are not listed: their assignment form is compiled from that
	/// row. Neither are `^^`, `xor`, `andthen`, `notandthen`, `orelse` and
	/// the comma, whose assignment forms the generator compiles each in
	/// its own way.
	public static let withoutAssignmentForm: Set<String> = [
		// Build a list or a pair out of the operands. `xx` is not among
		// them: its assignment form repeats the value the target holds.
		"=>", "...", "...^", "^...", "^...^", "…", "…^", "^…", "^…^",
		// Keep state between evaluations.
		"ff", "^ff", "ff^", "^ff^", "fff", "^fff", "fff^", "^fff^",
		// Feed operators.
		"==>", "<==", "==>>", "<<==",
		// Atomic assignment operators.
		"⚛=", "⚛+=", "⚛-=", "⚛−=",
	]

	/// The flip-flop operators. Each is compiled where it stands, with a
	/// state of its own that lives like a `state` variable; none has a
	/// routine.
	public static let flipFlops: Set<String> = ["ff", "^ff", "ff^", "^ff^", "fff", "^fff", "fff^", "^fff^"]

	/// The names under which the routine of an operator may be registered,
	/// in the order they are tried.
	///
	/// The first is the name the parser derives, which quotes a symbol that
	/// contains an angle bracket with `«»`, and is the name routines are
	/// meant to be registered under. The second always uses angle brackets;
	/// it is tried so that a routine registered that way is not reported as
	/// missing.
	public static func routineNames(for reference: OperatorReference) -> [String] {
		let derived = reference.routineName
		let plain = "\(reference.category.rawValue):<\(reference.canonicalSymbol)>"
		return derived == plain ? [derived] : [derived, plain]
	}
}
