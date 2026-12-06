// A Raku value held by the host application.

import Foundation
import RakuKitCore

/// A Raku value in the hands of the host: a handle to a value that lives in
/// an interpreter, or a value the host built to hand to one.
///
/// A handle is what the interpreter gives out: the result of
/// ``Interpreter/evaluate(_:sourceName:)``, of a call, an element, an
/// argument of a host procedure. It keeps the value alive: it registers the
/// value as a root of the interpreter's collector and releases the root when
/// the handle is destroyed. It also keeps its interpreter alive. A handle
/// can be passed between threads and used on any of them.
///
/// A value built by the host (``int(_:)``, ``string(_:)``, ``list(_:)`` …)
/// belongs to no interpreter. The Raku object is made when the value is
/// handed over: as an argument of ``call(_:named:)``, as the result of a
/// host procedure. It can be read like a handle; the operations that run in
/// an interpreter (calls, elements, attributes) throw ``RakuError`` with the
/// type name `RakuKit::InvalidArgument` for it.
///
/// A handle given to another interpreter than its own is copied when it is
/// an `Int`, `Num`, `Str`, `Bool` or `Nil`, and refused otherwise: values
/// are not shared between interpreters.
///
/// The accessors read simple values without converting between types: each
/// one returns `nil` unless the value has exactly the matching Raku type. A
/// program that wants a conversion does it in Raku (`+$x`, `~$x`, `?$x`).
///
/// The operations that run in the interpreter come in two forms of the same
/// name. The plain one waits for the interpreter's thread; the `async` one
/// gives the caller's thread back while it waits. Both queue up in the
/// order they were made, with every other call into the interpreter. Inside
/// a host procedure (``Interpreter/register(_:_:)``) the plain form runs at
/// once, as a part of the program that called the procedure.
public final class RakuValue: Sendable {
	// What the host built a value from.
	enum HostContent: Sendable {
		case int(Int)
		// An `Int` beyond 64 bits, as its decimal digits.
		case bigInt(String)
		case double(Double)
		case string(String)
		case bool(Bool)
		case list([RakuValue])
		case hash([String: RakuValue])
		case nilValue
	}

	// Where the value is.
	enum Origin: Sendable {
		// In an interpreter, kept alive by a root.
		case interpreter(InterpreterCore, RootIndex)
		// Nowhere yet: described by the host.
		case host(HostContent)
	}

	let origin: Origin
	// What can be read without the interpreter, copied when the handle
	// was made. None of it ever changes for a value, so reading the copy
	// needs no trip to the interpreter's thread.
	let snapshot: ValueSnapshot

	init(core: InterpreterCore, rooted: RootedValue) {
		origin = .interpreter(core, rooted.root)
		snapshot = rooted.snapshot
	}

	private init(host content: HostContent, snapshot: ValueSnapshot) {
		origin = .host(content)
		self.snapshot = snapshot
	}

	deinit {
		if case .interpreter(let core, let root) = origin {
			core.bridge.release(root)
		}
	}

	// MARK: Values built by the host

	/// A Raku `Int`.
	public static func int(_ value: Int) -> RakuValue {
		RakuValue(host: .int(value), snapshot: ValueSnapshot(content: .int(value), isDefined: true, typeName: "Int"))
	}

