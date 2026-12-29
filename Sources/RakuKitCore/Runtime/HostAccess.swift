// What a program may reach outside of its interpreter, and what whoever
// embeds the interpreter needs to reach inside of it.
//
// The runtime knows nothing about files, processes or the streams of the
// process. It keeps what the host said about them as plain data
// (`HostSettings`), and one switch: whether the program may reach the
// system at all. The built-in routines that would reach it ask the runtime
// first, at their entry, and everything else follows from there: there is
// one place where the answer is given, `requireSystemAccess`.

extension ExceptionName {
	/// `X::RakuKit::Denied`: the program asked for something of the system
	/// that its host does not let it have.
	public static let systemAccessDenied = ExceptionName("X::RakuKit::Denied")
}

/// What the host of an interpreter tells the runtime about the world the
/// program runs in. All of it is data: the runtime acts on none of it
/// except ``allowsSystemAccess``, and built-in routines read the rest
/// where they need it.
public struct HostSettings: Sendable {
	/// Whether the program may reach files, processes and whatever else
	/// lies outside of the interpreter. A runtime starts without.
	public var allowsSystemAccess = false
	/// The arguments of the program: what `@*ARGS` starts out with, the
	/// first time the program names it.
	public var arguments: [String] = []
	/// The working directory of the program, an absolute path: what
	/// relative paths are resolved against. It belongs to the interpreter;
	/// the working directory of the process is never read or changed.
	public var workingDirectory = "/"
	/// The path of the program that runs the code; `nil` when the host
	/// names none.
	public var executablePath: String? = nil
	/// What the running program is told its source is called: set by
	/// whoever starts a unit as a program.
	public var programName = "-e"
	/// The directories modules are looked for in, in order, before the
	/// modules shipped with the library.
	public var modulePaths: [String] = []
	/// The modules every unit of a program imports before its first
	/// statement.
	public var preloadedModules: [String] = []

	/// Creates the settings of a program that reaches nothing.
	public init() {}
}

extension Runtime {
	// MARK: Access to the system

	/// Describes the refusal of an operation that reaches outside of the
	/// interpreter, and returns the error to throw. A routine whose
	/// failures the program gets as a `Failure` throws it that way:
	///
	/// ```swift
	/// guard runtime.host.allowsSystemAccess else {
	/// 	throw runtime.asFailure(runtime.systemAccessDenied("open"))
	/// }
	/// ```
	///
	/// - Parameter operation: The name of the operation as a program
	///   writes it, for example `slurp` or `run`.
	/// - Returns: The error to throw.
	public mutating func systemAccessDenied(_ operation: String) -> Raise {
		raise(
			.systemAccessDenied,
			"The host of this program does not let it use '\(operation)'",
			fields: [FaultField("operation", .string(operation))]
		)
	}

	/// Fails unless the host lets the program reach the system. Every
	/// built-in routine that reads or writes a file, starts a process or
	/// otherwise reaches outside of the interpreter calls this first:
	///
	/// ```swift
	/// static func slurp(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
	/// 	try runtime.requireSystemAccess("slurp")
	/// 	…
	/// }
	/// ```
	///
	/// - Parameter operation: The name of the operation as a program
	///   writes it.
	/// - Throws: ``Raise`` of class `X::RakuKit::Denied`, which the
	///   program can catch.
	public mutating func requireSystemAccess(_ operation: String) throws(Raise) {
		if !host.allowsSystemAccess {
			throw systemAccessDenied(operation)
		}
	}

	/// Puts the check of ``requireSystemAccess(_:)`` in front of a
	/// built-in routine that does not make it itself: the routine then
	/// fails, before it does anything, in a program that may not reach
	/// the system.
	///
	/// - Parameter name: The name the routine is registered under, which
	///   is also the name the refusal gives.
	/// - Returns: `false`, having done nothing, when no routine has the
	///   name.
	@discardableResult
	public mutating func requireSystemAccess(forRoutine name: String) -> Bool {
		guard let id = findRoutine(name) else {
			return false
		}
		let original = natives.function(id)
		// The arguments are handed on as they are, so the routine still
		// finds the ones passed by name.
		natives.replace(id) { (runtime: inout Runtime, arguments: Arguments) throws(Raise) -> Value in
			try runtime.requireSystemAccess(name)
			return try original(&runtime, arguments)
		}
		return true
	}

	// MARK: Input and arguments

	/// The next piece of the program's standard input, of any length;
	/// `nil` at the end of the input and when nobody provides any. A
	/// built-in that reads asks again after `nil`: an input that had ended
	/// can go on.
	public func readInput() -> String? {
		guard let provider = inputProvider else {
			return nil
		}
		return provider()
	}

	// `@*ARGS`: the array of the package `GLOBAL` under that name, filled
	// from the settings of the host the first time it is asked for. What
	// the program does to it afterwards stays.
	mutating func argumentsArray() -> Value {
		let array = globalVariable("@ARGS")
		if argumentsAreLoaded || !heap.isArray(array) {
			return array
		}
		argumentsAreLoaded = true
		// The array is a variable of a package, which keeps it alive.
		for text in host.arguments {
			let scope = heap.openScope()
			let element = heap.keep(heap.makeStr(text))
			do {
				try arrayPush(array, element)
			} catch {
				clearPendingFailure()
			}
			heap.closeScope(scope)
		}
		return array
	}

