// Exceptions: their classes, how native code throws them, and how the
// machine finds the handler.
//
// The path of an exception:
//
// 1. Native code describes the failure (`raise`, `fail`) and throws the
//    empty Swift error `Raise`. Swift unwinds the *native* frames up to the
//    interpreter loop that made the native call. The frames of the virtual
//    machine are untouched by that: they are not on the native stack.
// 2. The loop looks for a handler among its frames, innermost first, with
//    every frame still in place. A frame is protected by the handlers of its
//    code whose range contains the position the frame is at.
// 3. The handler decides what happens. `try` drops the frames above its own,
//    stores the exception into the frame's `$!` and continues after the
//    protected code. A handler that runs a block (`CATCH`, `CONTROL`) calls
//    that block on top of the frames that are still there, and only
//    afterwards either drops them or, for `.resume`, returns into them.
//    How that is done is in `Handlers.swift`.
// 4. When no frame of the loop has a handler, the loop gives up. If it was
//    entered from a native function, that function sees a `Raise` in turn,
//    the frames of the loop are dropped, and the search goes on in the loop
//    below. A native function in between ends what could be resumed, which
//    is why code that has to be resumable across a callback is not native.
// 5. At the bottom the host gets the description: class name, message,
//    line.
//
// The exception *object* is made when a handler takes the failure, or when
// the program threw one itself. A failure that travels all the way to the
// host never needs one.

/// The name of an exception class.
///
/// Native code names the class of what it throws; the runtime finds the
/// type by that name when the exception is made. A throw site therefore
/// does not care where the class is defined: in the runtime, as now, or in
/// Raku code loaded at start.
///
/// The classes the core itself throws are constants here. A module that
/// throws a class of its own declares a constant the same way and defines
/// the class once, with ``Runtime/defineExceptionType(_:parent:)``:
///
/// ```swift
/// extension ExceptionName {
/// 	static let strNumeric = ExceptionName("X::Str::Numeric")
/// }
/// …
/// runtime.defineExceptionType(.strNumeric)
/// ```
public struct ExceptionName: Sendable, Hashable {
	/// The full name of the class, for example `X::Numeric::DivideByZero`.
	public let name: String

	/// Names a class.
	public init(_ name: String) {
		self.name = name
	}

	/// `Exception`.
	public static let exception = ExceptionName("Exception")
	/// `X::AdHoc`: `die` with a value that is not an exception, and every
	/// failure that has no class of its own.
	public static let adHoc = ExceptionName("X::AdHoc")
	/// `X::Numeric::Overflow`.
	public static let numericOverflow = ExceptionName("X::Numeric::Overflow")
	/// `X::Numeric::Underflow`.
	public static let numericUnderflow = ExceptionName("X::Numeric::Underflow")
	/// `X::Numeric::DivideByZero`.
	public static let divideByZero = ExceptionName("X::Numeric::DivideByZero")
	/// `X::Numeric::CannotConvert`.
	public static let numericCannotConvert = ExceptionName("X::Numeric::CannotConvert")
	/// `X::Numeric::Uninitialized`.
	public static let numericUninitialized = ExceptionName("X::Numeric::Uninitialized")
	/// `X::Str::Numeric`.
	public static let strNumeric = ExceptionName("X::Str::Numeric")
	/// `X::TypeCheck`.
	public static let typeCheck = ExceptionName("X::TypeCheck")
	/// `X::TypeCheck::Assignment`.
	public static let typeCheckAssignment = ExceptionName("X::TypeCheck::Assignment")
	/// `X::TypeCheck::Binding`.
	public static let typeCheckBinding = ExceptionName("X::TypeCheck::Binding")
	/// `X::TypeCheck::Binding::Parameter`.
	public static let typeCheckBindingParameter = ExceptionName("X::TypeCheck::Binding::Parameter")
	/// `X::Assignment::RO`.
	public static let assignmentRO = ExceptionName("X::Assignment::RO")
	/// `X::Method::NotFound`.
	public static let methodNotFound = ExceptionName("X::Method::NotFound")
	/// `X::NYI`.
	public static let notYetImplemented = ExceptionName("X::NYI")
	/// `X::NoZeroArgMeaning`.
	public static let noZeroArgMeaning = ExceptionName("X::NoZeroArgMeaning")
	/// `X::Multi::NoMatch`.
	public static let multiNoMatch = ExceptionName("X::Multi::NoMatch")
	/// `X::Multi::Ambiguous`.
	public static let multiAmbiguous = ExceptionName("X::Multi::Ambiguous")
	/// `X::OutOfRange`.
	public static let outOfRange = ExceptionName("X::OutOfRange")
	/// `X::Parameter::InvalidConcreteness`.
	public static let invalidConcreteness = ExceptionName("X::Parameter::InvalidConcreteness")
	/// `RakuKit::InternalError`: a limit of the interpreter itself.
	public static let internalError = ExceptionName("RakuKit::InternalError")
	/// `X::Seq::Consumed`: a `Seq` is read after its one reader has taken
	/// its values.
	public static let seqConsumed = ExceptionName("X::Seq::Consumed")

