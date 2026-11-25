// The automaton that finds the longest declarative start.
//
// For an alternation written with `|`, and for the candidates of a `proto`
// regex, the branch tried first is the one whose declarative start matches
// the longest text (`RegexPrefix.swift` says what a start is). All starts of
// one choice are one automaton without backtracking: its states are run
// side by side over the text, and a state that ends the start of branch
// `n` notes how far the text was read. One pass gives the length for every
// branch, however many ways there are through a branch.
//
// The automaton of a choice depends on the grammar the match runs for: a
// start can go through a regex called by name, and a grammar derived from
// another one can declare that regex anew. It is put together when the
// choice first runs for a grammar and remembered under the place of the
// choice and the type of the grammar. Declaring a method anywhere makes
// every remembered automaton stale: the next use puts it together again.
//
// What goes into a start:
//
// - text, classes, boundaries and built-in rules, as they are;
// - a regex called by name, when it is a regex method of the grammar: its
//   own start, and when that is its whole pattern, what follows the call
//   too. The candidates of a `proto` regex go in side by side. A method
//   that is no regex ends the start, and so does a regex that calls itself
//   on the way;
// - a repetition with bounds as that many copies of its atom, so that
//   `\d ** 1..3` reads three digits at most;
// - of a sequential alternation (`||`) only the first branch, after which
//   the start ends; the compiler writes that.
//
// Of two branches whose starts match equally much, the one that begins
// with more literal text goes first, then the one written first. The
// literal text a start begins with is counted when the automaton is put
// together: text in sequence adds up, an alternation counts as its longest
// branch and ends the count unless all its branches are text, anything
// else ends it.
//
// The run needs two pieces of working memory, the size of which depends on
// the automaton: a mark per state and a list of states that wait for a
// position. Both lie in the free part of the backtracking stack, above the
// entries in use, so a run allocates nothing.

// One state.
struct AutomatonNode: BitwiseCopyable {
	var op: UInt8
	var flags: UInt8
	var a: Int32
	var b: Int32
	var c: Int32
	// The state that follows; for `split`, the two that do.
	var out: Int32
	var alt: Int32
}

enum AutomatonOp {
	// Goes on in `out` and in `alt`.
	static var split: UInt8 { 0 }
	// The start of branch `a` matches up to here.
	static var accept: UInt8 { 1 }
	// The bytes `pool[a ..< a + b]`, which are `c` graphemes.
	static var literal: UInt8 { 2 }
	// The literal constant `pool[a ..< a + b]`; bit 0 of `flags` ignores
	// case, bit 1 marks.
	static var folded: UInt8 { 3 }
	// One character of the class `a`; with `flags` 1, one that is not.
	static var builtinClass: UInt8 { 4 }
	// One character of the class program `pool[a ..< a + b]`; `flags` as
	// for `folded`.
	static var program: UInt8 { 5 }
	// The boundary `a`.
	static var anchor: UInt8 { 6 }
	// The built-in rule `a`: matched (`flags` 0), looked for (1) or
	// required not to match (2).
	static var rule: UInt8 { 7 }
	// Never matches.
	static var fail: UInt8 { 8 }
}

// The automaton of one choice.
final class RegexAutomaton {
	let nodes: UnsafeMutablePointer<AutomatonNode>
	let nodeCount: Int
	let pool: UnsafeMutablePointer<UInt8>
	let poolCount: Int
	// The state the run starts in.
	let root: Int32
	// Per branch: how many graphemes of literal text its start begins with.
	let literalLengths: [Int32]
	// For a `proto` regex: the symbols of the names of the candidates,
	// in the order of the branches.
	let candidates: [UInt32]

	init(_ builder: AutomatonBuilder, root: Int32, literalLengths: [Int32], candidates: [UInt32]) {
		nodeCount = builder.nodes.count
		nodes = UnsafeMutablePointer<AutomatonNode>.allocate(capacity: max(nodeCount, 1))
		for (index, node) in builder.nodes.enumerated() {
			nodes[index] = node
		}
		poolCount = builder.pool.count
		pool = UnsafeMutablePointer<UInt8>.allocate(capacity: max(poolCount, 1))
		for (index, byte) in builder.pool.enumerated() {
			pool[index] = byte
		}
		self.root = root
		self.literalLengths = literalLengths
		self.candidates = candidates
	}

