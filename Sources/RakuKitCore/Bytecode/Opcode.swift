// The instruction set of the register machine.
//
// An instruction is one 64-bit word:
//
//   bits  0 ...  7   opcode
//   bits  8 ... 15   unused, zero
//   bits 16 ... 31   operand a
//   bits 32 ... 47   operand b
//   bits 48 ... 63   operand c
//
// Operands b and c together form one 32-bit operand (a constant index, an
// immediate integer, a jump offset) for the instructions that need it.
// Registers are numbered within the frame. Jump offsets are counted in
// instructions from the instruction after the jump.

/// How an instruction uses its operands. The assembler checks every emitted
/// instruction against the shape of its opcode, and the disassembler prints
/// by it.
public enum OperandShape: Sendable, Equatable {
	/// One register: `a`.
	case register
	/// Two registers: `a`, `b`.
	case registerPair
	/// Three registers: `a`, `b`, `c`.
	case registerTriple
	/// Two registers and a signed 16-bit immediate: `a`, `b`, `c`.
	case registerPairImmediate
	/// A register and a signed 32-bit immediate: `a`, `bc`.
	case registerImmediate
	/// A register and a truth value: `a`, `b`.
	case registerFlag
	/// A register and a constant index: `a`, `bc`.
	case registerConstant
	/// A signed 32-bit jump offset: `bc`.
	case jump
	/// A register and a signed 32-bit jump offset: `a`, `bc`.
	case registerJump
	/// Two registers and a signed 16-bit jump offset: `a`, `b`, `c`.
	case registerPairJump
	/// A call: first register `a`, argument count `b`.
	case call
	/// A native call: first register `a`, argument count `b`, native `c`.
	case nativeCall
	/// A method call: first register `a`, argument count `b`, constant `c`.
	case methodCall
}

/// The operations of the virtual machine.
///
/// The raw values are consecutive from 0 in declaration order; the loop
/// relies on that to turn the opcode byte into a case without a lookup.
///
/// "Truth" below is the Raku truth of a value (`.Bool`). Arithmetic and
/// comparison instructions have inline paths for two small `Int`s and for
/// two `Num`s; everything else, overflow included, goes to the routine of
/// the operator, so an instruction and a call of that routine always agree.
public enum Opcode: UInt8, CaseIterable, Sendable {
	// MARK: Values

	/// `r[a] = r[b]`
	case move
	/// `r[a] = Int(bc)`
	case loadInt
	/// `r[a] = constant[bc]`
	case loadConst
	/// `r[a] = True` when `b` is 1, `False` when it is 0
	case loadBool
	/// `r[a] = Nil`
	case loadNil
	/// `r[a] =` the code object of the running frame
	case loadCurrentCode

	// MARK: Containers

	/// `r[a] =` the content of container `r[b]`, or `r[b]` itself when it is
	/// not a container reference
	case decont
	/// `r[a] =` a new `Scalar` with the descriptor `constant[bc]`
	case newScalar
	/// assigns `r[b]` to the container `r[a]`
	case assign

	// MARK: Arithmetic

	/// `r[a] = r[b] + r[c]`
	case add
	/// `r[a] = r[b] - r[c]`
	case sub
	/// `r[a] = r[b] * r[c]`
	case mul
	/// `r[a] = r[b] % r[c]`; the result has the sign of the divisor
	case mod
	/// `r[a] = r[b] + c`, `c` a signed immediate
	case addImm
	/// `r[a] = r[b] * c`, `c` a signed immediate
	case mulImm
	/// `r[a] = r[b] % c`, `c` a signed immediate
	case modImm
	/// `r[a] = -r[b]`
	case neg
	/// `r[a] = r[b] ~ r[c]`: string concatenation
	case concat

	// MARK: Increment and decrement of a container

	/// `++`: adds one to the container `r[b]`; `r[a] =` the new value
	case preInc
	/// `--`: subtracts one from the container `r[b]`; `r[a] =` the new value
	case preDec
	/// `++`: adds one to the container `r[b]`; `r[a] =` the old value
	case postInc
	/// `--`: subtracts one from the container `r[b]`; `r[a] =` the old value
	case postDec

	// MARK: Comparisons that produce a Bool

	/// `r[a] = r[b] == r[c]`
	case numEq
	/// `r[a] = r[b] != r[c]`
	case numNe
	/// `r[a] = r[b] < r[c]`
	case numLt
	/// `r[a] = r[b] <= r[c]`
	case numLe
	/// `r[a] = r[b] > r[c]`
	case numGt
	/// `r[a] = r[b] >= r[c]`
	case numGe

	// MARK: Truth

	/// `r[a] =` the truth of `r[b]` as a `Bool`
	case toBool
	/// `r[a] =` the negated truth of `r[b]` as a `Bool`
	case not

	// MARK: Jumps

	/// jumps by `bc`
	case jump
	/// jumps by `bc` when `r[a]` is true; `r[a]` is left as it is
	case jumpIfTrue
	/// jumps by `bc` when `r[a]` is false; `r[a]` is left as it is
	case jumpIfFalse
	/// jumps by `bc` when `r[a]` is defined: anything but a type object; a
	/// container is asked about its content. `r[a]` is left as it is
	case jumpIfDefined

	// MARK: Comparisons fused with a jump

	// The negated forms exist because "not less" is not "greater or equal"
	// once a NaN is involved, and a condition has to be able to jump on
	// either outcome. `==` and `!=` are exact negations of each other.

