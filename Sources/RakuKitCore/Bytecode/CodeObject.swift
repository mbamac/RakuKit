// The code object: a heap object whose traced fields are the constant pool
// and whose payload points at the instructions.

/// One parameter of a code object: what the binding of a call, the choice
/// among `multi` candidates and messages know about it.
///
/// The parameters of a code object are data, in the order of the signature.
/// Parameter `i` lives in register `i` of the frame: that is where a call
/// puts what it bound to the parameter, whatever the kind of the parameter.
/// The positional parameters come first.
///
/// What is done to a bound argument afterwards is not described here but
/// compiled into the code: taking it as an item, copying it into a container
/// of its own (`is copy`), computing a default value. A parameter left out
/// that has a default value arrives as ``Value/absent``, and the code tests
/// for that; one without a default arrives as what such a parameter holds
/// (the type object of ``absentType``, an empty array, an empty hash).
public struct ParameterInfo: Sendable, Equatable {
	/// How a parameter receives its argument.
	public enum Kind: UInt8, Sendable {
		/// By position.
		case positional
		/// By one of its ``ParameterInfo/names``.
		case named
		/// All the positional arguments that are left, flattened into a new
		/// array (`*@a`).
		case slurpyPositional
		/// All the named arguments no parameter asked for, in a new hash
		/// (`*%h`).
		case slurpyNamed
		/// Whatever is left, positional and named, without keeping it (`|`).
		case capture
		/// Not written in the signature: the register gets a record of all
		/// the arguments of the call, for the `{*}` of a `proto`. It takes
		/// part in no check.
		case arguments
	}

	/// What the sigil of the parameter's variable asks of an argument.
	public enum Sigil: UInt8, Sendable {
		/// `$`: any value of the parameter's type.
		case scalar
		/// `@`: a positional object.
		case array
		/// `%`: an associative object.
		case hash
		/// `&`: something callable.
		case code
	}

	/// The native type of a parameter declared with one.
	public enum Native: UInt8, Sendable {
		/// Not native.
		case none
		/// `int`.
		case int
		/// `num`.
		case num
		/// `str`.
		case str
		/// `int8`: an integer of 8 bits with a sign.
		case int8
		/// `int16`.
		case int16
		/// `int32`.
		case int32
		/// `uint8`, `byte`: an integer of 8 bits without a sign.
		case uint8
		/// `uint16`.
		case uint16
		/// `uint32`.
		case uint32
		/// `uint64`, `uint`.
		case uint64
		/// `num32`: a floating-point number of single precision.
		case num32

		/// What the values are: ``int``, ``num`` or ``str`` for every
		/// native type, whatever its size, and ``none`` for none.
		@inlinable
		public var kind: Native {
			switch self {
			case .none, .int, .num, .str:
				return self
			case .int8, .int16, .int32, .uint8, .uint16, .uint32, .uint64:
				return .int
			case .num32:
				return .num
			}
		}

		/// Whether a value is cut down or rounded when it is stored: true
		/// for every type but the three that take a value as it is.
		@inlinable
		public var isSized: Bool {
			rawValue > Native.str.rawValue
		}

		/// The native type a name stands for; `nil` for a name that is
		/// none. Several names mean one type: `int64` is `int`, `uint` is
		/// `uint64`, `byte` is `uint8`, `num64` is `num`.
		public init?(named name: String) {
			switch name {
			case "int", "int64":
				self = .int
			case "num", "num64":
				self = .num
			case "str":
				self = .str
			case "int8":
				self = .int8
			case "int16":
				self = .int16
			case "int32":
				self = .int32
			case "uint8", "byte":
				self = .uint8
			case "uint16":
				self = .uint16
			case "uint32":
				self = .uint32
			case "uint64", "uint":
				self = .uint64
			case "num32":
				self = .num32
			default:
				return nil
			}
		}
	}

	/// What a parameter of kind ``Kind/slurpyPositional`` does with the
	/// arguments it collects.
	public enum Slurp: UInt8, Sendable {
		/// `*@a`: every positional value outside of a container gives its
		/// elements, however deep.
		case flattening
		/// `**@a`: every argument is one element, as it was passed.
		case unflattening
		/// `+@a`: a single argument outside of a container that can be
		/// walked gives its elements, one level deep; several arguments
		/// are one element each.
		case singleArgument
	}

	/// What a parameter asks about its argument being defined.
	public enum Definedness: UInt8, Sendable {
		/// Nothing: an instance and a type object are both taken.
		case any
		/// Only an instance (`:D`).
		case defined
		/// Only a type object (`:U`).
		case undefined
	}

