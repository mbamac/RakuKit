// What the functions of one number have in common (`sin`, `sqrt`, `log` …):
// each is a routine and a method, and both get the number out of whatever
// they are given and refuse the same values in the same words. A function is
// described by a `NumberFunction`; what it computes is in its own file.

import RakuKitCore

/// The kinds of numbers whose type objects the functions tell apart.
enum NumberKind {
	case integer
	case rational
	case num
	case complex
	/// Any other type that does `Real`, and `Real` itself.
	case real
	/// Any other type that does `Numeric`, and `Numeric` itself.
	case numeric
	/// A type of values that are no numbers but may have one.
	case other
}

/// A function of a number, of a second one too if `most` is 2.
struct NumberFunction {
	/// What the function computes.
	///
	/// - Parameters:
	///   - number: The number of the first argument: an integer, a
	///     rational, a `Num` or a `Complex`; not rooted.
	///   - arguments: The arguments as they were passed.
	typealias Body = (_ runtime: inout Runtime, _ number: Value, _ arguments: Arguments) throws(Raise) -> Value

	/// What the routine takes. The method takes whatever has it.
	enum Domain {
		/// Numbers and values of `Cool` types, which are asked for theirs.
		case cool
		case numeric
		case real
	}

	var name: String
	var domain = Domain.cool
	/// The most positional arguments, the invocant of the method included.
	var most = 1
	/// The candidates of the routine, as its failures list them.
	var candidates: [String]
	/// The method that refuses an undefined number, by the name the
	/// failure gives it: `log2` is `log` with a base.
	var worker: String
	/// What the routine passes to the worker besides the number, as the
	/// failure shows it.
	var workerArguments = ""
	/// The candidates of the worker for a number of a kind; none where it
	/// has a single form, which refuses an undefined number in its own way.
	var workerCandidates: (NumberKind) -> [String]
	/// Whether a surplus argument of the method is one no candidate takes,
	/// not one too many, where the method has several forms.
	var countsByCandidates = false
	var body: Body
}

