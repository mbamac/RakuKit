// The instruction set of the register machine.
//
// An instruction is one 64-bit word:
//
//   bits  0 ...  7   opcode
//   bits  8 ... 15   zero; in a regex instruction, which regex instruction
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
	/// A regex instruction: which one is told by bits 8 ... 15 of the word,
	/// and how it uses `a`, `b` and `c` by ``RegexOpcode/shape``.
	case regex
	/// A control instruction: which one is told by bits 8 ... 15 of the
	/// word, and how it uses `a`, `b` and `c` by ``ControlOpcode/shape``.
	case control
}

/// How a control instruction uses its operands.
public enum ControlOperandShape: Sendable, Equatable {
	/// A register and a constant index: `a`, `bc`.
	case registerConstant
	/// Two registers: `a`, `b`.
	case registerPair
	/// A register and a signed 32-bit jump offset: `a`, `bc`.
	case registerJump
}

/// The instructions that share the opcode ``Opcode/control``: everything a
/// call or a return does beyond the short way, which is never where a
/// program spends its time.
///
/// The raw value is what bits 8 ... 15 of the instruction word hold.
public enum ControlOpcode: UInt8, CaseIterable, Sendable {
	/// calls `r[a]` with the arguments in the registers right after it, as
	/// the call site `constant[bc]` describes them: which are positional,
	/// which are passed by name and under which names, which are to be
	/// flattened; `r[a] =` the result. Registers above the arguments do not
	/// survive. The call site can say that `r[a]` holds, in place of the
	/// callee, the symbol of a method to look up on the first argument, or
	/// the number of a native function.
	case callWith
	/// returns `r[a]` from the routine whose activation token is `r[b]`:
	/// every frame above the frame of that routine is given up, and the
	/// caller of the routine goes on. Fails when no frame alive holds the
	/// token.
	case returnFrom
	/// `{*}`: calls the candidate the dispatcher of the running `proto`
	/// chooses for the arguments the `proto` was called with, recorded in
	/// `r[b]`; `r[a] =` the result. Registers above `a` do not survive.
	case dispatch
	/// jumps by `bc` when `r[a]` holds a value: when the argument of a
	/// parameter was passed
	case jumpIfPresent
	/// ends the handler block the frame is the run of (`CATCH`, `CONTROL`).
	/// When `r[a]` is `True` the block has taken the exception: every
	/// frame above the frame of the handler's code is given up, and that
	/// frame goes on at the handler's target. Otherwise the block is over
	/// without having taken it, and the search for a handler goes on below
	/// it. `b` is not used.
	case endHandler
	/// leaves the scopes whose leave actions cover this instruction and do
	/// not cover the target: runs those actions, then jumps by `bc`. `a`
	/// is not used.
	case leaveTo
	/// runs every leave action that covers this instruction, then returns
	/// `r[a]` as `ret` does. `b` is not used.
	case leaveReturn
	/// ends the frame the machine runs a leave action in: the frame goes,
	/// and whatever was giving frames up or leaving scopes goes on with
	/// the next action, or arrives where it was going. Only the code the
	/// runtime calls leave actions through holds it. Neither operand is
	/// used.
	case endLeave
	/// jumps by `bc` when nothing has to be done about `r[a]` being read
	/// by nobody: when it holds, outside of a container, neither a type
	/// object nor a `Seq`. What the jump passes over hands the value to
	/// the routine that looks at it.
	case jumpIfSunk
	/// `r[a] =` whether `r[b]` is defined, as the value says so itself:
	/// `True` or `False` for a value whose class has no method `defined`
	/// written in the language, where a type object and a `Slip` without
	/// elements are not defined and everything else is. For a value whose
	/// class has such a method, `r[a]` is left without a value
	/// (``jumpIfPresent`` tells), and the code that follows calls the
	/// method.
	case definedness
	/// enters the routine a call goes on to: the running closure holds, as
	/// what it captured, the routine, what is left to go on to after it,
	/// the record of the arguments to pass (absent for the arguments the
	/// closure itself was called with) and an invocant to put in front of
	/// them (absent for none); `r[a] =` the result. Registers above `a` do
	/// not survive. Only the code the runtime makes for a call that goes
	/// on holds it. `b` is not used.
	case deferredEntry
	/// `r[a] =` what `r[b]` holds, as the one item `$.name` stands for
	/// where the method gave it: a container stays the container it is,
	/// with whatever it holds; a value outside of one that can be walked
	/// (a list, a hash, a sequence, a range) is put in a read-only
	/// container; any other value is the value. Unlike ``Opcode/item`` the
	/// instruction never takes a value out of its container, so what the
	/// method gave to be written to can still be written to by whoever is
	/// handed the result.
	case selfItem

