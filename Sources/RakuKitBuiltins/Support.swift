// Helpers shared by the built-ins: argument checks, type objects and the
// warnings the language prints for undefined values.

import RakuKitCore

enum Support {
	/// Checks the argument count of a routine with a fixed arity.
	static func expect(_ count: Int, _ arguments: Arguments, _ name: String, _ runtime: inout Runtime) throws(Raise) {
		if arguments.count != count {
			throw runtime.fail(.wrongArgumentCount, "\(name) takes \(count) arguments, but got \(arguments.count)")
		}
	}

	/// True for a type object (`Int`, `Any`, `Nil`); `false` for every
	/// defined value and for a container.
	static func isTypeObject(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value.isObject && runtime.heap.header(of: value.ref).isTypeObject
	}

	/// True for the type object `Mu` itself, read out of a container:
	/// the one value the context prefixes have no candidate for.
	static func isMuTypeObject(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		let content = runtime.heap.decont(value)
		return isTypeObject(runtime, content) && runtime.heap.typeID(of: content) == .mu
	}

	/// The failure of a context prefix (`+`, `~`) applied to `Mu`, which
	/// none of its candidates accepts. That of `-` is in the core.
	static func noCandidateForMu(_ runtime: inout Runtime, _ name: String) -> Raise {
		var candidates = ["(\\a)"]
		if name == "prefix:<~>" {
			candidates += ["(int $a)", "(num $a)", "(Str:D $a --> Str:D)", "(str $a --> str)"]
		}
		let lines = candidates.map { "    " + $0 }.joined(separator: "\n")
		return runtime.raise(.multiNoMatch, "Cannot resolve caller \(name)(Mu:U); none of these signatures matches:\n" + lines)
	}

	/// A `Seq` of the elements of a list that has all of them, whose
	/// iterator tells how many are left (`count-only`, `bool-only`).
	///
	/// - Parameter list: The list; it does not have to be rooted.
	/// - Returns: The `Seq`; not rooted.
	static func countedSeq(_ runtime: inout Runtime, of list: Value) -> Value {
		let seq = runtime.makeSeq(of: list)
		runtime.foretellCount(of: seq)
		return seq
	}

	/// Keeps the values of every `Seq` given outside of a container among
	/// the arguments from `first` on (``Runtime/keepSeq(_:)``). A routine
	/// that takes its values as a flattened list reads a `Seq` there and
	/// leaves it readable again, where the method of the same name takes
	/// it for good.
	///
	/// - Throws: ``Raise`` of class `X::Seq::Consumed` for a `Seq` another
	///   reader has taken.
	static func keepSequences(_ runtime: inout Runtime, _ arguments: Arguments, from first: Int = 0) throws(Raise) {
		var index = first
		while index < arguments.count {
			let argument = arguments[index]
			if !argument.isContainer {
				try runtime.keepSeq(argument)
			}
			index += 1
		}
	}

	/// Whether what is pending has to be thrown on by native code that
	/// otherwise takes a failure for an answer (values that cannot be
	/// computed are not equivalent, text that is no number is not in a
	/// range): a `take` on its way to its `gather`, and calls nested too
	/// deep, an error that says nothing about the values.
	static func mustPassOn(_ runtime: borrowing Runtime) -> Bool {
		runtime.isTakePending || runtime.exhaustionIsPending
	}

	/// Native code that has taken several `Seq`s and reads them in turns
	/// calls this when a `take` passing on out of one of them has stopped
	/// it (``Runtime/isTakePending``): its instruction is carried out
	/// again, and every `Seq` it has taken lets it in again then, as the
	/// one the `take` came out of does (``Runtime/letReaderBack(into:)``).
	/// Pass the throw on afterwards. Values that are no `Seq`, and `Seq`s
	/// no reader has taken, are left as they are; nothing is allocated.
	static func readAgain(_ runtime: inout Runtime, _ values: Value...) {
		readAgain(&runtime, values)
	}