	/// A Raku `Int` of any size from its decimal digits.
	///
	/// - Parameter text: An optional `+` or `-` and ASCII digits.
	/// - Returns: The value; `nil` when the text has any other form.
	public static func int(decimal text: String) -> RakuValue? {
		var digits = Substring(text)
		var isNegative = false
		if let sign = digits.first, sign == "+" || sign == "-" {
			isNegative = sign == "-"
			digits = digits.dropFirst()
		}
		guard !digits.isEmpty, digits.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
			return nil
		}
		// One spelling for every number: no zeros in front, no sign for
		// zero.
		let significant = digits.drop { $0 == "0" }
		if significant.isEmpty {
			return int(0)
		}
		let normalized = (isNegative ? "-" : "") + String(significant)
		if let small = Int(normalized) {
			return int(small)
		}
		return RakuValue(host: .bigInt(normalized), snapshot: ValueSnapshot(content: .bigInt(normalized), isDefined: true, typeName: "Int"))
	}

	/// A Raku `Num`.
	public static func double(_ value: Double) -> RakuValue {
		RakuValue(host: .double(value), snapshot: ValueSnapshot(content: .double(value), isDefined: true, typeName: "Num"))
	}

	/// A Raku `Str`.
	public static func string(_ value: String) -> RakuValue {
		RakuValue(host: .string(value), snapshot: ValueSnapshot(content: .string(value), isDefined: true, typeName: "Str"))
	}

	/// A Raku `Bool`.
	public static func bool(_ value: Bool) -> RakuValue {
		RakuValue(host: .bool(value), snapshot: ValueSnapshot(content: .bool(value), isDefined: true, typeName: "Bool"))
	}

	/// A Raku `List` of the given values, in order. A list cannot be
	/// changed; a program that wants an array assigns it to one.
	public static func list(_ elements: [RakuValue]) -> RakuValue {
		RakuValue(host: .list(elements), snapshot: ValueSnapshot(content: .other, isDefined: true, typeName: "List"))
	}

	/// A Raku `Hash` with the given keys and values.
	public static func hash(_ entries: [String: RakuValue]) -> RakuValue {
		RakuValue(host: .hash(entries), snapshot: ValueSnapshot(content: .other, isDefined: true, typeName: "Hash"))
	}

	/// Raku's `Nil`: the absence of a value.
	public static let nilValue = RakuValue(host: .nilValue, snapshot: ValueSnapshot(content: .other, isDefined: false, typeName: "Nil"))

	// MARK: Reading without the interpreter

	/// The value as an integer: non-`nil` when the value is a defined `Int`
	/// that fits in `Int`.
	public var int: Int? {
		if case .int(let value) = snapshot.content {
			return value
		}
		return nil
	}

	/// The decimal digits of a defined `Int` of any size, with a `-` in
	/// front when it is negative; `nil` for anything else. Where ``int``
	/// gives a number, this gives the same number as text.
	public var decimalString: String? {
		switch snapshot.content {
		case .int(let value):
			return String(value)
		case .bigInt(let digits):
			return digits
		default:
			return nil
		}
	}

	/// The value as a floating-point number: non-`nil` when the value is a
	/// defined `Num`.
	public var double: Double? {
		if case .double(let value) = snapshot.content {
			return value
		}
		return nil
	}

	/// The value as text: non-`nil` when the value is a defined `Str`.
	public var string: String? {
		if case .string(let value) = snapshot.content {
			return value
		}
		return nil
	}

	/// The value as a truth value: non-`nil` when the value is a defined
	/// `Bool`.
	public var bool: Bool? {
		if case .bool(let value) = snapshot.content {
			return value
		}
		return nil
	}

	/// Whether the value is defined: `false` for `Nil`, for a type object
	/// and for a `Failure`.
	public var isDefined: Bool {
		snapshot.isDefined
	}

	/// The name of the value's Raku type, for example `Int`, `Array` or
	/// `X::AdHoc`.
	public var typeName: String {
		snapshot.typeName
	}

	// MARK: Reaching the interpreter

	// The interpreter and the root of a handle.
	func handle() throws -> (core: InterpreterCore, root: RootIndex) {
		guard case .interpreter(let core, let root) = origin else {
			throw RakuError.invalidArgument("A value built by the host belongs to no interpreter, so nothing can be asked of it there")
		}
		return (core: core, root: root)
	}

	// The result of an operation, or its failure thrown.
	static func unwrap<T>(_ outcome: OperationOutcome<T>) throws -> T {
		switch outcome {
		case .done(let result):
			return result
		case .failure(let error):
			throw error
		case .exited:
			throw RakuError.exit
		}
	}

	static func value(_ outcome: OperationOutcome<RootedValue>, in core: InterpreterCore) throws -> RakuValue {
		RakuValue(core: core, rooted: try unwrap(outcome))
	}

	static func values(_ outcome: OperationOutcome<[RootedValue]>, in core: InterpreterCore) throws -> [RakuValue] {
		try unwrap(outcome).map { RakuValue(core: core, rooted: $0) }
	}

	static func pairs(_ outcome: OperationOutcome<[RootedPair]>, in core: InterpreterCore) throws -> [(key: RakuValue, value: RakuValue)] {
		try unwrap(outcome).map { (key: RakuValue(core: core, rooted: $0.key), value: RakuValue(core: core, rooted: $0.value)) }
	}

	// MARK: Calls

	/// Calls the value as code, as `$value(…)` does.
	///
	/// The result comes back without a container and is not looked at: a
	/// `Failure` is returned as a handle (``isDefined`` is `false`,
	/// ``typeName`` is `Failure`), not thrown. Nothing is written on behalf
	/// of an error. When the call is not made from a host procedure, the
	/// blocks the program has queued for its end (`END`) run when the call
	/// is over, and a program that ends itself with `exit` gives `Nil`.
	///
	/// - Parameters:
	///   - arguments: The positional arguments.
	///   - named: The arguments passed by name.
	/// - Returns: A handle to what the code returned.
	/// - Throws: ``RakuError``: the exception nothing in the program caught
	///   (a value that is not code, arguments the code does not take, a
	///   `die`); `RakuKit::InvalidArgument` for a value built by the host
	///   and for an argument of another interpreter that cannot be copied;
	///   `RakuKit::Exit`, inside a host procedure only, when the program
	///   called `exit`: it then ends as soon as the procedure returns.
	@discardableResult
	public func call(_ arguments: RakuValue..., named: [String: RakuValue] = [:]) throws -> RakuValue {
		try call(with: arguments, named: named)
	}

	/// Calls the value as code with the positional arguments in an array;
	/// see ``call(_:named:)``.
	@discardableResult
	public func call(with arguments: [RakuValue], named: [String: RakuValue] = [:]) throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.call(root, arguments, named, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// Calls the value as code without holding the caller's thread; the
	/// `async` form of ``call(_:named:)``.
	@discardableResult
	public func call(_ arguments: RakuValue..., named: [String: RakuValue] = [:]) async throws -> RakuValue {
		try await call(with: arguments, named: named)
	}

	/// Calls the value as code with the positional arguments in an array,
	/// without holding the caller's thread; the `async` form of
	/// ``call(with:named:)``.
	@discardableResult
	public func call(with arguments: [RakuValue], named: [String: RakuValue] = [:]) async throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.call(root, arguments, named, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// Calls a method of the value, as `$value.method(…)` does.
	///
	/// The result, the errors and the end of the program are those of
	/// ``call(_:named:)``; a value without the method
	/// throws the exception `X::Method::NotFound`.
	///
	/// - Parameters:
	///   - method: The plain name of the method, for example `elems` or
	///     `Str`. Names of other forms (`^name`, a qualified name) are
	///     refused with `RakuKit::InvalidArgument`.
	///   - arguments: The positional arguments.
	///   - named: The arguments passed by name.
	/// - Returns: A handle to what the method returned.
	/// - Throws: ``RakuError``.
	@discardableResult
	public func invoke(_ method: String, _ arguments: RakuValue..., named: [String: RakuValue] = [:]) throws -> RakuValue {
		try invoke(method, with: arguments, named: named)
	}

	/// Calls a method of the value with the positional arguments in an
	/// array; see ``invoke(_:_:named:)``.
	@discardableResult
	public func invoke(_ method: String, with arguments: [RakuValue], named: [String: RakuValue] = [:]) throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.invoke(root, method, arguments, named, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// Calls a method of the value without holding the caller's thread;
	/// the `async` form of ``invoke(_:_:named:)``.
	@discardableResult
	public func invoke(_ method: String, _ arguments: RakuValue..., named: [String: RakuValue] = [:]) async throws -> RakuValue {
		try await invoke(method, with: arguments, named: named)
	}

	/// Calls a method of the value with the positional arguments in an
	/// array, without holding the caller's thread; the `async` form of
	/// ``invoke(_:with:named:)``.
	@discardableResult
	public func invoke(_ method: String, with arguments: [RakuValue], named: [String: RakuValue] = [:]) async throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.invoke(root, method, arguments, named, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	// MARK: Elements

	/// The number of elements, as `.elems` gives it.
	///
	/// - Throws: ``RakuError``: what `.elems` throws in the program (for a
	///   list without an end, for example), and the cases of
	///   ``call(_:named:)``. Outside of a host procedure a
	///   program that calls `exit` here gives `RakuKit::Exit` too: there is
	///   no number to return.
	public func count() throws -> Int {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.count(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.unwrap(outcome)
	}

	/// The number of elements, without holding the caller's thread; the
	/// `async` form of ``count()``.
	public func count() async throws -> Int {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.count(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.unwrap(outcome)
	}

	/// The element at a position, as `$value[index]` gives it: exactly what
	/// that subscript does in Raku, for a value that is not a list too. A
	/// position behind the last element gives what Raku gives there (an
	/// undefined value), not an error.
	///
	/// - Parameter index: The position, from 0.
	/// - Returns: A handle to the element, without its container. A handle
	///   to an array or a hash is that same array or hash: later changes
	///   made by the program show in later reads.
	/// - Throws: ``RakuError``, in the cases of
	///   ``call(_:named:)``.
	public func element(at index: Int) throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.element(root, at: index, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// The element at a position, without holding the caller's thread; the
	/// `async` form of ``element(at:)``.
	public func element(at index: Int) async throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.element(root, at: index, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// The element under a key, as `$value{key}` gives it: exactly what
	/// that subscript does in Raku. A key the hash does not have gives an
	/// undefined value, not an error.
	///
	/// - Parameter key: The key.
	/// - Returns: A handle to the element, without its container.
	/// - Throws: ``RakuError``, in the cases of
	///   ``call(_:named:)``.
	public func element(forKey key: String) throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.element(root, forKey: key, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// The element under a key, without holding the caller's thread; the
	/// `async` form of ``element(forKey:)``.
	public func element(forKey key: String) async throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.element(root, forKey: key, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// All elements, in order: those of a list or an array, the values a
	/// `Seq` or a `Range` produces, the pairs of a hash. A value that is
	/// none of these is its own single element.
	///
	/// Everything is produced before the call returns, so a sequence
	/// without an end never returns, and a range without one throws; walk
	/// those with ``makeElementIterator()``.
	///
	/// - Returns: A handle to every element, without containers.
	/// - Throws: ``RakuError``, in the cases of ``count()``.
	public func elements() throws -> [RakuValue] {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.elements(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.values(outcome, in: core)
	}

	/// All elements, without holding the caller's thread; the `async` form
	/// of ``elements()``.
	public func elements() async throws -> [RakuValue] {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.elements(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.values(outcome, in: core)
	}

	/// All pairs of keys and values: the entries of a hash, the elements of
	/// a list under their positions, and for any other value what its
	/// method `pairs` gives.
	///
	/// - Returns: A handle to every key and value. Keys are values too: a
	///   hash has `Str` keys, a list `Int` positions.
	/// - Throws: ``RakuError``, in the cases of ``count()``.
	public func pairs() throws -> [(key: RakuValue, value: RakuValue)] {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.pairs(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.pairs(outcome, in: core)
	}

	/// All pairs of keys and values, without holding the caller's thread;
	/// the `async` form of ``pairs()``.
	public func pairs() async throws -> [(key: RakuValue, value: RakuValue)] {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.pairs(root, in: core, nested: nested, &runtime)
		}
		return try RakuValue.pairs(outcome, in: core)
	}

	/// Starts walking the elements one at a time: the way to read a
	/// sequence that produces its values on demand (`gather`), which may
	/// have no end. For a list that is already there, ``elements()``
	/// is one trip to the interpreter instead of one per element.
	///
	/// - Returns: The iterator, in front of the first element. An iterator
	///   over a hash walks the pairs the hash had when the iterator was
	///   made.
	/// - Throws: ``RakuError``, in the cases of ``count()``.
	public func makeElementIterator() throws -> ElementIterator {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.iterationSource(root, in: core, nested: nested, &runtime)
		}
		return ElementIterator(source: try RakuValue.value(outcome, in: core))
	}

	/// Starts walking the elements one at a time, without holding the
	/// caller's thread; the `async` form of ``makeElementIterator()``.
	public func makeElementIterator() async throws -> ElementIterator {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.iterationSource(root, in: core, nested: nested, &runtime)
		}
		return ElementIterator(source: try RakuValue.value(outcome, in: core))
	}

	/// Walks the elements of a value one at a time; the result of
	/// ``RakuValue/makeElementIterator()``.
	///
	/// An iterator can be shared between threads; every call of `next`
	/// gives another element.
	public final class ElementIterator: @unchecked Sendable {
		// What is walked, kept alive by its own handle.
		private let source: RakuValue
		private let lock = NSLock()
		// The position of the element the next call asks for.
		private var position = 0

		init(source: RakuValue) {
			self.source = source
		}

		// Takes the next position.
		private func advance() -> Int {
			lock.withLock {
				position += 1
				return position - 1
			}
		}

		// Gives a position back when there was no element at it and nobody
		// has asked further: the source may still grow.
		private func retreat(from taken: Int) {
			lock.withLock {
				if position == taken + 1 {
					position = taken
				}
			}
		}

		private func finish(_ outcome: OperationOutcome<RootedValue?>, _ core: InterpreterCore, _ taken: Int) throws -> RakuValue? {
			guard let rooted = try RakuValue.unwrap(outcome) else {
				retreat(from: taken)
				return nil
			}
			return RakuValue(core: core, rooted: rooted)
		}

		/// The next element, produced now if the value produces its
		/// elements on demand.
		///
		/// - Returns: A handle to the element, without its container;
		///   `nil` behind the last one.
		/// - Throws: ``RakuError``: what producing the element throws in
		///   the program, and the cases of ``RakuValue/count()``.
		public func next() throws -> RakuValue? {
			let (core, root) = try source.handle()
			let taken = advance()
			let outcome = core.perform(.handle) { runtime, nested in
				InterpreterCore.iterated(root, at: taken, in: core, nested: nested, &runtime)
			}
			return try finish(outcome, core, taken)
		}

		/// The next element, without holding the caller's thread; the
		/// `async` form of ``next()``.
		public func next() async throws -> RakuValue? {
			let (core, root) = try source.handle()
			let taken = advance()
			let outcome = await core.performAsync { runtime, nested in
				InterpreterCore.iterated(root, at: taken, in: core, nested: nested, &runtime)
			}
			return try finish(outcome, core, taken)
		}
	}

	// MARK: Attributes

	/// Reads an attribute of an object directly, without calling its
	/// accessor. Private attributes are read like public ones.
	///
	/// The first class in the method resolution order of the object that
	/// declares an attribute of the name answers. An attribute that was
	/// never given a value reads as Raku reads it: as its default.
	///
	/// - Parameter name: The name as the class body writes the attribute,
	///   with the sigil and the twigil `!`: `$!x`, `@!items`, `%!index`
	///   (`has $.x` declares `$!x`).
	/// - Returns: A handle to the value, without its container.
	/// - Throws: ``RakuError``: for a value that is not an instance of a
	///   class, for a name no class of the object declares, and in the
	///   cases of ``call(_:named:)``.
	public func attribute(_ name: String) throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = core.perform(.handle) { runtime, nested in
			InterpreterCore.attribute(root, name, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}

	/// Reads an attribute of an object without holding the caller's
	/// thread; the `async` form of ``attribute(_:)``.
	public func attribute(_ name: String) async throws -> RakuValue {
		let (core, root) = try handle()
		let outcome = await core.performAsync { runtime, nested in
			InterpreterCore.attribute(root, name, in: core, nested: nested, &runtime)
		}
		return try RakuValue.value(outcome, in: core)
	}
}