	/// How the instruction uses its operands.
	public var shape: ControlOperandShape {
		switch self {
		case .callWith:
			return .registerConstant
		case .returnFrom, .dispatch, .endHandler, .leaveReturn, .endLeave, .definedness, .deferredEntry, .selfItem:
			return .registerPair
		case .jumpIfPresent, .leaveTo, .jumpIfSunk:
			return .registerJump
		}
	}

	/// The name of the instruction in disassembled code.
	public var mnemonic: String {
		String(describing: self)
	}
}

/// How a regex instruction uses its operands. A regex instruction names no
/// registers: the frame of a regex has a fixed layout, so all three
/// operands are free for data.
public enum RegexOperandShape: Sendable, Equatable {
	/// Three numbers of 16 bits: `a`, `b`, `c`.
	case plain
	/// A number and a constant index: `a`, `bc`.
	case constant
	/// A number and a signed 32-bit jump offset: `a`, `bc`.
	case jump
	/// A number and a signed 32-bit immediate: `a`, `bc`.
	case immediate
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
	/// `r[a] =` what the running frame was called as: its closure, or its
	/// code object when it was called without one
	case loadCurrentCode

	// MARK: Containers

	/// `r[a] =` the content of container `r[b]`, or `r[b]` itself when it is
	/// not a container reference
	case decont
	/// `r[a] =` a new `Scalar` with the descriptor `constant[bc]`
	case newScalar
	/// assigns `r[b]` to the container `r[a]`; operand c, when it is not
	/// 0, is the register of what `r[a]` was read out of as an element,
	/// which only the report of a failed assignment looks at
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

	/// calls `r[a]`, a closure, a code object or a dispatcher of `multi`
	/// candidates, with the `b` arguments `r[a+1]...`; `r[a] =` the
	/// result. Registers above the arguments do not survive.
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

	// New instructions are added at the end, so that the numbers of the
	// existing ones do not change.

	// MARK: Closures

	/// `r[a] =` a new closure of the code object `constant[bc]`; the values
	/// it captures are taken from the registers and the captures of the
	/// running frame, as the code object says
	case closure
	/// `r[a] =` captured value `bc` of the running closure
	case loadCapture

	// MARK: Positional objects

	/// `r[a] =` a new, empty `Array` whose elements get the descriptor
	/// `constant[bc]`
	case newArray
	/// `r[a] = r[b][r[c]]`: the element as it is stored. For an array that
	/// is the container of the element, which can be assigned to; for an
	/// element that does not exist, a container that creates it when
	/// assigned.
	case atPos

	// MARK: Regexes

	/// a regex instruction. All of them share this one opcode; bits 8 ... 15
	/// of the word say which (``RegexOpcode``). The loop hands a run of
	/// regex instructions to the regex loop, which works on the same frame
	/// and gives control back at the first instruction that is not one.
	///
	/// One opcode for the whole set keeps the main loop the same however
	/// many regex instructions there are: a case added to the main loop
	/// changes the machine code of every path through it.
	case regex

	// MARK: Items

	/// `r[a] =` the content of `r[b]` as one item. A value that is not
	/// positional is the value itself, without a container. A positional
	/// value is put in a read-only container, so that it stays one thing
	/// wherever a list would give its elements: always when `c` is 0 (a
	/// parameter takes its argument as an item), and when `c` is 1 only if
	/// `r[b]` held it in a container already (a routine gives back an item
	/// as an item). When `c` is 2 the instruction does what it does for 0
	/// and refuses a junction: the parameter of a routine takes one value,
	/// and the call is made over for each value of the junction. Only the
	/// code that puts the parameters of a routine in place, the first a
	/// frame runs, holds that form. The values of `c` are named by
	/// ``ItemMode``.
	case item

	// MARK: Calls and returns beyond the short way

	/// a control instruction. All of them share this one opcode; bits
	/// 8 ... 15 of the word say which (``ControlOpcode``). They are the
	/// steps of a call or a return that are more than "a frame for exactly
	/// these positional arguments": arguments passed by name or flattened,
	/// a return from a block nested in its routine, the dispatch of a
	/// `proto`. One function that is not inlined carries all of them out
	/// and gives back where the loop goes on, in whatever frame is then the
	/// topmost.
	///
	/// One opcode for the whole set, for the reason given at ``regex``.
	case control

