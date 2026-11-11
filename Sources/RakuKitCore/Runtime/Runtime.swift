// The state of one interpreter: heap, names, types, native functions and
// the task that runs bytecode.

import Darwin

/// Where a piece of program output belongs.
public enum OutputChannel: Sendable, Equatable {
	/// The standard output of the program (`say`, `print`).
	case standardOutput
	/// The standard error of the program (`note`, warnings).
	case standardError
}

/// Receives the text a program writes.
///
/// - Parameters:
///   - channel: The stream the text belongs to.
///   - text: The text exactly as written, line ends included.
public typealias OutputHandler = (_ channel: OutputChannel, _ text: String) -> Void

/// Counters of the virtual machine, for tests and diagnostics.
public struct VMStatistics: Sendable, Equatable {
	/// Number of safepoints passed so far.
	public var safepoints = 0

	/// Creates zeroed counters.
	public init() {}
}

/// Everything one interpreter owns.
///
/// The runtime is a non-copyable value handed around as `inout`: the virtual
/// machine, native functions and the compiler all work on the same instance
/// without reference counting and without run-time exclusivity checks. Two
/// runtimes share nothing, so several interpreters live in one process.
///
/// A runtime is used from one thread at a time.
public struct Runtime: ~Copyable {
	/// The object heap.
	public var heap: Heap
	/// Interned names.
	public var symbols: SymbolTable
	/// Internal types.
	public var types: TypeTable
	/// Functions written in Swift.
	public var natives: NativeTable
	/// Objects the runtime needs at hand.
	public internal(set) var core: CoreObjects
	/// The failure described by the last ``fail(_:_:)``, until it is taken.
	public internal(set) var pendingFault: InternalFault?
	/// Names the runtime looks up while running.
	public internal(set) var names: CoreSymbols
	/// Counters of the virtual machine.
	public internal(set) var vmStatistics: VMStatistics

	/// Where the text written by the program goes.
	///
	/// The runtime knows nothing about files or the streams of the process:
	/// whoever owns the runtime installs a handler. Without one the text is
	/// dropped.
	public var outputHandler: OutputHandler?

	/// The working memory of integer arithmetic: operands of small `Int`s,
	/// scratch space and results on their way to the heap. It is outside
	/// the object heap, so taking memory from it never starts a collection.
	public var intWorkspace: LimbArena

	/// The longest `Int`, in 64-bit limbs, an operation may produce. A
	/// multiplication, a power or a shift whose result would be longer
	/// fails instead of asking the heap for memory it may not have. The
	/// default, 2^24 limbs, is a number of about 323 million decimal
	/// digits.
	public var maximumIntLimbs: Int

	// The task that runs bytecode. One for now; the scheduler will own
	// several and switch this pointer.
	var task: UnsafeMutablePointer<VMTask>
	let safepointInterval: Int
	// Built-in routines by name, for the compiler.
	var routines: [Symbol: NativeID]
	// What the routines of operators return when called without arguments.
	var identities: [NativeID: OperatorIdentity]

	/// The native function compiled code calls where an operator would have
	/// to be called without arguments and has no meaning for that. It takes
	/// one argument, the name of the operator's routine, and always fails.
	/// It is not a routine: no name in a program reaches it.
	public internal(set) var noZeroArgumentMeaning: NativeID
	// The containers of package variables, each in a permanent root slot.
	var globals: [Symbol: RootIndex]