	/// The name with its sigil, for example `$a`; empty when unknown.
	public var name: String
	/// The type an argument has to have. `Any` for a parameter declared
	/// without a type.
	public var type: TypeID
	/// How the parameter receives its argument.
	public var kind: Kind
	/// What the sigil asks of an argument.
	public var sigil: Sigil
	/// Whether a call may leave the argument out.
	public var isOptional: Bool
	/// Whether the code computes a value for the parameter when the
	/// argument was left out; the register is then absent at entry.
	public var hasDefault: Bool
	/// The names a named parameter is passed under.
	public var names: [Symbol]
	/// The type whose type object a scalar parameter holds when its
	/// argument was left out and it has no default value.
	public var absentType: TypeID
	/// The native type of the parameter.
	public var native: Native
	/// Whether the parameter is a dynamic variable of its routine
	/// (`$*x`).
	public var isDynamic: Bool
	/// The parameter as messages show it, for example `:$y!` or
	/// `Int $x = 5`. Empty for a parameter that is shown as its type and
	/// name.
	public var shown: String
	/// What the parameter asks about its argument being defined. It is
	/// checked by the binding of a call and by the choice among `multi`
	/// candidates; code that takes its arguments as they lie checks
	/// nothing.
	public var definedness = Definedness.any
	/// Whether the parameter is the invocant of a method: the failure of
	/// a check names it so.
	public var isInvocant = false
	/// Whether the parameter takes less than its type says: it has a
	/// `where` condition, is written as a literal, or is typed with a
	/// subset. The condition itself is checked by the code of the callee;
	/// the order of `multi` candidates reads this.
	public var isConstrained = false
	/// Whether the parameter is written as a literal (`multi f(0)`): its
	/// condition is the value itself, and its signature shows no `where`.
	public var isLiteral = false
	/// Whether the parameter is declared `is rw`: a `multi` candidate with
	/// such a parameter takes only an argument that is a container.
	public var isRW = false
	/// What a parameter that collects positional arguments does with
	/// them; read for no other kind.
	public var slurp = Slurp.flattening
	/// The signature written behind the parameter, as the index of a
	/// constant of the code object the parameter belongs to; -1 for none.
	/// The constant is a code object that is run by nobody and stands for
	/// its own signature. Behind a parameter with `&` (`&c:(Int)`) it says
	/// what the code passed has to take; behind any other (`$p ($a, $b)`,
	/// `[$a, $b]`) it is what the argument is taken apart into, which the
	/// code of the callee does (``BindingIntrinsics/bindSignature``).
	public var subSignature: Int32 = -1
	/// Whether the parameter is declared `is copy`. Nothing in a call
	/// reads this: the copy is made by the code of the callee.
	public var isCopy = false
	/// Whether the parameter is declared `is raw`, or is written without
	/// a sigil, which binds the argument as it is too.
	public var isRaw = false
	/// The twigil of the parameter's variable as the number of its
	/// character (`*`, `!`, `.`); 0 for none.
	public var twigil: UInt8 = 0
	/// Whether the choice among `multi` candidates looks at the
	/// parameter: false for one written behind `;;`.
	public var isMultiInvocant = true
	/// The names the parameter gives to the type of its argument
	/// (`::T`), without the colons.
	public var typeCaptureNames: [String] = []
	/// The code that computes the default value, as the index of a
	/// constant of the code object the parameter belongs to; -1 for none.
	/// The code of the callee computes the value in line; the constant is
	/// what a program gets that asks the parameter for its default.
	public var defaultCode: Int32 = -1
	/// What the parameter takes beyond its type, as the index of a
	/// constant; -1 for none. The constant is the value of a parameter
	/// written as a literal, or code of one argument that answers for the
	/// conditions written after `where`. The check itself is code of the
	/// callee; the constant is what a program gets that asks the parameter
	/// for its constraints, and what two signatures written as literals
	/// are compared by.
	public var constraint: Int32 = -1
	/// Whether a parameter with `@`, `%` or `&` is written with a type
	/// (`Int @a`, `Int %h`, `Int &f`): the binding then asks what the
	/// argument is held to, never what it holds. An array or a hash has
	/// to be one whose elements are held to ``type`` or a narrower type;
	/// one that takes anything does not do, whatever is in it. Code has
	/// to say that it returns ``type`` or a narrower type.
	///
	/// Code passed to a parameter with a signature behind it (`&f:(Int)`,
	/// ``subSignature``) has to take what that signature takes, whether
	/// this is set or not.
	public var checksElements = false
	/// Whether a parameter that collects positional arguments keeps what
	/// it was given instead of making an array of its own (`+a`,
	/// `*@a is raw`).
	public var keepsArgument = false
	/// Whether the parameter is written with a shape (`@a[3]`). The check
	/// of the shape is a condition like one written after `where`, and
	/// code of the callee.
	public var hasShape = false

	/// Describes a required positional parameter.
	public init(name: String = "", type: TypeID = .any) {
		self.name = name
		self.type = type
		kind = .positional
		sigil = .scalar
		isOptional = false
		hasDefault = false
		names = []
		absentType = .any
		native = .none
		isDynamic = false
		shown = ""
	}
}

// A parameter as the binding of a call reads it: the part of `ParameterInfo`
// that is plain numbers, in a table of the code object. Binding walks this
// table and never touches the descriptions themselves, whose strings and
// arrays would be copied and counted for every parameter of every call;
// those are read only to word a failure.
struct ParameterBinding: BitwiseCopyable {
	// The raw values of `ParameterInfo.Kind`, `.Sigil` and `.Native`.
	var kind: UInt8
	var sigil: UInt8
	var native: UInt8
	// Bit 0: optional. Bit 1: has a default value.
	var flags: UInt8
	// The numbers of the parameter's type and of the type of what it
	// holds when it is left out.
	var type: UInt32
	var absentType: UInt32
	// Where the symbols of its names lie in the table of names, and how
	// many they are.
	var nameStart: UInt32
	var nameCount: UInt32
	// What the eight bits of `flags` have no room for; see the constants
	// below. Read only on the ways a call takes for a parameter with `@`,
	// `%` or `&` and for one that collects.
	var more: UInt16 = 0
	// Keeps the entry a whole number of words of 32 bits.
	var reserved: UInt16 = 0

	// Bits of `more`. Bit 0: the binding asks what the argument is held
	// to, see `ParameterInfo.checksElements`. Bit 1: a collecting
	// parameter keeps what it was given. Bit 2: code passed to the
	// parameter has to take what the signature behind it takes.
	static let checksElements: UInt16 = 1
	static let keepsArgument: UInt16 = 2
	static let checksSignature: UInt16 = 4
	// Either of the two that make the binding look past the sigil.
	static let looksInside: UInt16 = 5

