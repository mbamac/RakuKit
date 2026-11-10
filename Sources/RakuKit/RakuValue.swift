// A Raku value held by the host application.

import RakuKitCore

/// A handle to a value that lives in an interpreter.
///
/// The handle keeps the value alive: it registers the value as a root of the
/// interpreter's collector and releases the root when the handle is
/// destroyed. It also keeps its interpreter alive. A handle can be passed
/// between threads and read on any of them.
///
/// The accessors read simple values without converting between types: each
/// one returns `nil` unless the value has exactly the matching Raku type. A
/// program that wants a conversion does it in Raku (`+$x`, `~$x`, `?$x`).
public final class RakuValue: Sendable {
	private let core: InterpreterCore
	private let root: RootIndex
	// The simple value, copied when the handle was made. Values of these
	// types never change, so reading the copy needs no trip to the
	// interpreter's thread.
	private let snapshot: ValueSnapshot

	init(core: InterpreterCore, root: RootIndex, snapshot: ValueSnapshot) {
		self.core = core
		self.root = root
		self.snapshot = snapshot
	}

	deinit {
		// The root table belongs to the interpreter's thread. Nobody waits
		// for the release: a handle can die on any thread, that one included.
		let root = self.root
		core.enqueue { runtime in
			runtime.heap.removePermanentRoot(root)
		}
	}

	/// The value as an integer: non-`nil` when the value is a defined `Int`
	/// that fits in `Int`.
	public var int: Int? {
		if case .int(let value) = snapshot {
			return value
		}
		return nil
	}

	/// The value as a floating-point number: non-`nil` when the value is a
	/// defined `Num`.
	public var double: Double? {
		if case .double(let value) = snapshot {
			return value
		}
		return nil
	}

	/// The value as text: non-`nil` when the value is a defined `Str`.
	public var string: String? {
		if case .string(let value) = snapshot {
			return value
		}
		return nil
	}

	/// The value as a truth value: non-`nil` when the value is a defined
	/// `Bool`.
	public var bool: Bool? {
		if case .bool(let value) = snapshot {
			return value
		}
		return nil
	}
}