	// MARK: Containers that run code

	/// asks `r[a]` for its content when it is a `Proxy` held as a
	/// container, so that code which reads containers by itself reads what
	/// the proxy says now; `r[a]` is left as it is. Any other value costs
	/// one test of its tag. Emitted where a variable that may stand for a
	/// container of somebody else (one bound with `:=`, a parameter that
	/// takes its argument as it is) is handed on.
	case handOut
}

extension Opcode {
	/// How the instruction uses its operands.
	public var shape: OperandShape {
		switch self {
		case .loadNil, .loadCurrentCode, .ret, .handOut:
			return .register
		case .move, .decont, .assign, .neg, .preInc, .preDec, .postInc, .postDec, .toBool, .not:
			return .registerPair
		case .add, .sub, .mul, .mod, .concat, .numEq, .numNe, .numLt, .numLe, .numGt, .numGe, .atPos:
			return .registerTriple
		case .addImm, .mulImm, .modImm, .item:
			return .registerPairImmediate
		case .loadInt, .loadCapture:
			return .registerImmediate
		case .loadBool:
			return .registerFlag
		case .loadConst, .newScalar, .closure, .newArray:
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
		case .regex:
			return .regex
		case .control:
			return .control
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

	// A regex instruction with three 16-bit operands.
	@inline(__always)
	static func encodeRegex(_ sub: UInt8, a: UInt16, b: UInt16, c: UInt16) -> UInt64 {
		UInt64(Opcode.regex.rawValue) | (UInt64(sub) << 8) | (UInt64(a) << 16) | (UInt64(b) << 32) | (UInt64(c) << 48)
	}

	// A regex instruction with one 16-bit and one 32-bit operand.
	@inline(__always)
	static func encodeRegex(_ sub: UInt8, a: UInt16, wide: Int32) -> UInt64 {
		UInt64(Opcode.regex.rawValue) | (UInt64(sub) << 8) | (UInt64(a) << 16) | (UInt64(UInt32(bitPattern: wide)) << 32)
	}

	// A control instruction with two register operands.
	@inline(__always)
	static func encodeControl(_ sub: UInt8, a: UInt16, b: UInt16) -> UInt64 {
		UInt64(Opcode.control.rawValue) | (UInt64(sub) << 8) | (UInt64(a) << 16) | (UInt64(b) << 32)
	}

	// A control instruction with one 16-bit and one 32-bit operand.
	@inline(__always)
	static func encodeControl(_ sub: UInt8, a: UInt16, wide: Int32) -> UInt64 {
		UInt64(Opcode.control.rawValue) | (UInt64(sub) << 8) | (UInt64(a) << 16) | (UInt64(UInt32(bitPattern: wide)) << 32)
	}

	// Bit 8 of an `atPos` word: the element is read as the target of an
	// assignment written straight to the subscript. The inline path of the
	// instruction never looks at it; an object whose class answers the
	// subscript itself is then given the value instead of being asked for
	// the element (`CodeBuilder.emitElementForStore`).
	static let storeMark: UInt64 = 1 << 8

	// Bit 9 of an `atPos` word: the element is read for its value, and the
	// instruction that follows takes it out of its container. The inline
	// path never looks at it either; an array whose elements have no
	// containers then gives the value itself instead of making a
	// container that stands for the element
	// (`CodeBuilder.markElementReadAsValue`).
	static let valueMark: UInt64 = 1 << 9

	// Bit 10 of an `atPos` word, only beside the two above: the element
	// is the topic of a turn of a loop, not the target of an assignment
	// written to a subscript. A store of a value of another type through
	// it fails as the value alone does, without naming the element
	// (`CodeBuilder.markElementOfTurn`).
	static let turnMark: UInt64 = 1 << 10

	// Bits 8 ... 15: which control instruction a word with the opcode
	// `control` is. The raw value of a `ControlOpcode`.
	@inline(__always)
	static func controlOpcode(_ word: UInt64) -> UInt8 {
		UInt8(truncatingIfNeeded: word &>> 8)
	}

	// Tells whether a word is a regex instruction.
	@inline(__always)
	static func isRegex(_ word: UInt64) -> Bool {
		UInt8(truncatingIfNeeded: word) == Opcode.regex.rawValue
	}

	// Bits 8 ... 15: which regex instruction a word with the opcode `regex`
	// is. The raw value of a `RegexOpcode`.
	@inline(__always)
	static func regexOpcode(_ word: UInt64) -> UInt8 {
		UInt8(truncatingIfNeeded: word &>> 8)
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
