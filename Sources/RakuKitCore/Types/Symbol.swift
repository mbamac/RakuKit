// Interned names: methods, attributes and variables are compared by number.

/// An interned name.
///
/// Two symbols of one interpreter are equal exactly when their names are
/// equal, so tables keyed by names compare 32-bit numbers instead of strings.
public struct Symbol: BitwiseCopyable, Sendable, Hashable {
	/// Index of the name in the symbol table; 0 is not a name.
	public var id: UInt32

	/// Creates a symbol from a table index.
	@inlinable @inline(__always)
	public init(id: UInt32) {
		self.id = id
	}

	/// Not a name.
	@inlinable @inline(__always)
	public static var null: Symbol { Symbol(id: 0) }
}

/// The names interned by one interpreter.
///
/// Interning happens while compiling and while registering built-ins, not
/// while running, so the table is built on Swift collections. It is
/// non-copyable: a copy would hand out the same numbers for different names.
public struct SymbolTable: ~Copyable {
	var names: [String]
	var ids: [String: UInt32]

	/// Creates a table that holds no names.
	public init() {
		// Index 0 is taken so that no name gets the number of `Symbol.null`.
		names = [""]
		ids = [:]
	}

	/// Returns the symbol of a name, adding the name on first use.
	public mutating func intern(_ name: String) -> Symbol {
		if let id = ids[name] {
			return Symbol(id: id)
		}
		let id = UInt32(names.count)
		names.append(name)
		ids[name] = id
		return Symbol(id: id)
	}

	/// Returns the symbol of a name if the name has been interned.
	public func lookup(_ name: String) -> Symbol? {
		guard let id = ids[name] else {
			return nil
		}
		return Symbol(id: id)
	}

	/// The name of a symbol; the empty string for `Symbol.null`.
	public func name(of symbol: Symbol) -> String {
		precondition(Int(symbol.id) < names.count, "symbol from another interpreter")
		return names[Int(symbol.id)]
	}

	/// Number of interned names.
	public var count: Int { names.count - 1 }
}