	deinit {
		nodes.deallocate()
		pool.deallocate()
	}

	// Where a built-in rule ends when it is matched at a position;
	// negative when it does not match.
	@inline(__always)
	static func ruleEnd(_ rule: RegexRuleCode, _ text: MatchTargetView, at pos: Int) -> Int {
		switch rule {
		case .ident:
			guard text.isMember(.alpha, at: pos) else {
				return -1
			}
			var end = pos + 1
			while text.isMember(.word, at: end) {
				end += 1
			}
			return end
		case .ws:
			if text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos) {
				return -1
			}
			var end = pos
			while text.isMember(.space, at: end) {
				end += 1
			}
			return end
		case .wb:
			return text.isMember(.word, at: pos - 1) != text.isMember(.word, at: pos) ? pos : -1
		case .ww:
			return text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos) ? pos : -1
		case .same:
			return pos > 0 && pos < text.count && text.scalar(at: pos - 1) == text.scalar(at: pos) ? pos : -1
		default:
			return text.isMember(rule.characterClass, at: pos) ? pos + 1 : -1
		}
	}

	@inline(__always)
	static func anchorHolds(_ code: RegexAnchorCode, _ text: MatchTargetView, at pos: Int) -> Bool {
		switch code {
		case .startOfString:
			return pos == 0
		case .endOfString:
			return pos == text.count
		case .startOfLine:
			return pos == 0 || (pos < text.count && text.isMember(.newline, at: pos - 1))
		case .endOfLine:
			return text.isMember(.newline, at: pos) || (pos == text.count && !text.isMember(.newline, at: pos - 1))
		case .leftWordBoundary:
			return !text.isMember(.word, at: pos - 1) && text.isMember(.word, at: pos)
		case .rightWordBoundary:
			return text.isMember(.word, at: pos - 1) && !text.isMember(.word, at: pos)
		case .wordBoundary:
			return text.isMember(.word, at: pos - 1) != text.isMember(.word, at: pos)
		case .notWordBoundary:
			return text.isMember(.word, at: pos - 1) == text.isMember(.word, at: pos)
		}
	}

	// Runs the automaton over the text from `origin` on.
	//
	// - Parameters:
	//   - scratch: Free entries of the backtracking stack, `room` of them.
	//   - lengths: One entry per branch; `pos` of entry `n` is raised to
	//     the number of graphemes the start of branch `n` matches. The
	//     caller has set it to -1.
	// - Returns: False when `room` is too little; the lengths then say
	//   nothing.
	@inline(never)
	func run(
		_ text: MatchTargetView,
		from origin: Int,
		scratch: UnsafeMutablePointer<BacktrackEntry>,
		room: Int,
		lengths: UnsafeMutablePointer<BacktrackEntry>
	) -> Bool {
		guard room > nodeCount + 4 else {
			return false
		}
		// A state is gone through once per position: its mark holds the
		// position it was last gone through at, plus one.
		var index = 0
		while index < nodeCount {
			scratch[index].resume = 0
			index += 1
		}
		// The states that wait, each with the position it waits for.
		let waiting = scratch + nodeCount
		let limit = room - nodeCount
		var count = 1
		waiting[0].resume = root
		waiting[0].pos = Int32(truncatingIfNeeded: origin)

		while count > 0 {
			// The positions are gone through in rising order, which is
			// what lets one mark per state do.
			var current = Int(waiting[0].pos)
			index = 1
			while index < count {
				if Int(waiting[index].pos) < current {
					current = Int(waiting[index].pos)
				}
				index += 1
			}
			let mark = Int32(truncatingIfNeeded: current + 1)
			index = 0
			while index < count {
				if Int(waiting[index].pos) != current {
					index += 1
					continue
				}
				let state = Int(waiting[index].resume)
				// The last one takes the place; what is there now is
				// looked at next.
				count -= 1
				waiting[index] = waiting[count]
				if scratch[state].resume == mark {
					continue
				}
				scratch[state].resume = mark
				let node = nodes[state]
				// Where the state after this one waits; negative for none.
				var next = -1
				switch node.op {
				case AutomatonOp.split:
					guard count + 2 <= limit else {
						return false
					}
					waiting[count].resume = node.out
					waiting[count].pos = Int32(truncatingIfNeeded: current)
					waiting[count + 1].resume = node.alt
					waiting[count + 1].pos = Int32(truncatingIfNeeded: current)
					count += 2
				case AutomatonOp.accept:
					let length = Int32(truncatingIfNeeded: current - origin)
					if lengths[Int(node.a)].pos < length {
						lengths[Int(node.a)].pos = length
					}
				case AutomatonOp.literal:
					let end = current + Int(node.c)
					if end <= text.count {
						let first = text.byteOffset(current)
						let length = Int(node.b)
						if text.byteOffset(end) == first + length {
							var same = true
							var offset = 0
							while offset < length {
								if text.bytes[first + offset] != pool[Int(node.a) + offset] {
									same = false
									break
								}
								offset += 1
							}
							if same {
								next = end
							}
						}
					}
				case AutomatonOp.folded:
					let literal = UnsafeRawBufferPointer(start: pool + Int(node.a), count: Int(node.b))
					next = RegexClasses.foldedEnd(
						text, at: current, literal: literal, ignoresCase: node.flags & 1 != 0, ignoresMarks: node.flags & 2 != 0)
				case AutomatonOp.builtinClass:
					if let code = RegexClassCode(rawValue: UInt8(truncatingIfNeeded: node.a)), current < text.count,
						RegexClasses.contains(code, text.scalar(at: current)) != (node.flags != 0)
					{
						next = current + 1
					}
				case AutomatonOp.program:
					if current < text.count {
						let first = text.byteOffset(current)
						let program = UnsafeRawBufferPointer(start: pool + Int(node.a), count: Int(node.b))
						if RegexClasses.programHolds(
							program, text.bytes + first, text.byteOffset(current + 1) - first,
							ignoresCase: node.flags & 1 != 0, ignoresMarks: node.flags & 2 != 0)
						{
							next = current + 1
						}
					}
				case AutomatonOp.anchor:
					if let code = RegexAnchorCode(rawValue: UInt8(truncatingIfNeeded: node.a)),
						RegexAutomaton.anchorHolds(code, text, at: current)
					{
						next = current
					}
				case AutomatonOp.rule:
					if let rule = RegexRuleCode(rawValue: UInt8(truncatingIfNeeded: node.a)) {
						let end = RegexAutomaton.ruleEnd(rule, text, at: current)
						switch node.flags {
						case 0:
							next = end
						case 1:
							next = end >= 0 ? current : -1
						default:
							next = end < 0 ? current : -1
						}
					}
				default:
					break
				}
				if next >= 0 {
					guard count < limit else {
						return false
					}
					waiting[count].resume = node.out
					waiting[count].pos = Int32(truncatingIfNeeded: next)
					count += 1
				}
			}
		}
		return true
	}
}

