// Variables beyond the lexical ones: dynamic variables, package variables,
// natively typed variables, and what compiled code calls to bind an element,
// to ask whether one exists, and to call a method by a name computed at run
// time. The signatures of built-in routines, for the checks the compiler
// makes on calls, are here too.
//
// Dynamic variables. A variable with the twigil `*` is a lexical variable of
// the code that declares it, in a register like any other; that code reads
// and writes it without any search. In addition the code object lists it
// (`DynamicInfo`): its name, its register and the range of instructions of
// its scope. Code that names a dynamic variable it does not declare itself
// asks the runtime, which walks the frames of the callers, nearest first,
// and takes the first variable of that name that is in scope at the position
// its frame is at. Nothing is pushed or popped when a scope is entered or
// left, so a scope that is left by an exception needs no cleaning up, and a
// program without dynamic variables pays nothing. After the frames come the
// variables of the package `GLOBAL` under the name without the twigil.
//
// The position of a frame is known from the return address of the frame
// above it. A frame that waits in a native function has none written down;
// for such a frame the register is trusted when it holds a variable declared
// under the name asked for.
//
// Natively typed variables. `my int $x` is a container like that of any
// variable, with a descriptor that says so: it starts with the zero of its
// type and takes only a value of exactly that kind, which every assignment
// checks. The value in it is an ordinary `Int`, `Num` or `Str`. Closures
// therefore capture such a variable like any other, and every operator works
// on its content unchanged. What this representation does not give is
// arithmetic that wraps at 64 bits: a result that does not fit fails when it
// is assigned back.

extension DescriptorFlags {
	/// The container belongs to a variable declared `int`: it takes an
	/// `Int` that fits in 64 bits, and nothing else.
	public static let nativeInt = DescriptorFlags(rawValue: 1 << 3)
	/// The container belongs to a variable declared `num`: it takes a
	/// `Num`, and nothing else.
	public static let nativeNum = DescriptorFlags(rawValue: 1 << 4)
	/// The container belongs to a variable declared `str`: it takes a
	/// string, and nothing else.
	public static let nativeStr = DescriptorFlags(rawValue: 1 << 5)

	// Any of the three.
	static let native: DescriptorFlags = [.nativeInt, .nativeNum, .nativeStr]

	// The size of a native type that cuts down what it is given
	// (`NativeTypes.swift`), beside one of the kinds above: two bits for
	// the width (8, 16 and 32 bits; both for 32) and one for an integer
	// without a sign. A descriptor with any of them is never the exact
	// pattern the short ways of `int` and `num` look for, so every store
	// into such a variable takes the full way.
	static let nativeWidth8 = DescriptorFlags(rawValue: 1 << 10)
	static let nativeWidth16 = DescriptorFlags(rawValue: 1 << 11)
	static let nativeWidth32: DescriptorFlags = [.nativeWidth8, .nativeWidth16]
	static let nativeUnsigned = DescriptorFlags(rawValue: 1 << 12)
	static let nativeSized: DescriptorFlags = [.nativeWidth8, .nativeWidth16, .nativeUnsigned]

	/// The container turns a value that is not of its type into one that
	/// is, by calling the method named in ``DescriptorLayout/coercion`` on
	/// the value (`my IO() $x`). Such a descriptor is never
	/// `unconstrained`, so the inline path of an assignment leaves the
	/// container to the full one.
	public static let coercing = DescriptorFlags(rawValue: 1 << 7)
}

extension DescriptorLayout {
	/// Only in a descriptor marked ``DescriptorFlags/coercing``: the name
	/// of the method that makes a value of the constraint's type, a
	/// string object.
	@inlinable @inline(__always)
	public static var coercion: Int { 3 }

	/// Number of fields of a descriptor marked
	/// ``DescriptorFlags/coercing``.
	@inlinable @inline(__always)
	public static var coercingFieldCount: Int { 4 }
}

extension ExceptionName {
	/// `X::Dynamic::NotFound`.
	public static let dynamicNotFound = ExceptionName("X::Dynamic::NotFound")
	/// `X::Bind`.
	public static let bind = ExceptionName("X::Bind")
}

/// What the compiler knows about the parameters of a built-in routine: just
/// enough to tell, while compiling, that a call can never work.
///
/// A built-in is a native function and binds no signature; the description
/// is data given beside its registration, and optional: the calls of a
/// routine without one are not checked while compiling.
///
/// ```swift
/// runtime.registerRoutine("defined", defined)
/// runtime.declareSignature(of: "defined", RoutineSignature("(Mu, *%)", required: 1, most: 1))
/// ```
public struct RoutineSignature: Sendable, Equatable {
	/// The signature as the failure of a call shows it, parentheses
	/// included: `(Mu, *%)`.
	public var shown: String
	/// The fewest positional arguments the routine takes.
	public var required: Int
	/// The most positional arguments it takes; `nil` for no limit.
	public var most: Int?
	/// The parameters one by one, in the order of the signature, for a
	/// routine that says more than how many arguments it takes; empty
	/// when it does not. They are what the signature of the routine as a
	/// value is made of (``Runtime/makeSignatureDescriptor(name:parameters:returnType:)``),
	/// and what a call written with arguments of known types is checked
	/// against while a program is compiled.
	public var parameters: [ParameterInfo]

	/// Describes the parameters of a built-in routine.
	public init(_ shown: String, required: Int, most: Int?, parameters: [ParameterInfo] = []) {
		self.shown = shown
		self.required = required
		self.most = most
		self.parameters = parameters
	}
}

// The built-in roles that stand in as types, see `Runtime.typeConforms`.
enum BuiltinRole {
	case numeric
	case real
	case stringy
	case positional
	case associative
	case callable
	case iterable
	case rational
}

