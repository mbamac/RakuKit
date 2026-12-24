// What the operations of a `RakuValue` do on the interpreter's thread:
// calls, method calls, elements, attributes, and the making of the Raku
// values a host hands in.
//
// Every operation is one function that takes the runtime and returns
// something `Sendable`; the synchronous and the asynchronous form of the
// API differ only in how they carry it to the thread.

import Foundation
import RakuKitCore

// How an operation on a handle ended.
enum OperationOutcome<T: Sendable>: Sendable {
	case done(T)
	case failure(RakuError)
	// The program ended itself with `exit` while the operation ran as a
	// job of its own; what it queued for its end has run.
	case exited
}

// A key and a value kept alive for the host.
struct RootedPair: Sendable {
	var key: RootedValue
	var value: RootedValue
}

extension RakuError {
	// What an operation reports when the program called `exit` in it.
	static var exit: RakuError {
		RakuError(typeName: exitTypeName, message: "The program called exit", line: nil)
	}
}

extension InterpreterCore {
	// MARK: The frame of every operation

	// Runs the body of one operation on a handle and turns what happened
	// into an outcome.
	//
	// An operation that is a job of its own is a whole program, like a
	// unit: an `exit` in it ends it, and the blocks the program queued for
	// its end run when it is over, whatever way it ended. The body has
	// rooted its result by then. A nested operation, made by a procedure
	// of the host, is a part of the program that is running: it leaves
	// those blocks alone, and an `exit` is told to the procedure and
	// carried on when the procedure returns.
	//
	// The body throws a `RakuError` for a use of the API that cannot work,
	// and lets the `Raise` of the runtime pass.
	static func operate<T: Sendable>(
		_ runtime: inout Runtime,
		nested: Bool,
		_ bridge: ThreadBridge,
		_ body: (inout Runtime) throws -> T
	) -> OperationOutcome<T> {
		if !nested {
			runtime.exitStatus = nil
		} else if bridge.exitIsPending {
			// The program has ended itself in an earlier operation of the
			// same procedure: nothing of it runs any more.
			return .failure(.exit)
		}
		let outcome: OperationOutcome<T>
		do {
			outcome = .done(try body(&runtime))
		} catch let rejected as RakuError {
			outcome = .failure(rejected)
		} catch {
			if runtime.takeExit() {
				if nested {
					bridge.exitIsPending = true
					outcome = .failure(.exit)
				} else {
					outcome = .exited
				}
			} else {
				outcome = .failure(RakuError(runtime.takeFault()))
			}
		}
		if !nested {
			runtime.runEndPhasers()
		}
		return outcome
	}

	// An operation whose result is a value: the value is rooted before
	// anything else can allocate, and a program that ended itself in the
	// operation gives `Nil`, as it does for a unit.
	static func valueOperation(
		_ runtime: inout Runtime,
		nested: Bool,
		_ core: InterpreterCore,
		_ body: (inout Runtime) throws -> Value
	) -> OperationOutcome<RootedValue> {
		let outcome = operate(&runtime, nested: nested, core.bridge) { runtime in
			let result = try body(&runtime)
			return rooted(result, &runtime)
		}
		if case .exited = outcome {
			return .done(rooted(runtime.nilValue, &runtime))
		}
		return outcome
	}

	// What a call made from here does with a throw: a native function that
	// reports its failure as a `Failure` throws it to a caller that is no
	// code of the program, and the `Failure` is the result the program
	// would have got.
	static func failureOrRethrow(_ error: any Error, _ runtime: inout Runtime) throws -> Value {
		if let failure = runtime.takeFailure() {
			return failure
		}
		throw error
	}

	// MARK: Values of the host

