// The types every interpreter starts with, and the layout of their objects.

extension TypeID {
	// The core types are defined in this order by `Runtime.init`, which
	// checks that every one got the number declared here. Fixed numbers let
	// the hot path compare against constants instead of loading from a table.

	/// `Mu`, the root of the hierarchy.
	@inlinable @inline(__always)
	public static var mu: TypeID { TypeID(raw: 1) }

	/// `Any`.
	@inlinable @inline(__always)
	public static var any: TypeID { TypeID(raw: 2) }

	/// `Cool`.
	@inlinable @inline(__always)
	public static var cool: TypeID { TypeID(raw: 3) }

	/// `Int`.
	@inlinable @inline(__always)
	public static var int: TypeID { TypeID(raw: 4) }

	/// `Num`.
	@inlinable @inline(__always)
	public static var num: TypeID { TypeID(raw: 5) }

	/// `Str`.
	@inlinable @inline(__always)
	public static var str: TypeID { TypeID(raw: 6) }

	/// `Bool`.
	@inlinable @inline(__always)
	public static var bool: TypeID { TypeID(raw: 7) }

	/// `Nil`.
	@inlinable @inline(__always)
	public static var nilType: TypeID { TypeID(raw: 8) }

	/// `Scalar`, the container of an item variable.
	@inlinable @inline(__always)
	public static var scalar: TypeID { TypeID(raw: 9) }

	/// The descriptor shared by the containers of one declaration.
	@inlinable @inline(__always)
	public static var containerDescriptor: TypeID { TypeID(raw: 10) }

	/// `Code`: a block of bytecode with its constants.
	@inlinable @inline(__always)
	public static var code: TypeID { TypeID(raw: 11) }
}

extension PayloadKind {
	/// The payload of a code object; registered by every runtime at
	/// creation, right after the string payload of the heap.
	@inlinable @inline(__always)
	public static var code: PayloadKind { PayloadKind(raw: 2) }
}

/// Names the runtime itself looks up, interned once per runtime so that
/// native code does not pay for a dictionary lookup on every call.
///
/// A built-in that needs another name at run time adds a field here and a
/// line in the initializer.
public struct CoreSymbols: BitwiseCopyable, Sendable {
	/// `gist`.
	public var gist: Symbol
	/// `Str`.
	public var str: Symbol
	/// `Numeric`.
	public var numeric: Symbol
	/// `Bool`.
	public var bool: Symbol
	/// `succ`.
	public var succ: Symbol
	/// `pred`.
	public var pred: Symbol

	/// Interns the names.
	public init(interningIn symbols: inout SymbolTable) {
		gist = symbols.intern("gist")
		str = symbols.intern("Str")
		numeric = symbols.intern("Numeric")
		bool = symbols.intern("Bool")
		succ = symbols.intern("succ")
		pred = symbols.intern("pred")
	}
}

/// The payload of a string object.
///
/// A string is recognized by this payload, not by its type, so an object of
/// a type derived from `Str` is still a string to the runtime.
public struct StrPayload {
	/// The text.
	public var string: String
	/// Number of graphemes in the text, or -1 while nobody has asked.
	public var graphemeCount: Int

	/// Creates a payload whose graphemes have not been counted yet.
	public init(string: String) {
		self.string = string
		graphemeCount = -1
	}
}

/// Field indices of a `Scalar` object.
public enum ScalarLayout {
	/// The content. Field 0, as in every container, so that reading a
	/// container needs no knowledge of its kind.
	@inlinable @inline(__always)
	public static var value: Int { 0 }

	/// The descriptor of the declaration the container belongs to.
	@inlinable @inline(__always)
	public static var descriptor: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// Field indices of a container descriptor.
public enum DescriptorLayout {
	/// The type object of the type constraint.
	@inlinable @inline(__always)
	public static var constraint: Int { 0 }

	/// The value a container starts with and returns to when `Nil` is
	/// assigned.
	@inlinable @inline(__always)
	public static var defaultValue: Int { 1 }

	/// The name of the variable, a string object, for messages.
	@inlinable @inline(__always)
	public static var name: Int { 2 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 3 }
}

/// Properties of a container descriptor, kept in the free bits of its header
/// so that an assignment reads them without touching the descriptor's fields.
public struct DescriptorFlags: OptionSet, BitwiseCopyable, Sendable {
	/// The raw bits.
	public var rawValue: UInt16

	/// Creates a set from raw bits.
	@inlinable @inline(__always)
	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// The container can be assigned to.
	public static let rw = DescriptorFlags(rawValue: 1 << 0)
	/// The constraint is `Mu`: every value passes, so assignment skips the
	/// type check.
	public static let unconstrained = DescriptorFlags(rawValue: 1 << 1)
}

/// References to the objects the runtime needs at hand.
public struct CoreObjects: BitwiseCopyable, Sendable {
	/// `Nil`: the type object of the type `Nil`.
	public var nilObject: ObjRef
	/// The type object `Any`, the default content of an untyped variable.
	public var anyObject: ObjRef
	/// The descriptor of an untyped, unnamed, writable container.
	public var defaultDescriptor: ObjRef

	/// Creates a set of null references; `Runtime.init` fills them in.
	public init() {
		nilObject = .null
		anyObject = .null
		defaultDescriptor = .null
	}
}