	static let optional: UInt8 = 1
	static let hasDefault: UInt8 = 2
	// Bits 2 and 3: the argument has to be an instance, a type object.
	// Bit 4: the parameter is the invocant of a method.
	static let wantsDefined: UInt8 = 4
	static let wantsUndefined: UInt8 = 8
	static let invocant: UInt8 = 16
	static let definedness: UInt8 = 12
	// Bit 5: a `multi` candidate takes only a container for the parameter.
	static let wantsContainer: UInt8 = 32
	// Bit 6: a parameter that takes the rest of the arguments as one
	// value has a name, so the value is made; without a name nothing is.
	static let keepsCapture: UInt8 = 64
	// The same bit 6 and bit 7, for a parameter that collects positional
	// arguments, whose kind tells the meanings apart: a single argument
	// is the list of arguments (`+@a`), and every argument stays one
	// element (`**@a`). With neither the arguments are flattened.
	static let slurpsOneArgument: UInt8 = 64
	static let slurpsUnflattened: UInt8 = 128
}

// What the code object says about its signature as a whole, so that a call
// does not have to walk the parameters to find out.
struct SignatureFlags: OptionSet, BitwiseCopyable {
	var rawValue: UInt32

	// A call binds the arguments to the parameters one by one; without
	// this the signature is a row of positionals, taken as they lie.
	static let binds = SignatureFlags(rawValue: 1 << 0)
	static let slurpyPositional = SignatureFlags(rawValue: 1 << 1)
	static let slurpyNamed = SignatureFlags(rawValue: 1 << 2)
	static let named = SignatureFlags(rawValue: 1 << 3)
	static let capture = SignatureFlags(rawValue: 1 << 4)
	// The code is a `proto` whose body is `{*}` alone: its dispatcher
	// checks the arguments against the signature and never runs the body.
	static let onlyStar = SignatureFlags(rawValue: 1 << 5)
	// Every parameter is a positional scalar that is neither native nor
	// dynamic: a call with positional arguments alone is bound in place,
	// from the table of `quickParameters`, without the general binding.
	static let quick = SignatureFlags(rawValue: 1 << 6)
	// Named arguments no parameter asks for are passed over instead of
	// refused, and nothing is made to hold them: what a method does with
	// them when its body never looks at `%_`.
	static let ignoresNamed = SignatureFlags(rawValue: 1 << 7)
	// Some parameter is constrained beyond its type: whether the code
	// takes a call is known only when its own checks have run.
	static let constrained = SignatureFlags(rawValue: 1 << 8)
	// A `multi` candidate declared `is default`.
	static let isDefault = SignatureFlags(rawValue: 1 << 9)
	// What the declaration of the routine says about it beyond its
	// signature; see `RoutineMarks`. The thirteen bits lie together, in
	// the order of the marks: four flags, the three bits of the
	// associativity, the three flags of the loop phasers, the flag of an
	// associativity that was looked up, and the flags of a routine that
	// hands out containers and of one that is only a stub.
	static let marksShift: UInt32 = 10
	static let marks = SignatureFlags(rawValue: 0b1_1111_1111_1111 << 10)
	// A `multi` candidate whose signature is not bound: the dispatcher
	// that chooses it has looked at the types of the arguments, and a
	// call that reaches it any other way has them checked first.
	static let typesUnchecked = SignatureFlags(rawValue: 1 << 23)
	// The constructor every class inherits: a positional argument passed
	// to it is described as one a constructor does not take, not as one
	// argument too many. Read only where a failed call is worded.
	static let defaultConstructor = SignatureFlags(rawValue: 1 << 24)
	// The `clone` every class inherits, told the same way: a positional
	// argument passed to it finds no candidate.
	static let defaultClone = SignatureFlags(rawValue: 1 << 25)
	// A method whose signature is not bound and whose invocant has the
	// type of its class: a method call has found it by that type, and a
	// call that reaches it as a value has its first argument checked.
	static let invocantUnchecked = SignatureFlags(rawValue: 1 << 26)
	// Code that gives a value written out as a literal: the same value
	// whatever it is called with. Read only where the default of an
	// attribute is asked for as a value; no call looks at it.
	static let givesLiteral = SignatureFlags(rawValue: 1 << 27)
}

/// What the declaration of a routine says about the routine beyond its
/// signature. The code object keeps the marks; nothing in a call reads
/// them.
public struct RoutineMarks: OptionSet, BitwiseCopyable, Sendable, Hashable {
	/// The raw bits.
	public var rawValue: UInt32

	/// Creates a set from raw bits.
	public init(rawValue: UInt32) {
		self.rawValue = rawValue
	}

	/// A test that fails inside the routine is reported at the place the
	/// routine was called from.
	public static let testAssertion = RoutineMarks(rawValue: 1 << 0)
	/// The routine is left out of the list of calls shown with an error.
	public static let hiddenFromBacktrace = RoutineMarks(rawValue: 1 << 1)
	/// The routine asks what the code that calls it can see: a call
	/// written by name hands that over.
	public static let usesCallerContext = RoutineMarks(rawValue: 1 << 2)
	/// The routine is exported by the module it stands in.
	public static let exported = RoutineMarks(rawValue: 1 << 3)
	/// The routine hands out what it returns with the container it sits
	/// in: it was declared `is rw` or `is raw`.
	public static let returnsContainer = RoutineMarks(rawValue: 1 << 11)
	/// The routine only says that it is still to be written: its whole
	/// body is one of the terms `...`, `!!!` and `???`, with or without a
	/// text.
	public static let stub = RoutineMarks(rawValue: 1 << 12)
}

/// The kinds of exceptions a handler can ask for, as a set.
///
/// An ordinary exception (`die`, a failed operation) is `catch`. The other
/// members are the control exceptions; a handler for a loop or a routine
/// names the ones it takes.
public struct ExceptionCategories: OptionSet, BitwiseCopyable, Sendable, Hashable {
	/// The raw bits.
	public var rawValue: UInt32

	/// Creates a set from raw bits.
	@inlinable @inline(__always)
	public init(rawValue: UInt32) {
		self.rawValue = rawValue
	}