	// The classes every runtime starts with, each after its parent.
	// `Exception` and `X::AdHoc` are defined with the core types, because
	// their numbers are fixed.
	static let coreClasses: [(name: ExceptionName, parent: ExceptionName)] = [
		(.numericOverflow, .exception),
		(.numericUnderflow, .exception),
		(.divideByZero, .exception),
		(.numericCannotConvert, .exception),
		(.numericUninitialized, .exception),
		(.strNumeric, .exception),
		(.typeCheck, .exception),
		(.typeCheckAssignment, .typeCheck),
		(.typeCheckBinding, .typeCheck),
		(.typeCheckBindingParameter, .typeCheckBinding),
		(.assignmentRO, .exception),
		(.methodNotFound, .exception),
		(.notYetImplemented, .exception),
		(.noZeroArgMeaning, .exception),
		(.multiNoMatch, .exception),
		(.multiAmbiguous, .exception),
		(.outOfRange, .exception),
		(.invalidConcreteness, .exception),
		(.internalError, .exception),
		(.seqConsumed, .exception),
	]
}

/// The native side of exceptions, and the pattern for throwing one.
///
/// **Throwing from native code** is one line, with the class and the
/// message:
///
/// ```swift
/// throw runtime.raise(.divideByZero, "Attempt to divide \(shown) by zero using div")
/// ```
///
/// - the class is an ``ExceptionName``: a constant of the core, or one the
///   module declared for itself;
/// - the message is the complete text a person reads, as the language words
///   it;
/// - `raise` allocates nothing. Whatever the function holds, rooted or
///   not, it can throw: the exception object is made later, and only if the
///   program catches the failure;
/// - a helper that builds the failure returns the `Raise` and lets its
///   caller throw, as `runtime.raise` itself does.
///
/// `runtime.fail(code, message)` still works and throws the class that
/// goes with the code (see ``InternalFault/Code/exceptionName``). New code
/// names the class.
///
/// **Throwing an object** the program made, or one built here with
/// attributes of its own, is `throw runtime.raise(exception: value)`.
enum CoreExceptions {
	// `die`. An exception is thrown as it is; any other single value
	// becomes the payload of an `X::AdHoc`; several values are joined into
	// its message.
	//
	// A `Failure` is thrown as the exception it carries, and is handled
	// with that. A type object has nothing to say for itself: the message
	// names it. `Nil` gives an empty message.
	static func die(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 0 {
			throw runtime.resumable(runtime.raise(.adHoc, "Died"))
		}
		if arguments.count == 1 {
			let value = runtime.heap.decont(arguments[0])
			if runtime.isException(value) {
				throw runtime.resumable(runtime.raise(exception: value))
			}
			if runtime.isFailure(value) {
				runtime.markHandled(value)
				throw runtime.resumable(runtime.raise(exception: runtime.heap.field(value.ref, FailureLayout.exception)))
			}
			if value == runtime.nilValue {
				throw runtime.resumable(runtime.raise(.adHoc, ""))
			}
			if value.isObject && runtime.heap.header(of: value.ref).isTypeObject
				&& runtime.types.isSubtype(runtime.heap.typeID(of: value), of: .exception)
			{
				// The type object of an exception class is no exception
				// to throw: the message names it. Any other type object
				// is a payload like any value, one that says nothing.
				throw runtime.resumable(runtime.raise(.adHoc, "Died with undefined \(runtime.typeName(of: value))"))
			}
			throw runtime.resumable(runtime.raise(exception: runtime.makeAdHoc(payload: value)))
		}
		// Several arguments: the payload is the list of them, and the
		// message what they say one after the other, with nothing in
		// between. The mark tells the list apart from a list that was
		// the one argument.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(try CoreLists.makeList(&runtime, arguments))
		let exception = runtime.heap.keep(runtime.makeAdHoc(payload: list))
		runtime.heap.setField(exception.ref, ExceptionLayout.label, .bool(true))
		throw runtime.resumable(runtime.raise(exception: exception))
	}

