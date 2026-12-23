// Named arguments of a call of a native function.
//
// A native function receives its positional arguments, `Arguments`, and
// nothing else: the instruction that calls one (`callNative`, `callMethod`)
// passes a pointer and a count, and that way stays as it is. A call that
// passes arguments by name takes the slow way (`callWith`), which before
// it calls the function leaves a description of the named arguments in the
// runtime and takes it away afterwards. The function asks the runtime
// about a name, see `Arguments` for the pattern.
//
// The description says which call it belongs to: the address of the first
// positional argument. A question asked with other arguments finds
// nothing, so a native function called in the ordinary way from inside one
// that was called with named arguments does not see those. No two calls
// alive at once have their arguments at one address, except a function
// that hands its own arguments on, and that one means to.

/// The named arguments of the native call that is running, if it was made
/// with any.
@usableFromInline
struct NativeNamedArguments: BitwiseCopyable {
	// The first positional argument of the call they belong to; nil when
	// no native call with named arguments is running.
	@usableFromInline var owner: UnsafePointer<Value>?
	// The symbol of each name.
	var names: UnsafePointer<UInt32>?
	// The values, as passed; rooted by whoever made the call.
	var values: UnsafePointer<Value>?
	@usableFromInline var count: Int

	init() {
		owner = nil
		names = nil
		values = nil
		count = 0
	}
}

extension Runtime {
	// Calls a native function with arguments some of which were passed by
	// name. The description of the named ones is in place for exactly the
	// time of the call; what was there before, the named arguments of a
	// native call further out, is put back.
	@inline(never)
	mutating func callNative(_ native: NativeID, with arguments: CallArguments) throws(Raise) -> Value {
		let outer = nativeNamed
		var own = NativeNamedArguments()
		if arguments.namedCount > 0 {
			own.owner = arguments.positional
			own.names = arguments.names
			own.values = arguments.named
			own.count = arguments.namedCount
		}
		nativeNamed = own
		defer { nativeNamed = outer }
		let function = natives.function(native)
		return try function(&self, Arguments(base: UnsafeMutablePointer(mutating: arguments.positional), count: arguments.positionalCount))
	}

	// The index of the last named argument passed under a name to the call
	// `arguments` belong to, or -1.
	func namedIndex(_ name: String, of arguments: Arguments) -> Int {
		guard nativeNamed.owner == UnsafePointer(arguments.base), let names = nativeNamed.names else {
			return -1
		}
		// A name no part of the program has ever used was not passed.
		guard let symbol = symbols.lookup(name) else {
			return -1
		}
		var index = nativeNamed.count - 1
		while index >= 0 {
			if names[index] == symbol.id {
				return index
			}
			index -= 1
		}
		return -1
	}

	/// The number of arguments passed by name to a native call.
	///
	/// Inlined because small functions ask it on every call: called, it
	/// would be handed a copy of the whole runtime.
	///
	/// - Parameter arguments: The arguments the native function was called
	///   with.
	@inlinable @inline(__always)
	public func namedArgumentCount(of arguments: Arguments) -> Int {
		nativeNamed.owner == UnsafePointer(arguments.base) ? nativeNamed.count : 0
	}

	/// The name of one of the arguments passed by name to a native call.
	///
	/// - Parameters:
	///   - index: From 0 to one less than
	///     ``namedArgumentCount(of:)``, in the order they were passed.
	///   - arguments: The arguments the native function was called with.
	public func namedArgumentName(at index: Int, of arguments: Arguments) -> String {
		guard nativeNamed.owner == UnsafePointer(arguments.base), let names = nativeNamed.names,
			index >= 0, index < nativeNamed.count
		else {
			return ""
		}
		return symbols.name(of: Symbol(id: names[index]))
	}

	/// The value of one of the arguments passed by name to a native call,
	/// as it was passed.
	///
	/// - Parameters:
	///   - index: From 0 to one less than
	///     ``namedArgumentCount(of:)``, in the order they were passed.
	///   - arguments: The arguments the native function was called with.
	/// - Returns: The value; ``Value/absent`` for an index out of range.
	public func namedArgumentValue(at index: Int, of arguments: Arguments) -> Value {
		guard nativeNamed.owner == UnsafePointer(arguments.base), let values = nativeNamed.values,
			index >= 0, index < nativeNamed.count
		else {
			return .absent
		}
		return values[index]
	}

	/// What a native call was passed under a name.
	///
	/// - Parameters:
	///   - name: The name, without the colon.
	///   - arguments: The arguments the native function was called with.
	/// - Returns: The value as it was passed, a container included;
	///   ``Value/absent`` when the call passed nothing under the name.
	public func namedArgument(_ name: String, of arguments: Arguments) -> Value {
		let index = namedIndex(name, of: arguments)
		guard index >= 0, let values = nativeNamed.values else {
			return .absent
		}
		return values[index]
	}

	/// Whether a native call turned an adverb on: `:g` does, `:!g` and
	/// `:g(0)` do not, and neither does a call that says nothing about it.
	///
	/// - Parameters:
	///   - name: The name, without the colon.
	///   - arguments: The arguments the native function was called with.
	/// - Throws: ``Raise`` when the truth of the value passed cannot be
	///   told.
	public mutating func namedFlag(_ name: String, of arguments: Arguments) throws(Raise) -> Bool {
		let value = namedArgument(name, of: arguments)
		if value.isAbsent {
			return false
		}
		return try truth(of: heap.decont(value))
	}

	/// ``namedFlag(_:of:)`` for an adverb with two spellings (`:g` and
	/// `:global`). Of the two, the one passed later counts.
	///
	/// - Parameters:
	///   - name: The name, without the colon.
	///   - alias: The other spelling.
	///   - arguments: The arguments the native function was called with.
	/// - Throws: ``Raise`` when the truth of the value passed cannot be
	///   told.
	public mutating func namedFlag(_ name: String, _ alias: String, of arguments: Arguments) throws(Raise) -> Bool {
		let index = max(namedIndex(name, of: arguments), namedIndex(alias, of: arguments))
		guard index >= 0, let values = nativeNamed.values else {
			return false
		}
		return try truth(of: heap.decont(values[index]))
	}

	/// Fails when a native call was passed an argument under a name the
	/// function does not take: what a routine written in the language does
	/// by itself. A method does not call this; it ignores such arguments.
	///
	/// - Parameters:
	///   - arguments: The arguments the native function was called with.
	///   - known: The names the function takes, without the colon.
	/// - Throws: ``Raise`` naming the first argument that is not among
	///   them.
	public mutating func refuseNamedArguments(of arguments: Arguments, except known: [String] = []) throws(Raise) {
		let count = namedArgumentCount(of: arguments)
		var index = 0
		while index < count {
			let name = namedArgumentName(at: index, of: arguments)
			if !known.contains(name) {
				throw raise(.adHoc, "Unexpected named argument '\(name)' passed")
			}
			index += 1
		}
	}
}