	/// Creates a runtime with the core types defined and the built-in
	/// methods and operators of the core installed.
	///
	/// - Parameters:
	///   - configuration: The heap parameters. The default reads the stress
	///     mode from the environment variable `RAKUKIT_GC_STRESS`.
	///   - taskConfiguration: The memory limits of the task that runs
	///     bytecode.
	/// - Throws: ``HeapError`` when the heap or the memory of the task
	///   cannot be reserved.
	public init(
		configuration: HeapConfiguration = .fromEnvironment(),
		task taskConfiguration: TaskConfiguration = TaskConfiguration()
	) throws {
		Opcode.verifyLayout()
		var heap = try Heap(configuration: configuration)
		let types = TypeTable()
		// The type table keeps type objects alive. Its storage has a fixed
		// address, which the runtime itself, a movable value, has not.
		_ = heap.addRootSource(context: UnsafeMutableRawPointer(types.storage), scan: TypeTable.scanRoots)
		guard let task = VMTask.create(taskConfiguration, heap: &heap) else {
			throw HeapError.reservationFailed(
				bytes: taskConfiguration.registerCapacity * MemoryLayout<Value>.stride,
				errorNumber: errno
			)
		}
		let codeKind = heap.registerPayloadKind(CodePayload.self)
		precondition(codeKind == PayloadKind.code, "the code payload has to be the second registered kind")
		// The representations recognized by their kind number alone.
		let bigIntKind = heap.registerRawKind()
		precondition(bigIntKind == PayloadKind.bigInt, "the big integer kind has to be the third registered kind")
		let rationalKind = heap.registerRawKind()
		precondition(rationalKind == PayloadKind.rational, "the rational kind has to be the fourth registered kind")
		var symbols = SymbolTable()
		let names = CoreSymbols(interningIn: &symbols)

		self.heap = heap
		self.types = types
		self.symbols = symbols
		self.names = names
		self.task = task
		natives = NativeTable()
		core = CoreObjects()
		pendingFault = nil
		vmStatistics = VMStatistics()
		outputHandler = nil
		intWorkspace = LimbArena()
		maximumIntLimbs = 1 << 24
		safepointInterval = max(taskConfiguration.safepointInterval, 1)
		routines = [:]
		identities = [:]
		// Replaced by `installCoreOperators` below.
		noZeroArgumentMeaning = NativeID(raw: 0)
		globals = [:]
		defineCoreTypes()
		installCoreMethods()
		installCoreOperators()
	}

	deinit {
		VMTask.destroy(task)
	}

	// MARK: Output

	/// Hands text written by the program to the output handler.
	///
	/// Built-ins that print (`say`, `print`, `note`) end here.
	///
	/// - Parameters:
	///   - text: The text, line ends included.
	///   - channel: The stream the text belongs to.
	public func write(_ text: String, to channel: OutputChannel) {
		if let handler = outputHandler {
			handler(channel, text)
		}
	}

	/// Reports a warning of the running program: text on the program's
	/// standard error, after which the program goes on.
	///
	/// Every warning of built-in code goes through here, so that there is
	/// one place to give warnings what they still lack: the position in the
	/// program they belong to.
	///
	/// - Parameter message: The text without a final line end.
	public func warn(_ message: String) {
		write(message + "\n", to: .standardError)
	}

	// MARK: Routines

	/// Registers a built-in routine: a function or an operator callable by
	/// name from compiled code.
	///
	/// Operators are registered under the name of their routine:
	/// `infix:<+>`, `prefix:<->`, `postfix:<++>`; a symbol that contains an
	/// angle bracket is quoted with `« »` instead (`infix:«<=»`), which is
	/// the name the parser derives. A name can be registered
	/// once; registering it again stops the process, because the compiler
	/// and the instructions with inline paths must agree on what a name
	/// means.
	///
	/// - Parameters:
	///   - name: The name of the routine.
	///   - function: The implementation; the arguments arrive as passed,
	///     containers included.
	///   - identity: For the routine of an infix operator, what a call
	///     without arguments means: the operator's neutral element. An
	///     assignment operator (`+=`) starts from it when its target is
	///     undefined. Leave it out for an operator that has no such
	///     meaning; its assignment form then fails on an undefined target.
	/// - Returns: The identifier to emit in a native call.
	@discardableResult
	public mutating func registerRoutine(_ name: String, _ function: @escaping NativeFunction, identity: OperatorIdentity? = nil) -> NativeID {
		let symbol = symbols.intern(name)
		precondition(routines[symbol] == nil, "routine \(name) registered twice")
		let id = natives.register(name: name, function)
		routines[symbol] = id
		if let identity {
			identities[id] = identity
		}
		return id
	}