	/// An ordinary exception.
	public static let `catch` = ExceptionCategories(rawValue: 1 << 0)
	/// `next`.
	public static let next = ExceptionCategories(rawValue: 1 << 1)
	/// `redo`.
	public static let redo = ExceptionCategories(rawValue: 1 << 2)
	/// `last`.
	public static let last = ExceptionCategories(rawValue: 1 << 3)
	/// `return`.
	public static let `return` = ExceptionCategories(rawValue: 1 << 4)
	/// `take`.
	public static let take = ExceptionCategories(rawValue: 1 << 5)
	/// `warn`.
	public static let warn = ExceptionCategories(rawValue: 1 << 6)
	/// `succeed`.
	public static let succeed = ExceptionCategories(rawValue: 1 << 7)
	/// `proceed`.
	public static let proceed = ExceptionCategories(rawValue: 1 << 8)
	/// `emit`.
	public static let emit = ExceptionCategories(rawValue: 1 << 9)
	/// `done`.
	public static let done = ExceptionCategories(rawValue: 1 << 10)
	/// A control exception of a class of the program: an object whose
	/// class does the role `X::Control`.
	public static let otherControl = ExceptionCategories(rawValue: 1 << 11)
	/// Every control exception.
	public static let control = ExceptionCategories(rawValue: 0xFFE)
}

/// What the machine does when a handler takes an exception.
public enum HandlerAction: UInt8, Sendable, BitwiseCopyable {
	/// Drops every frame above the frame of the handler, stores the
	/// exception into the container in the handler's register and continues
	/// at the handler's target. This is `try`.
	case unwindAndStore = 0
	/// Drops every frame above the frame of the handler and continues at
	/// the handler's target; no exception object is made. This is what a
	/// loop does with a `next`, `last` or `redo` that comes from a frame
	/// further in.
	case unwindAndJump = 1
	/// Calls the closure in the handler's ``HandlerInfo/block`` register
	/// with the exception as its one argument, on top of all the frames
	/// alive: nothing is dropped before the block has decided. The block
	/// ends with ``ControlOpcode/endHandler``; when it has taken the
	/// exception, the frames above the handler's frame are dropped, the
	/// exception is stored into the container in the handler's register,
	/// if it names one, and the frame continues at the handler's target.
	/// This is `CATCH` and `CONTROL`.
	case invoke = 2
	/// Drops nothing: what was thrown is over, and the frame that threw
	/// goes on after the instruction that threw, as it does when nobody
	/// takes a warning, but nothing is written. This is `quietly`.
	case resume = 3
	/// Drops every frame above the frame of the handler, puts the value
	/// that was thrown along into the handler's register, as it is and in
	/// place of whatever the register held, and continues at the handler's
	/// target. This is what a `when` block does with a `succeed` that
	/// comes from a frame further in.
	case unwindAndDeliver = 4
}

/// One handler of a code object: a range of instructions and what happens to
/// an exception that passes a frame whose execution is inside that range.
///
/// Handlers are data of the code, not something a running program pushes and
/// pops: entering and leaving a protected range costs nothing. The handlers
/// in force at any moment are found from the frames and the instruction each
/// of them is at. A frame is "inside" a range when the instruction it is
/// executing, or the call it is waiting in, lies in it.
public struct HandlerInfo: BitwiseCopyable, Sendable, Equatable {
	/// Index of the first instruction word of the protected range.
	public var start: UInt32
	/// Index of the first instruction word after the range.
	public var end: UInt32
	/// Index of the instruction word where execution continues.
	public var target: UInt32
	/// The exceptions the handler takes.
	public var categories: ExceptionCategories
	/// The register the action works with.
	public var register: UInt16
	/// What happens when the handler takes an exception.
	public var action: HandlerAction
	/// For ``HandlerAction/invoke``: the register that holds the closure
	/// of the handler block. ``noRegister`` otherwise.
	public var block: UInt16
	/// The handlers of one block share a group, a number other than 0 that
	/// is theirs alone within the code. While the block of one of them
	/// runs, none of them takes what is thrown from it. 0 for a handler
	/// that stands alone.
	public var group: UInt16
	/// For a handler of `next`, `last` or `redo`: the index of the
	/// constant that is the label of its loop, or ``noLabel``. An
	/// exception thrown with a label is taken only by the handler of the
	/// loop with that very label object; one thrown without is taken by
	/// the nearest loop, labelled or not. A handler that calls a block
	/// takes both. `succeed` and `proceed` are thrown without a label.
	public var label: UInt32
	/// For a handler that takes warnings: the register that holds the
	/// mark of warning scopes (``Runtime/warningScopeMark``) for as long
	/// as the frame is inside the range, and something else before and
	/// after. Native code that gives a warning does not know which
	/// instruction of the frame made the call; the register tells it
	/// whether the handler is in force. ``noRegister`` for a handler
	/// without one, which native code then finds only in a frame that
	/// waits in a call of code.
	public var mark: UInt16 = .max

	/// The register number that stands for "no register".
	public static let noRegister: UInt16 = .max
	/// The constant index that stands for "no label".
	public static let noLabel: UInt32 = .max

	/// Describes a handler that calls no block and belongs to no labelled
	/// loop.
	public init(start: UInt32, end: UInt32, target: UInt32, categories: ExceptionCategories, register: UInt16, action: HandlerAction) {
		self.start = start
		self.end = end
		self.target = target
		self.categories = categories
		self.register = register
		self.action = action
		block = HandlerInfo.noRegister
		group = 0
		label = HandlerInfo.noLabel
	}