/// The native functions compiled code calls for variables and elements.
enum CoreVariables {
	// Gives a variable that holds nothing yet an array to hold, before a
	// method that adds elements is called on it. One argument, as it is;
	// returns it. Anything but a container with undefined content is left
	// alone.
	static func vivifyArray(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "vivify-array", &runtime)
		let target = arguments[0]
		if target.isContainer {
			let content = runtime.heap.decont(target)
			if !runtime.heap.isDefined(content) && content != runtime.nilValue {
				// Of the type the variable is held to, when that is an
				// array with typed elements (`my Array[Int] $u`).
				let scope = runtime.heap.openScope()
				defer { runtime.heap.closeScope(scope) }
				let array = runtime.heap.keep(runtime.vivifiedContent(for: target, positional: true))
				try runtime.assign(array, to: target)
			}
		}
		return target
	}

	// The result of arithmetic on native integers, brought back into 64
	// bits: what is left of the exact result when everything above bit 63
	// is cut off. One argument, the exact result; any value that is not an
	// `Int` too long for 64 bits is returned as it is.
	//
	// Addition, subtraction, multiplication and powers of integers all
	// give, cut off like this, what the same operation gives on machine
	// integers that wrap around.
	static func wrapInt(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "wrap-int", &runtime)
		let value = runtime.heap.decont(arguments[0])
		guard runtime.heap.isBigInt(value) else {
			return value
		}
		let view = runtime.heap.bigIntView(value)
		let low = view.count > 0 ? view.limbs[0] : 0
		// The limbs are the magnitude; a number below zero is the two's
		// complement of it.
		return .int(Int64(bitPattern: view.isNegative ? 0 &- low : low))
	}

	// Finds a dynamic variable the running code does not declare itself.
	// One argument: the symbol of the name with sigil and twigil, as an
	// `Int`. Returns what the variable stands for, as it is.
	static func dynamicVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1, arguments[0].isInt, let name = UInt32(exactly: arguments[0].intValue) else {
			throw runtime.fail(.invalidOperand, "dynamic-variable needs the symbol of a name")
		}
		let found = runtime.findDynamicVariable(name)
		if !found.isAbsent {
			return found
		}
		// A variable of the package `GLOBAL`, under the name without the
		// twigil. Looking does not create it.
		let text = runtime.symbols.name(of: Symbol(id: name))
		var plain = text
		if plain.count >= 2 {
			plain.remove(at: plain.index(after: plain.startIndex))
		}
		if plain == "%ENV" {
			// The environment exists without anybody having made it.
			return runtime.environmentHash()
		}
		if plain == "@ARGS" {
			// So do the arguments of the program.
			return runtime.argumentsArray()
		}
		if let global = runtime.knownGlobalVariable(plain) {
			return global
		}
		// Behind `GLOBAL` comes the package of the process: what a
		// program put there, and the variables of the process (`$*CWD`,
		// `$*PROGRAM`, …), which are made the first time they are named.
		let ofProcess = try runtime.processPackageVariable(plain, dynamic: name, makes: false)
		if !ofProcess.isAbsent {
			return ofProcess
		}
		// A value the program can ask about (`$*FOO // 42`), which throws
		// where it is used; an assignment to it throws the same error.
		throw runtime.asFailure(runtime.raise(.dynamicNotFound, "Dynamic variable \(text) not found"))
	}

	// `target[index] := value`. Three arguments, as they are. The slot of
	// the element becomes the value itself: a container makes the element
	// that variable, anything else an element that cannot be assigned to.
	static func bindPosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "bind-position", &runtime)
		if runtime.classSupport.subscriptMethodCount != 0, try runtime.bindThroughMethod(arguments, positional: true) {
			return arguments[2]
		}
		if runtime.isTwoStars(runtime.heap.decont(arguments[1])) {
			// `**` out of a variable: no one element to bind.
			throw runtime.bindSliceFailure(arguments[0], zen: false)
		}
		let place = try runtime.elementPlace(arguments[1], in: arguments[0])
		guard place.position >= 0 else {
			throw runtime.indexOutOfRange(place, ofItem: false)
		}
		let position = Int(place.position)
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var object = runtime.heap.decont(arguments[0])
		if arguments[0].isContainer && !runtime.heap.isDefined(object) && object != runtime.nilValue {
			// A variable that holds nothing yet gets an array to hold the
			// element.
			object = runtime.heap.keep(runtime.makeArray())
			try runtime.assign(object, to: arguments[0])
		}
		guard runtime.heap.isArray(object) else {
			throw runtime.raise(.bind, "Cannot use bind operator with this left-hand side")
		}
		if let kind = runtime.nativeArrayKind(object) {
			throw runtime.nativeBindingRefused(kind)
		}
		if runtime.isLazyList(object) {
			// The elements in front of the place are computed first: what
			// is still to come stays behind the one bound here.
			_ = try runtime.reifyList(object, toCount: position + 1)
		}
		var value = arguments[2]
		let own = runtime.heap.field(object.ref, ListLayout.descriptor)
		if own.isObject {
			// The elements of the array are held to a type: what is bound
			// has to be of it, like an argument of a parameter `value`.
			value = runtime.heap.keep(try runtime.valueBound(value, heldTo: own.ref))
		}
		let bound = runtime.heap.keep(runtime.boundElement(value))
		let array = object.ref
		let count = runtime.heap.reifiedCount(array)
		if runtime.heap.aux(of: array) & ListFlags.shaped.rawValue != 0 {
			// An array with a fixed shape does not grow, and one with
			// several dimensions has no element under one index.
			let rank = runtime.shape(of: array)?.count ?? 1
			guard rank == 1 else {
				throw runtime.notEnoughDimensions("bind to", got: 1, needed: rank)
			}
			guard position < count else {
				throw runtime.dimensionOutOfRange(Int64(position), dimension: 1, size: count)
			}
		}
		runtime.reserveList(array, position + 1)
		let storage = runtime.heap.field(array, ListLayout.storage).ref
		// Whatever an earlier, longer life of the array left beyond its
		// end is not an element.
		var gap = count
		while gap < position {
			runtime.heap.setField(storage, gap, .absent)
			gap += 1
		}
		runtime.heap.setField(storage, position, bound)
		if position >= count {
			runtime.heap.setField(array, ListLayout.count, .int(Int64(position + 1)))
		}
		return arguments[2]
	}

	// `target{key} := value`. Three arguments, as they are.
	static func bindKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "bind-key", &runtime)
		if runtime.classSupport.subscriptMethodCount != 0, try runtime.bindThroughMethod(arguments, positional: false) {
			return arguments[2]
		}
		let key = try runtime.hashKey(arguments[1], in: arguments[0])
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var object = runtime.heap.decont(arguments[0])
		if arguments[0].isContainer && !runtime.heap.isDefined(object) && object != runtime.nilValue {
			object = runtime.heap.keep(runtime.makeHash())
			try runtime.assign(object, to: arguments[0])
		}
		guard runtime.heap.isHash(object) else {
			throw runtime.raise(.bind, "Cannot use bind operator with this left-hand side")
		}
		if runtime.isImmutableMap(object.ref) {
			// A `Map` keeps what it was made with.
			let name = runtime.typeName(of: object)
			throw runtime.raise(.bind, "Cannot bind to \(name)", fields: [FaultField("target", .string(name))])
		}
		var value = arguments[2]
		let own = runtime.heap.field(object.ref, HashLayout.descriptor)
		if own.isObject {
			// The values of the hash are held to a type: what is bound
			// has to be of it, like an argument of a parameter `value`.
			value = runtime.heap.keep(try runtime.valueBound(value, heldTo: own.ref))
		}
		let bound = runtime.heap.keep(runtime.boundElement(value))
		runtime.hashBind(object.ref, key: key, bound)
		return arguments[2]
	}

	// `target[index]:exists`. Two arguments. An element of an array exists
	// once it has been assigned or bound; a value that is not positional
	// is a list of itself.
	static func existsPosition(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "exists-position", &runtime)
		if runtime.classSupport.subscriptMethodCount != 0 {
			// An object whose class answers the question itself.
			let receiver = runtime.heap.decont(arguments[0])
			if runtime.classMayAnswer(receiver, positional: true),
				let answer = try runtime.existsThroughMethod(receiver, arguments[1], positional: true)
			{
				return .bool(answer)
			}
		}
		let asked = runtime.heap.decont(arguments[0])
		if runtime.isFailure(asked) && !runtime.isHandled(asked) {
			// What was to be asked could not be found (`@a[$i][0]:exists`
			// with an index below zero): the reason is the answer.
			throw runtime.raise(failure: asked)
		}
		let place = try runtime.elementPlace(arguments[1], in: arguments[0])
		guard place.position >= 0 else {
			// No element lies there, which is an answer, not a failure.
			return .bool(false)
		}
		let position = Int(place.position)
		let object = runtime.heap.decont(arguments[0])
		if runtime.isSeq(object) || runtime.isRange(object) {
			// Asked of the values where they are: a sequence keeps them,
			// a range is counted.
			return .bool(try runtime.positionExists(place.position, in: arguments[0]))
		}
		if runtime.heap.isList(object) {
			if position >= runtime.heap.reifiedCount(object.ref) && runtime.isLazyList(object) {
				// An element still to come is computed to find out, and
				// those in front of it with it.
				_ = try runtime.reifyList(object, toCount: position == Int.max ? position : position + 1)
			}
			if runtime.heap.isShaped(object), runtime.heap.isGuardedList(object.ref),
				let sizes = runtime.shape(of: object.ref), sizes.count > 1
			{
				// One index of an array with several dimensions names a
				// part of it, which is there when the index lies in the
				// first dimension.
				return .bool(position < sizes[0])
			}
			return .bool(!runtime.heap.elementValue(object.ref, Int64(position)).isAbsent)
		}
		if runtime.isMatch(object) {
			return .bool(runtime.matchCapture(of: object, at: position) != runtime.nilValue)
		}
		return .bool(position == 0 && runtime.heap.isDefined(object))
	}

	// `target{key}:exists`. Two arguments.
	static func existsKey(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "exists-key", &runtime)
		if runtime.classSupport.subscriptMethodCount != 0 {
			// An object whose class answers the question itself.
			let receiver = runtime.heap.decont(arguments[0])
			if runtime.classMayAnswer(receiver, positional: false),
				let answer = try runtime.existsThroughMethod(receiver, arguments[1], positional: false)
			{
				return .bool(answer)
			}
		}
		let asked = runtime.heap.decont(arguments[0])
		if runtime.isFailure(asked) && !runtime.isHandled(asked) {
			// As for an index: the reason the target is missing.
			throw runtime.raise(failure: asked)
		}
		let key = try runtime.hashKey(arguments[1], in: arguments[0])
		let object = runtime.heap.decont(arguments[0])
		guard runtime.heap.isHash(object) else {
			if runtime.isMatch(object) {
				return .bool(runtime.matchCapture(of: object, named: key) != runtime.nilValue)
			}
			if runtime.heap.isPair(object) {
				// A pair has the one key it holds, compared as text.
				return .bool(try runtime.hashKey(runtime.heap.pairKey(object.ref)) == key)
			}
			if runtime.isCapture(object) {
				let named = runtime.heap.field(object.ref, CaptureObjectLayout.named)
				return .bool(runtime.heap.isHash(named) && !runtime.hashFind(named.ref, key).isAbsent)
			}
			return .bool(false)
		}
		return .bool(!runtime.hashFind(object.ref, key).isAbsent)
	}

	// A call of a method whose name is computed when the call runs. The
	// arguments: the name, the invocant, then the arguments of the method.
	static func callMethodNamed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count >= 2 else {
			throw runtime.fail(.invalidOperand, "call-method-named needs a name and an invocant")
		}
		let text = try runtime.stringify(arguments[0])
		let name = runtime.symbols.intern(text)
		// A method gets its invocant without a container.
		let invocant = runtime.heap.decont(arguments[1])
		arguments.base[1] = invocant
		let entry = runtime.findMethod(name, on: invocant)
		guard entry.isPresent else {
			// The arguments are in rooted memory already; what answers was
			// made just now and is not.
			if let answer = try runtime.answerForMissing(name, on: invocant) {
				let scope = runtime.heap.openScope()
				defer { runtime.heap.closeScope(scope) }
				let callee = runtime.heap.keep(answer)
				return try runtime.call(callee, with: Arguments(base: arguments.base + 1, count: arguments.count - 1))
			}
			throw runtime.methodNotFound(name, invocant)
		}
		return try runtime.invoke(entry, Arguments(base: arguments.base + 1, count: arguments.count - 1))
	}
}