	// The Raku value a `RakuValue` stands for in the interpreter `core`:
	// the value of a handle of that interpreter, a copy of a simple value
	// of another one, and a new object for a value the host built. The
	// result is not rooted.
	static func materialize(_ value: RakuValue, in core: InterpreterCore, _ runtime: inout Runtime) -> Result<Value, RakuError> {
		switch value.origin {
		case .interpreter(let owner, let root):
			if owner === core {
				return .success(runtime.heap.permanentRoot(root))
			}
			// A value of another interpreter: only what can be copied
			// crosses over.
			switch value.snapshot.content {
			case .int(let number):
				return .success(.int(Int64(number)))
			case .bigInt(let digits):
				return bigInt(digits, &runtime)
			case .double(let number):
				return .success(.num(number))
			case .string(let text):
				return .success(runtime.heap.makeStr(text))
			case .bool(let truth):
				return .success(.bool(truth))
			case .other:
				if value.snapshot.typeName == "Nil" {
					return .success(runtime.nilValue)
				}
				return .failure(.invalidArgument("A value of type \(value.snapshot.typeName) belongs to another interpreter and cannot be copied"))
			}
		case .host(let content):
			switch content {
			case .int(let number):
				return .success(.int(Int64(number)))
			case .bigInt(let digits):
				return bigInt(digits, &runtime)
			case .double(let number):
				return .success(.num(number))
			case .string(let text):
				// Text of the program is composed; text of the host
				// becomes so on its way in.
				return .success(runtime.heap.makeStr(text.precomposedStringWithCanonicalMapping))
			case .bool(let truth):
				return .success(.bool(truth))
			case .nilValue:
				return .success(runtime.nilValue)
			case .list(let elements):
				return list(elements, in: core, &runtime)
			case .hash(let entries):
				return hash(entries, in: core, &runtime)
			}
		}
	}

	static func bigInt(_ digits: String, _ runtime: inout Runtime) -> Result<Value, RakuError> {
		guard let number = runtime.makeInt(decimal: digits) else {
			return .failure(.invalidArgument("'\(digits)' is not the decimal form of an Int"))
		}
		return .success(number)
	}

	static func list(_ elements: [RakuValue], in core: InterpreterCore, _ runtime: inout Runtime) -> Result<Value, RakuError> {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let list = runtime.heap.keep(runtime.makeEmptyList(type: .list, capacity: elements.count))
		for element in elements {
			switch materialize(element, in: core, &runtime) {
			case .success(let made):
				// The push protects what it is given.
				runtime.listPush(list, made)
			case .failure(let error):
				return .failure(error)
			}
		}
		return .success(list)
	}

	static func hash(_ entries: [String: RakuValue], in core: InterpreterCore, _ runtime: inout Runtime) -> Result<Value, RakuError> {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(runtime.makeHash())
		for (key, entry) in entries {
			switch materialize(entry, in: core, &runtime) {
			case .success(let made):
				do {
					// The store protects what it is given.
					try runtime.hashStore(hash.ref, key: key.precomposedStringWithCanonicalMapping, made)
				} catch {
					return .failure(RakuError(runtime.takeFault()))
				}
			case .failure(let error):
				return .failure(error)
			}
		}
		return .success(hash)
	}

	// The arguments of a call as Raku values, each kept in the scope the
	// caller has open.
	static func arguments(
		_ positional: [RakuValue],
		_ named: [String: RakuValue],
		in core: InterpreterCore,
		_ runtime: inout Runtime
	) throws -> (positional: [Value], named: [(name: String, value: Value)]) {
		var values: [Value] = []
		values.reserveCapacity(positional.count)
		for argument in positional {
			values.append(runtime.heap.keep(try materialize(argument, in: core, &runtime).get()))
		}
		var namedValues: [(name: String, value: Value)] = []
		namedValues.reserveCapacity(named.count)
		for (name, argument) in named {
			namedValues.append((name: name, value: runtime.heap.keep(try materialize(argument, in: core, &runtime).get())))
		}
		return (positional: values, named: namedValues)
	}

	// Tells whether a text is one identifier of the language: letters,
	// digits and underscores, not starting with a digit, with single
	// hyphens and apostrophes between parts that start with a letter.
	static func isIdentifier(_ name: String) -> Bool {
		let scalars = Array(name.unicodeScalars)
		func isLetter(_ scalar: Unicode.Scalar) -> Bool {
			scalar == "_" || scalar.properties.isAlphabetic
		}
		guard let first = scalars.first, isLetter(first) else {
			return false
		}
		var index = 1
		while index < scalars.count {
			let scalar = scalars[index]
			if scalar == "-" || scalar == "'" {
				guard index + 1 < scalars.count, isLetter(scalars[index + 1]) else {
					return false
				}
			} else if !isLetter(scalar) && scalar.properties.numericType != .decimal {
				return false
			}
			index += 1
		}
		return true
	}

	// MARK: Calls