	/// Describes a handler.
	public init(
		start: UInt32,
		end: UInt32,
		target: UInt32,
		categories: ExceptionCategories,
		register: UInt16,
		action: HandlerAction,
		block: UInt16,
		group: UInt16,
		label: UInt32
	) {
		self.start = start
		self.end = end
		self.target = target
		self.categories = categories
		self.register = register
		self.action = action
		self.block = block
		self.group = group
		self.label = label
	}
}

/// One leave action of a code object: what has to happen when a frame of
/// the code leaves a range of instructions, by whatever way.
///
/// Like handlers, leave actions are data of the code: entering the range
/// costs nothing, and a program without them pays nothing. Code that leaves
/// the range in the ordinary course says so itself
/// (``ControlOpcode/leaveTo``, ``ControlOpcode/leaveReturn``); when a frame
/// is given up, or cut back to a handler, the machine runs the actions that
/// cover the position the frame is at.
///
/// An action is one of two kinds. A closure is called, without arguments
/// or with the content of one register of the frame. A list of what the
/// scope has localized (``CoreIntrinsics/localize``) is put back by the machine
/// itself, the entry made last first; no code of the program runs for it.
///
/// The actions of a code object are listed in the order they run: those of
/// an inner range before those of a range around it, and within one range
/// the one declared last first.
public struct LeaveInfo: BitwiseCopyable, Sendable, Equatable {
	/// What the machine does for an action.
	public enum Kind: UInt8, BitwiseCopyable, Sendable {
		/// Calls the closure in ``LeaveInfo/register``.
		case call = 0
		/// Puts back what the list in ``LeaveInfo/register`` names.
		case restore = 1
	}

	/// What an action depends on.
	public struct Flags: OptionSet, BitwiseCopyable, Sendable {
		/// The raw bits.
		public var rawValue: UInt8

		/// Creates a set from raw bits.
		public init(rawValue: UInt8) {
			self.rawValue = rawValue
		}

		/// The range is the body of the code object: when the frame
		/// returns from inside the range, how the scope ended is told by
		/// the value returned. Left any other way, the range is judged
		/// by ``LeaveInfo/outcome`` like every other.
		public static let frameScope = Flags(rawValue: 1 << 0)
		/// A closure that is called only when the scope has failed.
		public static let onFailure = Flags(rawValue: 1 << 1)
		/// A closure that is called only when the scope has succeeded.
		public static let onSuccess = Flags(rawValue: 1 << 2)
		/// The closure is called with the value its scope ended with as
		/// its one argument, in place of ``LeaveInfo/argument``: the value
		/// the frame returns, for a range that is the body of the code
		/// and a frame that returns; the content of
		/// ``LeaveInfo/outcome`` otherwise, `Nil` when no register is
		/// named.
		public static let passesOutcome = Flags(rawValue: 1 << 3)
		/// A check made after the scope: it is passed over once another
		/// action of the same unwinding has failed, and what it throws
		/// itself is dropped when an exception is what ends the scope.
		public static let isPost = Flags(rawValue: 1 << 4)
	}

	/// The value of ``argument`` and ``outcome`` that names no register.
	public static let noRegister = UInt16.max

	/// Index of the first instruction word of the range.
	public var start: UInt32
	/// Index of the first instruction word after the range.
	public var end: UInt32
	/// The register that holds the closure to call, or the list to put
	/// back. A register that holds neither when the range is left is
	/// passed over: the scope was left before the closure or the list was
	/// made.
	public var register: UInt16
	/// The register whose content the closure is called with, as it is;
	/// ``noRegister`` for a closure called without arguments.
	public var argument: UInt16
	/// The register that tells how a scope inside a frame ended: the code
	/// stores the value of the scope there right before it leaves the
	/// scope at its end, and whatever else leaves the scope finds what the
	/// entry of the scope put there. ``noRegister`` when nothing asks.
	public var outcome: UInt16
	/// The raw value of the ``Kind``.
	public var kind: UInt8
	/// The raw value of the ``Flags``.
	public var flags: UInt8

	/// Describes a leave action.
	public init(
		start: UInt32,
		end: UInt32,
		register: UInt16,
		kind: Kind = .call,
		argument: UInt16 = LeaveInfo.noRegister,
		outcome: UInt16 = LeaveInfo.noRegister,
		flags: Flags = []
	) {
		self.start = start
		self.end = end
		self.register = register
		self.argument = argument
		self.outcome = outcome
		self.kind = kind.rawValue
		self.flags = flags.rawValue
	}
}

/// One dynamic variable of a code object: a variable with the twigil `*`
/// that the code declares, and where a frame of the code keeps it.
///
/// Like handlers, dynamic variables are data of the code: declaring one
/// costs nothing at run time, and a program without them pays nothing. A
/// routine that reads `$*x` without declaring it walks the frames of its
/// callers and asks the code of each whether a variable of that name is in
/// scope at the position the frame is at.
public struct DynamicInfo: BitwiseCopyable, Sendable, Equatable {
	/// Index of the first instruction word of the variable's scope.
	public var start: UInt32
	/// Index of the first instruction word after the scope.
	public var end: UInt32
	/// The symbol of the name with sigil and twigil, for example `$*x`.
	public var name: UInt32
	/// The register that holds the variable.
	public var register: UInt16
	/// 1 when the register holds a cell around the variable (a variable
	/// the program binds), 0 otherwise.
	public var isBoxed: UInt8
	/// Bit 0 (``always``): the variable is in scope for the whole run of
	/// the code (a parameter), whatever `start` and `end` say. Bit 1
	/// (``lexicalOnly``): the entry belongs to the second part of the
	/// table, see below.
	public var isAlways: UInt8

	/// The bit of ``isAlways`` that says so.
	public static let always: UInt8 = 1
	/// The bit of ``isAlways`` of a variable that is no dynamic variable.
	///
	/// The table of a code object has two parts in one buffer. The first
	/// holds the dynamic variables, and only that part is walked when a
	/// dynamic variable is looked for. The second lists every other
	/// variable of the code under its name: code that asks a frame by
	/// name which variables it has reads it, and nothing else does.
	public static let lexicalOnly: UInt8 = 2
}