	/// What the routine of an operator returns when called without
	/// arguments, if it has such a meaning.
	public func identity(of routine: NativeID) -> OperatorIdentity? {
		identities[routine]
	}

	/// Finds a built-in routine by name.
	///
	/// - Returns: The identifier, or `nil` when no routine has the name.
	public func findRoutine(_ name: String) -> NativeID? {
		guard let symbol = symbols.lookup(name) else {
			return nil
		}
		return routines[symbol]
	}

	/// The names of all registered routines, in no particular order.
	public var routineNames: [String] {
		var result: [String] = []
		result.reserveCapacity(routines.count)
		for symbol in routines.keys {
			result.append(symbols.name(of: symbol))
		}
		return result
	}

	// MARK: Package variables

	/// The container of a variable of the global package, created on first
	/// use.
	///
	/// The container lives as long as the runtime, so code compiled later
	/// finds the value an earlier compilation unit left in it.
	///
	/// - Parameter name: The name with its sigil, for example `$x`.
	/// - Returns: A container reference; the container is rooted.
	public mutating func globalVariable(_ name: String) -> Value {
		let symbol = symbols.intern(name)
		if let slot = globals[symbol] {
			return heap.permanentRoot(slot)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: name)
		heap.protect(.object(descriptor))
		let container = makeScalar(descriptor: descriptor)
		globals[symbol] = heap.addPermanentRoot(container)
		return container
	}

	// MARK: Types

	/// Defines a type and allocates its type object.
	///
	/// - Parameters:
	///   - name: The name of the type.
	///   - parents: The direct parents in declaration order.
	/// - Returns: The identifier of the new type.
	/// - Throws: ``TypeDefinitionError``.
	public mutating func defineType(name: String, parents: [TypeID]) throws -> TypeID {
		let id = try types.define(name: name, parents: parents)
		// The record exists before its type object does; the root scan copes
		// with the null reference it sees if this allocation collects.
		let object = heap.allocate(type: id, flags: .typeObject)
		types.setTypeObject(object, of: id)
		return id
	}

	mutating func defineCoreType(_ name: String, parents: [TypeID], as expected: TypeID) {
		guard let id = try? defineType(name: name, parents: parents), id == expected else {
			fatalError("RakuKit: core type \(name) did not get its fixed number")
		}
	}