// Puts the states of an automaton together from the description of the
// starts, in which every call by name has been replaced by what it stands
// for.
struct AutomatonBuilder {
	var nodes: [AutomatonNode] = []
	var pool: [UInt8] = []
	// The state that ends the start of the branch being put together.
	var accept: Int32 = 0

	// More states than this and the rest of a start is left out: the
	// start then ends earlier than it could, which is always allowed.
	static var stateLimit: Int { 20_000 }

	var isFull: Bool {
		nodes.count >= AutomatonBuilder.stateLimit
	}

	mutating func add(_ op: UInt8, flags: UInt8 = 0, a: Int32 = 0, b: Int32 = 0, c: Int32 = 0, out: Int32 = 0, alt: Int32 = 0) -> Int32 {
		nodes.append(AutomatonNode(op: op, flags: flags, a: a, b: b, c: c, out: out, alt: alt))
		return Int32(nodes.count - 1)
	}

	mutating func store(_ bytes: [UInt8]) -> Int32 {
		let offset = pool.count
		pool.append(contentsOf: bytes)
		return Int32(offset)
	}

	// The state that matches a node and goes on in `next`.
	mutating func state(for node: RegexPrefixNode, next: Int32) -> Int32 {
		if isFull {
			return accept
		}
		switch node {
		case .sequence(let members):
			var following = next
			for member in members.reversed() {
				following = state(for: member, next: following)
			}
			return following
		case .alternation(let branches):
			guard let last = branches.last else {
				return add(AutomatonOp.fail)
			}
			var chosen = state(for: last, next: next)
			for branch in branches.dropLast().reversed() {
				let start = state(for: branch, next: next)
				chosen = add(AutomatonOp.split, out: start, alt: chosen)
			}
			return chosen
		case .literal(let bytes, let graphemes):
			if bytes.isEmpty {
				return next
			}
			let offset = store(bytes)
			return add(AutomatonOp.literal, a: offset, b: Int32(bytes.count), c: Int32(graphemes), out: next)
		case .foldedLiteral(let constant, let ignoresCase, let ignoresMarks):
			let offset = store(constant)
			let flags: UInt8 = (ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0)
			return add(AutomatonOp.folded, flags: flags, a: offset, b: Int32(constant.count), out: next)
		case .builtinClass(let code, let negated):
			return add(AutomatonOp.builtinClass, flags: negated ? 1 : 0, a: Int32(code.rawValue), out: next)
		case .classProgram(let program, let ignoresCase, let ignoresMarks):
			let offset = store(program)
			let flags: UInt8 = (ignoresCase ? 1 : 0) | (ignoresMarks ? 2 : 0)
			return add(AutomatonOp.program, flags: flags, a: offset, b: Int32(program.count), out: next)
		case .anchor(let code):
			return add(AutomatonOp.anchor, a: Int32(code.rawValue), out: next)
		case .rule(let code, let mode):
			if mode == 0, let single = code.singleCharacterClass {
				return add(AutomatonOp.builtinClass, a: Int32(single.rawValue), out: next)
			}
			return add(AutomatonOp.rule, flags: UInt8(truncatingIfNeeded: mode), a: Int32(code.rawValue), out: next)
		case .repeated(let atom, let minimum, let maximum, let separator, let allowsTrailing):
			return repetition(atom, minimum, maximum, separator, allowsTrailing, next: next)
		case .fail:
			return add(AutomatonOp.fail)
		case .empty:
			return next
		case .end, .method:
			// A call that was not replaced is one nothing is known about.
			return accept
		}
	}

