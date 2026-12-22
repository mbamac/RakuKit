// How a routine groups its operands when it stands between more than two:
// `sub f is assoc<right>`, the operators a program declares, and the
// operators of the library.
//
// A declaration that says it leaves the answer in the marks of its code
// object. An operator that says nothing has the answer of the grammar, which
// the runtime does not know: whoever compiles for the runtime tells it whom
// to ask (`Runtime.infixAssociativity`), so the grammar stays the only place
// the answer is written down. The library reads it to fold a list in the
// right order (`reduce`, `produce`, `[op]`).

/// How a routine groups its operands.
public enum RoutineAssociativity: UInt32, Sendable, BitwiseCopyable, Hashable {
	/// `a op b op c` is `(a op b) op c`.
	case left = 1
	/// `a op b op c` is `a op (b op c)`.
	case right = 2
	/// `a op b op c` is `(a op b) and (b op c)`.
	case chain = 3
	/// `a op b op c` is one call with all three operands.
	case list = 4
	/// `a op b op c` is not allowed.
	case non = 5

	/// The word a declaration writes for it: `left`, `right`, `chain`,
	/// `list` or `non`.
	public var name: String {
		switch self {
		case .left:
			return "left"
		case .right:
			return "right"
		case .chain:
			return "chain"
		case .list:
			return "list"
		case .non:
			return "non"
		}
	}
}

extension RoutineMarks {
	// Three bits behind the marks that are flags: the raw value of the
	// associativity, zero when the declaration says none.
	static let associativityShift: UInt32 = 4
	static let associativityBits: UInt32 = 0b111 << 4

	// The associativity in the marks is not what the declaration says: it
	// was found by the name of the code and remembered. One of a `multi`
	// candidate gives way to a declaration of another candidate.
	static let associativityWasLookedUp = RoutineMarks(rawValue: 1 << 10)

	/// How the declaration says the routine groups its operands; `nil`
	/// when it does not say.
	public var associativity: RoutineAssociativity? {
		get {
			RoutineAssociativity(rawValue: (rawValue & RoutineMarks.associativityBits) >> RoutineMarks.associativityShift)
		}
		set {
			rawValue &= ~RoutineMarks.associativityBits
			if let written = newValue {
				rawValue |= written.rawValue << RoutineMarks.associativityShift
			}
		}
	}
}

extension Runtime {
	/// The name the native function that tells how a routine groups its
	/// operands is registered under. One argument, anything; returns one
	/// of the strings `left`, `right`, `chain`, `list` and `non`. See
	/// ``associativity(ofCallable:)``.
	public static let routineAssociativityRoutineName = "ROUTINE-ASSOCIATIVITY"

	/// Installs the native function of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreAssociativity() {
		registerRoutine(Runtime.routineAssociativityRoutineName, CoreAssociativity.routineAssociativity)
	}

	/// How a routine groups its operands.
	///
	/// What the declaration says comes first (`is assoc<right>`); for the
	/// candidates of a `multi`, the `proto` and then the first candidate
	/// that says anything. A routine that says nothing and is named like
	/// an infix operator (`infix:<**>`) has what ``infixAssociativity``
	/// answers for the symbol. Everything else, a value that is no code
	/// included, groups to the left.
	///
	/// - Parameter callable: A closure, a code object or a dispatcher.
	///
	/// The answer found by the name is found once for a code object: it is
	/// remembered in the marks of the code, apart from what a declaration
	/// says, and read from there afterwards.
	public func associativity(ofCallable callable: Value) -> RoutineAssociativity {
		let value = heap.decont(callable)
		guard value.isObject else {
			return .left
		}
		// The code whose name decides when no declaration does, and where
		// the answer is remembered: the code itself, or for a `multi` the
		// `proto`, else the first candidate.
		var first = ObjRef.null
		if heap.isDispatcher(value) {
			let proto = heap.field(value.ref, DispatcherLayout.proto)
			if heap.isInvocable(proto) {
				first = heap.codeObject(of: proto.ref)
				let marks = heap.marks(ofCode: first)
				if let written = marks.associativity, !marks.contains(.associativityWasLookedUp) {
					return written
				}
			}
			let candidates = heap.field(value.ref, DispatcherLayout.candidates)
			if heap.isList(candidates) {
				var index = 0
				while index < heap.listCount(candidates.ref) {
					let candidate = heap.listSlot(candidates.ref, Int64(index))
					if heap.isInvocable(candidate) {
						let code = heap.codeObject(of: candidate.ref)
						let marks = heap.marks(ofCode: code)
						// A declaration of any candidate goes before what
						// was looked up for the first one.
						if let written = marks.associativity, !marks.contains(.associativityWasLookedUp) {
							return written
						}
						if first.isNull {
							first = code
						}
					}
					index += 1
				}
			}
		} else if heap.isInvocable(value) {
			first = heap.codeObject(of: value.ref)
		}
		guard !first.isNull else {
			return .left
		}
		if let known = heap.marks(ofCode: first).associativity {
			return known
		}
		return lookedUpAssociativity(of: first)
	}

	// The associativity of code that declares none, by its name, asked
	// once: the answer goes into the marks of the code. Without anybody
	// to ask about operators nothing is remembered, because the answer
	// may be another once there is.
	@inline(never)
	func lookedUpAssociativity(of code: ObjRef) -> RoutineAssociativity {
		guard let ask = infixAssociativity else {
			return .left
		}
		var found = RoutineAssociativity.left
		if let symbol = Runtime.infixSymbol(ofRoutineNamed: heap.name(ofCode: code)) {
			found = ask(symbol) ?? .left
		}
		var marks = heap.marks(ofCode: code)
		marks.associativity = found
		marks.insert(.associativityWasLookedUp)
		heap.rememberMarks(marks, ofCode: code)
		return found
	}

	// The symbol of the infix operator a routine is named after:
	// `infix:<**>` and `infix:«<=»` give `**` and `<=`. Nil for every other
	// name.
	static func infixSymbol(ofRoutineNamed name: String) -> String? {
		let prefix = "infix:"
		guard name.hasPrefix(prefix) else {
			return nil
		}
		let quoted = name.dropFirst(prefix.count)
		guard quoted.count > 2, let opening = quoted.first, let closing = quoted.last,
			(opening == "<" && closing == ">") || (opening == "«" && closing == "»")
		else {
			return nil
		}
		return String(quoted.dropFirst().dropLast())
	}
}

enum CoreAssociativity {
	static func routineAssociativity(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, Runtime.routineAssociativityRoutineName, &runtime)
		let name = runtime.associativity(ofCallable: arguments[0]).name
		return runtime.heap.makeStr(name)
	}
}