/// What a signature says as a whole beyond its parameters and the type it
/// returns. Nothing in a call reads it: it serves the order of `multi`
/// candidates and a program that asks code about itself.
public struct SignatureNotes: Sendable, Equatable {
	/// How many of the parameters, counted from the first, the choice
	/// among `multi` candidates looks at: those written in front of `;;`.
	/// -1 for a signature without `;;`, where all of them count.
	public var multiInvocantCount: Int32 = -1
	/// What is written after `-->` when a type number does not say it
	/// all, as the index of a constant of the code object; -1 for none.
	/// The constant is the type object as it was written (a type that
	/// asks for an instance, a subset, a coercion), or the value the code
	/// always returns.
	public var returnConstraint: Int32 = -1
	/// Whether the constant of ``returnConstraint`` is a value the code
	/// returns and no type.
	public var returnsValue = false
	/// The text after `-->` as the signature shows it; empty when the
	/// name of the return type says it.
	public var returnShown = ""

	/// Notes that say nothing.
	public init() {}
}

// Owns the instruction buffer and the data nobody reads while running. A
// class, so that the buffers are freed exactly when the payload of the code
// object is deinitialized; the loop never touches it.
final class CodeOwner {
	let instructions: UnsafeMutablePointer<UInt64>
	let instructionCount: Int
	let name: String
	// The name of the source the code was compiled from, as its user gave
	// it; empty when unknown.
	let sourceName: String
	// The type the code says it returns; `Mu` when it says nothing.
	let returnType: TypeID
	// One entry per instruction word; 0 means "no line known".
	let lines: [UInt32]
	let parameters: [ParameterInfo]
	let captureSources: UnsafeMutablePointer<UInt32>
	let handlers: UnsafeMutablePointer<HandlerInfo>
	let leaves: UnsafeMutablePointer<LeaveInfo>
	let dynamics: UnsafeMutablePointer<DynamicInfo>
	// Number of entries of `dynamics` behind the dynamic variables: the
	// variables that are listed by name only (`DynamicInfo.lexicalOnly`).
	let lexicalCount: Int
	let quickParameters: UnsafeMutablePointer<UInt32>
	let bindings: UnsafeMutablePointer<ParameterBinding>
	let bindingNames: UnsafeMutablePointer<UInt32>
	// What the signature says as a whole that no call reads.
	let signatureNotes: SignatureNotes

	init(
		bindings: UnsafeMutablePointer<ParameterBinding>,
		bindingNames: UnsafeMutablePointer<UInt32>,
		dynamics: UnsafeMutablePointer<DynamicInfo>,
		lexicalCount: Int,
		quickParameters: UnsafeMutablePointer<UInt32>,
		instructions: UnsafeMutablePointer<UInt64>,
		instructionCount: Int,
		name: String,
		sourceName: String,
		lines: [UInt32],
		parameters: [ParameterInfo],
		captureSources: UnsafeMutablePointer<UInt32>,
		handlers: UnsafeMutablePointer<HandlerInfo>,
		leaves: UnsafeMutablePointer<LeaveInfo>,
		returnType: TypeID,
		signatureNotes: SignatureNotes
	) {
		self.returnType = returnType
		self.signatureNotes = signatureNotes
		self.instructions = instructions
		self.instructionCount = instructionCount
		self.name = name
		self.sourceName = sourceName
		self.lines = lines
		self.parameters = parameters
		self.captureSources = captureSources
		self.handlers = handlers
		self.leaves = leaves
		self.dynamics = dynamics
		self.lexicalCount = lexicalCount
		self.quickParameters = quickParameters
		self.bindings = bindings
		self.bindingNames = bindingNames
	}

	deinit {
		instructions.deallocate()
		captureSources.deallocate()
		handlers.deallocate()
		leaves.deallocate()
		dynamics.deallocate()
		quickParameters.deallocate()
		bindings.deallocate()
		bindingNames.deallocate()
	}
}

// What a call needs to know about its callee, in one place.
//
// The payload of a code object starts with it, and the untraced bytes of a
// closure are a copy of it. A call therefore reads the same bytes at the same
// place whichever of the two it is given, and calling a closure takes no
// step through its code object.
//
// The pointers lead into the code object: its instruction buffer and its
// constant pool. A closure keeps its code object alive, and objects do not
// move, so its copy stays valid.
//
// A call reads the fields one by one, through the raw pointer to the entry
// and at the moment it needs each: the two kinds of cell keep the entry under
// different payload types, and a call that loaded the whole entry up front
// would have to carry all of it across the zeroing of the new frame.
struct CodeEntry: BitwiseCopyable {
	var instructions: UnsafeMutablePointer<UInt64>
	var constants: UnsafePointer<Value>
	var registerCount: Int32
	// The number of positional arguments a call has to pass to take the
	// short way in. A signature that is not "exactly this many positionals"
	// stores -1, a count no call can pass, and is bound on the long way.
	//
	// Two counts lie in the field, one in each half, and each kind of call
	// reads its own: the lower half is asked by a call of the code as a
	// value, the upper half by a method call, which has found the code by
	// the type of the invocant. They differ for a method whose invocant
	// only the way it was found vouches for: called as a value it goes the
	// long way, where its first argument is checked. A field of -1 is -1
	// in both halves.
	var parameterCount: Int32

	// The field that holds both counts.
	static func counts(value: Int, method: Int) -> Int32 {
		let low = UInt32(UInt16(bitPattern: Int16(truncatingIfNeeded: value)))
		let high = UInt32(UInt16(bitPattern: Int16(truncatingIfNeeded: method)))
		return Int32(bitPattern: high << 16 | low)
	}