	/// ``readAgain(_:_:)`` for the values of a list.
	static func readAgain(_ runtime: inout Runtime, _ values: [Value]) {
		for item in values {
			let value = runtime.heap.decont(item)
			runtime.letReaderBack(into: value)
		}
	}

	/// What native code that may have called ``readAgain(_:_:)`` calls
	/// when it has read its `Seq`s: from now on they refuse every other
	/// reader again. Nothing is allocated.
	static func endReading(_ runtime: inout Runtime, _ values: Value...) {
		endReading(&runtime, values)
	}

	/// ``endReading(_:_:)`` for the values of a list.
	static func endReading(_ runtime: inout Runtime, _ values: [Value]) {
		for item in values {
			let value = runtime.heap.decont(item)
			guard runtime.isSeq(value) else {
				continue
			}
			let flags = runtime.heap.aux(of: value.ref)
			if flags & SeqFlags.interrupted != 0 {
				runtime.heap.setAux(of: value.ref, to: flags & ~SeqFlags.interrupted)
			}
		}
	}

	/// The answer of a method an operator asks an operand for, when the
	/// operand is an object, or a type object, whose class was written in
	/// the language and says itself what the method gives. `nil` for every
	/// other operand, whose value the operator computes without the call.
	///
	/// - Parameter name: The name of the method.
	/// - Returns: The answer, outside of a container; not rooted.
	/// - Throws: ``Raise`` when the method fails.
	static func ownAnswer(_ runtime: inout Runtime, _ name: String, of operand: Value) throws(Raise) -> Value? {
		let value = runtime.heap.decont(operand)
		guard value.isObject, let method = runtime.symbols.lookup(name), runtime.findMethod(method, on: value).kind == .code else {
			return nil
		}
		return runtime.heap.decont(try runtime.callMethod(method, on: value))
	}

	/// The text of an operand of a string operator: a string as it is, an
	/// object of a class with a method `Stringy` what that gives, and
	/// anything else through its `.Str`. A place that takes a value for
	/// its text without being an operator (`.join`, a key) asks
	/// ``Runtime/stringify(_:)``, which knows only `.Str`.
	///
	/// - Throws: ``Raise`` when the value has no usable text.
	@inline(__always)
	static func operandText(_ runtime: inout Runtime, _ operand: Value) throws(Raise) -> String {
		// The common case is read in place, without a call.
		let value = runtime.heap.decont(operand)
		if runtime.heap.isStr(value) {
			return runtime.heap.string(of: value)
		}
		return try textOfOther(&runtime, value)
	}

