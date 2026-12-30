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
	/// Number of `multi` calls answered from the table of earlier choices.
	public var multiCacheHits = 0
	/// Number of `multi` calls that had to walk the candidates, among the
	/// calls with few enough arguments to be remembered.
	public var multiCacheMisses = 0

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
	/// The failure on its way to a handler or to the host: described by the
	/// last ``fail(_:_:)`` or ``raise(_:_:)``, until a handler of the
	/// program takes it or native code does (``takeFault()``).
	public internal(set) var pendingFault: InternalFault?
	// The depth of the frame the pending failure was thrown in; -1 until
	// the failure has reached an interpreter loop.
	var pendingThrowDepth: Int
	// Set when a `return` that travelled through native code has ended the
	// frame an interpreter loop was entered for: the loop has nothing to
	// go on with, and leaves as if that frame had returned by itself.
	var returnEndedLoop: Bool
	// What kind of thing the pending failure is: the raw value of one
	// member of `ExceptionCategories`. `catch` unless a control routine
	// threw it.
	var pendingCategory: UInt32
	// Whether the frame that threw the pending failure can go on after the
	// instruction that threw. Decided when the first loop sees the failure;
	// a failure that has left the loop it was thrown in has lost the frame.
	var pendingResumable: Bool
	// The floor of the loop that has already looked for a handler of the
	// pending failure among its frames and found none; -1 while no loop
	// has. Valid only once a loop has seen the failure
	// (`pendingThrowDepth >= 0`).
	var pendingSearchedFloor: Int
	// Where the topmost frame was when the loop that ran it last gave a
	// failure up: what the leave actions of the frames given up next are
	// chosen by.
	var abandonedPC: UnsafePointer<UInt64>?
	// Set by a slow path of the loop that throws although the loop has
	// nothing to look for: it has already found that no frame of the loop
	// takes the pending failure, or the frame the loop was entered for has
	// ended by a failure of its leave actions. The loop then gives up
	// without looking again.
	var searchIsOver: Bool
	// The running handler block whose exception is being resumed, as an
	// index of the task's records; -1 when none is.
	var resumeRecord: Int
	// Set by `take` when it throws: what is pending is a value on its way
	// to the consumer of the producer that runs, kept in the slot of the
	// pending label. The loop that catches the throw suspends its task.
	// Which kind of handing over it is says whose value it is (`Taking`).
	var taking: Taking
	// Set when an iterator object gave no value because the list it reads
	// is being given one right now by code further down the native stack
	// (`reifyList`), not because the values have ended. Whoever takes the
	// values of a pending part through such an object clears it before
	// asking and looks at it when no value comes.
	var sourceIsBusy = false
	// Set by `asFailure` when native code throws what the program is to
	// get as a `Failure`: the loop that catches the throw makes the
	// `Failure` the result of the instruction, and goes on behind it.
	public internal(set) var failureIsPending = false
	/// The variables of the environment the program runs in, as the hash
	/// `%*ENV` starts out with them: asked once, when the program first
	/// names the variable. `nil` gives the program an empty one. Whoever
	/// sets the runtime up decides what the program gets to see.
	public var environmentProvider: (() -> [(name: String, value: String)])? = nil
	// Whether `%*ENV` has been filled from the provider.
	var environmentIsLoaded = false
	// The values made for operators named as routines (`&infix:<+>`), by
	// the number of the built-in routine: the permanent root of each.
	var operatorValues: [UInt32: RootIndex] = [:]
	// The producers (`gather`) of this runtime and the tasks they run on.
	let producers: ProducerRegistry
	// The types and native functions of control exceptions.
	var controlSupport: ControlSupport
	/// The native functions compiled code calls for steps that have no
	/// instruction.
	public internal(set) var intrinsics: CoreIntrinsics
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
	// The `Stash` of each package that was asked for one, by the name of
	// the package, each in a permanent root slot.
	var stashes: [Symbol: RootIndex]
	// What the compiler is told about the parameters of built-in routines.
	var routineSignatures: [NativeID: RoutineSignature]
	// The types that stand for built-in roles, by type number.
	var builtinRoles: [UInt32: BuiltinRole]
	// Types of the prelude that were said to do a built-in role; every
	// type that is or does one of them does the role.
	var builtinRoleDoers: [(type: TypeID, role: BuiltinRole)]
	// The types of the hashes that keep their keys as objects, by type
	// number, with the type their keys have to be of; the null type for
	// keys of any type.
	var objectHashKeyTypes: [UInt32: TypeID]
	// What makes a type one that narrows or coerces (`Int:D`, `Int(Str)`),
	// by type number; see `CoercionRecord`.
	var coercionRecords: [UInt32: CoercionRecord]
	// The same types by what they are made of, so that one is made once.
	var coercionIndex: [CoercionRecord: TypeID]
	// The type of iterator objects and the type whose type object ends an
	// iteration; null until `installCoreIterators` has run.
	var iteratorType = TypeID.null
	var iterationEndType = TypeID.null
	// The type of the iterator objects that can tell how many values they
	// have left without producing one; derived from the type above.
	var predictiveIteratorType = TypeID.null
	// The types `Array[T]` and `Hash[T]` by type number, with the type of
	// their elements, and the same types by base and element.
	var containerElementTypes: [UInt32: TypeID]
	var containerParameterizations: [UInt64: TypeID]
	// Those of them whose elements have to be instances, or type objects
	// (`Array[Str:D]`), by type number.
	var containerElementDefinedness: [UInt32: ParameterInfo.Definedness] = [:]
	// The objects being written out as text right now, the outermost
	// first, by their place, and whether a name was written for one in
	// the place of an element (`SelfReference.swift`).
	var writingObjects: [(place: Int64, isNamed: Bool)] = []
	// Types by name, for code that names a type instead of holding it: the
	// classes of exceptions, a type name given as a string.
	var typeNames: [Symbol: TypeID]
	// What runs when the program ends, in queueing order; each callable in
	// a permanent root slot.
	var endPhasers: [RootIndex]
	// True from the moment a unit starts the blocks that run before its
	// first statement until the last of them is done. A program that ends
	// in between never started, and runs nothing at its end.
	var runningInitPhasers = false

	/// The status the program asked to end with by calling `exit`; `nil`
	/// while it has not. Whoever runs a program clears it before the
	/// program starts and reads it when the program and its `END` blocks
	/// are done: an `exit` in an `END` block replaces an earlier status.
	public var exitStatus: Int?
	// What the modules loaded so far export, by module name: the name of
	// each routine and the permanent root slot of its closure. A module
	// that exports nothing has an empty list.
	var moduleExports: [String: [(name: String, root: RootIndex)]]
	// The two below are the last fields on purpose: what the interpreter
	// loop reads of the runtime keeps its place.
	/// The native functions compiled code calls for classes.
	public internal(set) var classIntrinsics: ClassIntrinsics
	// The names and the type the runtime keeps at hand for classes.
	var classSupport: ClassSupport
	/// The native functions compiled code calls for roles, mixins, subsets
	/// and the conditions of parameters. Behind everything the loop reads,
	/// like the two above.
	public internal(set) var roleIntrinsics: RoleIntrinsics
	// The named arguments of the native call that is running, see
	// `callNative(_:with:)`. Behind everything the loop reads too.
	@usableFromInline var nativeNamed = NativeNamedArguments()
	// What is kept for regexes and grammars: the type `Grammar` and the
	// automata of alternations. Behind everything the loop reads too.
	var regexSupport = RegexSupport()
	/// What whoever owns the runtime lets the program see of the world
	/// outside: see ``HostSettings``. Behind everything the loop reads too.
	public var host = HostSettings()
	/// Where the standard input of the program comes from: asked for the
	/// next piece of text whenever the program reads, `nil` at the end of
	/// the input. Without a provider the input is empty. The runtime knows
	/// nothing about the streams of the process.
	public var inputProvider: (() -> String?)? = nil
	// Whether `@*ARGS` has been filled from the settings of the host.
	var argumentsAreLoaded = false
	// The modules loaded so far and the directories `use lib` named; see
	// `Modules.swift`. Behind everything the loop reads too.
	var moduleRegistry = ModuleRegistry()
	/// The native functions compiled code calls for modules. Behind
	/// everything the loop reads too.
	public internal(set) var moduleIntrinsics = ModuleIntrinsics()
	/// The native functions compiled code calls to bind a value to a
	/// signature, to make a signature a value, and to bind a slice. Behind
	/// everything the loop reads too.
	public internal(set) var bindingIntrinsics = BindingIntrinsics()
	// Set by whoever throws something its caller can go on after
	// (`resumable`), and read once, by the loop that sees the throw first.
	// Every description of a new failure clears it. Behind everything the
	// loop reads too.
	var throwerResumes = false
	/// Whether a block run at the end of the last program failed; see
	/// ``runEndPhasers()``. Behind everything the loop reads too.
	public internal(set) var endPhasersFailed = false
	// The types `Backtrace` and `Backtrace::Frame`. Behind everything the
	// loop reads too.
	var backtraceSupport = BacktraceSupport()
	// The pending exception was thrown again by `.rethrow`: its first
	// throw is over, so it is too late to resume it. Set by `.rethrow`,
	// cleared with the pending failure and by every throw of an object.
	// Behind everything the loop reads too.
	var pendingRethrown = false
	// Where the exception thrown by code that ran while a unit was read
	// is kept, from the moment the compiler takes it until whoever turns
	// the failed compilation into an exception of the program asks for
	// it; nil until the first one. Behind everything the loop reads too.
	var compileTimeExceptionRoot: RootIndex?
	/// Set by ``junctionRefused(_:)`` when native code throws because it
	/// was handed a junction where it takes one value: the loop that
	/// catches the throw makes the call over for each value of the
	/// junction, and the junction of the results is the result of the
	/// instruction. Every description of a new failure clears it. Behind
	/// everything the loop reads too.
	public internal(set) var junctionIsPending = false
	// The type `Junction` and the code that makes a call over for each
	// value of one. Behind everything the loop reads too.
	var junctionSupport = JunctionSupport()
	// What a warning of native code is handed to its handlers with; see
	// `Warnings.swift`. Behind everything the loop reads too.
	var warningSupport = WarningSupport()
	/// How the infix operator of a symbol (`**`) groups its operands by
	/// the grammar, asked for an operator routine whose declaration does
	/// not say (``associativity(ofCallable:)``); `nil` for a symbol the
	/// grammar has no operator for. Set by whoever compiles for the
	/// runtime; without it every such routine groups to the left. Behind
	/// everything the loop reads too.
	public var infixAssociativity: ((String) -> RoutineAssociativity?)? = nil
	/// The generator behind `rand`, `pick` and `roll`; see
	/// ``RandomSource``. No snapshot carries it: it is seeded by `srand`
	/// or at its first use. The last field, so that it moves nothing the
	/// loop reads.
	public var random = RandomSource()
	/// What a call that goes on to the next routine in line needs; see
	/// ``DeferralSupport``. Behind every field the loop reads, like the
	/// one in front of it.
	var deferralSupport = DeferralSupport()
	/// The candidates the built-in routines were described with, by
	/// native function; see ``RoutineCandidates``. Filled while the
	/// library is installed, and read only where a program asks for the
	/// candidates of a routine or declares a `multi` under its name.
	var routineCandidates: [NativeID: RoutineCandidates] = [:]
	/// The part of the native stack an interpreter loop may be entered
	/// in; see ``NativeStackGuard``. Addresses of the thread the runtime
	/// was last asked on, measured when first needed and never part of a
	/// snapshot. Behind every field the loop reads.
	///
	/// Visible to inlined code of other modules, though not public: the
	/// library asks about the stack once per level of a structure it
	/// walks, and reads the two addresses itself instead of calling in.
	@usableFromInline var nativeStack = NativeStackGuard()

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
		RegexOpcode.verifyLayout()
		CodeEntry.verifyLayout()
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
		// A copy of the payload shares the buffers of the code, which
		// nothing writes once the code is assembled; the address of the
		// constant pool in it is set right by whoever places the copy.
		let codeKind = heap.registerPayloadKind(CodePayload.self, copy: Heap.sharingCopier(of: CodePayload.self))
		precondition(codeKind == PayloadKind.code, "the code payload has to be the second registered kind")
		// The representations recognized by their kind number alone.
		let bigIntKind = heap.registerRawKind()
		precondition(bigIntKind == PayloadKind.bigInt, "the big integer kind has to be the third registered kind")
		let rationalKind = heap.registerRawKind()
		precondition(rationalKind == PayloadKind.rational, "the rational kind has to be the fourth registered kind")
		let closureKind = heap.registerRawKind()
		precondition(closureKind == PayloadKind.closure, "the closure kind has to be the fifth registered kind")
		let dispatcherKind = heap.registerRawKind()
		precondition(dispatcherKind == PayloadKind.dispatcher, "the dispatcher kind has to be the sixth registered kind")
		let listKind = heap.registerRawKind()
		precondition(listKind == PayloadKind.list, "the list kind has to be the seventh registered kind")
		let bytesKind = heap.registerRawKind()
		precondition(bytesKind == PayloadKind.bytes, "the bytes kind has to be the eighth registered kind")
		let matchTargetKind = heap.registerRawKind()
		precondition(matchTargetKind == PayloadKind.matchTarget, "the match target kind has to be the ninth registered kind")
		let hashKind = heap.registerRawKind()
		precondition(hashKind == PayloadKind.hash, "the hash kind has to be the tenth registered kind")
		let pairKind = heap.registerRawKind()
		precondition(pairKind == PayloadKind.pair, "the pair kind has to be the eleventh registered kind")
		let junctionKind = heap.registerRawKind()
		precondition(junctionKind == PayloadKind.junction, "the junction kind has to be the twelfth registered kind")
		let complexKind = heap.registerRawKind()
		precondition(complexKind == PayloadKind.complex, "the complex kind has to be the thirteenth registered kind")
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
		pendingThrowDepth = -1
		returnEndedLoop = false
		pendingCategory = ExceptionCategories.catch.rawValue
		pendingResumable = false
		pendingSearchedFloor = -1
		abandonedPC = nil
		searchIsOver = false
		resumeRecord = -1
		taking = .nothing
		producers = ProducerRegistry()
		controlSupport = ControlSupport()
		intrinsics = CoreIntrinsics()
		classIntrinsics = ClassIntrinsics()
		classSupport = ClassSupport()
		roleIntrinsics = RoleIntrinsics()
		typeNames = [:]
		endPhasers = []
		exitStatus = nil
		moduleExports = [:]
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
		stashes = [:]
		routineSignatures = [:]
		builtinRoles = [:]
		builtinRoleDoers = []
		objectHashKeyTypes = [:]
		coercionRecords = [:]
		coercionIndex = [:]
		containerElementTypes = [:]
		containerParameterizations = [:]
		defineCoreTypes()
		installCoreMethods()
		installCoreOperators()
		installCoreCallables()
		installCoreControl()
		installCoreLists()
		installCoreExceptions()
		installCoreControlExceptions()
		installCoreHashes()
		installCoreProgram()
		installCoreVariables()
		installCoreLocalizers()
		installCoreRegexes()
		installCorePhasers()
		installCoreClasses()
		installLeaveCaller()
		installCoreSequences()
		installCoreFailures()
		installCoreHost()
		installCoreModules()
		installCoreCaptures()
		installCoreJunctions()
		defineBacktraceTypes()
		installCoreStashes()
		// What follows registers one type, `Variable` (among the support
		// of traits, which the support of phasers installs), and its
		// native functions come after every other: the numbers of the
		// types and native functions before stay as they are.
		installCoreBacktraces()
		installCorePhaserSupport()
		installCoreSubscripts()
		// Two types behind those, `Signature` and `HyperWhatever`, and
		// native functions behind every one before.
		installCoreBinding()
		// No type, and native functions behind all the others.
		installCoreAutothreading()
		installCoreLazySequences()
		installCoreLazyLists()
		installCoreCoercions()
		installCoreSameKindArray()
		installCoreReach()
		installCoreCoercionTypes()
		installCoreItemForms()
		installCoreParameterizedContainers()
		installCoreSlipParts()
		installCoreNilRefusals()
		// Two types behind every other of a new runtime, `Iterator` and
		// `IterationEnd`, and the native functions of their methods.
		installCoreIterators()
		// One native function behind those, and no type.
		installCoreAttributeContainers()
		installCoreAttributeTraits()
		// No type and no native function: code and a mark.
		installWarningSupport()
		// The native types by name, behind every other type, and their
		// native functions behind every other.
		installCoreNativeTypes()
		installCoreKeyedTypes()
		// Three routines and one method behind those, and no type.
		installCoreIteratorProtocol()
		// Behind those, and with no type: the routine that asks for the
		// associativity of an operator,
		installCoreAssociativity()
		// the routines that reach an element to store into it, and the one
		// that asks which loop phasers a block has.
		installCoreSubscriptStores()
		installCoreLoopPhaserMarks()
		// and the two routines of the arrays of native types.
		installCorePackedArrays()
		// and those of subscripts with several dimensions and of arrays
		// with a fixed shape.
		installCoreDimensions()
		// Behind those, and with no type: the routines the start of a
		// routine calls for its parameters, and the one of code that is
		// still to be written.
		installCoreParameterSupport()
		// Behind those, and with no type: the routines of a call that
		// goes on to the next routine in line, and the code it goes
		// through.
		installCoreRedispatch()
		// One type behind every other of a new runtime, the handle of a
		// wrapper, and the native functions of wrapping behind all others.
		installCoreWrapping()
		// And one more type, `Proxy`, with its constructor.
		installCoreProxies()
		// The routine a `multi` declaration in an expression is read by.
		installCoreBuiltinCandidates()
		// No type and no native function: one name, and a root source
		// behind that of the producers.
		installCoreFinalization()
		// The native functions that change a type after its declaration.
		installCoreAugmentation()
		// Three native functions behind all others, and no type: the
		// constructor every class inherits and what goes with it.
		installCoreConstruction()
		// Native functions alone, behind all others: private methods and
		// the forms of a method call.
		installCorePrivateMethods()
		installCoreMethodForms()
		installCoreSubmethods()
		installCoreFallbacks()
		installCoreSelfItems()
		installCoreEnumerations()
		installCoreAttributeForms()
		installCoreRoleParents()
		// One native function more: what a fresh mixin is asked last.
		installCoreMixinConstruction()
		// No type and no native function: one kind of payload, behind
		// those the core has registered so far.
		installCoreSlotExtensions()
		// The remaining kinds of metaobject, one routine and the methods
		// of an attribute object that bind and build, behind all others.
		installCoreMetaObjects()
		// The methods of the metaobject that build a type, last of all.
		installCoreBuiltTypes()
		// One native function more: what the body of a role hands an
		// exception of its statements to.
		installCoreRoleInstantiation()
		// And `.^mro` of a role, which a role does not have.
		installCoreRoleOrders()
		// The routines that reach a variable of a package by name while
		// the program runs, and what a `Stash` shows itself as.
		installCorePackageStores()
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
		if !stashes.isEmpty, let settled = settledPackageVariable(name, symbol) {
			// The package has a `Stash`, which says what the name stands
			// for: a key may have been bound, stored or removed there.
			return settled
		}
		if let slot = globals[symbol] {
			return heap.permanentRoot(slot)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: name)
		heap.protect(.object(descriptor))
		// The sigil decides what the variable is: an array, a hash, or a
		// container for one value.
		let container: Value
		if name.hasPrefix("@") {
			container = makeArray(descriptor: descriptor)
		} else if name.hasPrefix("%") {
			container = makeHash(descriptor: descriptor)
		} else {
			container = makeScalar(descriptor: descriptor)
		}
		globals[symbol] = heap.addPermanentRoot(container)
		if !stashes.isEmpty {
			showPackageVariable(name, container)
		}
		return container
	}

	// MARK: Types

	/// Defines a type and allocates its type object.
	///
	/// - Parameters:
	///   - name: The name of the type.
	///   - parents: The direct parents in declaration order.
	///   - isFoundByName: Whether the name stands for the type from now
	///     on wherever a type is looked up by name. False leaves the table
	///     of names as it is: the type has the name, and only whoever holds
	///     its identifier or its type object reaches it.
	/// - Returns: The identifier of the new type.
	/// - Throws: ``TypeDefinitionError``.
	public mutating func defineType(name: String, parents: [TypeID], isFoundByName: Bool = true) throws -> TypeID {
		let id = try types.define(name: name, parents: parents)
		// The record exists before its type object does; the root scan copes
		// with the null reference it sees if this allocation collects.
		let object = heap.allocate(type: id, flags: .typeObject)
		types.setTypeObject(object, of: id)
		if isFoundByName {
			let symbol = symbols.intern(name)
			typeNames[symbol] = id
		}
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
		defineCoreType("Block", parents: [.code], as: .block)
		defineCoreType("Routine", parents: [.block], as: .routine)
		defineCoreType("Sub", parents: [.routine], as: .sub)
		defineCoreType("List", parents: [.cool], as: .list)
		defineCoreType("Array", parents: [.list], as: .array)
		defineCoreType("Slip", parents: [.list], as: .slip)
		defineCoreType("RakuKit::Storage", parents: [.mu], as: .storage)
		defineCoreType("Exception", parents: [.any], as: .exception)
		defineCoreType("X::AdHoc", parents: [.exception], as: .adHoc)
		defineCoreType("Method", parents: [.routine], as: .method)
		defineCoreType("Regex", parents: [.method], as: .regex)
		defineCoreType("Match", parents: [.cool], as: .match)
		defineCoreType("Map", parents: [.cool], as: .map)
		defineCoreType("Hash", parents: [.map], as: .hash)
		defineCoreType("Pair", parents: [.any], as: .pair)
		defineCoreType("CallFrame", parents: [.any], as: .callFrame)
		defineCoreType("Label", parents: [.any], as: .label)
		defineCoreType("Seq", parents: [.cool], as: .seq)
		defineCoreType("Range", parents: [.cool], as: .range)
		defineCoreType("Whatever", parents: [.any], as: .whatever)
		defineCoreType("RakuKit::ForIterator", parents: [.mu], as: .forIterator)
		defineCoreType("Failure", parents: [.nilType], as: .failure)
		defineCoreType("Complex", parents: [.cool], as: .complex)
		defineCoreType("Submethod", parents: [.routine], as: .submethod)

		core.nilObject = types.typeObject(of: .nilType)
		core.anyObject = types.typeObject(of: .any)
		// The star is a value like any other: defined, and the same object
		// wherever it is written.
		let star = heap.allocate(type: .whatever)
		_ = heap.addPermanentRoot(.object(star))
		core.whateverInstance = star
		let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: "")
		_ = heap.addPermanentRoot(.object(descriptor))
		core.defaultDescriptor = descriptor

		// The slot exists from the start, so that describing a failure
		// never has to allocate one.
		core.pendingException = heap.addPermanentRoot(.absent)
		core.pendingLabel = heap.addPermanentRoot(.absent)
		core.pendingOrigin = heap.addPermanentRoot(.absent)

		// Not `unconstrained`, although it accepts everything: that keeps
		// the inline path of an assignment away from a container that has
		// to be put into its array first.
		let vivify = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: "")
		heap.setAux(of: vivify, to: DescriptorFlags([.rw, .vivifying]).rawValue)
		_ = heap.addPermanentRoot(.object(vivify))
		core.vivifyDescriptor = vivify

		// Accepts everything and cannot be assigned to.
		let item = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: "", isRW: false)
		_ = heap.addPermanentRoot(.object(item))
		core.itemDescriptor = item

		// The same, for an element bound to a value; the failure of an
		// assignment tells the two apart.
		let boundValue = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: "", isRW: false)
		_ = heap.addPermanentRoot(.object(boundValue))
		core.boundValueDescriptor = boundValue

		let empty = makeEmptyList(type: .slip)
		_ = heap.addPermanentRoot(empty)
		core.emptySlip = empty.ref
	}

	// The `item` instruction for a positional value: a read-only container
	// around it. `source` is where the value came from; when that is
	// already such a container, it is the answer. The value is reachable
	// from the register the instruction read, so the allocation is safe.
	@inline(never)
	mutating func makeItem(_ source: Value, holding value: Value) -> Value {
		if source.isContainer && heap.field(source.ref, ScalarLayout.descriptor).ref == core.itemDescriptor {
			return source
		}
		let container = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
		heap.setField(container, ScalarLayout.value, value)
		heap.setField(container, ScalarLayout.descriptor, .object(core.itemDescriptor))
		return .container(container)
	}

	// Everything the `item` instruction does not decide in the loop. A
	// junction comes here beside the values that can be walked, so that
	// the loop has one test for all that is not the plain case. It is one
	// value and needs no container; but a parameter that takes a single
	// value (`mode` is `ItemMode.refusingJunctions`) does not take it, and
	// the throw lets the call the frame belongs to be made over, once for
	// each value of the junction (`deliverAutothreaded`).
	@inline(never)
	mutating func makeItem(_ source: Value, holding value: Value, mode: Int) throws(Raise) -> Value {
		if heap.isJunction(value) {
			if mode == ItemMode.refusingJunctions {
				throw junctionRefused(value)
			}
			return value
		}
		if value.isObject && heap.header(of: value.ref).payloadKind.raw == PayloadKind.junction.raw {
			// The type object `Junction`: one value, which a parameter
			// that takes an `Any` does not take, and which there is
			// nothing to make the call over for.
			if mode == ItemMode.refusingJunctions {
				throw bindingTypeFailure("<anon>", expected: types.name(of: .any), type: .any, value)
			}
			return value
		}
		return makeItem(source, holding: value)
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
		guard findMethod(names.gist, on: subject).isPresent else {
			// Without the method, the values whose text the core knows
			// itself are still shown.
			if heap.isInteger(subject) && !subject.isBool {
				return "\(name) (\(intDecimalString(subject)))"
			}
			if heap.isStr(subject) {
				return "\(name) (\(heap.string(of: subject)))"
			}
			return name
		}
		guard let answer = try? callMethod(names.gist, on: subject) else {
			// A failed `gist` must not replace the failure being reported.
			clearPendingFailure()
			return name
		}
		let text = heap.decont(answer)
		return heap.isStr(text) ? "\(name) (\(heap.string(of: text)))" : name
	}

	/// `Nil` as a value.
	@inlinable @inline(__always)
	public var nilValue: Value { .object(core.nilObject) }

	/// `Empty` as a value: the `Slip` without elements, which is what a
	/// conditional gives when none of its branches ran.
	@inlinable @inline(__always)
	public var emptyValue: Value { .object(core.emptySlip) }

	// Failures and exceptions are in `Exceptions.swift`.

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
	/// Always inlined, in other modules as well: called as an ordinary
	/// function it is handed a copy of the whole runtime structure, which
	/// costs more than the lookup. What is left at the place of the call is
	/// two reads of the heap and the lookup in the type table.
	///
	/// - Returns: The entry, or ``MethodEntry/absent``.
	@inlinable @inline(__always)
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
			// A native method called by native code: the way the text
			// of a list asks each element for its own, level by level,
			// with no frame of the program in between.
			try requireNativeStack()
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
			return try callMissingMethod(name, on: receiver, arguments, named: [])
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
	///   - definedness: Whether a value has to be an instance (`:D`) or a
	///     type object (`:U`) on top of having the type. The default value
	///     is not checked here: a container whose default does not pass
	///     holds it until something is assigned, and assigning `Nil` to it
	///     fails.
	/// - Returns: The descriptor object; the caller roots it.
	public mutating func makeDescriptor(
		constraint: TypeID,
		defaultValue: Value,
		name: String,
		isRW: Bool = true,
		definedness: ParameterInfo.Definedness = .any
	) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Two allocations follow, and each of them can collect: the default
		// value has to survive both, the name string the second one.
		heap.protect(defaultValue)
		let nameValue = heap.makeStr(name)
		heap.protect(nameValue)
		var flags: DescriptorFlags = isRW ? [.rw] : []
		switch definedness {
		case .any:
			if constraint == .mu {
				flags.insert(.unconstrained)
			}
		case .defined:
			flags.insert(.definite)
		case .undefined:
			flags.insert(.undefinite)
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

	/// Tells whether a value, outside of a container, is an object whose
	/// class says what an assignment to it means: one with a method
	/// `STORE` written in the language. A variable that stands for such an
	/// object (`my %h is SetHash`) is assigned to through that method.
	@inline(never)
	mutating func storesItself(_ target: Value) -> Bool {
		guard target.isObject, heap.isDefined(target) else {
			return false
		}
		return findMethod(symbols.intern("STORE"), on: target).kind == .code
	}

	// The assignment to a list or a hash of a class that says itself what
	// an assignment to its objects means: its method `STORE` is given the
	// value. False, with nothing done, for every other target, and for
	// the object whose own `STORE` is going on to the built-in one. Asked
	// only of an object of a type beyond the first numbers, which no
	// plain array or hash is.
	@inline(never)
	mutating func storeThroughMethod(_ value: Value, to target: Value) throws(Raise) -> Bool {
		guard heap.isList(target) || heap.isHash(target), target.ref != deferralSupport.bypassedReceiver, storesItself(target) else {
			return false
		}
		_ = try callMethod(symbols.intern("STORE"), on: target, [value])
		return true
	}

	/// Assigns a value to a target: a container, an array, or a list of
	/// targets.
	///
	/// For a container, `Nil` restores the default value of the
	/// declaration. Any other value is checked against the type constraint,
	/// unless the constraint is `Mu`, and stored without its own container.
	///
	/// An array is given new elements: those of the value when the value is
	/// positional and not in a container, the value itself otherwise. A
	/// list hands the elements of the value out to its own elements in
	/// order, each of which has to be a target itself; the right side is
	/// read completely before anything is stored. A hash is given new keys
	/// and values: those of the pairs and hashes in the value, and what is
	/// neither is a key followed by its value.
	///
	/// - Parameters:
	///   - value: The value to assign.
	///   - target: A container reference, an array, a hash, or a list.
	/// - Throws: ``Raise`` when the target cannot be assigned to or a value
	///   fails a type check.
	public mutating func assign(_ value: Value, to target: Value) throws(Raise) {
		guard target.isContainer else {
			if target.isObject, heap.typeID(of: target).raw > TypeID.failure.raw, try storeThroughMethod(value, to: target) {
				return
			}
			if heap.isList(target) {
				if heap.isArray(target) {
					try arrayStore(target.ref, from: value)
				} else {
					try listAssign(target.ref, from: value)
				}
				return
			}
			if heap.isHash(target) {
				if isImmutableMap(target.ref) {
					throw immutableMapAssignment(target)
				}
				try hashAssign(target.ref, from: value)
				return
			}
			if isFailure(target) && !isHandled(target) {
				// What was to be assigned to could not be found: the
				// reason is worth more than "immutable Failure".
				throw raise(failure: target)
			}
			if heap.isJunction(target) && holdsOnlyContainers(target.ref) {
				// The elements a junction of keys or indices stands for:
				// each of them is assigned to.
				try assignToEach(of: target, value)
				return
			}
			if storesItself(target) {
				// An object that says itself what an assignment to it
				// means: its method `STORE` is given the value.
				_ = try callMethod(symbols.intern("STORE"), on: target, [value])
				return
			}
			// A type object says that it is one.
			if target != nilValue, target.isObject, heap.header(of: target.ref).isTypeObject {
				throw fail(.readOnlyAssignment, "Cannot modify an immutable '\(typeName(of: target))' type object")
			}
			// `Nil` is what an element that is not there reads as; it is
			// named without the form a value is shown in.
			let shown = target == nilValue ? "Nil value" : describeForMessage(target)
			throw fail(.readOnlyAssignment, "Cannot modify an immutable \(shown)")
		}
		if target.isProxy {
			// The code of the proxy is told; what a container on the
			// right holds is what is stored.
			try storeProxy(target.ref, value)
			return
		}
		let container = target.ref
		var descriptor = heap.field(container, ScalarLayout.descriptor).ref
		var flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		// The common stores into a natively typed variable, first: a small
		// `Int` into an `int`, a `Num` into a `num`. The inline path of the
		// instruction passes such a variable by, so this is its short way.
		if flags.rawValue == DescriptorFlags.rw.rawValue | DescriptorFlags.nativeInt.rawValue {
			if value.isInt {
				heap.setField(container, ScalarLayout.value, value)
				return
			}
		} else if flags.rawValue == DescriptorFlags.rw.rawValue | DescriptorFlags.nativeNum.rawValue {
			if value.isNum {
				heap.setField(container, ScalarLayout.value, value)
				return
			}
		}
		// A container that stands for an element that does not exist yet is
		// checked against the element descriptor of its owner, the one it
		// will have as the element. It is put into the owner only once the
		// value has been accepted: a failed assignment leaves the array or
		// the hash as it was.
		let isVivifying = flags.contains(.vivifying)
		if isVivifying {
			if let element = packedReferenceTarget(container) {
				// The stand-in of an element of an array without
				// containers: the array takes the value, at once. A small
				// `Int` or a `Num` into an element there is of an array
				// of full machine words is stored here, in line; what
				// the array holds then is the value itself.
				let storage = heap.field(element.array, ListLayout.storage)
				if storage.isObject, element.index >= 0,
					element.index < Int(heap.field(element.array, ExtendedListLayout.count).intValue)
				{
					let cell = heap.header(of: storage.ref)
					if cell.fieldCount == 0 {
						let place = (element.index &+ Int(heap.field(element.array, ExtendedListLayout.start).intValue)) &<< 3
						if value.isInt, cell.aux == UInt16(ParameterInfo.Native.int.rawValue) {
							heap.payloadPointer(storage.ref).storeBytes(of: value.intValue, toByteOffset: place, as: Int64.self)
							heap.setField(container, ScalarLayout.value, value)
							return
						}
						if value.isNum, cell.aux == UInt16(ParameterInfo.Native.num.rawValue) {
							heap.payloadPointer(storage.ref).storeBytes(of: value.numValue, toByteOffset: place, as: Double.self)
							heap.setField(container, ScalarLayout.value, value)
							return
						}
					}
				}
				do {
					try storeThroughPackedReference(value, container, element.array, at: element.index)
				} catch {
					throw nativeElementRefused(error, value, container, heap.field(element.array, ListLayout.descriptor).ref)
				}
				return
			}
			descriptor = vivifierDescriptor(container)
			flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		}
		// The container of an attribute that has never been given a value
		// carries a descriptor that says so. The assignment is judged by
		// the descriptor the attribute was declared with, which the
		// container takes once the value has been accepted.
		var settled = ObjRef.null
		if flags.contains(.uninitialized) {
			settled = heap.field(descriptor, DescriptorLayout.settled).ref
			descriptor = settled
			flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		}
		guard flags.contains(.rw) else {
			if descriptor == core.boundValueDescriptor {
				// An element that was bound to a value.
				throw raise(.adHoc, "Cannot assign to an immutable value")
			}
			throw raise(.adHoc, "Cannot assign to a readonly variable or a value")
		}
		if !flags.isDisjoint(with: .native) {
			// A natively typed variable takes a value of exactly its kind,
			// and has no default to go back to.
			do {
				if isVivifying {
					// An element of a native array that does not exist yet:
					// it has to be put into the array as well.
					try assignNativeElement(value, to: container, flags)
				} else if !flags.isDisjoint(with: .nativeSized) {
					// One with a size takes what is left of the value.
					try assignSized(value, to: container, nativeType(of: flags))
				} else {
					let unboxed = try unbox(heap.decont(value), as: nativeType(of: flags))
					heap.setField(container, ScalarLayout.value, unboxed)
				}
			} catch {
				throw nativeElementRefused(error, value, container, descriptor)
			}
			if !settled.isNull {
				// A natively typed attribute has been given a value now,
				// a zero included.
				heap.setField(container, ScalarLayout.descriptor, .object(settled))
			}
			return
		}
		var stored = heap.decont(value)
		if stored == nilValue {
			stored = heap.field(descriptor, DescriptorLayout.defaultValue)
			if !flags.isDisjoint(with: .asksDefinedness) {
				// The default is what is stored, and it has to pass like
				// any other value: a variable that takes only instances
				// and has no default of its own cannot take `Nil`.
				try checkDefinedness(of: stored, descriptor, flags)
			}
			if !coercionRecords.isEmpty, !flags.contains(.unconstrained) {
				// A coercion that ends in an instance (`Int:D()`) has no
				// default it could go back to.
				try refuseDefault(stored, ofCoercion: descriptor)
			}
		} else if !flags.contains(.unconstrained) {
			if !flags.isDisjoint(with: .asksDefinedness) {
				try checkDefinedness(of: stored, descriptor, flags)
			}
			let constraint = heap.typeID(of: heap.field(descriptor, DescriptorLayout.constraint))
			// No value has a subset as its type, so a variable typed with
			// one always comes this way, and the subset is asked on a slow
			// path of its own, which runs its condition.
			if !types.isSubtype(heap.typeID(of: stored), of: constraint) {
				// A constraint that narrows or coerces (`Int:D`, `Int(Str)`,
				// a subset of one) says itself what is stored; absent
				// for every other constraint.
				var coerced = Value.absent
				if !coercionRecords.isEmpty {
					coerced = try assignedThroughCoercion(stored, constraint, to: container, descriptor, settled)
				}
				if !coerced.isAbsent {
					stored = coerced
				} else if try !assignedBelongsToSubset(stored, constraint, to: container, descriptor, settled) {
					if flags.contains(.coercing) {
						// The variable makes a value of its type out of this
						// one; a slow path of its own, which runs a method.
						try assignCoerced(stored, to: container, descriptor)
						return
					}
					throw assignmentTypeFailure(stored, descriptor, constraint)
				}
			}
		}
		if isVivifying {
			if try attachVivifier(container, keeping: stored) {
				// The class of the owner stored the value, and the
				// container already reads as what the class answered.
				return
			}
		}
		if !settled.isNull {
			heap.setField(container, ScalarLayout.descriptor, .object(settled))
		}
		heap.setField(container, ScalarLayout.value, stored)
	}

	// The first assignment to a container that stands for a missing
	// element of an array of native elements: the value is cut down to the
	// type of the elements, and only when it has been accepted does the
	// container become the element. `flags` are those of the element
	// descriptor of the array. Kept out of line: natively typed variables
	// come past the test in front of it and never in here.
	@inline(never)
	mutating func assignNativeElement(_ value: Value, to container: ObjRef, _ flags: DescriptorFlags) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.container(container))
		if let target = packedReferenceTarget(container) {
			// The stand-in of an element of an array without containers:
			// the array takes the value.
			heap.protect(value)
			try storeThroughPackedReference(value, container, target.array, at: target.index)
			return
		}
		let native = nativeType(of: flags)
		let stored: Value
		if !flags.isDisjoint(with: .nativeSized) {
			stored = heap.keep(try narrow(heap.decont(value), to: native))
		} else {
			stored = heap.keep(try unbox(heap.decont(value), as: native))
		}
		if try attachVivifier(container, keeping: stored) {
			return
		}
		heap.setField(container, ScalarLayout.value, stored)
	}

	// The failure of an assignment of a value that the constraint of the
	// container does not take. `stored` is the content of what was
	// assigned, which the caller keeps alive.
	@inline(never)
	mutating func assignmentTypeFailure(_ stored: Value, _ descriptor: ObjRef, _ constraint: TypeID) -> Raise {
		let name = heap.string(of: heap.field(descriptor, DescriptorLayout.name))
		let shown = describeAsWritten(stored, expected: constraint)
		// The descriptor of an array or a hash, a variable or an
		// attribute, is that of its elements, and carries its name.
		let place = name.hasPrefix("@") || name.hasPrefix("%") ? "for an element of" : "in assignment to"
		var message = "Type check failed \(place) \(name); expected \(types.name(of: constraint)) but got \(shown)"
		if isFailure(stored) && !isHandled(stored) {
			// A failure nobody looked at is what went wrong first.
			markHandled(stored)
			message = "Earlier failure:\n " + failureText(stored) + "Final error:\n " + message
		}
		guard types.classInfo(defineExceptionType(.typeCheckAssignment)) != nil else {
			return fail(.typeCheckFailed, message)
		}
		// The class is declared in Raku: its attributes hold what was
		// assigned, what was expected and the name.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(stored)
		heap.protect(.object(descriptor))
		let symbol = heap.keep(heap.makeStr(name))
		let made = heap.keep(
			makeException(
				.typeCheckAssignment,
				message: message,
				fields: [
					(name: "got", value: stored),
					(name: "expected", value: .object(types.typeObject(of: constraint))),
					(name: "symbol", value: symbol),
				]
			))
		return raise(exception: made)
	}

	// What a variable declared with `:D` or `:U` asks of a value on top
	// of its type: an instance, or a type object. `stored` is the content
	// of what was assigned, or the default of the descriptor, and stays
	// alive through its owner. Nothing is stored when this throws.
	@inline(never)
	mutating func checkDefinedness(of stored: Value, _ descriptor: ObjRef, _ flags: DescriptorFlags) throws(Raise) {
		let wantsInstance = flags.contains(.definite)
		// A `Failure` is an instance here, as it is to a parameter.
		if heap.isInstance(stored) == wantsInstance {
			return
		}
		let constraint = heap.typeID(of: heap.field(descriptor, DescriptorLayout.constraint))
		let name = heap.string(of: heap.field(descriptor, DescriptorLayout.name))
		let shown = describeAsWritten(stored, expected: constraint)
		var message = "Type check failed in assignment to \(name); expected \(types.name(of: constraint)):\(wantsInstance ? "D" : "U") but got \(shown)"
		if wantsInstance {
			message += " (perhaps Nil was assigned to a :D which had no default?)"
		}
		guard types.classInfo(defineExceptionType(.typeCheckAssignment)) != nil else {
			throw fail(.typeCheckFailed, message)
		}
		// The class is declared in Raku: its attributes hold what was
		// assigned, what was expected and the name.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(stored)
		let symbol = heap.keep(heap.makeStr(name))
		let made = heap.keep(
			makeException(
				.typeCheckAssignment,
				message: message,
				fields: [
					(name: "got", value: stored),
					(name: "expected", value: .object(types.typeObject(of: constraint))),
					(name: "symbol", value: symbol),
				]
			))
		throw raise(exception: made)
	}
}