	// The first instruction of the code.
	@inline(__always)
	static func instructions(_ entry: UnsafeMutableRawPointer) -> UnsafePointer<UInt64> {
		UnsafePointer(entry.load(as: UnsafeMutablePointer<UInt64>.self))
	}

	// The constant pool of the code.
	@inline(__always)
	static func constants(_ entry: UnsafeMutableRawPointer) -> UnsafePointer<Value> {
		entry.load(fromByteOffset: 8, as: UnsafePointer<Value>.self)
	}

	@inline(__always)
	static func registerCount(_ entry: UnsafeMutableRawPointer) -> Int {
		Int(entry.load(fromByteOffset: 16, as: Int32.self))
	}

	// The count a call of the code as a value compares with.
	@inline(__always)
	static func parameterCount(_ entry: UnsafeMutableRawPointer) -> Int {
		Int(entry.load(fromByteOffset: 20, as: Int16.self))
	}

	// The count a method call compares with.
	@inline(__always)
	static func methodParameterCount(_ entry: UnsafeMutableRawPointer) -> Int {
		Int(entry.load(fromByteOffset: 22, as: Int16.self))
	}

	// Stops the process when the fields do not lie where the accessors
	// above read them. Run once per runtime.
	static func verifyLayout() {
		precondition(
			MemoryLayout<CodeEntry>.offset(of: \.instructions) == 0
				&& MemoryLayout<CodeEntry>.offset(of: \.constants) == 8
				&& MemoryLayout<CodeEntry>.offset(of: \.registerCount) == 16
				&& MemoryLayout<CodeEntry>.offset(of: \.parameterCount) == 20
				&& MemoryLayout<CodePayload>.offset(of: \.entry) == 0,
			"the entry of a code object is not laid out as calls read it"
		)
	}
}

// The payload of a code object. What a call needs lies first, as plain
// fields; the rest is read by the slow paths.
struct CodePayload {
	var entry: CodeEntry
	let instructionCount: Int32
	// The fewest positional arguments a call may pass, and the most, when
	// the signature has nothing that takes the rest. The parameters in
	// between are optional.
	let requiredParameterCount: Int32
	let positionalCount: Int32
	// Number of parameters of any kind: the registers a call fills.
	let slotCount: Int32
	// `SignatureFlags`. Written once when the code is built, except for
	// the associativity an operator is found to have by its name, which is
	// remembered here the first time it is asked for
	// (`Heap.rememberMarks`).
	var signatureFlags: UInt32
	// The register that holds the activation token of a routine out of
	// whose nested blocks a `return` can come, or -1. The token is made
	// anew for every call; the frame that holds it is the one such a
	// `return` ends.
	let returnRegister: Int32
	let dynamicCount: Int32
	let dynamics: UnsafeMutablePointer<DynamicInfo>
	// For a signature of scalar positional parameters only
	// (`SignatureFlags.quick`): two words per parameter, the number of the
	// type an argument has to have (0 for none to check) and the number of
	// the type whose type object the parameter holds when it is left out
	// (0 when the code computes a default, and the register stays absent).
	let quickParameters: UnsafeMutablePointer<UInt32>
	// One entry per parameter, and the symbols of the names of the named
	// ones.
	let bindings: UnsafeMutablePointer<ParameterBinding>
	let bindingNames: UnsafeMutablePointer<UInt32>
	// Where the maker of a closure finds each captured value: bit 16 set
	// for a capture of the running closure, clear for a register of the
	// running frame; the low 16 bits are the index.
	let captureCount: Int32
	let captureSources: UnsafeMutablePointer<UInt32>
	// Innermost ranges first.
	let handlerCount: Int32
	let handlers: UnsafeMutablePointer<HandlerInfo>
	// In the order they run.
	let leaveCount: Int32
	let leaves: UnsafeMutablePointer<LeaveInfo>
	// The type of the closures made from the code.
	let closureType: TypeID
	// The register that holds the container of `$/` while the code runs, or
	// -1 when the code has no use for one. A routine that matches on behalf
	// of its caller finds the caller's `$/` here.
	let matchRegister: Int32
	let owner: CodeOwner
}

enum CaptureSource {
	static let fromCapture: UInt32 = 1 << 16
	// The capture is taken from nowhere: every closure made of the code
	// gets a new container of its own in its place.
	static let fresh: UInt32 = 1 << 17
	// Either of the two: not a register of the frame that makes the
	// closure.
	static let notRegister: UInt32 = fromCapture | fresh
	// Beside a capture taken from a register or from a capture: a clone
	// of the closure (`Runtime.cloneClosure`) gets a new, empty container
	// of the same kind in its place instead of the one the original
	// holds. The instruction that makes a closure does not look at it.
	static let renewedByClone: UInt32 = 1 << 18
}

extension Heap {
	/// Tells whether a value is a bare code object. A container reference is
	/// not; read its content first. A closure is not either: see
	/// ``isClosure(_:)`` and ``isInvocable(_:)``.
	@inlinable @inline(__always)
	public func isCode(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.code.raw
	}

	/// Tells whether a value is a closure. A container reference is not;
	/// read its content first.
	@inlinable @inline(__always)
	public func isClosure(_ value: Value) -> Bool {
		value.isObject && header(of: value.ref).payloadKind.raw == PayloadKind.closure.raw
	}

	/// Tells whether a value can be given a frame as it is: a closure or a
	/// bare code object. A dispatcher is callable too, but has to choose a
	/// candidate first.
	@inlinable @inline(__always)
	public func isInvocable(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let kind = header(of: value.ref).payloadKind.raw
		return kind == PayloadKind.closure.raw || kind == PayloadKind.code.raw
	}

	// The code object behind a closure, or the code object itself.
	@inline(__always)
	func codeObject(of callee: ObjRef) -> ObjRef {
		if header(of: callee).payloadKind.raw == PayloadKind.closure.raw {
			return field(callee, ClosureLayout.code).ref
		}
		return callee
	}