	// One more turn of a repetition, in front of `next`: the separator,
	// then the atom.
	mutating func turn(_ atom: RegexPrefixNode, _ separator: RegexPrefixNode?, next: Int32) -> Int32 {
		let body = state(for: atom, next: next)
		guard let separator else {
			return body
		}
		return state(for: separator, next: body)
	}

	// A repetition as copies of its atom: the turns that have to be made
	// one after the other, then the ones that may be, each a way out.
	mutating func repetition(
		_ atom: RegexPrefixNode, _ minimum: Int, _ maximum: Int?, _ separator: RegexPrefixNode?, _ allowsTrailing: Bool,
		next: Int32
	) -> Int32 {
		if let maximum, maximum == 0 {
			return next
		}
		// Where the repetition leaves after at least one turn: a
		// separator may still follow the last one.
		var after = next
		if allowsTrailing, let separator {
			let trailing = state(for: separator, next: next)
			after = add(AutomatonOp.split, out: trailing, alt: next)
		}
		// The turns beyond the first required ones.
		var rest: Int32
		let required = max(minimum, 1)
		if let maximum {
			rest = after
			var extra = maximum - required
			while extra > 0 {
				if isFull {
					return accept
				}
				let more = turn(atom, separator, next: rest)
				rest = add(AutomatonOp.split, out: more, alt: after)
				extra -= 1
			}
		} else {
			// The loop is closed once its body exists.
			rest = add(AutomatonOp.split, out: 0, alt: after)
			let more = turn(atom, separator, next: rest)
			nodes[Int(rest)].out = more
		}
		// The required turns, the last one first.
		var start = rest
		var made = 0
		while made < required {
			if isFull {
				return accept
			}
			start = made == 0 ? state(for: atom, next: start) : turnInFront(atom, separator, next: start)
			made += 1
		}
		if minimum == 0 {
			// No turn at all leaves without a trailing separator.
			return add(AutomatonOp.split, out: start, alt: next)
		}
		return start
	}