	// MARK: Calls and attributes by name

	/// Calls a method by name from Swift code with positional and named
	/// arguments.
	///
	/// The invocant and the arguments are protected for the duration of
	/// the call; the result is not rooted.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - invocant: The object to call the method on; a container is
	///     replaced by its content.
	///   - positional: The positional arguments after the invocant.
	///   - named: The arguments passed by name.
	/// - Returns: The result of the method.
	/// - Throws: ``Raise`` when there is no such method, the method does
	///   not take the arguments, or the method fails.
	public mutating func callMethod(
		_ name: Symbol,
		on invocant: Value,
		_ positional: [Value],
		named: [(name: String, value: Value)]
	) throws(Raise) -> Value {
		if named.isEmpty {
			return try callMethod(name, on: invocant, positional)
		}
		let receiver = heap.decont(invocant)
		let entry = findMethod(name, on: receiver)
		switch entry.kind {
		case .absent:
			return try callMissingMethod(name, on: receiver, positional, named: named)
		case .code:
			return try call(.object(entry.code), [receiver] + positional, named: named)
		case .native:
			// Native code calling native code, as in `invoke`. Asked
			// here and not in `callNative(_:with:)`: that function is
			// also how compiled code calls a native function with
			// named arguments (`callNativeThreading`, from the binder),
			// where no native code stands in between and every call
			// would pay for the question.
			try requireNativeStack()
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			// Roots protected in a row are adjacent: the invocant, the
			// positional arguments, then the named ones.
			let first = heap.protect(receiver)
			for argument in positional {
				heap.protect(argument)
			}
			for argument in named {
				heap.protect(argument.value)
			}
			let names = UnsafeMutablePointer<UInt32>.allocate(capacity: named.count)
			defer { names.deallocate() }
			for (index, argument) in named.enumerated() {
				names[index] = symbols.intern(argument.name).id
			}
			let rooted = UnsafePointer(heap.scopedRootPointer(first))
			let arguments = CallArguments(
				positional: rooted,
				positionalCount: positional.count + 1,
				names: UnsafePointer(names),
				named: rooted + 1 + positional.count,
				namedCount: named.count
			)
			return try callNative(entry.native, with: arguments)
		}
	}

	/// The value of an attribute of an object, found by the name the class
	/// declares it under: the first class in the method resolution order
	/// of the object's type that declares an attribute of the name
	/// answers. The accessor of the attribute is not called, and an
	/// attribute that was never given a value reads as its default.
	///
	/// - Parameters:
	///   - object: The object; a container is replaced by its content.
	///   - name: The name with the sigil and the twigil `!`, as the body
	///     of the class writes it: `$!x`, `@!items`.
	/// - Returns: The value, without a container; not rooted.
	/// - Throws: ``Raise`` for a value that is not an instance of a class,
	///   and when no class of the object declares the attribute.
	public mutating func attributeValue(of object: Value, named name: String) throws(Raise) -> Value {
		let subject = heap.decont(object)
		let shown = typeName(of: subject)
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Reading may give the attribute its container, which allocates,
		// and so does describing the failure.
		heap.protect(subject)
		guard subject.isObject else {
			throw attributeNotFound(name, on: subject, shown)
		}
		let header = heap.header(of: subject.ref)
		if header.isTypeObject {
			throw raise(.adHoc, "Cannot look up attributes in a \(shown) type object. Did you forget a '.new'?")
		}
		for type in types.mro(of: header.typeID) {
			guard let info = types.classInfo(type) else {
				continue
			}
			let count = info.pointee.attributes.count
			var index = 0
			while index < count {
				if info.pointee.attributes[index].declaration.variableName == name {
					return try attributeValue(of: subject, declaredBy: type, index: index)
				}
				index += 1
			}
		}
		throw attributeNotFound(name, on: subject, shown)
	}

	// The failure of reading an attribute no class of the object declares:
	// what a program gets that calls the accessor of that name, the
	// exception of a method that does not exist, with its attributes
	// filled in. `subject` lies in rooted memory.
	mutating func attributeNotFound(_ name: String, on subject: Value, _ shown: String) -> Raise {
		// The accessor has the name without the sigil and the twigil.
		var method = name
		if let first = method.unicodeScalars.first, first == "$" || first == "@" || first == "%" || first == "&" {
			method.removeFirst()
			if method.hasPrefix("!") || method.hasPrefix(".") {
				method.removeFirst()
			}
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let methodName = heap.keep(heap.makeStr(method))
		let typeName = heap.keep(heap.makeStr(shown))
		let made = heap.keep(
			makeException(
				.methodNotFound,
				message: "No such method '\(method)' for invocant of type '\(shown)'",
				fields: [
					(name: "method", value: methodName),
					(name: "typename", value: typeName),
					(name: "private", value: .bool(false)),
					(name: "invocant", value: subject),
				]
			))
		return raise(exception: made)
	}

	/// Defines what this file throws. Called once, when the runtime is
	/// created.
	mutating func installCoreHost() {
		defineExceptionType(.systemAccessDenied)
	}
}