extension Runtime {
	/// The name of the built-in routine that makes a variable of the
	/// process the first time a program names it with the twigil `*`
	/// and nothing else declares it.
	///
	/// The routine gets one argument, the symbol of the name with sigil
	/// and twigil as an `Int`, and returns what the variable stands for:
	/// a variable of the package `GLOBAL` under the name without the
	/// twigil, which later lookups find by themselves; ``Value/absent``
	/// for a name it does not make. No program can write the name.
	public static let processVariableRoutineName = "process variable"

	/// The name a variable of the package `PROCESS` is kept under: the
	/// name with its sigil and without a twigil (`$CWD`) gives
	/// `$PROCESS::CWD`. A variable of `GLOBAL` of the same short name is
	/// another one, and a dynamic lookup comes to it first.
	public static func processVariableName(_ plain: String) -> String {
		guard !plain.isEmpty else {
			return plain
		}
		// One insertion behind the sigil: a failed dynamic lookup builds
		// this name every time, and joining three pieces costs several
		// times as much.
		var own = plain
		own.insert(contentsOf: "PROCESS::", at: own.index(after: own.startIndex))
		return own
	}

	/// The variable of the package `PROCESS` under a name: one a program
	/// put there, or one of the variables of the process, which the
	/// built-in routine of ``processVariableRoutineName`` makes the first
	/// time it is named and which the package keeps from then on.
	///
	/// - Parameters:
	///   - plain: The name with its sigil and without a twigil.
	///   - name: The symbol of the name with sigil and twigil, which is
	///     what the routine that makes the variables takes.
	///   - makes: Whether a name the package has nothing under gets a new
	///     variable.
	/// - Returns: The variable, which the runtime keeps alive;
	///   ``Value/absent`` when there is none and none was to be made.
	public mutating func processPackageVariable(_ plain: String, dynamic name: UInt32, makes: Bool) throws(Raise) -> Value {
		// Every dynamic lookup that finds nothing in a frame or in
		// `GLOBAL` comes through here, so the tables are read in place:
		// a call of a method that is not mutating copies the runtime.
		let own = Runtime.processVariableName(plain)
		if let known = knownGlobalVariable(own) {
			return known
		}
		if let makerName = symbols.lookup(Runtime.processVariableRoutineName), let maker = routines[makerName] {
			let made = try callNative(maker, [.int(Int64(name))])
			if !made.isAbsent {
				// The routine keeps what it makes among the variables
				// without a package; the package of the process has it
				// under its own name too, so that it is made once.
				if let kept = knownGlobalVariable(plain) {
					bindPackageVariable(own, to: kept)
					return kept
				}
				return made
			}
		}
		return makes ? globalVariable(own) : .absent
	}

