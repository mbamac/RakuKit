// The limit of calls that nest through native code.
//
// Frames of Raku code live in the memory of a task, and their number is
// limited there. A native function that calls code back, though, enters a
// new interpreter loop on the native stack: a comparison block of `sort`
// that sorts, a `gist` method that shows a list of its own object, a
// `gather` that reads another. Such a chain is limited by the stack of the
// thread alone, and running off its end takes the whole process down.
//
// So every place that enters a loop from native code first asks how much
// of the native stack is left, and fails with the error of calls nested
// too deep while there is still room to report it. What is asked is the
// room, not a count of levels: one level takes many times more stack in an
// unoptimized build than in an optimized one, and threads differ in size.

import Darwin

/// The part of the native stack loops may be entered in.
///
/// The addresses belong to one thread of one process. They are never part
/// of a snapshot, and nothing sets them when a runtime is made: the window
/// starts out empty, the first question measures the thread it is asked
/// on, and so does every question asked at an address outside the window.
/// A runtime therefore does not have to know which thread it lives on, and
/// one that is handed to another thread between calls measures again by
/// itself. What this relies on is that the stacks of two live threads do
/// not overlap; a runtime that outlives the thread it was last used on is
/// the one case in which a stale window could be believed.
///
/// The type and the two fields of the window are visible to inlined code
/// of other modules: the question is asked by the library once per level
/// of a structure it walks, and is two reads and a comparison there too.
@usableFromInline
struct NativeStackGuard {
	/// The share of a thread's stack kept back below the lowest address a
	/// loop is entered at, as a divisor: the room of the native code that
	/// runs between two questions, and of code that never asks.
	static let reserveDivisor: UInt = 16

	/// The share of the reserve leave actions may use, as a divisor. The
	/// actions of the frames a failure ends are called from native code on
	/// its way out, possibly right where the stack was found short; they
	/// get some of the reserve so that cleaning up still runs, and the
	/// rest stays below them.
	static let leaveShareDivisor: UInt = 2

	// The lowest address a loop may be entered at, and the distance from
	// there to the base of the stack. The stack grows down, so the address
	// of a local variable lies in the window while `address - limit` is
	// less than `span`: one subtraction answers for both ends. Both are
	// zero while nothing is known, which no address satisfies.
	@usableFromInline var limit: UInt = 0
	@usableFromInline var span: UInt = 0
	// How far the window reaches into the reserve while it is lent,
	// measured with the window and zero as long as nothing is known.
	var share: UInt = 0
	// Whether a scope is being cleaned up from native code: the window
	// then reaches into the reserve.
	var isLending = false

	/// Measures the stack of the current thread and tells whether `address`,
	/// that of a local variable of the caller, is too close to its end for
	/// another loop.
	///
	/// An address that is not on the stack the system reports for the
	/// thread is never refused: nothing is known about the memory it lies
	/// in, and the window stays empty so that the next question measures
	/// again.
	mutating func measure(at address: UInt) -> Bool {
		let thread = pthread_self()
		let base = UInt(bitPattern: pthread_get_stackaddr_np(thread))
		let size = UInt(bitPattern: pthread_get_stacksize_np(thread))
		guard size != 0, size <= base, address < base, address >= base - size else {
			limit = 0
			span = 0
			share = 0
			return false
		}
		let reserve = size / NativeStackGuard.reserveDivisor
		share = reserve / NativeStackGuard.leaveShareDivisor
		limit = base - size + (isLending ? reserve - share : reserve)
		span = base - limit
		return address < limit
	}

	/// Lets the calls made from here on use part of the reserve. Returns
	/// whether this call is the one that started it; a leave action that
	/// runs inside another gets no more than the first one got.
	///
	/// The window is moved, not measured again: scopes are cleaned up in
	/// loops, and asking the thread each time can be seen there. Moving an
	/// unknown window leaves it unknown.
	mutating func lend() -> Bool {
		if isLending {
			return false
		}
		isLending = true
		limit &-= share
		span &+= share
		return true
	}

	/// Takes back what `lend()` gave.
	mutating func endLending() {
		isLending = false
		limit &+= share
		span &-= share
	}
}

extension Runtime {
	/// Whether the native stack is too short to go deeper: for another
	/// interpreter loop, or for one more level of a structure that native
	/// code walks by calling itself. Asked before anything is changed.
	///
	/// The common answer costs the address of a local variable, two reads
	/// and a comparison; the thread is asked about its stack only when the
	/// address lies outside the window measured before.
	///
	/// Code that can throw asks ``requireNativeStack()`` instead. This
	/// form is for code that has an answer of its own for a structure it
	/// cannot walk to the end.
	@inlinable @inline(__always)
	public mutating func nativeStackIsExhausted() -> Bool {
		var marker: UInt8 = 0
		let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
		if address &- nativeStack.limit < nativeStack.span {
			return false
		}
		return measureNativeStack(at: address)
	}