	mutating func defineCoreTypes() {
		defineCoreType("Mu", parents: [], as: .mu)
		defineCoreType("Any", parents: [.mu], as: .any)
		defineCoreType("Cool", parents: [.any], as: .cool)
		defineCoreType("Int", parents: [.cool], as: .int)
		defineCoreType("Num", parents: [.cool], as: .num)
		defineCoreType("Str", parents: [.cool], as: .str)
		defineCoreType("Bool", parents: [.int], as: .bool)
		defineCoreType("Nil", parents: [.cool], as: .nilType)
		defineCoreType("Scalar", parents: [.any], as: .scalar)
		defineCoreType("ContainerDescriptor", parents: [.mu], as: .containerDescriptor)
		defineCoreType("Code", parents: [.any], as: .code)
		defineCoreType("Rat", parents: [.cool], as: .rat)
		defineCoreType("FatRat", parents: [.cool], as: .fatRat)

		core.nilObject = types.typeObject(of: .nilType)
		core.anyObject = types.typeObject(of: .any)
		let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: "")
		_ = heap.addPermanentRoot(.object(descriptor))
		core.defaultDescriptor = descriptor
	}

	/// The type object of a value's type: what `.WHAT` returns. A container
	/// is asked about its content.
	public func typeObject(of value: Value) -> Value {
		let type = heap.typeID(of: heap.decont(value))
		if type == .null {
			return .absent
		}
		return .object(types.typeObject(of: type))
	}

	/// The name of a value's type, for messages. A container is asked about
	/// its content.
	public func typeName(of value: Value) -> String {
		let type = heap.typeID(of: heap.decont(value))
		if type == .null {
			return "<absent>"
		}
		return types.name(of: type)
	}

	/// A value as messages show it: the name of its type and, in
	/// parentheses, its `.gist`, for example `Int (1)`. A value whose type
	/// has no usable `gist` shows as the type name alone.
	///
	/// - Parameter value: A value in rooted memory or an immediate one.
	public mutating func describeForMessage(_ value: Value) -> String {
		let name = typeName(of: value)
		let subject = heap.decont(value)
		guard findMethod(names.gist, on: subject).isPresent, let answer = try? callMethod(names.gist, on: subject) else {
			// A failed `gist` must not replace the failure being reported.
			pendingFault = nil
			return name
		}
		let text = heap.decont(answer)
		return heap.isStr(text) ? "\(name) (\(heap.string(of: text)))" : name
	}

	/// `Nil` as a value.
	@inlinable @inline(__always)
	public var nilValue: Value { .object(core.nilObject) }

	// MARK: Failure

	/// Describes a failure and returns the error to throw.
	///
	/// Native code reports a failure in one line:
	///
	/// ```swift
	/// throw runtime.fail(.integerOverflow, "Int overflow in addition")
	/// ```
	///
	/// - Parameters:
	///   - code: The kind of the failure.
	///   - message: A description for the person reading the error.
	/// - Returns: The error to throw.
	public mutating func fail(_ code: InternalFault.Code, _ message: String) -> Raise {
		pendingFault = InternalFault(code: code, message: message)
		return Raise()
	}

	/// Returns the failure described by the last ``fail(_:_:)`` and forgets
	/// it. Whoever catches a ``Raise`` calls this to learn what happened.
	public mutating func takeFault() -> InternalFault? {
		let fault = pendingFault
		pendingFault = nil
		return fault
	}

	// MARK: Methods

	/// Registers a native function as a method of a type.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The type that declares the method.
	///   - function: The implementation; argument 0 is the invocant.
	/// - Returns: The identifier of the registered function.
	@discardableResult
	public mutating func addMethod(_ name: String, to type: TypeID, _ function: @escaping NativeFunction) -> NativeID {
		let diagnosticName = "\(types.name(of: type)).\(name)"
		let id = natives.register(name: diagnosticName, function)
		let symbol = symbols.intern(name)
		types.addMethod(.nativeFunction(id), named: symbol, to: type)
		return id
	}

	/// Resolves a method on a value by the type of the value. A container is
	/// asked about its content.
	///
	/// - Returns: The entry, or ``MethodEntry/absent``.
	public func findMethod(_ name: Symbol, on value: Value) -> MethodEntry {
		let type = heap.typeID(of: heap.decont(value))
		if type == .null {
			return .absent
		}
		return types.findMethod(name, in: type)
	}

	/// Calls what a method entry refers to.
	///
	/// - Parameters:
	///   - entry: A resolved method.
	///   - arguments: The arguments in rooted memory, the invocant first.
	/// - Returns: The result of the method.
	/// - Throws: ``Raise`` when the method fails or cannot be called.
	public mutating func invoke(_ entry: MethodEntry, _ arguments: Arguments) throws(Raise) -> Value {
		switch entry.kind {
		case .native:
			let function = natives.function(entry.native)
			return try function(&self, arguments)
		case .code:
			return try callCode(entry.code, UnsafePointer(arguments.base), arguments.count)
		case .absent:
			throw fail(.methodNotFound, "call through an absent method entry")
		}
	}

	/// Calls a method by name from Swift code.
	///
	/// The invocant and the arguments are protected for the duration of the
	/// call; the result is not rooted.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - invocant: The object to call the method on; a container is
	///     replaced by its content.
	///   - arguments: The arguments after the invocant.
	/// - Returns: The result of the method.
	/// - Throws: ``Raise`` when there is no such method or the method fails.
	public mutating func callMethod(_ name: Symbol, on invocant: Value, _ arguments: [Value] = []) throws(Raise) -> Value {
		let receiver = heap.decont(invocant)
		let entry = findMethod(name, on: receiver)
		guard entry.isPresent else {
			throw fail(.methodNotFound, "No such method '\(symbols.name(of: name))' for invocant of type '\(typeName(of: receiver))'")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Roots protected in a row are adjacent, which makes them usable as
		// the argument block of the call.
		let first = heap.protect(receiver)
		for argument in arguments {
			heap.protect(argument)
		}
		let block = Arguments(base: heap.scopedRootPointer(first), count: arguments.count + 1)
		return try invoke(entry, block)
	}

	// MARK: Containers

	/// Creates a container descriptor: what all containers of one variable
	/// declaration have in common.
	///
	/// - Parameters:
	///   - constraint: The type a value has to have to be assigned.
	///   - defaultValue: The initial content, restored by assigning `Nil`.
	///   - name: The name of the variable, for messages.
	///   - isRW: Whether the containers can be assigned to.
	/// - Returns: The descriptor object; the caller roots it.
	public mutating func makeDescriptor(constraint: TypeID, defaultValue: Value, name: String, isRW: Bool = true) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Two allocations follow, and each of them can collect: the default
		// value has to survive both, the name string the second one.
		heap.protect(defaultValue)
		let nameValue = heap.makeStr(name)
		heap.protect(nameValue)
		var flags: DescriptorFlags = isRW ? [.rw] : []
		if constraint == .mu {
			flags.insert(.unconstrained)
		}
		let descriptor = heap.allocate(type: .containerDescriptor, fieldCount: DescriptorLayout.fieldCount, aux: flags.rawValue)
		let constraintObject = Value.object(types.typeObject(of: constraint))
		heap.setField(descriptor, DescriptorLayout.constraint, constraintObject)
		heap.setField(descriptor, DescriptorLayout.defaultValue, defaultValue)
		heap.setField(descriptor, DescriptorLayout.name, nameValue)
		return descriptor
	}

	/// Creates a `Scalar` holding the default value of its descriptor.
	///
	/// - Parameter descriptor: The descriptor of the declaration.
	/// - Returns: A container reference to the new `Scalar`.
	public mutating func makeScalar(descriptor: ObjRef) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(descriptor))
		let scalar = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
		let initial = heap.field(descriptor, DescriptorLayout.defaultValue)
		heap.setField(scalar, ScalarLayout.value, initial)
		heap.setField(scalar, ScalarLayout.descriptor, .object(descriptor))
		return .container(scalar)
	}

	/// Assigns a value to a container.
	///
	/// `Nil` restores the default value of the declaration. Any other value
	/// is checked against the type constraint, unless the constraint is `Mu`,
	/// and stored without its own container.
	///
	/// - Parameters:
	///   - value: The value to assign; a container is replaced by its content.
	///   - target: A container reference.
	/// - Throws: ``Raise`` when the target is not a writable container or
	///   the value fails the type check.
	public mutating func assign(_ value: Value, to target: Value) throws(Raise) {
		guard target.isContainer else {
			let shown = describeForMessage(target)
			throw fail(.readOnlyAssignment, "Cannot modify an immutable \(shown)")
		}
		let container = target.ref
		let descriptor = heap.field(container, ScalarLayout.descriptor).ref
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		guard flags.contains(.rw) else {
			throw fail(.readOnlyAssignment, "Cannot assign to a readonly variable or a value")
		}
		var stored = heap.decont(value)
		if stored == nilValue {
			stored = heap.field(descriptor, DescriptorLayout.defaultValue)
		} else if !flags.contains(.unconstrained) {
			let constraint = heap.typeID(of: heap.field(descriptor, DescriptorLayout.constraint))
			if !types.isSubtype(heap.typeID(of: stored), of: constraint) {
				let name = heap.string(of: heap.field(descriptor, DescriptorLayout.name))
				throw fail(
					.typeCheckFailed,
					"Type check failed in assignment to \(name); expected \(types.name(of: constraint)) but got \(typeName(of: stored))"
				)
			}
		}
		heap.setField(container, ScalarLayout.value, stored)
	}
}