enum NumberFunctions {
	/// Registers a function as a routine and as a method.
	static func install(_ function: NumberFunction, into runtime: inout Runtime) {
		runtime.registerRoutine(function.name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try routine(&runtime, arguments, function)
		}
		declareSignature(of: function.name, most: function.most, &runtime)
		addMethod(function.name, to: &runtime) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try method(&runtime, arguments, function)
		}
		if !function.workerCandidates(.numeric).isEmpty, let numeric = runtime.findType(named: "Numeric") {
			// A method some form of which takes any number: `Numeric` itself
			// has it too, and is refused as an undefined number.
			runtime.addMethod(function.name, to: numeric) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
				try method(&runtime, arguments, function)
			}
		}
	}

	/// Describes the parameters of a routine of one number, or of one and
	/// an optional second one.
	static func declareSignature(of name: String, most: Int, _ runtime: inout Runtime) {
		let signature = most == 1 ? RoutineSignature(.value, .named) : RoutineSignature(.value, .optional, .named)
		runtime.declareSignature(of: name, signature)
	}

	/// Adds a method to `Cool`, which the numbers of the core derive from,
	/// and to `Real`: the type is no `Cool`, and its type object is told
	/// that it is undefined, not that it has no such method.
	static func addMethod(_ name: String, to runtime: inout Runtime, _ function: @escaping NativeFunction) {
		runtime.addMethod(name, to: .cool, function)
		if let real = runtime.findType(named: "Real") {
			runtime.addMethod(name, to: real, function)
		}
	}

	// MARK: Calls

	// A call of the routine. Small integers and `Num`s, about which nothing
	// has to be asked, are dealt with here; the rest is a function of its
	// own, because what it needs makes a frame every call would pay for.
	static func routine(_ runtime: inout Runtime, _ arguments: Arguments, _ function: NumberFunction) throws(Raise) -> Value {
		if arguments.count == 1 || (arguments.count == 2 && function.most == 2) {
			let value = runtime.heap.decont(arguments[0])
			var isPlain = value.isInt || value.isNum
			if isPlain && arguments.count == 2 {
				let second = runtime.heap.decont(arguments[1])
				isPlain = second.isInt || second.isNum
			}
			if isPlain && runtime.namedArgumentCount(of: arguments) == 0 {
				return try function.body(&runtime, value, arguments)
			}
		}
		return try routineOfAnything(&runtime, arguments, function)
	}

	@inline(never)
	private static func routineOfAnything(
		_ runtime: inout Runtime, _ arguments: Arguments, _ function: NumberFunction
	) throws(Raise) -> Value {
		try Support.expectOne(upTo: function.most, arguments, &runtime)
		var fits = runtime.namedArgumentCount(of: arguments) == 0
		var index = 0
		while fits && index < arguments.count {
			fits = try takes(&runtime, runtime.heap.decont(arguments[index]), function.domain)
			index += 1
		}
		if !fits {
			throw Support.noRoutineMatch(&runtime, function.name, arguments, candidates: function.candidates)
		}
		let value = runtime.heap.decont(arguments[0])
		if value.isInt || value.isNum {
			return try function.body(&runtime, value, arguments)
		}
		let type = runtime.heap.typeID(of: value)
		if runtime.types.isClass(type), conforms(&runtime, type, to: "Numeric") {
			// A number by its class: the class may have a method of its
			// own, and its answer is the answer.
			let rest: [Value] = arguments.count > 1 ? [arguments[1]] : []
			return try runtime.callMethod(runtime.symbols.intern(function.name), on: value, rest)
		}
		if !runtime.heap.isInstance(value) {
			let undefined = kind(&runtime, of: type)
			if undefined != .other {
				throw undefinedNumber(&runtime, arguments, undefined, function, inRoutine: true)
			}
		}
		let argument = try number(&runtime, value, asksBridge: computesThroughBridge(runtime, value, function))
		return try function.body(&runtime, argument, arguments)
	}

	// A call of the method.
	static func method(_ runtime: inout Runtime, _ arguments: Arguments, _ function: NumberFunction) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[0])
		if arguments.count > function.most {
			if function.countsByCandidates {
				let forms = function.workerCandidates(kind(&runtime, of: runtime.heap.typeID(of: value)))
				if !forms.isEmpty {
					throw Support.noMatch(&runtime, function.name, arguments, signatures: forms)
				}
			}
			try Support.expectOne(upTo: function.most, arguments, &runtime)
		}
		if value.isInt || value.isNum {
			return try function.body(&runtime, value, arguments)
		}
		if !runtime.heap.isInstance(value) {
			let undefined = kind(&runtime, of: runtime.heap.typeID(of: value))
			// A type object that is no number stands for zero, unless the
			// method itself, and not its worker, asks for an instance.
			if undefined != .other || (function.worker == function.name && !function.workerCandidates(.other).isEmpty) {
				throw undefinedNumber(&runtime, arguments, undefined, function, inRoutine: false)
			}
		}
		let argument = try number(&runtime, value, asksBridge: computesThroughBridge(runtime, value, function))
		return try function.body(&runtime, argument, arguments)
	}

	// Whether a function takes a number for what its method `Bridge` gives:
	// all of them do but the square root of an integer, which is taken of
	// the integer itself.
	static func computesThroughBridge(_ runtime: borrowing Runtime, _ value: Value, _ function: NumberFunction) -> Bool {
		!(runtime.heap.isBigInt(value) && function.name == "sqrt")
	}

	// MARK: Types

	/// Whether a type is or does one of the built-in roles.
	static func conforms(_ runtime: inout Runtime, _ type: TypeID, to role: String) -> Bool {
		guard let wanted = runtime.findType(named: role) else {
			return false
		}
		return runtime.typeConforms(type, to: wanted)
	}

	/// The kind of number the values of a type are.
	static func kind(_ runtime: inout Runtime, of type: TypeID) -> NumberKind {
		if runtime.types.isSubtype(type, of: .complex) {
			return .complex
		}
		if runtime.types.isSubtype(type, of: .num) {
			return .num
		}
		if runtime.types.isSubtype(type, of: .int) {
			return .integer
		}
		if runtime.types.isSubtype(type, of: .rat) || runtime.types.isSubtype(type, of: .fatRat) {
			return .rational
		}
		if conforms(&runtime, type, to: "Real") {
			return .real
		}
		return conforms(&runtime, type, to: "Numeric") ? .numeric : .other
	}

	/// Whether a parameter for a domain takes a value outside of a
	/// container.
	///
	/// - Throws: The refusal of a junction, for each value of which the
	///   call is then made.
	static func takes(_ runtime: inout Runtime, _ value: Value, _ domain: NumberFunction.Domain) throws(Raise) -> Bool {
		if value.isInt || value.isNum {
			return true
		}
		if runtime.heap.isJunction(value) {
			throw runtime.junctionRefused(value)
		}
		let type = runtime.heap.typeID(of: value)
		switch domain {
		case .cool:
			return runtime.types.isSubtype(type, of: .cool) || conforms(&runtime, type, to: "Numeric")
		case .numeric:
			return conforms(&runtime, type, to: "Numeric")
		case .real:
			return conforms(&runtime, type, to: "Real")
		}
	}

	// MARK: Numbers

	/// The number of a value outside of a container, of any kind. A type
	/// object that is asked counts as zero, with a warning.
	///
	/// - Parameters:
	///   - value: A value in rooted memory.
	///   - asksBridge: Whether an integer or a rational of a class with a
	///     method `Bridge` of its own counts as what that gives.
	/// - Returns: What `Runtime.numifyAny` returns; not rooted.
	static func number(_ runtime: inout Runtime, _ value: Value, asksBridge: Bool = true) throws(Raise) -> Value {
		try refuseFailureType(&runtime, value)
		guard value.isObject, runtime.types.isClass(runtime.heap.typeID(of: value)) else {
			return try runtime.numifyAny(value)
		}
		if conforms(&runtime, runtime.heap.typeID(of: value), to: "Numeric") {
			if asksBridge, runtime.heap.isBigInt(value) || runtime.heap.isRational(value),
				let answer = try Support.ownAnswer(&runtime, "Bridge", of: value)
			{
				let scope = runtime.heap.openScope()
				defer { runtime.heap.closeScope(scope) }
				return try runtime.numifyAny(runtime.heap.keep(answer))
			}
			return try runtime.numifyAny(value)
		}
		// The `Numeric` of a class that is no number itself may give
		// something that has to be asked for its number in turn, a string.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let answer: Value
		do {
			answer = try runtime.callMethod(runtime.names.numeric, on: value)
		} catch {
			// The number is needed now: a failure is thrown, not given
			// back.
			throw runtime.asThrown(error)
		}
		let kept = runtime.heap.keep(runtime.heap.decont(answer))
		return try runtime.numifyAny(kept)
	}

	/// Refuses the type `Failure` where a number is needed: unlike `Nil`,
	/// which it is derived from, it does not count as zero. An instance is
	/// let through: it gives its reason when it is asked for its number.
	///
	/// - Parameter value: A value outside of a container.
	@inline(__always)
	static func refuseFailureType(_ runtime: inout Runtime, _ value: Value) throws(Raise) {
		if value.isObject, runtime.heap.typeID(of: value) == .failure, !runtime.isFailure(value) {
			throw failureType(&runtime, value)
		}
	}

	@inline(never)
	private static func failureType(_ runtime: inout Runtime, _ value: Value) -> Raise {
		Support.typeObjectInvocant(&runtime, "Numeric", "Failure", value)
	}

	/// The real number of a value as a `Num`.
	///
	/// - Parameter value: A value in rooted memory, outside of a container.
	/// - Throws: ``Raise``, of class `X::Numeric::Real` for a complex
	///   number that stands for no real one.
	static func realNumber(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> Double {
		let given = try number(&runtime, value)
		let real = try runtime.numify(given)
		return Ordering.double(&runtime, real)
	}

	/// The number of the second argument of a method.
	///
	/// - Parameters:
	///   - method: The name of the method.
	///   - candidates: Gives its forms, for the failure of a value that has
	///     no number.
	/// - Returns: The number, of any kind; not rooted.
	static func secondNumber(
		_ runtime: inout Runtime, _ arguments: Arguments, _ method: String, candidates: (inout Runtime) -> [String]
	) throws(Raise) -> Value {
		let value = runtime.heap.decont(arguments[1])
		guard try takes(&runtime, value, .cool) else {
			let forms = candidates(&runtime)
			throw Support.noMatch(&runtime, method, arguments, signatures: forms)
		}
		if !runtime.heap.isInstance(value), conforms(&runtime, runtime.heap.typeID(of: value), to: "Real") {
			throw uninitialized(&runtime, value)
		}
		return try number(&runtime, value)
	}

	// MARK: Undefined numbers

	// The failure of a function of the type object of a kind of number,
	// the first argument.
	static func undefinedNumber(
		_ runtime: inout Runtime, _ arguments: Arguments, _ kind: NumberKind, _ function: NumberFunction, inRoutine: Bool
	) -> Raise {
		let value = runtime.heap.decont(arguments[0])
		let forms = function.workerCandidates(kind)
		if !forms.isEmpty {
			let passed = inRoutine ? function.workerArguments : ""
			return runtime.raise(
				.multiNoMatch,
				"Cannot resolve caller \(function.worker)(\(runtime.typeName(of: value)):U: \(passed)); none of these signatures matches:"
					+ forms.map { "\n    " + $0 }.joined())
		}
		switch kind {
		case .num:
			return Support.typeObjectInvocant(&runtime, function.name, "Num", value)
		case .complex:
			return Support.typeObjectInvocant(&runtime, function.name, "Complex", value)
		case .numeric, .other:
			return BufferMethods.noMethod(&runtime, arguments, function.name)
		case .integer, .rational, .real:
			return uninitialized(&runtime, value)
		}
	}

	/// The failure of the type object of a number where its value is
	/// needed. The exception is made now: it gives the type back, which
	/// need not be one that can be found by its name.
	static func uninitialized(_ runtime: inout Runtime, _ value: Value) -> Raise {
		let message = "Use of uninitialized value of type \(runtime.typeName(of: value)) in numeric context"
		let exception = runtime.makeException(.numericUninitialized, message: message, fields: [(name: "type", value: value)])
		return runtime.raise(exception: exception)
	}
}