	/// Fails with the error of calls nested too deep when the native
	/// stack is too short to go one level deeper.
	///
	/// A native function that walks a value by calling itself (the
	/// elements of a list that may hold lists, the two sides of a
	/// comparison, the values of a junction) calls this where it starts
	/// on a value, once per level and not once per element:
	///
	/// ```swift
	/// static func equivalent(_ runtime: inout Runtime, _ a: Value, _ b: Value) throws(Raise) -> Bool {
	/// 	try runtime.requireNativeStack()
	/// 	…
	/// }
	/// ```
	///
	/// A function that goes deeper only by calling a method, a routine or
	/// code of the program through the runtime does not need to: those
	/// calls ask by themselves. Whoever turns every failure of what it
	/// calls into an answer asks ``exhaustionIsPending`` first.
	///
	/// - Throws: ``Raise``, with a failure of the kind `stackExhausted`
	///   pending.
	@inlinable @inline(__always)
	public mutating func requireNativeStack() throws(Raise) {
		if nativeStackIsExhausted() {
			throw nativeStackExhausted()
		}
	}

	/// The lowest address native code may descend to on the thread this
	/// is called on: the address ``nativeStackIsExhausted()`` compares
	/// with. For code that cannot ask the runtime at every level, such as
	/// a parser that knows nothing of it, and compares the address of a
	/// local variable itself.
	///
	/// The answer is good for the thread that asked and for the work it
	/// was asked for, such as reading one unit of source: whoever keeps
	/// it longer may be on another thread by then, or inside a scope that
	/// is being cleaned up, where the runtime compares with a lower
	/// address. Ask again for each piece of work.
	///
	/// - Returns: The address; `nil` when the stack of the thread cannot
	///   be told, and then nothing is known to compare with.
	public mutating func nativeStackFloor() -> UInt? {
		var marker: UInt8 = 0
		let address = withUnsafeMutablePointer(to: &marker) { UInt(bitPattern: $0) }
		_ = nativeStack.measure(at: address)
		return nativeStack.span == 0 ? nil : nativeStack.limit
	}

	@usableFromInline @inline(never)
	mutating func measureNativeStack(at address: UInt) -> Bool {
		nativeStack.measure(at: address)
	}

	// The error of a chain that has used the native stack up: the one of
	// `stackExhausted`, without its numbers. Those count the frames of the
	// current task, which are few when each level runs a task of its own.
	@usableFromInline @inline(never)
	mutating func nativeStackExhausted() -> Raise {
		fail(.stackExhausted, "Calls are nested too deep")
	}

	/// Whether what is pending is the end of the memory calls are made in
	/// (the native stack, the frames or the registers) or another failure
	/// of the interpreter itself, not of the program's values.
	///
	/// Native code that takes a failure for an answer ("does not match",
	/// "is not equivalent", "cannot be shown") asks this first and throws
	/// on when it is true: the answer would be wrong for that reason, and
	/// work done over after such a failure only fails again.
	///
	/// The failure is told by its kind while it is the one the machine
	/// described, and by the class of its exception afterwards: a handler
	/// block that declines it, `.rethrow` and `die` with the caught object
	/// make it pending again as an exception of that class, which is all
	/// that is left of the kind then. An exception of another class that
	/// stands for the same thing (``raiseExhaustion(_:_:fields:)``) is
	/// therefore told only until a handler block has had it.
	public var exhaustionIsPending: Bool {
		// Inlined in this module, and read field by field: neither the
		// runtime nor the description of the failure is copied.
		@inline(__always)
		get {
			guard let code = pendingFault?.code else {
				return false
			}
			if code == .stackExhausted {
				return true
			}
			return code == .exception && pendingFault?.typeName == ExceptionName.internalError.name
		}
	}

	/// Describes an exception of a class that stands for the native stack
	/// running short, and returns the error to throw: what
	/// ``raise(_:_:fields:)`` does, with the failure marked so that
	/// ``exhaustionIsPending`` is true of it.
	///
	/// For a failure that has a class of its own to a program, such as a
	/// text that could not be compiled because it nests too deep, and is
	/// still no answer about the values at hand: a program sees the class
	/// and the message given here, and native code that would take any
	/// failure for "no" passes this one on.
	///
	/// - Parameters:
	///   - name: The exception class.
	///   - message: The message.
	///   - fields: Values of attributes of the class.
	/// - Returns: The error to throw.
	public mutating func raiseExhaustion(_ name: ExceptionName, _ message: String, fields: [FaultField]) -> Raise {
		let error = raise(name, message, fields: fields)
		// The kind is looked at by nothing but that question; the class
		// of the exception comes from the name.
		pendingFault?.code = .stackExhausted
		return error
	}
}