	// What ``existingGlobalVariable(_:)`` gives, for the ways a dynamic
	// lookup takes. Mutating only so that the call copies nothing.
	mutating func knownGlobalVariable(_ name: String) -> Value? {
		guard let symbol = symbols.lookup(name), let slot = globals[symbol] else {
			return nil
		}
		return heap.permanentRoot(slot)
	}

	// MARK: Dynamic variables

	// Tells whether a register content is a variable declared under a
	// name: a container, an array or a hash whose descriptor carries it.
	func isVariable(_ value: Value, named name: String) -> Bool {
		guard value.isContainer || heap.isList(value) || heap.isHash(value) else {
			return false
		}
		// The descriptor has the same field in all three.
		let descriptor = heap.field(value.ref, ScalarLayout.descriptor)
		guard descriptor.isObject, heap.typeID(of: descriptor) == .containerDescriptor else {
			return false
		}
		let stored = heap.field(descriptor.ref, DescriptorLayout.name)
		return heap.isStr(stored) && heap.string(of: stored) == name
	}

	// The dynamic variable of a name that is in scope in one of the frames
	// that called the running one, nearest first; absent when there is
	// none. Nothing is allocated.
	func findDynamicVariable(_ name: UInt32) -> Value {
		let frames = task.pointee.frames
		var depth = task.pointee.frameCount - 2
		while depth >= 0 {
			let record = frames[depth]
			let info = heap.codePayload(heap.codeObject(of: record.callee))
			let count = Int(info.pointee.dynamicCount)
			var index = 0
			// The variables of an inner scope are listed before those of
			// the scopes around it, so the first one in scope is the
			// nearest.
			while index < count {
				let entry = info.pointee.dynamics[index]
				index += 1
				if entry.name != name {
					continue
				}
				var value = task.pointee.registers[Int(record.base) + Int(entry.register)]
				if entry.isBoxed != 0 {
					value = heap.decont(value)
				}
				var inScope = entry.isAlways != 0
				if !inScope {
					if let returnPC = frames[depth + 1].returnPC {
						// The frame waits in the call in front of the
						// address the frame above it returns to.
						let at = (returnPC - UnsafePointer(info.pointee.entry.instructions)) - 1
						inScope = at >= Int(entry.start) && at < Int(entry.end)
					} else {
						inScope = isVariable(value, named: symbols.name(of: Symbol(id: name)))
					}
				}
				if inScope && !value.isAbsent {
					return value
				}
			}
			depth -= 1
		}
		return .absent
	}

	// MARK: Package variables

	/// The variable of a package under a name, if something has created
	/// it; `nil` otherwise. Unlike ``globalVariable(_:)`` this creates
	/// nothing.
	public func existingGlobalVariable(_ name: String) -> Value? {
		guard let symbol = symbols.lookup(name), let slot = globals[symbol] else {
			return nil
		}
		return heap.permanentRoot(slot)
	}

	/// Gives the scalar variable of a package the descriptor of a typed
	/// declaration (`our Int $x`): the type every later assignment is held
	/// to, and the default the variable goes back to. A variable that holds
	/// no value starts with that default; one that holds a value keeps it,
	/// unchecked, since the declaration may be met again by a later unit.
	///
	/// - Parameters:
	///   - variable: The container; anything else is left alone.
	///   - descriptor: The descriptor. The caller roots it.
	public mutating func retype(_ variable: Value, with descriptor: ObjRef) {
		guard variable.isContainer, !variable.isProxy else {
			return
		}
		heap.setField(variable.ref, ScalarLayout.descriptor, .object(descriptor))
		if !heap.isDefined(heap.field(variable.ref, ScalarLayout.value)) {
			heap.setField(variable.ref, ScalarLayout.value, heap.field(descriptor, DescriptorLayout.defaultValue))
		}
	}

	/// Gives the hash variable of a package the descriptor of a typed
	/// declaration (`our Int %h`): the type every value stored from now
	/// on is held to. The values the hash already has stay, unchecked,
	/// since the declaration may be met again by a later unit.
	///
	/// - Parameters:
	///   - variable: The hash; in rooted memory.
	///   - descriptor: The descriptor of the values. The caller roots it.
	/// - Returns: False, having changed nothing, for anything but a hash
	///   with strings for keys.
	public mutating func retypeValues(ofHash variable: Value, with descriptor: ObjRef) -> Bool {
		guard variable.isObject, heap.isHash(variable), !isObjectHash(variable.ref), !isImmutableMap(variable.ref) else {
			return false
		}
		heap.setField(variable.ref, HashLayout.descriptor, .object(descriptor))
		return true
	}