	// `die` written without arguments: the argument is the `$!` of the
	// routine the `die` stands in. The exception it holds is thrown again,
	// the same object; without one this is `die` proper.
	static func dieAgain(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let current = runtime.heap.decont(arguments[0])
			if runtime.isException(current) {
				throw runtime.resumable(runtime.raise(exception: current))
			}
		}
		throw runtime.resumable(runtime.raise(.adHoc, "Died"))
	}

	// `Exception.message`: the message as a string.
	static func exceptionMessage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let text = runtime.exceptionMessage(of: arguments[0])
		return runtime.heap.makeStr(text)
	}

	// What a method does for an invocant that is not an exception object:
	// the type object `Exception` or one of its kin, which is to behave
	// like every other type object. The method is found where `Any` has
	// it.
	static func asAnyOther(_ name: Symbol, _ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let entry = runtime.types.findMethod(name, in: .any)
		guard entry.isPresent else {
			return runtime.heap.makeStr(runtime.typeName(of: arguments[0]))
		}
		return try runtime.invoke(entry, arguments)
	}

	// `Exception.Str`: the message of an exception.
	static func exceptionStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard runtime.isException(arguments[0]) else {
			return try asAnyOther(runtime.names.str, &runtime, arguments)
		}
		return try exceptionMessage(&runtime, arguments)
	}

	// `Exception.gist`: the message of an exception. The type object of an
	// exception class shows as every type object does, by the last part of
	// its name in parentheses: `(AdHoc)` for `X::AdHoc`.
	static func exceptionGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		if runtime.isException(invocant) {
			return try exceptionMessage(&runtime, arguments)
		}
		if invocant.isObject && runtime.heap.header(of: invocant.ref).isTypeObject {
			// The parts of a name are separated by `::`; cutting at every
			// colon leaves the last part last.
			let name = runtime.typeName(of: invocant)
			let short = name.split(separator: ":").last.map { String($0) } ?? name
			return runtime.heap.makeStr("(\(short))")
		}
		return try asAnyOther(runtime.names.gist, &runtime, arguments)
	}

	// `X::AdHoc.Numeric`: the number its payload is, so that an exception
	// made of a number matches that number. A payload that is a number
	// is the answer; any other is asked.
	static func adHocNumeric(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant) else {
			return try asAnyOther(runtime.symbols.intern("Numeric"), &runtime, arguments)
		}
		let payload = runtime.heap.field(invocant.ref, ExceptionLayout.payload)
		if payload.isInt || payload.isAbsent {
			return payload.isAbsent ? .int(0) : payload
		}
		// The exception keeps the payload alive.
		return try runtime.callMethod(runtime.symbols.intern("Numeric"), on: payload)
	}

	// `X::AdHoc.payload`: the value `die` was given.
	static func adHocPayload(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		guard runtime.isException(invocant) else {
			return runtime.nilValue
		}
		return runtime.heap.field(invocant.ref, ExceptionLayout.payload)
	}
}

extension Runtime {
	// MARK: Classes

	/// Finds a type by its name.
	///
	/// - Returns: The type, or `nil` when no type has the name. Of several
	///   types defined under one name the last one answers.
	public func findType(named name: String) -> TypeID? {
		guard let symbol = symbols.lookup(name) else {
			return nil
		}
		return typeNames[symbol]
	}