	@inline(__always)
	func codePayload(_ code: ObjRef) -> UnsafeMutablePointer<CodePayload> {
		payload(of: code, as: CodePayload.self)
	}

	/// The bare code object a callable runs.
	///
	/// - Parameter callable: A closure or a code object.
	public func code(of callable: ObjRef) -> ObjRef {
		codeObject(of: callable)
	}

	/// Number of registers a frame of the code object has.
	public func registerCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.entry.registerCount)
	}

	/// The largest number of positional arguments the parameters of the
	/// code object take one by one. They arrive in registers
	/// `0 ..< parameterCount`. A signature with a parameter that collects
	/// the rest takes more.
	public func parameterCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.positionalCount)
	}

	/// The smallest number of positional arguments the code object takes.
	public func requiredParameterCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.requiredParameterCount)
	}

	/// Tells whether a call of the code object binds its arguments to the
	/// parameters one by one, as opposed to taking a row of positional
	/// arguments as they lie.
	public func bindsSignature(of code: ObjRef) -> Bool {
		SignatureFlags(rawValue: codePayload(code).pointee.signatureFlags).contains(.binds)
	}

	/// What the declaration of the routine a code object is the code of
	/// says about it; see ``CodeBuilder/marks``.
	public func marks(ofCode code: ObjRef) -> RoutineMarks {
		let flags = codePayload(code).pointee.signatureFlags & SignatureFlags.marks.rawValue
		return RoutineMarks(rawValue: flags >> SignatureFlags.marksShift)
	}

	// Replaces the marks of a code object. Only for what is found out about
	// the code after it was built and is the same whoever asks and
	// whenever: the associativity an operator has by its name.
	func rememberMarks(_ marks: RoutineMarks, ofCode code: ObjRef) {
		let payload = codePayload(code)
		let kept = payload.pointee.signatureFlags & ~SignatureFlags.marks.rawValue
		payload.pointee.signatureFlags = kept | ((marks.rawValue << SignatureFlags.marksShift) & SignatureFlags.marks.rawValue)
	}

	/// The register that holds the activation token of the code object's
	/// frames; `nil` when no `return` can come out of a nested block.
	public func returnRegister(of code: ObjRef) -> Int? {
		let register = codePayload(code).pointee.returnRegister
		return register < 0 ? nil : Int(register)
	}

	/// The parameters of the code object, in order.
	public func parameters(of code: ObjRef) -> [ParameterInfo] {
		codePayload(code).pointee.owner.parameters
	}

	/// Number of values a closure of the code object captures.
	public func captureCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.captureCount)
	}

	/// The type of the closures made from the code object.
	public func closureType(of code: ObjRef) -> TypeID {
		codePayload(code).pointee.closureType
	}

	/// The register that holds the container of `$/` in a frame of the code
	/// object; `nil` when the code declared none.
	public func matchRegister(of code: ObjRef) -> Int? {
		let register = codePayload(code).pointee.matchRegister
		return register < 0 ? nil : Int(register)
	}

	/// The handlers of the code object, in the order they are tried.
	public func handlers(of code: ObjRef) -> [HandlerInfo] {
		let info = codePayload(code)
		var result: [HandlerInfo] = []
		var index = 0
		while index < Int(info.pointee.handlerCount) {
			result.append(info.pointee.handlers[index])
			index += 1
		}
		return result
	}

	/// The leave actions of the code object, in the order they run.
	public func leaveActions(of code: ObjRef) -> [LeaveInfo] {
		let info = codePayload(code)
		var result: [LeaveInfo] = []
		var index = 0
		while index < Int(info.pointee.leaveCount) {
			result.append(info.pointee.leaves[index])
			index += 1
		}
		return result
	}

	/// Number of instruction words of the code object.
	public func instructionCount(of code: ObjRef) -> Int {
		Int(codePayload(code).pointee.instructionCount)
	}

	/// Number of constants of the code object.
	public func constantCount(of code: ObjRef) -> Int {
		Int(header(of: code).fieldCount)
	}

	/// A constant of the code object.
	public func constant(_ index: Int, of code: ObjRef) -> Value {
		field(code, index)
	}

	/// The name given to the code object when it was built, for messages.
	public func name(ofCode code: ObjRef) -> String {
		codePayload(code).pointee.owner.name
	}

	/// The name of the source the code object was compiled from, exactly
	/// as it was given to the compiler: a file path, or `-e`. Empty when
	/// the code was built without one.
	public func sourceName(ofCode code: ObjRef) -> String {
		codePayload(code).pointee.owner.sourceName
	}

	/// The type a code object was declared to return (`--> Str`,
	/// `returns Str`, `of Str`); `Mu` for code that declares none.
	public func returnType(ofCode code: ObjRef) -> TypeID {
		codePayload(code).pointee.owner.returnType
	}

	/// What the signature of a code object says as a whole beyond its
	/// parameters; see ``SignatureNotes``.
	public func signatureNotes(ofCode code: ObjRef) -> SignatureNotes {
		codePayload(code).pointee.owner.signatureNotes
	}

	/// The source line recorded for an instruction of the code object.
	///
	/// - Parameters:
	///   - instruction: Index of the instruction word.
	///   - code: The code object.
	/// - Returns: The line, or `nil` when none was recorded.
	@inline(__always)
	public func line(ofInstruction instruction: Int, in code: ObjRef) -> Int? {
		// Always inlined: as a plain call this method receives a copy of
		// the whole heap structure.
		let owner = codePayload(code).pointee.owner
		guard instruction >= 0 && instruction < owner.lines.count else {
			return nil
		}
		let line = owner.lines[instruction]
		return line == 0 ? nil : Int(line)
	}
}