	// MARK: The default of a variable

	/// Gives a variable the value it holds before anything is assigned
	/// and goes back to when `Nil` is assigned: `is default(value)`.
	///
	/// A scalar variable gets a descriptor of its own with that default
	/// and holds the default from now on. An array or a hash gets the
	/// default for its elements: an element that does not exist reads as
	/// it, and assigning `Nil` to an element stores it. The elements the
	/// array or the hash already has keep the default they were made with.
	/// The type constraint of the variable, and what it asks about a value
	/// being defined, stay as they are; the default itself is not checked
	/// against them.
	///
	/// - Parameters:
	///   - target: The variable as it is: the container of a scalar
	///     variable, an array or a hash.
	///   - value: The default; a container is replaced by its content.
	/// - Throws: ``Raise`` when the target is none of the three.
	public mutating func setDefault(of target: Value, to value: Value) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(target)
		var content = heap.keep(heap.decont(value))
		if target.isContainer {
			let old = heap.field(target.ref, ScalarLayout.descriptor).ref
			if !coercionRecords.isEmpty {
				content = heap.keep(try defaultThroughCoercion(content, like: old))
			}
			let descriptor = makeDescriptor(like: old, defaultValue: content)
			heap.setField(target.ref, ScalarLayout.descriptor, .object(descriptor))
			heap.setField(target.ref, ScalarLayout.value, content)
			return
		}
		if heap.isArray(target) && heap.isDefined(target) {
			let descriptor = makeDescriptor(like: elementDescriptor(target.ref), defaultValue: content)
			heap.setField(target.ref, ListLayout.descriptor, .object(descriptor))
			return
		}
		if heap.isHash(target) && heap.isDefined(target) {
			let descriptor = makeDescriptor(like: hashElementDescriptor(target.ref), defaultValue: content)
			heap.setField(target.ref, HashLayout.descriptor, .object(descriptor))
			return
		}
		throw raise(.adHoc, "Cannot give a default to \(describeForMessage(target))")
	}

	// The default of a scalar variable whose type coerces (`my Int() $x
	// is default("7")`): the variable reads as what the coercion makes of
	// the default, since every value it holds went through the coercion.
	// A default the type does not take stays as written, like the
	// default of any other variable, which is not checked. Both arguments
	// are kept alive by the caller; the result is not rooted.
	@inline(never)
	mutating func defaultThroughCoercion(_ content: Value, like old: ObjRef) throws(Raise) -> Value {
		let constraint = heap.typeID(of: heap.field(old, DescriptorLayout.constraint))
		guard constraint != .null else {
			return content
		}
		let base = types.subsetBase(of: constraint)
		guard coercionRecords[base.raw] != nil else {
			return content
		}
		let made = try coerced(content, through: base)
		return made.isAbsent ? content : made
	}

	// A descriptor with the constraint, the name and the question about
	// being defined of another, and a default of its own. Both arguments
	// are kept alive by the caller.
	mutating func makeDescriptor(like old: ObjRef, defaultValue: Value) -> ObjRef {
		let flags = DescriptorFlags(rawValue: heap.aux(of: old))
		let constraint = heap.typeID(of: heap.field(old, DescriptorLayout.constraint))
		let name = heap.string(of: heap.field(old, DescriptorLayout.name))
		var definedness = ParameterInfo.Definedness.any
		if flags.contains(.definite) {
			definedness = .defined
		} else if flags.contains(.undefinite) {
			definedness = .undefined
		}
		return makeDescriptor(constraint: constraint, defaultValue: defaultValue, name: name, definedness: definedness)
	}

	// MARK: Coercing variables

	/// Makes a variable turn what is assigned to it into a value of one
	/// type: a value of another type is replaced by what a method of it
	/// gives, as in `my IO() $x`. The content the variable has now stays.
	///
	/// ```swift
	/// let container = runtime.globalVariable("$CWD")
	/// runtime.makeCoercing(container, to: pathType, by: "IO")
	/// ```
	///
	/// - Parameters:
	///   - container: The container of a scalar variable, in rooted
	///     memory; anything else is left alone.
	///   - type: The type the variable holds.
	///   - method: The name of the method called on a value of any other
	///     type; what it returns has to be of the type.
	public mutating func makeCoercing(_ container: Value, to type: TypeID, by method: String) {
		guard container.isContainer else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let old = heap.field(container.ref, ScalarLayout.descriptor)
		// The fields of the old descriptor are alive through the
		// container; the two strings are new.
		let methodName = heap.keep(heap.makeStr(method))
		let descriptor = heap.allocate(
			type: .containerDescriptor,
			fieldCount: DescriptorLayout.coercingFieldCount,
			aux: DescriptorFlags([.rw, .coercing]).rawValue
		)
		heap.setField(descriptor, DescriptorLayout.constraint, .object(types.typeObject(of: type)))
		heap.setField(descriptor, DescriptorLayout.defaultValue, .object(types.typeObject(of: type)))
		heap.setField(descriptor, DescriptorLayout.name, heap.field(old.ref, DescriptorLayout.name))
		heap.setField(descriptor, DescriptorLayout.coercion, methodName)
		heap.setField(container.ref, ScalarLayout.descriptor, .object(descriptor))
	}

	// The assignment of a value that is not of the type a coercing
	// container holds: the method of the descriptor is called on the
	// value, and what it gives is stored when it is of the type. The
	// method is code of the program or of the library, so everything the
	// assignment still needs is protected for the call.
	@inline(never)
	mutating func assignCoerced(_ value: Value, to container: ObjRef, _ descriptor: ObjRef) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		heap.protect(.object(container))
		heap.protect(.object(descriptor))
		let method = heap.string(of: heap.field(descriptor, DescriptorLayout.coercion))
		let constraint = heap.typeID(of: heap.field(descriptor, DescriptorLayout.constraint))
		let made = heap.keep(heap.decont(try callMethod(symbols.intern(method), on: value)))
		guard types.isSubtype(heap.typeID(of: made), of: constraint) else {
			let name = heap.string(of: heap.field(descriptor, DescriptorLayout.name))
			let shown = describeAsWritten(made, expected: constraint)
			throw fail(
				.typeCheckFailed,
				"Type check failed in assignment to \(name); expected \(types.name(of: constraint)) but got \(shown)")
		}
		heap.setField(container, ScalarLayout.value, made)
	}

	// The check of an assignment to a container typed with a subset:
	// whether the value belongs to it. A constraint that is no subset
	// is answered at once: it holds only when it is one of the built-in
	// roles, which are outside of the type hierarchy, and the type of
	// the value does it. The conditions are code of the program, so
	// everything the assignment still needs is protected for the calls;
	// `settled` is null when the container keeps its descriptor.
	@inline(never)
	mutating func assignedBelongsToSubset(
		_ value: Value,
		_ constraint: TypeID,
		to container: ObjRef,
		_ descriptor: ObjRef,
		_ settled: ObjRef
	) throws(Raise) -> Bool {
		guard types.isSubset(constraint) else {
			if builtinRoles[constraint.raw] != nil {
				return typeConforms(heap.typeID(of: value), to: constraint)
			}
			// `Array[T]`, `Hash[T]`: no object has such a type as its
			// own; an array or a hash with elements of that type is one.
			if isTypedContainer(value, of: constraint) {
				return true
			}
			// `R[A]` asked for: an object of a class that does `R[B]`,
			// where `B` is an `A`.
			return types.isRole(constraint) && conformsByArguments(heap.typeID(of: value), to: constraint)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		heap.protect(.object(container))
		heap.protect(.object(descriptor))
		if !settled.isNull {
			heap.protect(.object(settled))
		}
		return try belongs(value, to: constraint)
	}

	// MARK: Natively typed variables

	/// Creates the descriptor of the containers of a natively typed
	/// variable.
	///
	/// - Parameters:
	///   - native: The native type; `.none` gives an ordinary untyped
	///     descriptor.
	///   - name: The name of the variable, for messages.
	/// - Returns: The descriptor; the caller roots it.
	public mutating func makeNativeDescriptor(_ native: ParameterInfo.Native, name: String) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let constraint: TypeID
		let zero: Value
		let flag: DescriptorFlags
		switch native.kind {
		case .int:
			constraint = .int
			zero = .int(0)
			flag = .nativeInt
		case .num:
			constraint = .num
			zero = .num(0)
			flag = .nativeNum
		case .str:
			constraint = .str
			zero = heap.keep(heap.makeStr(""))
			flag = .nativeStr
		default:
			return makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: name)
		}
		let descriptor = makeDescriptor(constraint: constraint, defaultValue: zero, name: name)
		heap.setAux(of: descriptor, to: DescriptorFlags([.rw, flag, sizeFlags(of: native)]).rawValue)
		return descriptor
	}

	// What a natively typed variable or parameter holds after it is given
	// a value: the value, when it is of exactly the kind the native type
	// takes. `value` is without a container.
	mutating func unbox(_ value: Value, as native: ParameterInfo.Native) throws(Raise) -> Value {
		let kind: String
		let short: String
		if native.isSized {
			// A type with a size makes of the value what fits it.
			return try narrow(value, to: native)
		}
		switch native.kind {
		case .int:
			if value.isInt {
				return value
			}
			if value.isBool {
				return .int(value.boolValue ? 1 : 0)
			}
			if heap.isBigInt(value) {
				// Only a number out of range cannot be unboxed; an `Int`
				// object within it is one a role was mixed into.
				let plain = heap.plainInt(value)
				if plain.isInt {
					return plain
				}
				throw cannotUnbox(value)
			}
			kind = "integer"
			short = "int"
		case .num:
			if value.isNum {
				return value
			}
			if value == nilValue {
				// The one native kind with a value that stands for none:
				// not a number.
				return .num(.nan)
			}
			if isNumBox(value) {
				// An instance of a class derived from `Num`: its number.
				return plainNum(value)
			}
			kind = "number"
			short = "a num"
		case .str:
			if heap.isStr(value) {
				return value
			}
			kind = "string"
			short = "a str"
		default:
			return value
		}
		if let number = numberBesideText(value) {
			// A number with its text is taken as the number.
			return try unbox(number, as: native)
		}
		throw cannotUnbox(value, kind: kind, short: short)
	}

	// The failure of a value that is not of the kind a native type takes.
	@inline(never)
	mutating func cannotUnbox(_ value: Value, kind: String, short: String) -> Raise {
		let name = typeName(of: value)
		if value.isObject && heap.header(of: value.ref).isTypeObject {
			return raise(.adHoc, "Cannot unbox a type object (\(name)) to \(short).")
		}
		return raise(.adHoc, "This type cannot unbox to a native \(kind): P6opaque, \(name)")
	}

	// The native type the containers of a descriptor are declared with.
	@inline(__always)
	func nativeType(of flags: DescriptorFlags) -> ParameterInfo.Native {
		if !flags.isDisjoint(with: .nativeSized) {
			return sizedNativeType(of: flags)
		}
		if flags.contains(.nativeInt) {
			return .int
		}
		if flags.contains(.nativeNum) {
			return .num
		}
		if flags.contains(.nativeStr) {
			return .str
		}
		return .none
	}

	// MARK: Built-in roles as types

	/// Tells whether a value of one type can be bound where another type
	/// is asked for: the type is the other, or derived from it, or the
	/// other is one of the built-in roles and the type is one the role
	/// stands for.
	///
	/// Roles are not part of the type hierarchy yet. Until they are, the
	/// names `Numeric`, `Real`, `Stringy`, `Positional`, `Associative`,
	/// `Callable` and `Iterable` are types of their own, and what does
	/// them is decided here, by the built-in types each of them covers. The binding of
	/// parameters and the choice among `multi` candidates ask this
	/// function; a smartmatch against one of the names does not.
	public func typeConforms(_ type: TypeID, to wanted: TypeID) -> Bool {
		if types.isSubtype(type, of: wanted) {
			return true
		}
		guard let role = builtinRoles[wanted.raw] else {
			// `Positional[T]`: a type that says what its elements are.
			if containerElementTypes[wanted.raw] != nil {
				return conformsToPositional(type, wanted)
			}
			// `R[A]` asked for, `R[B]` done, and `B` is an `A`.
			return types.isRole(wanted) && conformsByArguments(type, to: wanted)
		}
		let builtin: Bool
		switch role {
		case .numeric:
			// Every number, the complex ones included.
			builtin = types.isSubtype(type, of: .int) || types.isSubtype(type, of: .num)
				|| types.isSubtype(type, of: .rat) || types.isSubtype(type, of: .fatRat)
				|| types.isSubtype(type, of: .complex)
		case .real:
			builtin = types.isSubtype(type, of: .int) || types.isSubtype(type, of: .num)
				|| types.isSubtype(type, of: .rat) || types.isSubtype(type, of: .fatRat)
		case .rational:
			builtin = types.isSubtype(type, of: .rat) || types.isSubtype(type, of: .fatRat)
		case .stringy:
			builtin = types.isSubtype(type, of: .str)
		case .positional:
			builtin = types.isSubtype(type, of: .list) || types.isSubtype(type, of: .range)
		case .associative:
			builtin = types.isSubtype(type, of: .map) || types.isSubtype(type, of: .pair)
		case .callable:
			builtin = types.isSubtype(type, of: .code)
		case .iterable:
			// What flattens: lists, sequences, ranges and maps. A pair
			// and a junction do not.
			builtin = types.isSubtype(type, of: .list) || types.isSubtype(type, of: .seq)
				|| types.isSubtype(type, of: .range) || types.isSubtype(type, of: .map)
		}
		return builtin || doesDeclaredRole(type, role)
	}

	// Whether a type is or does one a program of the prelude said does
	// the built-in role (`Runtime.declareRoleRoutineName`). Asked only
	// where the built-in types have answered no.
	@inline(never)
	func doesDeclaredRole(_ type: TypeID, _ role: BuiltinRole) -> Bool {
		for doer in builtinRoleDoers where doer.role == role {
			if types.isSubtype(type, of: doer.type) {
				return true
			}
		}
		return false
	}

	/// Tells whether a type is one of the built-in roles that stand in as
	/// types (`Numeric`, `Real`, `Stringy`, `Positional`, `Associative`,
	/// `Callable`, `Iterable`). Such a type is no role to the type
	/// tables, and a class or a role can do it all the same: see
	/// ``declareBuiltinRole(_:doneBy:)``.
	public func isBuiltinRole(_ type: TypeID) -> Bool {
		builtinRoles[type.raw] != nil
	}

	/// Says of a class or a role that it does one of the built-in roles
	/// that stand in as types: every type that is or does `type` passes
	/// for the role from then on, see ``typeConforms(_:to:)``. The role
	/// brings nothing with it: no method and no attribute.
	///
	/// - Parameters:
	///   - role: One of the built-in roles.
	///   - type: A class or a role.
	/// - Returns: False when `role` is not one of the built-in roles;
	///   nothing is recorded then.
	@discardableResult
	public mutating func declareBuiltinRole(_ role: TypeID, doneBy type: TypeID) -> Bool {
		guard let builtin = builtinRoles[role.raw] else {
			return false
		}
		// What does `Rational` does `Real`, and what does `Real` does
		// `Numeric`.
		var roles = [builtin]
		if builtin == .rational {
			roles.append(.real)
		}
		if builtin == .rational || builtin == .real {
			roles.append(.numeric)
		}
		for wanted in roles {
			// Said both when a declaration is compiled and when it runs:
			// one entry for the pair is enough.
			var known = false
			for doer in builtinRoleDoers where doer.type == type && doer.role == wanted {
				known = true
				break
			}
			if !known {
				builtinRoleDoers.append((type: type, role: wanted))
			}
		}
		return true
	}

	/// The names of roles of the prelude that bring the methods of the
	/// built-in roles that stand in as types start with this: the
	/// companion of `Real` is the role `RakuKit::Real`. See
	/// ``builtinRoleCompanion(of:)``.
	public static let builtinRoleCompanionPrefix = "RakuKit::"

	/// The role that brings the methods of one of the built-in roles that
	/// stand in as types: a role of the name of the built-in one behind
	/// ``builtinRoleCompanionPrefix``, declared by code of the prelude. A
	/// class that does the built-in role composes the companion, with the
	/// arguments the built-in role was written with, and passes for the
	/// built-in role (``declareBuiltinRole(_:doneBy:)``).
	///
	/// - Parameter role: A type.
	/// - Returns: The companion; `nil` when `role` is not one of the
	///   built-in roles, and when no such role has been declared: the
	///   built-in role brings nothing then.
	public func builtinRoleCompanion(of role: TypeID) -> TypeID? {
		guard builtinRoles[role.raw] != nil,
			let companion = findType(named: Runtime.builtinRoleCompanionPrefix + types.name(of: role)),
			types.isRole(companion)
		else {
			return nil
		}
		return companion
	}

	/// The built-in role a role of the prelude is the companion of, see
	/// ``builtinRoleCompanion(of:)``; `nil` for any other type. A
	/// parameterization of a companion (`RakuKit::Rational[Int,Int]`)
	/// answers as the companion does.
	public func builtinRole(ofCompanion companion: TypeID) -> TypeID? {
		var name = types.name(of: companion)
		guard name.hasPrefix(Runtime.builtinRoleCompanionPrefix) else {
			return nil
		}
		name.removeFirst(Runtime.builtinRoleCompanionPrefix.count)
		if let bracket = name.firstIndex(of: "[") {
			name = String(name[..<bracket])
		}
		guard let role = findType(named: name), builtinRoles[role.raw] != nil else {
			return nil
		}
		return role
	}

	/// The built-in roles a type of the core does by itself, the
	/// narrowest first: what `.^roles` shows for a number. Empty for a
	/// type that is no number.
	public func numberRoles(ofCoreType type: TypeID) -> [TypeID] {
		// An enumeration tells of no role, though its values are numbers;
		// `Bool` is one.
		if types.isSubtype(type, of: .bool) {
			return []
		}
		let enumeration = classSupport.enumerationType
		if enumeration != .null, types.isSubtype(type, of: enumeration) {
			return []
		}
		var wanted: [String] = []
		if types.isSubtype(type, of: .rat) || types.isSubtype(type, of: .fatRat) {
			wanted = ["Rational", "Real", "Numeric"]
		} else if types.isSubtype(type, of: .int) || types.isSubtype(type, of: .num) {
			wanted = ["Real", "Numeric"]
		} else if types.isSubtype(type, of: .complex) {
			wanted = ["Numeric"]
		}
		var found: [TypeID] = []
		for name in wanted {
			if let role = findType(named: name), builtinRoles[role.raw] != nil {
				found.append(role)
			}
		}
		return found
	}

	mutating func defineBuiltinRoles() {
		let roles: [(String, BuiltinRole)] = [
			("Numeric", .numeric), ("Real", .real), ("Stringy", .stringy),
			("Positional", .positional), ("Associative", .associative), ("Callable", .callable),
			("Iterable", .iterable), ("Rational", .rational),
		]
		for (name, role) in roles {
			guard let type = try? defineType(name: name, parents: [.any]) else {
				fatalError("RakuKit: the built-in role \(name) cannot be defined")
			}
			builtinRoles[type.raw] = role
		}
	}

	// MARK: Signatures of built-in routines

	/// Describes the parameters of a built-in routine, for the check of
	/// its calls while a program is compiled. See ``RoutineSignature``.
	///
	/// - Parameters:
	///   - name: The name the routine is registered under.
	///   - signature: The description.
	public mutating func declareSignature(of name: String, _ signature: RoutineSignature) {
		guard let native = findRoutine(name) else {
			preconditionFailure("routine \(name) is given a signature before it is registered")
		}
		routineSignatures[native] = signature
	}

	/// The description of a built-in routine's parameters, if it was given
	/// one.
	public func signature(ofRoutine native: NativeID) -> RoutineSignature? {
		routineSignatures[native]
	}

	/// Says which calls a built-in routine takes, one description per
	/// candidate: what the candidates of the routine as a value are made
	/// of, what a `multi` of a program under the same name is sorted
	/// among, and what a call written with arguments of known types is
	/// checked against while a program is compiled.
	///
	/// The candidates are kept apart from what the routine takes as a
	/// whole (``declareSignature(of:_:)``): a routine nobody described as
	/// a whole takes the first candidate for that, and a description of
	/// the whole given later stands.
	///
	/// - Parameters:
	///   - name: The name the routine is registered under.
	///   - candidates: The descriptions, in the order of declaration; at
	///     least one.
	///   - isComplete: Whether the candidates are everything the routine
	///     takes. Only then is a call none of them accepts refused, while
	///     a program is compiled and when it runs; otherwise such a call
	///     goes to the native function as if nothing were described.
	public mutating func describeRoutine(_ name: String, candidates: [RoutineSignature], isComplete: Bool = false) {
		guard let native = findRoutine(name) else {
			preconditionFailure("routine \(name) is given candidates before it is registered")
		}
		guard let first = candidates.first else {
			preconditionFailure("routine \(name) is described without a candidate")
		}
		routineCandidates[native] = RoutineCandidates(signatures: candidates, isComplete: isComplete)
		if routineSignatures[native] == nil {
			routineSignatures[native] = first
		}
	}

	// What is bound to an element of a hash whose values are held to a
	// type, by the descriptor of its value containers: the value as it
	// came when its content is of the type and defined the way the
	// descriptor asks, and what a coercion makes of the content when the
	// type is one. Anything else fails as an argument of a parameter
	// `value` of that type does. `value` and the descriptor lie in rooted
	// memory; the result is not rooted.
	@inline(never)
	mutating func valueBound(_ value: Value, heldTo descriptor: ObjRef) throws(Raise) -> Value {
		let flags = DescriptorFlags(rawValue: heap.aux(of: descriptor))
		let held = heap.field(descriptor, DescriptorLayout.constraint)
		guard held.isObject, !flags.contains(.unconstrained) else {
			return value
		}
		let constraint = heap.typeID(of: held)
		if constraint == .mu, flags.isDisjoint(with: [.definite, .undefinite]) {
			return value
		}
		let content = heap.decont(value)
		// The condition of a subset and a coercion run code of the
		// program, which may give the variable another value.
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(content)
		var expected = types.name(of: constraint)
		var result = value
		var fits: Bool
		if coercionSource(of: constraint) != .null {
			let made = heap.keep(try coerced(content, through: constraint))
			fits = !made.isAbsent
			if fits, made != content {
				result = made
			}
		} else {
			fits = try belongs(content, to: constraint)
			if flags.contains(.definite) {
				fits = fits && heap.isDefined(content)
				expected += ":D"
			} else if flags.contains(.undefinite) {
				fits = fits && !heap.isDefined(content)
				expected += ":U"
			}
		}
		guard fits else {
			throw bindingTypeFailure("value", expected: expected, type: constraint, content, symbol: "value")
		}
		return result
	}

	// What the slot of an element holds once the element is bound to
	// `value`. A container makes the element that variable, and a list or
	// a hash stays what it is; any other value goes into a read-only
	// container of its own, so that an assignment to the element fails
	// as an assignment to a value does, and not as one to whatever the
	// value happens to be. `value` lies in rooted memory; the result is
	// not rooted.
	mutating func boundElement(_ value: Value) -> Value {
		if value.isContainer || value.isAbsent || value == nilValue || heap.isList(value) || heap.isHash(value) {
			return value
		}
		let container = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
		heap.setField(container, ScalarLayout.value, value)
		heap.setField(container, ScalarLayout.descriptor, .object(core.boundValueDescriptor))
		return .container(container)
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created.
	mutating func installCoreVariables() {
		intrinsics.dynamicVariable = natives.register(name: "dynamic-variable", CoreVariables.dynamicVariable)
		intrinsics.bindPosition = natives.register(name: "bind-position", CoreVariables.bindPosition)
		intrinsics.bindKey = natives.register(name: "bind-key", CoreVariables.bindKey)
		intrinsics.existsPosition = natives.register(name: "exists-position", CoreVariables.existsPosition)
		intrinsics.existsKey = natives.register(name: "exists-key", CoreVariables.existsKey)
		intrinsics.callMethodNamed = natives.register(name: "call-method-named", CoreVariables.callMethodNamed)
		intrinsics.vivifyArray = natives.register(name: "vivify-array", CoreVariables.vivifyArray)
		intrinsics.wrapInt = natives.register(name: "wrap-int", CoreVariables.wrapInt)
		defineBuiltinRoles()
		// What the failure of a call shows for `exit`.
		declareSignature(of: "exit", RoutineSignature("($?, *%)", required: 0, most: 1))
	}
}
