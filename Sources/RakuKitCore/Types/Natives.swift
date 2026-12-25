// Functions written in Swift that the interpreter calls: their signature,
// their arguments, their table and the way they report failure.

/// The identifier of a registered native function.
public struct NativeID: BitwiseCopyable, Sendable, Hashable {
	/// Index in the native table.
	public var raw: UInt32

	/// Creates an identifier from a table index.
	@inlinable @inline(__always)
	public init(raw: UInt32) {
		self.raw = raw
	}
}

/// The arguments of one call of a native function.
///
/// The values lie in rooted memory (registers of the virtual machine or
/// scoped roots), so they stay alive for the whole call without any action
/// of the callee. For a method the invocant is argument 0 and is never a
/// container reference; the other arguments arrive as the caller passed
/// them, containers included, and are read with ``Heap/decont(_:)``.
///
/// **Arguments passed by name.** These are the positional arguments only.
/// What the call passed by name (`:g`, `:k`, `key => value`, a flattened
/// hash) is kept beside them by the runtime, and a function that knows an
/// adverb asks for it, handing in the arguments it was called with:
///
/// ```swift
/// static func subst(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
/// 	try CoreOperators.expect(3, arguments, "subst", &runtime)
/// 	// `:g` or its long form; false when neither was passed.
/// 	let isGlobal = try runtime.namedFlag("g", "global", of: arguments)
/// 	// A value: absent when it was not passed.
/// 	let nth = runtime.namedArgument("nth", of: arguments)
/// 	…
/// }
/// ```
///
/// The rules that come with it:
///
/// - a call without named arguments costs nothing, and a question about
///   one is then a comparison of two addresses;
/// - a name the function never asks about is ignored, as a method ignores
///   a named argument its signature does not list. A routine that has to
///   refuse them says so with ``Runtime/refuseNamedArguments(of:except:)``;
/// - of several arguments passed under one name the last one counts;
/// - the values are as the caller passed them, containers included, and
///   stay rooted for the whole call;
/// - the named arguments belong to one call. A function that hands its own
///   `Arguments` on to another native function hands them on with it; any
///   other call made from the function starts without them.
public struct Arguments: BitwiseCopyable {
	/// The first argument.
	public let base: UnsafeMutablePointer<Value>
	/// Number of arguments, the invocant included.
	public let count: Int

	/// Wraps a block of rooted values.
	@inlinable @inline(__always)
	public init(base: UnsafeMutablePointer<Value>, count: Int) {
		self.base = base
		self.count = count
	}

	/// The argument at a position; the position is checked only in debug
	/// builds.
	@inlinable @inline(__always)
	public subscript(index: Int) -> Value {
		assert(index >= 0 && index < count, "argument index out of range")
		return base[index]
	}
}

/// The error a native function throws to give up.
///
/// It carries nothing: what went wrong is stored in the runtime before the
/// throw (see ``Runtime/fail(_:_:)``). An empty error keeps the throwing
/// path as cheap as a returned flag, and the runtime keeps the details in
/// rooted storage, which a Swift error could not offer for a Raku exception
/// object.
public struct Raise: Error, Sendable, Equatable {
	/// Creates the error.
	@inlinable
	public init() {}
}

/// One attribute of an exception that native code throws, described
/// without touching the heap: the exception object, and with it the value
/// of the attribute, is made only if the program catches the failure.
///
/// The name is the name of a public attribute of the exception class
/// without sigil and twigil (`source` for `$.source`). A class that has no
/// such attribute simply does not get the value.
public struct FaultField: Sendable, Equatable {
	/// What an attribute is set to.
	public enum Content: Sendable, Equatable {
		/// A `Str`.
		case string(String)
		/// An `Int`.
		case integer(Int)
		/// A `Bool`.
		case boolean(Bool)
		/// The type object of the type of this name; the attribute is left
		/// as it is when no type has the name.
		case type(String)
		/// A number, given by its text as a literal writes it (`1.5`,
		/// `Inf`): the attribute holds the number the text gives, or the
		/// text when it gives none.
		case number(String)
	}

	/// The name of the attribute.
	public var name: String
	/// Its value.
	public var content: Content

	/// Describes an attribute.
	public init(_ name: String, _ content: Content) {
		self.name = name
		self.content = content
	}
}

/// The description of a failure on its way out of native code: what the
/// host is told when nothing in the program catches it, and what the
/// exception object is made from when something does.
///
/// A failure starts as this description alone. The exception object, which
/// costs an allocation, is made only when a handler of the program takes
/// the failure; see ``Runtime/raise(_:_:)``.
public struct InternalFault: Sendable, Equatable {
	/// What kind of failure it is.
	public enum Code: Sendable, Equatable {
		/// An exception thrown under the name of its class: by `die`, or by
		/// native code with ``Runtime/raise(_:_:)``. ``InternalFault/typeName``
		/// tells the class.
		case exception
		/// An `Int` result does not fit in 64 bits.
		case integerOverflow
		/// A value does not satisfy the type constraint of a container.
		case typeCheckFailed
		/// An assignment to something that is not a writable container.
		case readOnlyAssignment
		/// No method of the requested name on the invocant.
		case methodNotFound
		/// An operand has a type the operation cannot work with.
		case invalidOperand
		/// The operation exists in the language but not yet in the interpreter.
		case unsupported
		/// A call passed a number of arguments the callee does not take.
		case wrongArgumentCount
		/// A call of a value that is not code.
		case notCallable
		/// Calls nested deeper than the memory of the task allows.
		case stackExhausted
		/// An integer division or remainder by zero.
		case divisionByZero
		/// A number too large to compute: an `Int` longer than the runtime
		/// allows, or a shift count that is not a machine integer.
		case numberTooLarge