	// A required turn that is not the last one: the atom, then the
	// separator, in front of `next`.
	mutating func turnInFront(_ atom: RegexPrefixNode, _ separator: RegexPrefixNode?, next: Int32) -> Int32 {
		var following = next
		if let separator {
			following = state(for: separator, next: following)
		}
		return state(for: atom, next: following)
	}

	// How many graphemes of literal text a start begins with, and whether
	// the node is nothing but that text.
	static func literalStart(_ node: RegexPrefixNode) -> (length: Int, isPure: Bool) {
		switch node {
		case .literal(_, let graphemes):
			return (graphemes, true)
		case .foldedLiteral(let constant, _, _):
			guard constant.count >= 4 else {
				return (0, true)
			}
			let count = constant.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
			return (Int(count), true)
		case .empty:
			return (0, true)
		case .sequence(let members):
			var total = 0
			for member in members {
				let part = literalStart(member)
				total += part.length
				if !part.isPure {
					return (total, false)
				}
			}
			return (total, true)
		case .alternation(let branches):
			var longest = 0
			var isPure = !branches.isEmpty
			for branch in branches {
				let part = literalStart(branch)
				longest = max(longest, part.length)
				isPure = isPure && part.isPure
			}
			return (longest, isPure)
		default:
			return (0, false)
		}
	}
}

/// What the runtime keeps for regexes and grammars.
struct RegexSupport {
	// The type `Grammar`.
	var grammarType: TypeID = .null
	// The number the last alternation was given.
	var lastSite: UInt32 = 0
	// The state of the method tables everything below was made in.
	var epoch: UInt64 = 0
	// The automata of alternations, by place and grammar, and of `proto`
	// regexes, by name and grammar.
	var automata: [UInt64: RegexAutomaton] = [:]
	// Whether a grammar declares a method of the name of a built-in rule,
	// by name and grammar.
	var overrides: [UInt64: Bool] = [:]
}

extension TypeTable {
	// Changes whenever a method is added to any type.
	var methodEpoch: UInt64 {
		storage.pointee.epoch
	}
}

extension Runtime {
	/// A number for an alternation that no other alternation of this
	/// runtime has; the regex compiler stores it in the description of the
	/// alternation's starts.
	public mutating func newRegexSite() -> UInt32 {
		regexSupport.lastSite &+= 1
		return regexSupport.lastSite
	}

	// Drops what was remembered about grammars when a method has been
	// declared since.
	mutating func refreshRegexSupport() {
		let epoch = types.methodEpoch
		if regexSupport.epoch != epoch {
			regexSupport.automata.removeAll(keepingCapacity: true)
			regexSupport.overrides.removeAll(keepingCapacity: true)
			regexSupport.epoch = epoch
		}
	}

	// The description of the start of a method: a constant of its code
	// made by `RegexPrefix`, when the method is a regex.
	func prefixDescription(ofMethod callable: ObjRef) -> RegexPrefix.Description? {
		let value = Value.object(callable)
		guard heap.isInvocable(value) else {
			return nil
		}
		let code = heap.code(of: callable)
		if let own = prefixDescription(ofCode: code) {
			return own
		}
		// A regex with parameters, or one that needs values of the
		// program, is made inside a method: the code of the regex is a
		// constant of the code of that method.
		let count = min(heap.constantCount(of: code), 64)
		var index = 0
		while index < count {
			let constant = heap.constant(index, of: code)
			if heap.isCode(constant), heap.closureType(of: constant.ref) == .regex,
				let inner = prefixDescription(ofCode: constant.ref), inner.kind == .rule
			{
				return inner
			}
			index += 1
		}
		return nil
	}

