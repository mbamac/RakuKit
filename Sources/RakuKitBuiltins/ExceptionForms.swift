// What an exception says of itself (`.message`, `.Str`, `.gist`), what a
// handled `Failure` says, the smartmatch of `*`, and the report of an
// exception nothing caught when the program asks for it as JSON.
//
// **No message.** An exception the interpreter throws carries its message.
// One a program makes with `.new` of a class that declares no `message`
// has nothing to say: its `message` is a `Failure` of `X::StubCode`, and
// every form below takes an undefined message for "no message" and says
// something else in its place.
//
// **Thrown or not.** `.gist` of an exception that has been thrown adds where
// it comes from, one call per line; one that has not is just its message.

import RakuKitCore

extension ExceptionName {
	/// `X::StubCode`: code that only says it is still to be written.
	static let stubCode = ExceptionName("X::StubCode")
}

/// What a script writes to its standard error for the exception that ended
/// it, when its environment asks for another form than the plain report.
///
/// The environment is the program's `%*ENV` as the program left it, or the
/// environment of the process when the program never looked at `%*ENV`.
/// `RAKU_EXCEPTIONS_HANDLER=JSON` gives the exception as one JSON object:
/// its class name, under it the message and the public attributes. Any
/// other value, or none, leaves the plain report.
///
/// Call it while the failure is pending. When the form applies, it takes
/// the failure: what the caller needs of it is read before.
///
/// - Parameter runtime: The runtime the program ran in.
/// - Returns: The text, without a line end; `nil` for the plain report,
///   also when the exception cannot be put into the other form.
public func alternativeExceptionReport(_ runtime: inout Runtime) -> String? {
	ExceptionForms.alternativeReport(&runtime)
}

enum ExceptionForms {
	// The variable of the environment that names the form of the report.
	static let handlerVariable = "RAKU_EXCEPTIONS_HANDLER"
	static let stubCodeMessage = "Stub code executed"
	// The class of warnings, whose message is what was warned with.
	static let warningClassName = "CX::Warn"
	// The message of an `X::AdHoc` made without a payload.
	static let unexplainedMessage = "Unexplained error"
	// What the trace of a thrown exception shows when nothing is known.
	static let noBacktrace = "  (no backtrace available)"

	// Installed last, so that the native functions registered before keep
	// their numbers.
	static func installFail(into runtime: inout Runtime) {
		runtime.addMethod("fail", to: .exception, exceptionFail)
		// The class is named by programs, not only thrown: `::('X::StubCode')`.
		runtime.defineExceptionType(.stubCode)
	}