	// ``operandText(_:_:)`` for a value that is no string.
	@inline(never)
	static func textOfOther(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> String {
		if let answer = try ownAnswer(&runtime, "Stringy", of: value) {
			return try runtime.stringify(answer)
		}
		return try runtime.stringify(value)
	}

	/// Tells whether ``operand(_:_:by:)`` has anything to ask an operand:
	/// it is an object, or a type object, of a class, and not a string.
	/// For every other operand, the numbers above all, that function gives
	/// the operand itself, so an operator asks this first and spares them
	/// the call and the root for its result.
	@inline(__always)
	static func isOfClass(_ runtime: borrowing Runtime, _ operand: Value) -> Bool {
		let value = runtime.heap.decont(operand)
		return value.isObject && !runtime.heap.isStr(value) && runtime.types.isClass(runtime.heap.typeID(of: value))
	}

	/// An operand of an operator that takes its operands by a narrower
	/// method than `Numeric`: `Int` for one that computes with whole
	/// numbers (`div`, the count of `x`), `Real` for one that needs an
	/// order (`<=>`, `mod`, `%%`). An object of a class with that method
	/// counts as what it gives; any other value is the operand itself.
	///
	/// - Parameter name: The name of the method.
	/// - Returns: The operand; it can be a fresh object and is not rooted.
	/// - Throws: ``Raise`` when the method fails, and of class
	///   `X::Multi::NoMatch` for an object without it, even when it has a
	///   `Numeric`.
	static func operand(_ runtime: inout Runtime, _ operand: Value, by name: String) throws(Raise) -> Value {
		guard isOfClass(runtime, operand) else {
			return operand
		}
		let value = runtime.heap.decont(operand)
		if let answer = try ownAnswer(&runtime, name, of: value) {
			return answer
		}
		if !isTypeObject(runtime, value), !runtime.findMethod(runtime.symbols.intern(name), on: value).isPresent {
			let type = runtime.typeName(of: value)
			throw runtime.raise(
				.multiNoMatch, "Cannot resolve caller \(name)(\(type):D: ); none of these signatures matches:\n    (Mu:U \\v:: *%_)")
		}
		return operand
	}

	/// The real number of an operand of such an operator: what
	/// ``Runtime/numify(_:)`` makes of what ``operand(_:_:by:)`` gives.
	///
	/// - Parameter name: The name of the method.
	/// - Returns: The number; it can be a fresh object and is not rooted.
	/// - Throws: ``Raise`` as both of these do.
	@inline(__always)
	static func operandNumber(_ runtime: inout Runtime, _ operand: Value, by name: String) throws(Raise) -> Value {
		if isOfClass(runtime, operand) {
			return try numberOfObject(&runtime, operand, by: name)
		}
		return try runtime.numify(operand)
	}

	// ``operandNumber(_:_:by:)`` for an object of a class.
	@inline(never)
	static func numberOfObject(_ runtime: inout Runtime, _ object: Value, by name: String) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let given = runtime.heap.keep(try operand(&runtime, object, by: name))
		return try runtime.numify(given)
	}