	// `$value(…)`.
	static func call(
		_ callee: RootIndex,
		_ positional: [RakuValue],
		_ named: [String: RakuValue],
		in core: InterpreterCore,
		nested: Bool,
		_ runtime: inout Runtime
	) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let passed = try arguments(positional, named, in: core, &runtime)
			let target = runtime.heap.permanentRoot(callee)
			do {
				if passed.named.isEmpty {
					return try runtime.call(target, passed.positional)
				}
				return try runtime.call(target, passed.positional, named: passed.named)
			} catch {
				return try failureOrRethrow(error, &runtime)
			}
		}
	}

	// `$value."method"(…)`.
	static func invoke(
		_ receiver: RootIndex,
		_ method: String,
		_ positional: [RakuValue],
		_ named: [String: RakuValue],
		in core: InterpreterCore,
		nested: Bool,
		_ runtime: inout Runtime
	) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			guard isIdentifier(method) else {
				throw RakuError.invalidArgument("'\(method)' is not the plain name of a method")
			}
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let passed = try arguments(positional, named, in: core, &runtime)
			let target = runtime.heap.permanentRoot(receiver)
			let name = runtime.symbols.intern(method)
			do {
				return try runtime.callMethod(name, on: target, passed.positional, named: passed.named)
			} catch {
				return try failureOrRethrow(error, &runtime)
			}
		}
	}

	// MARK: Elements

	// `.elems`, as a number of the host.
	static func count(_ source: RootIndex, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<Int> {
		operate(&runtime, nested: nested, core.bridge) { runtime in
			let target = runtime.heap.permanentRoot(source)
			let method = runtime.symbols.intern("elems")
			let answer = try runtime.callMethod(method, on: target)
			let number = runtime.heap.plainInt(runtime.heap.decont(answer))
			guard number.isInt else {
				let shown = runtime.typeName(of: number)
				throw runtime.raise(.adHoc, "The number of elements is \(shown), not an Int that fits in 64 bits")
			}
			return Int(number.intValue)
		}
	}

	// `$value[index]`.
	static func element(_ source: RootIndex, at index: Int, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			guard let subscripting = runtime.findRoutine("postcircumfix:<[ ]>") else {
				throw runtime.raise(.internalError, "The routine of the positional subscript is missing")
			}
			let target = runtime.heap.permanentRoot(source)
			do {
				return try runtime.callNative(subscripting, [target, .int(Int64(index))])
			} catch {
				return try failureOrRethrow(error, &runtime)
			}
		}
	}

	// `$value{key}`.
	static func element(_ source: RootIndex, forKey key: String, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let target = runtime.heap.permanentRoot(source)
			let text = runtime.heap.keep(runtime.heap.makeStr(key.precomposedStringWithCanonicalMapping))
			do {
				return try runtime.callNative(runtime.intrinsics.atKey, [target, text])
			} catch {
				return try failureOrRethrow(error, &runtime)
			}
		}
	}

	// What walking a value goes through: the list of a `Seq` or a `Range`
	// produced to its end, a positional value itself, the pairs of a hash,
	// and for any other value nothing, which stands for the value alone.
	// The result is kept in the scope the caller has open.
	static func walked(_ target: Value, _ runtime: inout Runtime) throws -> Value? {
		if runtime.isSeq(target) {
			// A host reads a sequence as often as it asks: the values are
			// kept. One the program has read already gives what its
			// reader left with it, without a failure.
			if runtime.isConsumedSeq(target) {
				try runtime.forceWhole(target, "list", onto: "List")
				return runtime.heap.keep(runtime.heap.field(target.ref, SeqLayout.produced))
			}
			try runtime.keepSeq(target)
		}
		if runtime.isSeq(target) || runtime.isRange(target) || runtime.isLazyList(target) {
			// Every value: those still to come are computed here.
			return runtime.heap.keep(try runtime.reify(target))
		}
		if runtime.heap.isList(target) {
			return target
		}
		if runtime.heap.isHash(target) {
			return runtime.heap.keep(runtime.hashPairs(target.ref))
		}
		return nil
	}

	// All elements, in order.
	static func elements(_ source: RootIndex, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<[RootedValue]> {
		operate(&runtime, nested: nested, core.bridge) { runtime in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let target = runtime.heap.permanentRoot(source)
			guard let list = try walked(target, &runtime) else {
				return [rooted(target, &runtime)]
			}
			// Nothing below allocates in the heap or fails, so no root is
			// made for a result that is then not returned.
			var result: [RootedValue] = []
			let count = runtime.heap.listCount(list.ref)
			result.reserveCapacity(count)
			var index = 0
			while index < count {
				result.append(rooted(runtime.listValue(list.ref, index), &runtime))
				index += 1
			}
			return result
		}
	}

	// All pairs of keys and values: of a hash its entries, of a positional
	// value its elements under their indices, of any other value what its
	// method `pairs` gives.
	static func pairs(_ source: RootIndex, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<[RootedPair]> {
		operate(&runtime, nested: nested, core.bridge) { runtime in
			let scope = runtime.heap.openScope()
			defer { runtime.heap.closeScope(scope) }
			let target = runtime.heap.permanentRoot(source)
			var result: [RootedPair] = []
			if runtime.heap.isHash(target) {
				var entry = 0
				while entry < runtime.heap.hashEntryCount(target.ref) {
					let key = runtime.heap.hashEntryKey(target.ref, entry)
					if !key.isAbsent {
						let value = runtime.heap.hashEntrySlot(target.ref, entry)
						result.append(RootedPair(key: rooted(key, &runtime), value: rooted(value, &runtime)))
					}
					entry += 1
				}
				return result
			}
			if let list = try walked(target, &runtime) {
				let count = runtime.heap.listCount(list.ref)
				var index = 0
				while index < count {
					let value = runtime.listValue(list.ref, index)
					result.append(RootedPair(key: rooted(.int(Int64(index)), &runtime), value: rooted(value, &runtime)))
					index += 1
				}
				return result
			}
			// Read only: a set that can change gives plain pairs.
			let method = runtime.pairsReader(of: target)
			let given = try runtime.callMethod(method, on: target)
			let answer = runtime.heap.keep(runtime.heap.decont(given))
			guard let list = try walked(answer, &runtime) else {
				let shown = runtime.typeName(of: answer)
				throw runtime.raise(.adHoc, "The method 'pairs' gave \(shown), not a list of pairs")
			}
			// Checked before the first root is made.
			let count = runtime.heap.listCount(list.ref)
			var index = 0
			while index < count {
				if !runtime.heap.isPair(runtime.listValue(list.ref, index)) {
					throw runtime.raise(.adHoc, "The method 'pairs' gave a list with an element that is not a Pair")
				}
				index += 1
			}
			index = 0
			while index < count {
				let pair = runtime.listValue(list.ref, index)
				let key = runtime.heap.pairKey(pair.ref)
				let value = runtime.heap.pairValue(pair.ref)
				result.append(RootedPair(key: rooted(key, &runtime), value: rooted(value, &runtime)))
				index += 1
			}
			return result
		}
	}

	// What an iterator walks, kept alive on its own: the value itself, or
	// for a hash the list of its pairs as they are now.
	static func iterationSource(_ source: RootIndex, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			let target = runtime.heap.permanentRoot(source)
			if runtime.heap.isHash(target) {
				return runtime.hashPairs(target.ref)
			}
			return target
		}
	}

	// The element an iterator is at; nil behind the last one. A `Seq`
	// produces the element now if it has not yet, and a `Range` is never
	// made into a list, so both can be without an end.
	static func iterated(_ source: RootIndex, at position: Int, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<RootedValue?> {
		operate(&runtime, nested: nested, core.bridge) { runtime in
			let target = runtime.heap.permanentRoot(source)
			if runtime.isSeq(target) {
				// Read where the values are: see `walked`.
				if !runtime.isConsumedSeq(target) {
					try runtime.keepSeq(target)
				}
				let value = try runtime.seqValue(target, at: position)
				return value.isAbsent ? nil : rooted(value, &runtime)
			}
			if runtime.isRange(target) && !runtime.isIntegerRange(target.ref) {
				let value = try runtime.rangeValue(target, at: position)
				return value.isAbsent ? nil : rooted(value, &runtime)
			}
			if runtime.isRange(target) {
				let first = runtime.rangeFirst(target.ref)
				let (number, overflow) = first.addingReportingOverflow(Int64(position))
				if overflow {
					return nil
				}
				if let last = runtime.rangeLast(target.ref), number > last {
					return nil
				}
				return rooted(.int(number), &runtime)
			}
			if runtime.heap.isList(target) {
				// An element still to come is computed now, with those
				// before it, so a lazy list can be walked like a `Seq`.
				let present = try runtime.firstElements(of: target, position + 1)
				guard position < present else {
					return nil
				}
				return rooted(runtime.listValue(target.ref, position), &runtime)
			}
			return position == 0 ? rooted(target, &runtime) : nil
		}
	}

	// MARK: Attributes

	// The attribute of an object under the name its class declares.
	static func attribute(_ source: RootIndex, _ name: String, in core: InterpreterCore, nested: Bool, _ runtime: inout Runtime) -> OperationOutcome<RootedValue> {
		valueOperation(&runtime, nested: nested, core) { runtime in
			let target = runtime.heap.permanentRoot(source)
			return try runtime.attributeValue(of: target, named: name)
		}
	}
}