	/// Defines an exception class, unless a type of that name exists.
	///
	/// - Parameters:
	///   - name: The class.
	///   - parent: The class it inherits from, defined on the way if need
	///     be; `Exception` when left out.
	/// - Returns: The type.
	@discardableResult
	public mutating func defineExceptionType(_ name: ExceptionName, parent: ExceptionName = .exception) -> TypeID {
		if let existing = findType(named: name.name) {
			return existing
		}
		let parentType = name == parent ? TypeID.exception : defineExceptionType(parent)
		// Below a class with attributes only a class can stand: its
		// instances need the slots of what they inherit.
		let made: TypeID?
		if types.classInfo(parentType) != nil {
			made = try? declareClass(name: name.name, parents: [parentType])
		} else {
			made = try? defineType(name: name.name, parents: [parentType])
		}
		guard let type = made else {
			fatalError("RakuKit: the exception class \(name.name) cannot be defined")
		}
		return type
	}

	/// Puts the exception classes the runtime defined for itself below the
	/// parents their names mean now.
	///
	/// A class declared in Raku under the name of a class the runtime
	/// already has takes the name over: from then on every throw under
	/// that name makes an instance of the declared class. A class the
	/// runtime defined below the old holder of the name would stay there,
	/// and no longer match the name of its parent. This defines each such
	/// class again, below the present holders of its parents' names. Call
	/// it once the Raku code that declares exception classes has run.
	///
	/// A class declared in Raku is left alone: it names its parents
	/// itself, and has to be declared after them.
	public mutating func adoptExceptionParents() {
		let count = types.count
		var raw: UInt32 = 1
		while Int(raw) <= count {
			let type = TypeID(raw: raw)
			raw += 1
			guard type != .exception, types.isSubtype(type, of: .exception), types.classInfo(type) == nil else {
				continue
			}
			let name = types.name(of: type)
			// A type that has lost its name is not thrown any more.
			guard findType(named: name) == type else {
				continue
			}
			var parents: [TypeID] = []
			var stale = false
			var belowClass = false
			for parent in types.parents(of: type) {
				let holder = findType(named: types.name(of: parent)) ?? parent
				if holder != parent {
					stale = true
				}
				if types.classInfo(holder) != nil {
					belowClass = true
				}
				parents.append(holder)
			}
			guard stale else {
				continue
			}
			// The parents come before their children in the table, so
			// what a name means has settled by the time a child asks.
			let made: TypeID?
			if belowClass {
				made = try? declareClass(name: name, parents: parents)
			} else {
				made = try? defineType(name: name, parents: parents)
			}
			if made == nil {
				fatalError("RakuKit: the exception class \(name) cannot be defined below its declared parents")
			}
		}
	}

	mutating func installCoreExceptions() {
		for entry in ExceptionName.coreClasses {
			defineExceptionType(entry.name, parent: entry.parent)
		}
		registerRoutine("die", CoreExceptions.die)
		intrinsics.dieAgain = natives.register(name: "die-again", CoreExceptions.dieAgain)
		addMethod("message", to: .exception, CoreExceptions.exceptionMessage)
		addMethod("Str", to: .exception, CoreExceptions.exceptionStr)
		addMethod("gist", to: .exception, CoreExceptions.exceptionGist)
		addMethod("payload", to: .adHoc, CoreExceptions.adHocPayload)
	}

	/// Tells whether a value is an exception: an instance of `Exception` or
	/// of a class derived from it. A container reference is not; read its
	/// content first.
	public func isException(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return !header.isTypeObject
			&& Int(header.fieldCount) >= ExceptionLayout.fieldCount
			&& types.isSubtype(header.typeID, of: .exception)
	}

	// MARK: Making exceptions

	/// Makes an exception of a class with a message.
	///
	/// - Parameters:
	///   - name: The class; a class that is not defined yet is defined as
	///     a direct child of `Exception`.
	///   - message: The message.
	/// - Returns: The exception; not rooted.
	public mutating func makeException(_ name: ExceptionName, message: String) -> Value {
		makeException(name, message: message, fields: [])
	}