	// The description among the first constants of a code object.
	func prefixDescription(ofCode code: ObjRef) -> RegexPrefix.Description? {
		let count = min(heap.constantCount(of: code), 8)
		var index = 0
		while index < count {
			let constant = heap.constant(index, of: code)
			if heap.isBytes(constant) {
				let bytes = heap.bytes(of: constant.ref)
				if let kind = RegexPrefix.kind(of: bytes), kind != .alternation {
					return RegexPrefix.read(bytes)
				}
			}
			index += 1
		}
		return nil
	}

	// Whether a method found under the name of a built-in rule takes the
	// place of the rule: only one a grammar declares does, not one every
	// object has.
	func replacesBuiltinRule(_ entry: MethodEntry) -> Bool {
		guard entry.isPresent, entry.owner != .match, entry.owner != regexSupport.grammarType else {
			return false
		}
		return types.isSubtype(entry.owner, of: .match)
	}

	// The names of the candidates of a `proto` regex in a grammar: the
	// methods whose names start with the name of the `proto` and a colon.
	// The ones of the grammar itself come first, in the order declared and
	// those its roles brought after its own, then the ones of each type it
	// inherits from; a name counts where it is found first.
	func protoCandidates(_ symbol: Symbol, in type: TypeID) -> [UInt32] {
		let prefix = symbols.name(of: symbol) + ":"
		var found: [UInt32] = []
		var seen: Set<UInt32> = []
		for member in types.mro(of: type) {
			var own: [UInt32] = []
			var brought: [UInt32] = []
			let roleMethods = types.classInfo(member)?.pointee.roleMethods ?? []
			for name in types.ownMethodNames(of: member) where symbols.name(of: name).hasPrefix(prefix) {
				guard seen.insert(name.id).inserted else {
					continue
				}
				let entry = types.ownMethod(name, of: member)
				let isBrought = entry.kind == .code && roleMethods.contains { $0.name == name && $0.code == entry.code }
				if isBrought {
					brought.append(name.id)
				} else {
					own.append(name.id)
				}
			}
			found.append(contentsOf: own)
			found.append(contentsOf: brought)
		}
		return found
	}

	// Replaces every call by name in the description of a start by what
	// the name stands for in a grammar.
	//
	// - Parameters:
	//   - type: The grammar; null for a regex that runs for none.
	//   - path: The names being replaced further out: a regex that comes
	//     back to itself ends the start.
	//   - budget: How many more nodes may be made.
	func resolvedPrefix(_ node: RegexPrefixNode, in type: TypeID, path: inout [UInt32], budget: inout Int) -> RegexPrefixNode {
		budget -= 1
		guard budget > 0 else {
			return .end
		}
		switch node {
		case .sequence(let members):
			var resolved: [RegexPrefixNode] = []
			for member in members {
				resolved.append(resolvedPrefix(member, in: type, path: &path, budget: &budget))
			}
			return .sequence(resolved)
		case .alternation(let branches):
			var resolved: [RegexPrefixNode] = []
			for branch in branches {
				resolved.append(resolvedPrefix(branch, in: type, path: &path, budget: &budget))
			}
			return .alternation(resolved)
		case .repeated(let atom, let minimum, let maximum, let separator, let allowsTrailing):
			let resolvedAtom = resolvedPrefix(atom, in: type, path: &path, budget: &budget)
			var resolvedSeparator: RegexPrefixNode? = nil
			if let separator {
				resolvedSeparator = resolvedPrefix(separator, in: type, path: &path, budget: &budget)
			}
			return .repeated(
				resolvedAtom, minimum: minimum, maximum: maximum, separator: resolvedSeparator, allowsTrailing: allowsTrailing)
		case .method(let symbol, let fallback):
			var builtin = RegexPrefixNode.end
			if let fallback {
				builtin = RegexPrefixNode.rule(fallback, mode: 0)
			}
			guard type != .null else {
				return builtin
			}
			let entry = types.findMethod(Symbol(id: symbol), in: type)
			if fallback != nil && !replacesBuiltinRule(entry) {
				return builtin
			}
			guard entry.isPresent else {
				return .end
			}
			guard entry.kind == .code, !path.contains(symbol), path.count < 64,
				let description = prefixDescription(ofMethod: entry.code)
			else {
				// A method that is no regex, or a regex on its way back
				// to itself: nothing is known about what it matches.
				return .end
			}
			path.append(symbol)
			defer { path.removeLast() }
			switch description.kind {
			case .rule:
				guard let tree = description.trees.first else {
					return .end
				}
				return resolvedPrefix(tree, in: type, path: &path, budget: &budget)
			case .proto:
				var branches: [RegexPrefixNode] = []
				for candidate in protoCandidates(Symbol(id: symbol), in: type) {
					branches.append(resolvedPrefix(.method(symbol: candidate, fallback: nil), in: type, path: &path, budget: &budget))
				}
				return branches.isEmpty ? .fail : .alternation(branches)
			case .alternation:
				return .end
			}
		default:
			return node
		}
	}