	/// Registers the routine form of a method of texts: `uc($x)` is what
	/// `$x.uc` gives. An object of a class is asked for the method, so
	/// that one without it is refused although it has a text; for every
	/// other value the function computes the answer.
	///
	/// - Parameters:
	///   - name: The name of the routine and of the method.
	///   - body: The function; it gets the arguments of the routine.
	static func registerTextRoutine(_ name: String, into runtime: inout Runtime, _ body: @escaping NativeFunction) {
		let method = runtime.symbols.intern(name)
		runtime.registerRoutine(name) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			if arguments.count == 1 {
				let value = runtime.heap.decont(arguments[0])
				if value.isObject, !runtime.heap.isStr(value), runtime.types.isClass(runtime.heap.typeID(of: value)) {
					return try runtime.callMethod(method, on: value)
				}
			}
			return try body(&runtime, arguments)
		}
	}

	/// True for `Nil`.
	static func isNil(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value == runtime.nilValue
	}

	/// Gives a warning: the handlers of the program are asked (`quietly`,
	/// a `CONTROL` block), and without one the text goes to the standard
	/// error. The caller then goes on.
	///
	/// A handler block may run before this returns, so the call can
	/// allocate; and it throws when such a block has taken the warning,
	/// which ends the code the block stands in. Pass the throw on.
	///
	/// The location line that follows a warning in the language needs the
	/// position of the running instruction, which native code cannot
	/// read; only the text is written.
	static func warn(_ runtime: inout Runtime, _ text: String) throws(Raise) {
		try runtime.warn(text)
	}

	/// The warning for a type object used as a string.
	static func warnUndefinedString(_ runtime: inout Runtime, _ value: Value) throws(Raise) {
		let text = "Use of uninitialized value of type \(runtime.typeName(of: value)) in string context.\n"
			+ "Methods .^name, .raku, .gist, or .say can be used to stringify it to something meaningful."
		try warn(&runtime, text)
	}

	/// The warning for a type object used as a number. `Nil` stands for no
	/// value at all, and is not named as the type of one.
	static func warnUndefinedNumeric(_ runtime: inout Runtime, _ value: Value) throws(Raise) {
		if isNil(runtime, runtime.heap.decont(value)) {
			try warn(&runtime, "Use of Nil in numeric context")
			return
		}
		let text = "Use of uninitialized value of type \(runtime.typeName(of: value)) in numeric context"
		try warn(&runtime, text)
	}

	/// The text a type object shows in `.gist`: the last component of its
	/// name, after any `::`, in parentheses. `.raku`, `.^name` and the
	/// messages that name a type keep the full name.
	static func typeObjectGist(_ runtime: borrowing Runtime, _ value: Value) -> String {
		let name = runtime.typeName(of: value)
		// Names contain no single colon, so splitting on `:` cuts at `::`.
		let short = name.split(separator: ":").last.map(String.init) ?? name
		return "(\(short))"
	}

	/// The failure of a method that was given more positional arguments
	/// than the one form it has takes.
	static func tooManyPositionals(_ runtime: inout Runtime, expected: Int, got: Int) -> Raise {
		runtime.raise(.adHoc, "Too many positionals passed; expected \(expected) argument\(expected == 1 ? "" : "s") but got \(got)")
	}

	/// Checks the number of positional arguments, the invocant of a method
	/// included, of a function that takes one, or one and an optional
	/// second one.
	///
	/// - Parameter most: 1 or 2.
	static func expectOne(upTo most: Int, _ arguments: Arguments, _ runtime: inout Runtime) throws(Raise) {
		if arguments.count >= 1 && arguments.count <= most {
			return
		}
		let wanted = most == 1 ? "1 argument" : "1 or \(most) arguments"
		let verdict = arguments.count == 0 ? "Too few" : "Too many"
		throw runtime.raise(.adHoc, "\(verdict) positionals passed; expected \(wanted) but got \(arguments.count)")
	}

	/// The failure of a routine none of whose candidates takes what it was
	/// called with, arguments passed by name included.
	///
	/// - Parameters:
	///   - routine: The name of the routine.
	///   - arguments: The arguments the native function was called with.
	///   - candidates: The signatures of the candidates, as the message
	///     lists them.
	static func noRoutineMatch(
		_ runtime: inout Runtime, _ routine: String, _ arguments: Arguments, candidates: [String]
	) -> Raise {
		var described: [String] = []
		var index = 0
		while index < arguments.count {
			let value = runtime.heap.decont(arguments[index])
			described.append(runtime.typeName(of: value) + (runtime.heap.isDefined(value) ? ":D" : ":U"))
			index += 1
		}
		index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			described.append(":" + runtime.namedArgumentName(at: index, of: arguments))
			index += 1
		}
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(routine)(\(described.joined(separator: ", "))); none of these signatures matches:"
				+ candidates.map { "\n    " + $0 }.joined())
	}

	/// The failure of an argument that a parameter of a built-in routine
	/// does not accept.
	///
	/// - Parameters:
	///   - parameter: The name of the parameter.
	///   - expected: The name of its type.
	///   - got: The argument as the message shows it.
	static func bindingFailure(_ runtime: inout Runtime, parameter: String, expected: String, got: String) -> Raise {
		let fields = [
			FaultField("symbol", .string(parameter)), FaultField("operation", .string("binding")),
			FaultField("expected", .type(expected)),
		]
		return runtime.raise(
			.typeCheckBindingParameter, "Type check failed in binding to parameter '\(parameter)'; expected \(expected) but got \(got)",
			fields: fields)
	}

	/// The failure of a method that needs a defined invocant and was called
	/// on a type object (`Int.Num`).
	///
	/// - Parameters:
	///   - method: The name of the method.
	///   - expected: The type the method is declared for, as the message
	///     names it (`Rational` for the methods `Rat` and `FatRat` share).
	///   - invocant: The type object.
	static func typeObjectInvocant(_ runtime: inout Runtime, _ method: String, _ expected: String, _ invocant: Value) -> Raise {
		let got = runtime.typeName(of: invocant)
		// A method is declared for a type, never for a subset of one: a
		// subset named here stands for the type it refines.
		var expected = expected
		if let named = runtime.findType(named: expected), let nominal = runtime.bindingType(of: named), nominal != named {
			expected = runtime.types.name(of: nominal)
		}
		let text = "Invocant of method '\(method)' must be an object instance of type '\(expected)', not a type object of type '\(got)'.  Did you forget a '.new'?"
		let fields = [FaultField("expected", .string(expected)), FaultField("got", .string(got))]
		return runtime.raise(.invalidConcreteness, wrapWords(text), fields: fields)
	}

	/// The failure of a method none of whose forms takes what it was called
	/// with.
	///
	/// - Parameters:
	///   - method: The name of the method.
	///   - arguments: The invocant and the positional arguments.
	///   - signatures: The forms the method has, as the message lists them.
	static func noMatch(
		_ runtime: inout Runtime, _ method: String, _ arguments: Arguments, signatures: [String]
	) -> Raise {
		var described: [String] = []
		var index = 0
		while index < arguments.count {
			let value = runtime.heap.decont(arguments[index])
			let isInstance = runtime.heap.isDefined(value) || runtime.isFailure(value)
			described.append(runtime.typeName(of: value) + (isInstance ? ":D" : ":U"))
			index += 1
		}
		let own = described.removeFirst()
		return runtime.raise(
			.multiNoMatch,
			"Cannot resolve caller \(method)(\(own): \(described.joined(separator: ", "))); none of these signatures matches:"
				+ signatures.map { "\n    " + $0 }.joined())
	}

	/// Breaks a message into lines the way the language wraps the longer
	/// messages of its exceptions: words joined by single spaces, a new line
	/// before a word that would reach the 72nd column.
	static func wrapWords(_ text: String, width: Int = 72) -> String {
		var lines: [String] = []
		var line: [Substring] = []
		var used = 0
		for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) {
			let length = word.count
			if used + length >= width {
				if line.isEmpty {
					lines.append(String(word))
					used = 0
				} else {
					lines.append(line.joined(separator: " "))
					line = [word]
					used = length
				}
			} else {
				line.append(word)
				used += 1 + length
			}
		}
		if !line.isEmpty {
			lines.append(line.joined(separator: " "))
		}
		return lines.joined(separator: "\n")
	}

	/// The message of a division by zero: `Attempt to divide 1 by zero
	/// using div`. The dividend is left out when it is zero (and so false),
	/// the operation when there is none.
	///
	/// - Parameters:
	///   - dividend: The dividend as the message shows it; `nil` when it is
	///     zero.
	///   - numerator: The value of the attribute `numerator`: the dividend
	///     as a number, zero included; `nil` when the failure has none.
	///   - how: The end of the message, for example `using div`.
	static func divisionByZero(_ runtime: inout Runtime, dividend: String?, numerator: Value?, _ how: String) -> Raise {
		var text = "Attempt to divide"
		if let dividend {
			text += " \(dividend)"
		}
		text += " by zero"
		if !how.isEmpty {
			text += " \(how)"
		}
		// The attributes of `X::Numeric::DivideByZero`: `using` is the
		// operation, `details` any other ending of the message. A numerator
		// that is a big Int, a `Num` or a `Rat` cannot be described without
		// an object, so the exception is made now.
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var fields: [(name: String, value: Value)] = []
		if let numerator {
			fields.append((name: "numerator", value: runtime.heap.keep(numerator)))
		}
		let prefix = "using "
		if how.hasPrefix(prefix) {
			let using = runtime.heap.keep(runtime.heap.makeStr(String(how.dropFirst(prefix.count))))
			fields.append((name: "using", value: using))
		} else if !how.isEmpty {
			fields.append((name: "details", value: runtime.heap.keep(runtime.heap.makeStr(how))))
		}
		let exception = runtime.heap.keep(runtime.makeException(.divideByZero, message: text, fields: fields))
		return runtime.raise(exception: exception)
	}
}