	/// jumps by `c` when `r[a] == r[b]`
	case jumpIfEq
	/// jumps by `c` when `r[a] != r[b]`
	case jumpIfNe
	/// jumps by `c` when `r[a] < r[b]`
	case jumpIfLt
	/// jumps by `c` unless `r[a] < r[b]`
	case jumpIfNotLt
	/// jumps by `c` when `r[a] <= r[b]`
	case jumpIfLe
	/// jumps by `c` unless `r[a] <= r[b]`
	case jumpIfNotLe
	/// jumps by `c` when `r[a] > r[b]`
	case jumpIfGt
	/// jumps by `c` unless `r[a] > r[b]`
	case jumpIfNotGt
	/// jumps by `c` when `r[a] >= r[b]`
	case jumpIfGe
	/// jumps by `c` unless `r[a] >= r[b]`
	case jumpIfNotGe

	// MARK: Calls

	/// calls the code object `r[a]` with the `b` arguments `r[a+1]...`;
	/// `r[a] =` the result. Registers above the arguments do not survive.
	case call
	/// calls native function `c` with the `b` arguments `r[a]...`;
	/// `r[a] =` the result
	case callNative
	/// calls the method named by `constant[c]` on `r[a]` with `b` arguments
	/// `r[a]...`, the invocant included; `r[a] =` the result. Registers
	/// above the arguments do not survive.
	case callMethod
	/// returns `r[a]` to the caller
	case ret
}

extension Opcode {
	/// How the instruction uses its operands.
	public var shape: OperandShape {
		switch self {
		case .loadNil, .loadCurrentCode, .ret:
			return .register
		case .move, .decont, .assign, .neg, .preInc, .preDec, .postInc, .postDec, .toBool, .not:
			return .registerPair
		case .add, .sub, .mul, .mod, .concat, .numEq, .numNe, .numLt, .numLe, .numGt, .numGe:
			return .registerTriple
		case .addImm, .mulImm, .modImm:
			return .registerPairImmediate
		case .loadInt:
			return .registerImmediate
		case .loadBool:
			return .registerFlag
		case .loadConst, .newScalar:
			return .registerConstant
		case .jump:
			return .jump
		case .jumpIfTrue, .jumpIfFalse, .jumpIfDefined:
			return .registerJump
		case .jumpIfEq, .jumpIfNe, .jumpIfLt, .jumpIfNotLt, .jumpIfLe, .jumpIfNotLe, .jumpIfGt, .jumpIfNotGt, .jumpIfGe, .jumpIfNotGe:
			return .registerPairJump
		case .call:
			return .call
		case .callNative:
			return .nativeCall
		case .callMethod:
			return .methodCall
		}
	}

	/// The name of the instruction in disassembled code.
	public var mnemonic: String {
		String(describing: self)
	}

	/// For a comparison fused with a jump, the opcode that jumps on the
	/// opposite outcome; `nil` for every other opcode.
	public var invertedJump: Opcode? {
		switch self {
		case .jumpIfEq: return .jumpIfNe
		case .jumpIfNe: return .jumpIfEq
		case .jumpIfLt: return .jumpIfNotLt
		case .jumpIfNotLt: return .jumpIfLt
		case .jumpIfLe: return .jumpIfNotLe
		case .jumpIfNotLe: return .jumpIfLe
		case .jumpIfGt: return .jumpIfNotGt
		case .jumpIfNotGt: return .jumpIfGt
		case .jumpIfGe: return .jumpIfNotGe
		case .jumpIfNotGe: return .jumpIfGe
		default: return nil
		}
	}

	// Stops the process when the in-memory form of an opcode is not its raw
	// value. The loop converts the opcode byte with a bit cast; this check,
	// run once per runtime, is what makes that cast sound.
	static func verifyLayout() {
		precondition(MemoryLayout<Opcode>.size == 1, "an opcode has to fit in one byte")
		for opcode in Opcode.allCases {
			precondition(unsafeBitCast(opcode, to: UInt8.self) == opcode.rawValue, "opcode \(opcode) is not stored as its raw value")
		}
	}
}

// Packing and unpacking of instruction words.
enum Instruction {
	@inline(__always)
	static func encode(_ opcode: Opcode, a: UInt16, b: UInt16, c: UInt16) -> UInt64 {
		UInt64(opcode.rawValue) | (UInt64(a) << 16) | (UInt64(b) << 32) | (UInt64(c) << 48)
	}

	@inline(__always)
	static func encode(_ opcode: Opcode, a: UInt16, wide: Int32) -> UInt64 {
		UInt64(opcode.rawValue) | (UInt64(a) << 16) | (UInt64(UInt32(bitPattern: wide)) << 32)
	}

	@inline(__always)
	static func opcode(_ word: UInt64) -> Opcode {
		unsafeBitCast(UInt8(truncatingIfNeeded: word), to: Opcode.self)
	}

	@inline(__always)
	static func a(_ word: UInt64) -> Int {
		Int(truncatingIfNeeded: (word &>> 16) & 0xFFFF)
	}

	@inline(__always)
	static func b(_ word: UInt64) -> Int {
		Int(truncatingIfNeeded: (word &>> 32) & 0xFFFF)
	}

	@inline(__always)
	static func c(_ word: UInt64) -> Int {
		Int(truncatingIfNeeded: word &>> 48)
	}

	// Operand c as a signed number.
	@inline(__always)
	static func signedC(_ word: UInt64) -> Int {
		Int(Int16(truncatingIfNeeded: word &>> 48))
	}

	// Operands b and c as one unsigned number.
	@inline(__always)
	static func wide(_ word: UInt64) -> Int {
		Int(truncatingIfNeeded: word &>> 32)
	}

	// Operands b and c as one signed number.
	@inline(__always)
	static func signedWide(_ word: UInt64) -> Int {
		Int(Int32(truncatingIfNeeded: word &>> 32))
	}
}