		/// The exception class a failure of this kind is thrown as when the
		/// place that reports it names none.
		public var exceptionName: ExceptionName {
			switch self {
			case .exception, .invalidOperand, .wrongArgumentCount:
				return .adHoc
			case .integerOverflow, .numberTooLarge:
				return .numericOverflow
			case .typeCheckFailed:
				return .typeCheckAssignment
			case .readOnlyAssignment:
				return .assignmentRO
			case .methodNotFound, .notCallable:
				return .methodNotFound
			case .unsupported:
				return .notYetImplemented
			case .stackExhausted:
				return .internalError
			case .divisionByZero:
				return .divideByZero
			}
		}
	}

	/// The kind of the failure.
	public var code: Code
	/// A description for the person reading the error.
	public var message: String
	/// The source line of the instruction that failed, when the failure
	/// happened in bytecode that carries line numbers.
	public var line: Int?
	/// The name of the exception class the failure is thrown as, for
	/// example `X::Numeric::DivideByZero`.
	public var typeName: String
	/// What the exception says about itself beyond its message: the
	/// values of attributes of its class, by name. Empty unless the place
	/// that threw gave some, see ``Runtime/raise(_:_:fields:)``.
	public var fields: [FaultField] = []
	/// Where the failure was thrown, one line of text per call that was
	/// running, the innermost first, each as an error report shows it
	/// (`  in sub f at prog.raku line 3`). The lines are added as the
	/// loops of the interpreter give the failure up, so the list is
	/// complete only for a failure nothing caught.
	public var trace: [String] = []
	/// For the exception of a `Failure` that was thrown when it was used:
	/// where the `Failure` was made, in the form of ``trace`` with a line
	/// end after every line. Empty for every other failure.
	public var originTrace = ""

	/// Creates a failure description.
	///
	/// - Parameters:
	///   - code: The kind of the failure.
	///   - message: A description for the person reading the error.
	///   - line: The source line, when known.
	///   - typeName: The exception class; when left out, the class that
	///     goes with `code`.
	public init(code: Code, message: String, line: Int? = nil, typeName: String? = nil) {
		self.code = code
		self.message = message
		self.line = line
		self.typeName = typeName ?? code.exceptionName.name
	}
}

/// The signature of a function written in Swift that the interpreter calls.
///
/// - Parameters:
///   - runtime: The interpreter state the call runs in.
///   - arguments: The arguments, see ``Arguments``.
/// - Returns: The result of the call.
/// - Throws: ``Raise``, after describing the failure with
///   ``Runtime/fail(_:_:)``.
public typealias NativeFunction = (_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value

/// The native functions of one interpreter.
///
/// Functions are stored in manually managed memory and addressed by number:
/// method tables and bytecode refer to a native function by ``NativeID``.
public struct NativeTable: ~Copyable {
	var functions: UnsafeMutablePointer<NativeFunction>
	var used: Int
	var capacity: Int
	var names: [String]

	/// Creates an empty table.
	public init() {
		capacity = 64
		functions = UnsafeMutablePointer<NativeFunction>.allocate(capacity: 64)
		used = 0
		names = []
	}

	deinit {
		functions.deinitialize(count: used)
		functions.deallocate()
	}

	/// Adds a function.
	///
	/// - Parameters:
	///   - name: A name for diagnostics, for example `Int.Str`.
	///   - function: The function.
	/// - Returns: The identifier of the function.
	public mutating func register(name: String, _ function: @escaping NativeFunction) -> NativeID {
		if used == capacity {
			let grown = UnsafeMutablePointer<NativeFunction>.allocate(capacity: capacity * 2)
			grown.moveInitialize(from: functions, count: used)
			functions.deallocate()
			functions = grown
			capacity *= 2
		}
		(functions + used).initialize(to: function)
		names.append(name)
		used += 1
		return NativeID(raw: UInt32(used - 1))
	}

	/// Puts another function in the place of a registered one. Method
	/// tables and bytecode that refer to the identifier call the new
	/// function from then on; the diagnostic name stays.
	///
	/// - Parameters:
	///   - id: The identifier of a registered function.
	///   - function: The function that takes its place.
	public mutating func replace(_ id: NativeID, with function: @escaping NativeFunction) {
		precondition(Int(id.raw) < used, "native function identifier out of range")
		functions[Int(id.raw)] = function
	}

	// The identifier of the first function registered under a diagnostic
	// name; for the installation of the runtime, which names its own.
	func id(named name: String) -> NativeID? {
		names.firstIndex(of: name).map { NativeID(raw: UInt32($0)) }
	}

	/// The function with the given identifier.
	public func function(_ id: NativeID) -> NativeFunction {
		precondition(Int(id.raw) < used, "native function identifier out of range")
		return functions[Int(id.raw)]
	}

	/// The diagnostic name of a function.
	public func name(of id: NativeID) -> String {
		precondition(Int(id.raw) < used, "native function identifier out of range")
		return names[Int(id.raw)]
	}

	/// Number of registered functions.
	public var count: Int { used }
}