	/// Makes an exception of a class with a message and values for
	/// attributes of the class.
	///
	/// The class is whatever type has the name now: one the runtime
	/// defined, or a class declared in Raku, whose instance then has the
	/// slots of its attributes. The message is kept where the method
	/// `message` of `Exception` reads it, so a class that declares no
	/// `message` of its own shows this text.
	///
	/// - Parameters:
	///   - name: The class; a class that is not defined yet is defined as
	///     a direct child of `Exception`.
	///   - message: The message.
	///   - fields: Values of public attributes, by the name of the
	///     attribute without sigil and twigil. They need not be rooted. A
	///     name the class and its parents declare no scalar or array
	///     attribute for is passed over, and so is a value the attribute
	///     does not take.
	/// - Returns: The exception; not rooted.
	public mutating func makeException(_ name: ExceptionName, message: String, fields: [(name: String, value: Value)]) -> Value {
		let type = defineExceptionType(name)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var roots: [ScopedRoot] = []
		for field in fields {
			roots.append(heap.protect(field.value))
		}
		let text = heap.keep(heap.makeStr(message))
		let isClass = types.classInfo(type) != nil
		let fieldCount = isClass ? max(types.slotCount(of: type), ExceptionLayout.fieldCount) : ExceptionLayout.fieldCount
		var constructed: Value?
		if isClass && declaresDefaultValues(type) {
			// A class whose attributes start out with values of their own
			// is made the way a program makes it, by its `new`, which
			// computes them. That runs code of the class; whatever is
			// pending now is set aside for it, and a class that cannot be
			// made this way is made bare, as every other is.
			let suspended = suspendFailure()
			let position = abandonedPC
			do {
				let made = heap.keep(try instantiate(type))
				if isException(made) {
					constructed = made
				}
			} catch {
				clearPendingFailure()
			}
			abandonedPC = position
			restoreFailure(suspended)
		}
		let exception = constructed ?? heap.keep(.object(heap.allocate(type: type, fieldCount: fieldCount)))
		heap.setField(exception.ref, ExceptionLayout.payload, text)
		guard isClass, !fields.isEmpty else {
			return exception
		}
		var rooted: [(name: String, value: Value)] = []
		for (position, field) in fields.enumerated() {
			rooted.append((name: field.name, value: heap.scopedRoot(roots[position])))
		}
		setAttributes(of: exception, rooted)
		return exception
	}

	// Tells whether a class, or a class it inherits from, declares an
	// attribute with a default value that is computed when an instance is
	// made.
	func declaresDefaultValues(_ type: TypeID) -> Bool {
		for member in types.mro(of: type) {
			guard let info = types.classInfo(member) else {
				continue
			}
			var index = 0
			while index < info.pointee.attributes.count {
				if !info.pointee.attributes[index].defaultThunk.isNull {
					return true
				}
				index += 1
			}
		}
		return false
	}

	/// Stores values into scalar and array attributes of an object, by the
	/// name of each attribute without sigil and twigil: an attribute of
	/// the class of the object or of a class it inherits from, the nearest
	/// one of the name. An array attribute is assigned the value, so one
	/// that is not a list becomes its only element. A name no such class
	/// declares is passed over, and so is a value the attribute does not
	/// take.
	///
	/// Whatever failure is pending when this is called is pending,
	/// unchanged, afterwards.
	///
	/// - Parameters:
	///   - object: An instance of a class, in rooted memory.
	///   - fields: The values; they need not be rooted.
	public mutating func setAttributes(of object: Value, _ fields: [(name: String, value: Value)]) {
		let subject = heap.decont(object)
		guard subject.isObject, !fields.isEmpty else {
			return
		}
		let type = heap.typeID(of: subject)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var roots: [ScopedRoot] = []
		for field in fields {
			roots.append(heap.protect(field.value))
		}
		// Storing into an attribute can fail, and whatever is pending now
		// is very likely the failure the object is being made for.
		let suspended = suspendFailure()
		for (position, field) in fields.enumerated() {
			for member in types.mro(of: type) {
				// An array attribute takes the value the way an assignment
				// in the program gives it one: a single value becomes its
				// only element.
				guard
					let index = types.attributeIndex(named: field.name, sigil: .scalar, in: member)
						?? types.attributeIndex(named: field.name, sigil: .array, in: member)
				else {
					continue
				}
				do {
					let target = try attribute(of: subject, declaredBy: member, index: index)
					try assign(heap.scopedRoot(roots[position]), to: target)
				} catch {
					clearPendingFailure()
				}
				break
			}
		}
		restoreFailure(suspended)
	}