	// Puts the automaton of the starts of some branches together.
	func makeAutomaton(_ trees: [RegexPrefixNode], in type: TypeID, candidates: [UInt32] = []) -> RegexAutomaton {
		var builder = AutomatonBuilder()
		var literalLengths: [Int32] = []
		var starts: [Int32] = []
		var budget = AutomatonBuilder.stateLimit
		for (branch, tree) in trees.enumerated() {
			var path: [UInt32] = []
			let resolved = resolvedPrefix(tree, in: type, path: &path, budget: &budget)
			literalLengths.append(Int32(truncatingIfNeeded: AutomatonBuilder.literalStart(resolved).length))
			builder.accept = builder.add(AutomatonOp.accept, a: Int32(branch))
			starts.append(builder.state(for: resolved, next: builder.accept))
		}
		// One state that leads to the starts of all branches.
		var root = builder.add(AutomatonOp.fail)
		for start in starts.reversed() {
			root = builder.add(AutomatonOp.split, out: start, alt: root)
		}
		return RegexAutomaton(builder, root: root, literalLengths: literalLengths, candidates: candidates)
	}

	// The automaton of an alternation for a grammar.
	//
	// - Parameter description: The constant the compiler made for the
	//   alternation.
	mutating func alternationAutomaton(_ description: UnsafeRawBufferPointer, in type: TypeID) -> RegexAutomaton? {
		refreshRegexSupport()
		let key = UInt64(RegexPrefix.site(of: description)) << 32 | UInt64(type.raw)
		if let known = regexSupport.automata[key] {
			return known
		}
		guard let read = RegexPrefix.read(description), read.kind == .alternation else {
			return nil
		}
		let automaton = makeAutomaton(read.trees, in: type)
		regexSupport.automata[key] = automaton
		return automaton
	}

	// The automaton of the candidates of a `proto` regex in a grammar.
	mutating func protoAutomaton(_ symbol: Symbol, in type: TypeID) -> RegexAutomaton {
		refreshRegexSupport()
		let key = (UInt64(1) << 63) | UInt64(symbol.id) << 32 | UInt64(type.raw)
		if let known = regexSupport.automata[key] {
			return known
		}
		let candidates = protoCandidates(symbol, in: type)
		let trees = candidates.map { RegexPrefixNode.method(symbol: $0, fallback: nil) }
		let automaton = makeAutomaton(trees, in: type, candidates: candidates)
		regexSupport.automata[key] = automaton
		return automaton
	}

	// Whether a grammar declares a method under the name of a built-in rule.
	mutating func overridesBuiltinRule(_ symbol: Symbol, in type: TypeID) -> Bool {
		refreshRegexSupport()
		let key = UInt64(symbol.id) << 32 | UInt64(type.raw)
		if let known = regexSupport.overrides[key] {
			return known
		}
		let answer = replacesBuiltinRule(types.findMethod(symbol, in: type))
		regexSupport.overrides[key] = answer
		return answer
	}
}