	// `.fail` of an exception: a `Failure` of it instead of the throw. The
	// call gives the failure; it does not leave the routine it is in, so
	// only as its last statement does the routine return it.
	static func exceptionFail(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant), runtime.heap.isDefined(invocant) else {
			throw Support.typeObjectInvocant(&runtime, "fail", "Exception", invocant)
		}
		throw runtime.asFailure(runtime.raise(exception: invocant))
	}

	static func install(into runtime: inout Runtime) {
		runtime.addMethod("ACCEPTS", to: .whatever, whateverAccepts)
		runtime.addMethod("message", to: .exception, exceptionMessage)
		runtime.addMethod("Str", to: .exception, exceptionStr)
		runtime.addMethod("gist", to: .exception, exceptionGist)
		runtime.addMethod("Str", to: .failure, failureText)
		runtime.addMethod("gist", to: .failure, failureText)
		runtime.addMethod("raku", to: .exception, exceptionRaku)
		runtime.addMethod("raku", to: .failure, failureRaku)
		runtime.registerRoutine("WHAT", whatRoutine)
	}

	// MARK: Whatever

	// `*` accepts everything, which makes `when *` a default. The type
	// object `Whatever` accepts what any type object accepts.
	static func whateverAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(2, arguments, "ACCEPTS", &runtime)
		let invocant = runtime.heap.decont(arguments[0])
		if Support.isTypeObject(runtime, invocant) {
			return try TypeAndEquivalence.typeAccepts(&runtime, invocant, arguments[1])
		}
		return .bool(true)
	}

	// MARK: Exceptions

	// `Exception.message`: the message the exception carries, as a text.
	// One without any (made by `.new` of a class that declares no
	// `message`) answers with a `Failure` of `X::StubCode`. Made so, an
	// `X::AdHoc` has the message of an error nobody explained, a control
	// exception says what it is (`<next control exception>`), and a
	// warning has no text yet: `Any`.
	static func exceptionMessage(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		if runtime.isException(invocant) && runtime.heap.field(invocant.ref, ExceptionLayout.payload).isAbsent {
			let type = runtime.heap.typeID(of: invocant)
			if runtime.types.isSubtype(type, of: .adHoc) {
				return runtime.heap.makeStr(unexplainedMessage)
			}
			if let warning = runtime.findType(named: warningClassName), runtime.types.isSubtype(type, of: warning) {
				return .object(runtime.types.typeObject(of: .any))
			}
			let text = runtime.exceptionMessage(of: invocant)
			if !text.isEmpty {
				return runtime.heap.makeStr(text)
			}
			return runtime.failure(runtime.raise(.stubCode, stubCodeMessage))
		}
		return runtime.heap.makeStr(runtime.exceptionMessage(of: invocant))
	}

	// `.raku` of an exception: the call that makes it, also for a class the
	// runtime defined without attributes. The payload of an `X::AdHoc` is
	// a field, not an attribute, and is shown first; without one it is the
	// message such an exception has.
	static func exceptionRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant) else {
			return try StringMethods.muRaku(&runtime, arguments)
		}
		let form = try ObjectForms.instanceForm(&runtime, invocant)
		guard runtime.types.isSubtype(runtime.heap.typeID(of: invocant), of: .adHoc) else {
			return runtime.heap.makeStr(form)
		}
		// The exception keeps its payload.
		let payload = runtime.heap.field(invocant.ref, ExceptionLayout.payload)
		var shownPayload = StringMethods.quoted(unexplainedMessage)
		if !payload.isAbsent {
			shownPayload = try ObjectForms.rakuText(&runtime, payload, itemized: false)
		}
		let call = "\(runtime.typeName(of: invocant)).new"
		guard form.hasPrefix(call + "(") else {
			return runtime.heap.makeStr(call + "(payload => " + shownPayload + ")")
		}
		let rest = String(form.dropFirst(call.count + 1))
		return runtime.heap.makeStr(call + "(payload => " + shownPayload + ", " + rest)
	}

	// `WHAT(value)`: the type object of the value, as `.WHAT` gives it.
	static func whatRoutine(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expectOne(upTo: 1, arguments, &runtime)
		return runtime.typeObject(of: arguments[0])
	}

	// `Exception.Str`: the message, or, without one, a sentence that names
	// the class.
	static func exceptionStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant) else {
			return try asAnyOther("Str", &runtime, arguments)
		}
		if let text = try messageText(&runtime, invocant) {
			return runtime.heap.makeStr(text)
		}
		return runtime.heap.makeStr("Something went wrong in \(Support.typeObjectGist(runtime, invocant))")
	}

	// `Exception.gist`: the message; for an exception that has been
	// thrown, followed by the calls it comes from. Without a message the
	// class is named in its place. The type object of an exception class
	// shows as every type object does.
	static func exceptionGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isException(invocant) else {
			if Support.isTypeObject(runtime, invocant) {
				return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
			}
			return try asAnyOther("gist", &runtime, arguments)
		}
		let message = try messageText(&runtime, invocant)
		let name = runtime.typeName(of: invocant)
		guard wasThrown(runtime, invocant) else {
			return runtime.heap.makeStr(message ?? "Unthrown \(name) with no message")
		}
		let trace = traceLines(&runtime, of: invocant)
		return runtime.heap.makeStr((message ?? "Died with \(name)") + "\n" + trace)
	}

	// What a method of exceptions does for an invocant that is not one:
	// what `Any` does under the name.
	static func asAnyOther(_ name: String, _ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let symbol = runtime.symbols.intern(name)
		let entry = runtime.types.findMethod(symbol, in: .any)
		guard entry.isPresent else {
			return runtime.heap.makeStr(runtime.typeName(of: arguments[0]))
		}
		return try runtime.invoke(entry, arguments)
	}

	// The message of an exception as the forms show it: what its method
	// `message` gives, as a text; nil when that is undefined or the method
	// fails. A failure that says nothing about the exception is passed on
	// (`Support.mustPassOn`). `exception` lies in rooted memory.
	static func messageText(_ runtime: inout Runtime, _ exception: Value) throws(Raise) -> String? {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let name = runtime.symbols.intern("message")
		let answer: Value
		do {
			answer = runtime.heap.keep(try runtime.callMethod(name, on: exception))
		} catch {
			if Support.mustPassOn(runtime) {
				throw error
			}
			_ = runtime.takeFault()
			return nil
		}
		let content = runtime.heap.decont(answer)
		if content.isAbsent || !runtime.heap.isDefined(content) {
			return nil
		}
		return try runtime.stringify(content)
	}

	// Whether an exception has been thrown: it knows where from, or where
	// the `Failure` it came out of was made.
	static func wasThrown(_ runtime: borrowing Runtime, _ exception: Value) -> Bool {
		!runtime.heap.field(exception.ref, ExceptionLayout.frame).isAbsent
			|| runtime.heap.field(exception.ref, ExceptionLayout.line).isInt
			|| runtime.heap.isList(runtime.heap.field(exception.ref, ExceptionLayout.backtrace))
	}

	// The lines a thrown exception shows under its message, each with its
	// line end: the calls it comes from, as far as they were written down;
	// else the place it was thrown at; else the calls running now.
	// `exception` lies in rooted memory.
	static func traceLines(_ runtime: inout Runtime, of exception: Value) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The exception keeps the trace it gives.
		let kept = runtime.backtrace(of: exception)
		if runtime.heap.isList(kept) && runtime.heap.listCount(kept.ref) > 0 {
			return runtime.traceText(of: kept)
		}
		let origin = runtime.heap.field(exception.ref, ExceptionLayout.frame)
		if origin.isObject {
			let line = runtime.heap.field(exception.ref, ExceptionLayout.line)
			let code = Value.object(runtime.heap.code(of: origin.ref))
			let place = runtime.heap.keep(runtime.makeList([code, line.isInt ? line : .int(0)]))
			return runtime.traceText(of: place)
		}
		let running = runtime.heap.keep(runtime.rawTrace())
		let text = runtime.traceText(of: running)
		return text.isEmpty ? noBacktrace : text
	}

	// MARK: Failure

	// `Failure.Str` and `.gist`: an unhandled failure is thrown; a handled
	// one says so, with the message of its exception and where it was made.
	// The type object shows as every type object does.
	static func failureText(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isFailure(invocant) else {
			return runtime.heap.makeStr(Support.typeObjectGist(runtime, invocant))
		}
		guard runtime.isHandled(invocant) else {
			throw runtime.raise(failure: invocant)
		}
		// The failure keeps its exception.
		let exception = runtime.heap.field(invocant.ref, FailureLayout.exception)
		var message = "\(runtime.typeName(of: exception)) with no message"
		if let text = try messageText(&runtime, exception) {
			message = text
		}
		let trace = runtime.traceText(of: runtime.heap.field(invocant.ref, FailureLayout.trace))
		return runtime.heap.makeStr("(HANDLED) " + message + "\n" + trace)
	}

	// `Failure.raku`: the call that makes a failure of the same exception.
	// A handled failure is that call passed through `orelse` to a block
	// that returns it: read as a program, the text gives a failure that is
	// handled again. Asking for the form neither handles nor throws.
	static func failureRaku(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard runtime.isFailure(invocant) else {
			return runtime.heap.makeStr(runtime.typeName(of: invocant))
		}
		// The failure keeps its exception.
		let exception = runtime.heap.field(invocant.ref, FailureLayout.exception)
		let shownException = try ObjectForms.rakuText(&runtime, exception, itemized: false)
		let call = "Failure.new(exception => " + shownException + ", backtrace => Backtrace.new)"
		if runtime.isHandled(invocant) {
			return runtime.heap.makeStr("(" + call + " orelse { $_ })")
		}
		return runtime.heap.makeStr(call)
	}

	// MARK: The report as JSON

	// The report for `alternativeExceptionReport`.
	static func alternativeReport(_ runtime: inout Runtime) -> String? {
		// Reading the environment throws nothing and changes nothing: the
		// failure is still pending afterwards.
		guard handlerName(runtime) == "JSON" else {
			return nil
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		guard let taken = runtime.takeException() else {
			return nil
		}
		let exception = runtime.heap.keep(taken)
		do {
			return try json(&runtime, exception)
		} catch {
			// A form that cannot be made gives way to the plain report.
			_ = runtime.takeFault()
			return nil
		}
	}

	// The form the program asks for: the variable in its `%*ENV`, or in the
	// environment of the process when the program never made `%*ENV`.
	static func handlerName(_ runtime: borrowing Runtime) -> String? {
		if let variable = runtime.existingGlobalVariable("%ENV") {
			let environment = runtime.heap.decont(variable)
			guard runtime.heap.isHash(environment) else {
				return nil
			}
			let slot = runtime.hashFind(environment.ref, handlerVariable)
			if slot.isAbsent {
				return nil
			}
			let value = runtime.heap.decont(slot)
			guard !value.isAbsent, runtime.heap.isStr(value) else {
				return nil
			}
			return runtime.heap.string(of: value)
		}
		return runtime.environmentProvider?().first { entry in entry.name == handlerVariable }?.value
	}

	// An exception as JSON: its class name, under it the message (`null`
	// when it has none) and every public attribute by the name of its
	// accessor. `exception` lies in rooted memory.
	static func exceptionJSON(_ runtime: inout Runtime, _ exception: Value) throws(Raise) -> String {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let type = runtime.heap.typeID(of: exception)
		let messageName = runtime.symbols.intern("message")
		let message = runtime.heap.keep(try runtime.callMethod(messageName, on: exception))
		let shownMessage = try json(&runtime, message)
		var members = ["\"message\":" + shownMessage]
		var seen: Set<String> = ["message"]
		if runtime.types.isSubtype(type, of: .adHoc) {
			// The payload is a field of the exception, not an attribute.
			seen.insert("payload")
			let payload = runtime.heap.field(exception.ref, ExceptionLayout.payload)
			let shownPayload = try attributeJSON(&runtime, payload)
			members.append("\"payload\":" + shownPayload)
		}
		for (owner, index) in runtime.introspectAttributes(of: type) {
			let declaration = runtime.types.attributes(of: owner)[index]
			guard declaration.isPublic, !seen.contains(declaration.name) else {
				continue
			}
			seen.insert(declaration.name)
			let accessor = runtime.symbols.intern(declaration.name)
			let value = runtime.heap.keep(try runtime.callMethod(accessor, on: exception))
			let shown = try attributeJSON(&runtime, value)
			members.append(quoted(declaration.name) + ":" + shown)
		}
		return "{" + quoted(runtime.typeName(of: exception)) + ":{" + members.joined(separator: ",") + "}}"
	}

	// The value of an attribute: a defined value that is not a number, a
	// list or a hash is given as its text. `value` lies in rooted memory.
	static func attributeJSON(_ runtime: inout Runtime, _ value: Value) throws(Raise) -> String {
		let content = runtime.plainNum(runtime.heap.decont(value))
		if content.isAbsent || !runtime.heap.isDefined(content) || isNumber(runtime, content)
			|| runtime.heap.isList(content) || runtime.isRange(content)
			|| runtime.heap.isHash(content) || runtime.heap.isPair(content)
		{
			return try json(&runtime, content)
		}
		return quoted(try runtime.stringify(content))
	}

	static func isNumber(_ runtime: borrowing Runtime, _ value: Value) -> Bool {
		value.isBool || value.isInt || value.isNum || runtime.heap.isBigInt(value) || runtime.heap.isRational(value)
			|| Allomorphs.isAllomorph(runtime, value)
	}

	// A value as JSON. Undefined values are `null`, an allomorph is its
	// number, a rational and a floating-point number keep the mark of
	// their kind (`1.0`, `1e0`), a sequence and a finite range are lists,
	// a pair is an object of one member. What has no JSON form is an
	// object that says so. `value` lies in rooted memory.
	static func json(_ runtime: inout Runtime, _ given: Value) throws(Raise) -> String {
		let value = runtime.plainNum(runtime.heap.decont(given))
		if value.isAbsent || !runtime.heap.isDefined(value) {
			return "null"
		}
		if value.isBool {
			return value.boolValue ? "true" : "false"
		}
		if Allomorphs.isAllomorph(runtime, value) {
			// The allomorph keeps its number.
			let number = Allomorphs.numericPart(runtime, value)
			return try json(&runtime, number)
		}
		if runtime.heap.isStr(value) {
			return quoted(runtime.heap.string(of: value))
		}
		if value.isInt || runtime.heap.isBigInt(value) {
			return try runtime.stringify(value)
		}
		if runtime.heap.isRational(value) {
			let text = try runtime.stringify(value)
			return text.contains(".") ? text : text + ".0"
		}
		if value.isNum {
			if value.numValue.isNaN || value.numValue.isInfinite {
				return "null"
			}
			let text = try runtime.stringify(value)
			return text.contains("e") ? text : text + "e0"
		}
		// From here on the value may hold others, itself among them.
		try runtime.requireNativeStack()
		if runtime.isException(value) {
			return try exceptionJSON(&runtime, value)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		var elements = value
		if runtime.isSeq(value) {
			elements = runtime.heap.keep(try runtime.reify(value))
		} else if runtime.isRange(value) {
			if runtime.isInfiniteRange(value.ref) {
				return quoted(try runtime.stringify(value))
			}
			elements = runtime.heap.keep(try runtime.reify(value))
		}
		if runtime.heap.isList(elements) {
			try runtime.refuseLazy(elements, "list", onto: "List")
			var parts: [String] = []
			var index = 0
			// The count is read again on every turn: a sequence among the
			// elements runs code when it is listed.
			while index < runtime.heap.listCount(elements.ref) {
				let element = runtime.listValue(elements.ref, index)
				parts.append(try json(&runtime, element))
				index += 1
			}
			return "[" + parts.joined(separator: ",") + "]"
		}
		if runtime.heap.isHash(value) {
			var parts: [String] = []
			var entry = 0
			while entry < runtime.heap.hashEntryCount(value.ref) {
				let key = runtime.heap.hashEntryKey(value.ref, entry)
				if !key.isAbsent {
					let name = try json(&runtime, key)
					let slot = runtime.heap.hashEntrySlot(value.ref, entry)
					let shown = try json(&runtime, slot)
					parts.append(name + ":" + shown)
				}
				entry += 1
			}
			return "{" + parts.joined(separator: ",") + "}"
		}
		if runtime.heap.isPair(value) {
			let key = runtime.heap.pairKey(value.ref)
			let name = try json(&runtime, key)
			let pairValue = runtime.heap.pairValue(value.ref)
			let shown = try json(&runtime, pairValue)
			return "{" + name + ":" + shown + "}"
		}
		return "{\"0\":\"null\"}"
	}

	// A text as a JSON string: quotes and backslashes escaped, line ends
	// and tabs by their letters, other control characters by their codes,
	// characters beyond the basic plane as surrogate pairs.
	static func quoted(_ text: String) -> String {
		var result = "\""
		for scalar in text.unicodeScalars {
			switch scalar.value {
			case 0x22:
				result += "\\\""
			case 0x5C:
				result += "\\\\"
			case 0x0A:
				result += "\\n"
			case 0x0D:
				result += "\\r"
			case 0x09:
				result += "\\t"
			case 0 ..< 0x20:
				result += "\\u" + hexDigits(scalar.value, uppercase: false)
			case 0x10000...:
				let offset = scalar.value - 0x10000
				result += "\\u" + hexDigits(0xD800 + (offset >> 10), uppercase: true)
				result += "\\u" + hexDigits(0xDC00 + (offset & 0x3FF), uppercase: true)
			default:
				result.unicodeScalars.append(scalar)
			}
		}
		return result + "\""
	}

	// A number as at least four hexadecimal digits.
	static func hexDigits(_ value: UInt32, uppercase: Bool) -> String {
		let digits = String(value, radix: 16, uppercase: uppercase)
		return String(repeating: "0", count: max(0, 4 - digits.count)) + digits
	}
}