	// Makes an exception whose attributes are described in plain values:
	// what a failure that was thrown without an object becomes when the
	// program catches it.
	mutating func makeException(_ name: ExceptionName, message: String, described fields: [FaultField]) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var values: [(name: String, value: Value)] = []
		for field in fields {
			switch field.content {
			case .string(let text):
				values.append((name: field.name, value: heap.keep(heap.makeStr(text))))
			case .integer(let number):
				values.append((name: field.name, value: .int(Int64(number))))
			case .boolean(let flag):
				values.append((name: field.name, value: .bool(flag)))
			case .type(let typeName):
				if let type = findType(written: typeName) {
					values.append((name: field.name, value: .object(types.typeObject(of: type))))
				}
			case .number(let text):
				values.append((name: field.name, value: heap.keep(literalNumber(text))))
			}
		}
		return makeException(name, message: message, fields: values)
	}

	/// The number the text of a literal gives: an `Int` for digits, a `Rat`
	/// for digits with a point, a `Num` for a text with an exponent and for
	/// `Inf`, `∞` and `NaN`, each with an optional sign, and a `Complex`
	/// for two such parts with an `i` behind the second. Underscores
	/// between digits are left out. A text that is none of these stays a
	/// `Str`. Nothing is run: an exception is being made.
	///
	/// - Returns: The value; not rooted.
	public mutating func literalNumber(_ text: String) -> Value {
		if let complex = Runtime.complexLiteral(text) {
			return makeComplex(complex)
		}
		var body = Substring(text.filter { $0 != "_" })
		var negative = false
		if let sign = body.first, sign == "-" || sign == "+" || sign == "\u{2212}" {
			negative = sign != "+"
			body = body.dropFirst()
		}
		switch body {
		case "Inf", "\u{221E}":
			return .num(negative ? -Double.infinity : Double.infinity)
		case "NaN":
			return .num(Double.nan)
		default:
			break
		}
		let isDigit: (Character) -> Bool = { $0.isASCII && $0.isNumber }
		if !body.isEmpty, body.allSatisfy(isDigit), let whole = Int64(body) {
			return .int(negative ? -whole : whole)
		}
		let parts = body.split(separator: ".", omittingEmptySubsequences: false)
		if parts.count == 2, !parts[1].isEmpty, parts[0].allSatisfy(isDigit), parts[1].allSatisfy(isDigit), parts[1].count <= 18,
			let numerator = Int64(parts[0] + parts[1])
		{
			var denominator: Int64 = 1
			for _ in 0..<parts[1].count {
				denominator *= 10
			}
			return makeRational(numerator: .int(negative ? -numerator : numerator), denominator: .int(denominator), fat: false)
		}
		if let number = Double(body), body.contains(where: { $0 == "e" || $0 == "E" }) {
			return .num(negative ? -number : number)
		}
		return heap.makeStr(text)
	}

	/// Makes the `X::AdHoc` that carries a value.
	///
	/// - Parameter payload: The value; its text is the message.
	/// - Returns: The exception; not rooted.
	public mutating func makeAdHoc(payload: Value) -> Value {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(payload)
		let exception = heap.allocate(type: .adHoc, fieldCount: ExceptionLayout.fieldCount)
		heap.setField(exception, ExceptionLayout.payload, heap.decont(payload))
		return .object(exception)
	}

	/// The message of an exception: what `.message` returns.
	///
	/// - Parameter exception: An exception, in rooted memory; a container
	///   is replaced by its content.
	/// - Returns: The message. A value that is not an exception gives the
	///   name of its type.
	public mutating func exceptionMessage(of exception: Value) -> String {
		let object = heap.decont(exception)
		guard isException(object) else {
			return typeName(of: object)
		}
		let payload = heap.field(object.ref, ExceptionLayout.payload)
		if heap.isStr(payload) {
			return heap.string(of: payload)
		}
		if payload.isAbsent {
			// A control exception the program made itself says what it
			// is, as one the machine threw does.
			if let control = controlCategory(of: object), control != .otherControl {
				return "<\(controlClass(control).word) control exception>"
			}
			return ""
		}
		if payload.isObject && payload != nilValue && heap.header(of: payload.ref).isTypeObject {
			// A type object as the payload says nothing.
			return ""
		}
		do {
			if heap.field(object.ref, ExceptionLayout.label) == .bool(true), payload.isObject, heap.isList(payload) {
				// The arguments of a `die` with several: joined as they
				// are. The exception keeps the list alive.
				var text = ""
				var index = 0
				while index < heap.listCount(payload.ref) {
					text += try stringify(listValue(payload.ref, index))
					index += 1
				}
				return text
			}
			return try stringify(payload)
		} catch {
			// A payload that cannot be shown must not replace the
			// exception it belongs to.
			clearPendingFailure()
			return typeName(of: payload)
		}
	}

	// MARK: Throwing

	/// Describes a failure and returns the error to throw. This is the
	/// function the `fail` of the earlier interface has become; it throws
	/// the exception class that goes with the code.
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
		throwerResumes = false
		junctionIsPending = false
		pendingThrowDepth = -1
		pendingCategory = ExceptionCategories.catch.rawValue
		heap.setPermanentRoot(core.pendingException, to: .absent)
		heap.setPermanentRoot(core.pendingLabel, to: .absent)
		return Raise()
	}

	/// Describes an exception of a class and returns the error to throw.
	///
	/// ```swift
	/// throw runtime.raise(.divideByZero, "Attempt to divide 5 by zero using div")
	/// ```
	///
	/// Nothing is allocated here. The exception object is made when a
	/// handler of the program takes the exception; an exception nothing
	/// catches reaches the host as its class name and message.
	///
	/// - Parameters:
	///   - name: The class of the exception.
	///   - message: The message, complete.
	/// - Returns: The error to throw.
	public mutating func raise(_ name: ExceptionName, _ message: String) -> Raise {
		pendingFault = InternalFault(code: .exception, message: message, typeName: name.name)
		throwerResumes = false
		junctionIsPending = false
		pendingThrowDepth = -1
		pendingCategory = ExceptionCategories.catch.rawValue
		heap.setPermanentRoot(core.pendingException, to: .absent)
		heap.setPermanentRoot(core.pendingLabel, to: .absent)
		return Raise()
	}

	/// Describes an exception of a class together with values of its
	/// attributes, and returns the error to throw.
	///
	/// ```swift
	/// throw runtime.raise(.strNumeric, message, fields: [
	/// 	FaultField("source", .string(text)),
	/// 	FaultField("pos", .integer(position)),
	/// ])
	/// ```
	///
	/// Like ``raise(_:_:)`` this allocates nothing: the fields are plain
	/// values until a handler of the program takes the exception. Then
	/// each is stored into the public attribute of that name, when the
	/// class has one; the class has, when it is declared in Raku.
	///
	/// - Parameters:
	///   - name: The class of the exception.
	///   - message: The message, complete.
	///   - fields: The attributes, by name.
	/// - Returns: The error to throw.
	public mutating func raise(_ name: ExceptionName, _ message: String, fields: [FaultField]) -> Raise {
		let error = raise(name, message)
		pendingFault?.fields = fields
		return error
	}

	/// Makes an exception object the pending failure and returns the error
	/// to throw. This is a new throw, as `die` makes it: an object that
	/// was thrown before tells of this throw from now on, and the object
	/// of a control exception is thrown as an ordinary exception.
	///
	/// - Parameter exception: An exception. It does not have to be rooted
	///   when it is passed; a value that is not an exception is wrapped in
	///   an `X::AdHoc`.
	/// - Returns: The error to throw.
	public mutating func raise(exception: Value) -> Raise {
		raiseObject(exception, keepingOrigin: false, asControl: false)
	}

	/// Says of the failure just described that whoever threw it can go on
	/// when a handler resumes it: the call that throws then returns, `Nil`
	/// for an exception and 0 for a warning.
	///
	/// ```swift
	/// throw runtime.resumable(runtime.raise(.adHoc, "Died"))
	/// ```
	///
	/// It holds for a native function or a method called straight from
	/// compiled code; a throw that passes through other native code first
	/// cannot be resumed, whatever is said here.
	///
	/// - Parameter raise: What ``raise(_:_:)`` or a function like it
	///   returned.
	/// - Returns: The error to throw.
	public mutating func resumable(_ raise: Raise) -> Raise {
		throwerResumes = true
		return raise
	}

	/// Returns the description of the pending failure and forgets the
	/// failure. Whoever catches a ``Raise`` and does not pass it on calls
	/// this, or ``takeException()``.
	public mutating func takeFault() -> InternalFault? {
		if taking != .nothing {
			// A `take` travels without its description until one is read.
			describePendingTake(taking)
		}
		let fault = pendingFault
		clearPendingFailure()
		return fault
	}

	/// Returns the pending failure as an exception object, making the
	/// object if the failure did not have one yet, and forgets the failure.
	///
	/// - Returns: The exception, not rooted; `nil` when nothing is pending.
	public mutating func takeException() -> Value? {
		if taking != .nothing {
			describePendingTake(taking)
		}
		guard pendingFault != nil else {
			return nil
		}
		let exception = pendingExceptionObject()
		clearPendingFailure()
		return exception
	}

	/// Keeps the exception that code run while a unit was read ended
	/// with, for ``takeCompileTimeException()``. One is kept at a time: a
	/// later one takes the place of an earlier one nobody asked for.
	///
	/// - Parameter exception: The exception; it need not be rooted, and
	///   nothing is allocated before it is.
	public mutating func keepCompileTimeException(_ exception: Value) {
		if let root = compileTimeExceptionRoot {
			heap.setPermanentRoot(root, to: exception)
		} else {
			compileTimeExceptionRoot = heap.addPermanentRoot(exception)
		}
	}

	/// Returns the exception ``keepCompileTimeException(_:)`` kept and
	/// forgets it.
	///
	/// - Returns: The exception, not rooted; `nil` when none is kept.
	public mutating func takeCompileTimeException() -> Value? {
		guard let root = compileTimeExceptionRoot else {
			return nil
		}
		let kept = heap.permanentRoot(root)
		heap.setPermanentRoot(root, to: .absent)
		return kept.isAbsent ? nil : kept
	}

	mutating func clearPendingFailure() {
		pendingFault = nil
		pendingThrowDepth = -1
		pendingCategory = ExceptionCategories.catch.rawValue
		pendingResumable = false
		throwerResumes = false
		pendingRethrown = false
		pendingSearchedFloor = -1
		resumeRecord = -1
		failureIsPending = false
		junctionIsPending = false
		// A `take` thrown on through native code that dropped it is over
		// with the failure it travelled as.
		taking = .nothing
		warningSupport.takenDepth = -1
		heap.setPermanentRoot(core.pendingException, to: .absent)
		heap.setPermanentRoot(core.pendingLabel, to: .absent)
		heap.setPermanentRoot(core.pendingOrigin, to: .absent)
	}

	// The pending failure as an object, made now if it was only a
	// description so far. It stays pending, and rooted as such.
	mutating func pendingExceptionObject() -> Value {
		let existing = heap.permanentRoot(core.pendingException)
		var exception = existing
		if existing.isAbsent {
			if taking != .nothing {
				describePendingTake(taking)
			}
			let fault = pendingFault ?? InternalFault(code: .invalidOperand, message: "The program failed without a description")
			if fault.fields.isEmpty {
				exception = makeException(ExceptionName(fault.typeName), message: fault.message)
			} else {
				exception = makeException(ExceptionName(fault.typeName), message: fault.message, described: fault.fields)
			}
			heap.setPermanentRoot(core.pendingException, to: exception)
		}
		guard isException(exception) else {
			return exception
		}
		// Where it was thrown, unless it says so already: an exception
		// thrown again by `.rethrow` keeps its origin.
		if heap.field(exception.ref, ExceptionLayout.frame).isAbsent {
			let origin = heap.permanentRoot(core.pendingOrigin)
			if pendingThrowDepth >= 0 && !origin.isAbsent {
				heap.setField(exception.ref, ExceptionLayout.frame, origin)
			}
			if let line = pendingFault?.line {
				heap.setField(exception.ref, ExceptionLayout.line, .int(Int64(line)))
			}
		}
		// What a control exception carries.
		if pendingCategory != ExceptionCategories.catch.rawValue && heap.field(exception.ref, ExceptionLayout.label).isAbsent {
			heap.setField(exception.ref, ExceptionLayout.label, heap.permanentRoot(core.pendingLabel))
		}
		return exception
	}
}
