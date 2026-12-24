// A digest of the state of a runtime: what two runtimes have to agree in
// for one to take over the state of the other.
//
// The digest reads the state by its meaning, never by its addresses: text
// by its content, code by its instruction words, objects by their headers,
// fields and plain bytes. Two runtimes built by the same steps therefore
// have the same digest in whatever process they were built, and a digest
// that differs names the part of the state that does.

/// Mixes 64-bit words into two independent sums. The result depends on
/// nothing but the words and their order: no seed of the process, no
/// address.
struct StateHasher {
	var low: UInt64 = 0x9E37_79B9_7F4A_7C15
	var high: UInt64 = 0xC2B2_AE3D_27D4_EB4F

	@inline(__always)
	mutating func combine(_ word: UInt64) {
		low = (low ^ word) &* 0x9FB2_1C65_1E98_DF25
		low ^= low >> 32
		high = (((high << 27) | (high >> 37)) ^ word) &* 0xFF51_AFD7_ED55_8CCD &+ 0x1656_67B1_9E37_79F9
	}

	@inline(__always)
	mutating func combine(_ number: Int) {
		combine(UInt64(bitPattern: Int64(number)))
	}

	@inline(__always)
	mutating func combine(_ number: UInt32) {
		combine(UInt64(number))
	}

	@inline(__always)
	mutating func combine(_ flag: Bool) {
		combine(flag ? 1 as UInt64 : 0)
	}

	@inline(__always)
	mutating func combine(_ value: Value) {
		combine(value.tagWord)
		combine(value.payload)
	}

	// Whole words of memory that is aligned for them.
	mutating func combineWords(_ memory: UnsafeRawPointer, count: Int) {
		var index = 0
		while index < count {
			combine(memory.load(fromByteOffset: index &<< 3, as: UInt64.self))
			index += 1
		}
	}

	// The bytes of a structure of plain numbers, eight to a word. Only for
	// a structure without padding: every field of the same width.
	mutating func combineBytes<T: BitwiseCopyable>(of structure: T) {
		withUnsafeBytes(of: structure) { bytes in
			var word: UInt64 = 0
			var filled: UInt64 = 0
			for byte in bytes {
				word |= UInt64(byte) << (filled &* 8)
				filled += 1
				if filled == 8 {
					combine(word)
					word = 0
					filled = 0
				}
			}
			if filled > 0 {
				combine(word)
			}
		}
	}

	// A text: its length in bytes, then its bytes, eight to a word.
	mutating func combine(_ text: String) {
		var copy = text
		copy.withUTF8 { bytes in
			combine(bytes.count)
			var word: UInt64 = 0
			var filled: UInt64 = 0
			for byte in bytes {
				word |= UInt64(byte) << (filled &* 8)
				filled += 1
				if filled == 8 {
					combine(word)
					word = 0
					filled = 0
				}
			}
			if filled > 0 {
				combine(word)
			}
		}
	}

	mutating func combine(_ texts: [String]) {
		combine(texts.count)
		for text in texts {
			combine(text)
		}
	}

	// Every field of a parameter's description, in the order they are
	// declared in.
	mutating func combine(_ parameter: ParameterInfo) {
		combine(parameter.name)
		combine(parameter.type.raw)
		combine(UInt64(parameter.kind.rawValue))
		combine(UInt64(parameter.sigil.rawValue))
		combine(parameter.isOptional)
		combine(parameter.hasDefault)
		combine(parameter.names.count)
		for name in parameter.names {
			combine(name.id)
		}
		combine(parameter.absentType.raw)
		combine(UInt64(parameter.native.rawValue))
		combine(parameter.isDynamic)
		combine(parameter.shown)
		combine(UInt64(parameter.definedness.rawValue))
		combine(parameter.isInvocant)
		combine(parameter.isConstrained)
		combine(parameter.isLiteral)
		combine(parameter.isRW)
		combine(UInt64(parameter.slurp.rawValue))
		combine(Int(parameter.subSignature))
		combine(parameter.isCopy)
		combine(parameter.isRaw)
		combine(UInt64(parameter.twigil))
		combine(parameter.isMultiInvocant)
		combine(parameter.typeCaptureNames)
		combine(Int(parameter.defaultCode))
		combine(Int(parameter.constraint))
		combine(parameter.checksElements)
		combine(parameter.keepsArgument)
		combine(parameter.hasShape)
	}

	mutating func combine(_ entry: MethodEntry) {
		combine(UInt64(entry.kind.rawValue))
		combine(entry.native.raw)
		combine(entry.code.index)
		combine(entry.owner.raw)
	}
}

/// The digest of a text: equal for equal sequences of UTF-8 bytes, in any
/// process. It tells whether a source is the one something was made from
/// without keeping the source.
public struct TextDigest: Sendable, Hashable {
	/// The first sum.
	public let low: UInt64
	/// The second sum.
	public let high: UInt64

	/// Computes the digest of a text.
	public init(of text: String) {
		var hasher = StateHasher()
		var copy = text
		copy.withUTF8 { bytes in
			hasher.combine(bytes.count)
			guard let base = UnsafeRawPointer(bytes.baseAddress) else {
				return
			}
			// Whole words first: a source has tens of thousands of bytes
			// and is read at every start.
			let words = bytes.count >> 3
			var index = 0
			while index < words {
				hasher.combine(base.loadUnaligned(fromByteOffset: index &<< 3, as: UInt64.self))
				index += 1
			}
			var word: UInt64 = 0
			var offset = words << 3
			var shift: UInt64 = 0
			while offset < bytes.count {
				word |= UInt64(bytes[offset]) << shift
				shift += 8
				offset += 1
			}
			hasher.combine(word)
		}
		low = hasher.low
		high = hasher.high
	}

	/// Computes the digest of a run of bytes: equal for equal bytes, in
	/// any process. It is the sum a stored snapshot is checked by, and no
	/// protection against bytes somebody chose.
	public init(ofBytes bytes: UnsafeRawBufferPointer) {
		var hasher = StateHasher()
		hasher.combine(bytes.count)
		if let base = bytes.baseAddress {
			let words = bytes.count >> 3
			var index = 0
			while index < words {
				hasher.combine(base.loadUnaligned(fromByteOffset: index &<< 3, as: UInt64.self))
				index += 1
			}
			var word: UInt64 = 0
			var offset = words << 3
			var shift: UInt64 = 0
			while offset < bytes.count {
				word |= UInt64(bytes[offset]) << shift
				shift += 8
				offset += 1
			}
			hasher.combine(word)
		}
		low = hasher.low
		high = hasher.high
	}

	// A digest that was computed before and stored.
	init(low: UInt64, high: UInt64) {
		self.low = low
		self.high = high
	}
}

/// The digest of the state of a runtime, one pair of numbers per part of
/// the state; see ``Runtime/stateDigest()``.
public struct StateDigest: Sendable, Hashable, CustomStringConvertible {
	/// The digest of one part of the state.
	public struct Section: Sendable, Hashable {
		/// The name of the part, one of ``StateDigest/sectionNames``.
		public let name: String
		/// The first sum.
		public let low: UInt64
		/// The second sum.
		public let high: UInt64
	}

	/// The names of the parts, in the order of ``sections``:
	/// `configuration` (the parameters of the heap and of the loop),
	/// `symbols` (the interned names in the order of their numbers),
	/// `natives` (the native functions in the order of their numbers),
	/// `types` (the type table), `heap` (every cell, the free lists and
	/// the counters), `roots` (the permanent root table) and `tables`
	/// (what the runtime keeps beside them: routines, package variables,
	/// modules and the like).
	public static let sectionNames = ["configuration", "symbols", "natives", "types", "heap", "roots", "tables"]

	/// The parts, in the order of ``sectionNames``.
	public let sections: [Section]

	/// The names of the parts in which two digests differ; empty for
	/// equal digests.
	public func differingSections(from other: StateDigest) -> [String] {
		var names: [String] = []
		var index = 0
		while index < sections.count || index < other.sections.count {
			if index >= sections.count {
				names.append(other.sections[index].name)
			} else if index >= other.sections.count || sections[index] != other.sections[index] {
				names.append(sections[index].name)
			}
			index += 1
		}
		return names
	}

	/// One line per part: the name and the two sums in hexadecimal. The
	/// text is the same for equal digests in any process, so two runs of
	/// a program can be compared by it.
	public var description: String {
		var lines: [String] = []
		for section in sections {
			lines.append("\(section.name) \(StateDigest.hexadecimal(section.low)) \(StateDigest.hexadecimal(section.high))")
		}
		return lines.joined(separator: "\n")
	}

	static func hexadecimal(_ number: UInt64) -> String {
		let digits = String(number, radix: 16)
		return String(repeating: "0", count: 16 - digits.count) + digits
	}
}

extension Runtime {
	/// Computes the digest of the state of the runtime.
	///
	/// The state is only read: nothing is allocated on the heap and
	/// nothing is collected. What belongs to a call in progress (the
	/// registers and frames of the task, a pending failure) and what the
	/// host sets (handlers, settings) is not part of the digest.
	///
	/// - Returns: The digest. Two runtimes of the same build that were
	///   brought to their state by the same steps have equal digests,
	///   also in different processes.
	public func stateDigest() -> StateDigest {
		var sections: [StateDigest.Section] = []
		var index = 0
		while index < StateDigest.sectionNames.count {
			var hasher = StateHasher()
			switch index {
			case 0:
				digestConfiguration(into: &hasher)
			case 1:
				symbols.digest(into: &hasher)
			case 2:
				hasher.combine(natives.names)
			case 3:
				types.digest(into: &hasher)
			case 4:
				heap.digestCells(into: &hasher)
			case 5:
				heap.digestPermanentRoots(into: &hasher)
			default:
				digestTables(into: &hasher)
			}
			sections.append(StateDigest.Section(name: StateDigest.sectionNames[index], low: hasher.low, high: hasher.high))
			index += 1
		}
		return StateDigest(sections: sections)
	}

	func digestConfiguration(into hasher: inout StateHasher) {
		let configuration = heap.configuration
		hasher.combine(heap.reservedGranules)
		hasher.combine(configuration.minimumThresholdBytes)
		hasher.combine(configuration.liveHeapMultiplier.bitPattern)
		hasher.combine(configuration.collectOnEveryAllocation)
		hasher.combine(configuration.poisonFreedCells)
		hasher.combine(configuration.trapsPrefixReads)
		hasher.combine(configuration.trapsPackedReads)
		hasher.combine(configuration.quarantineCollections)
		hasher.combine(heap.shadowCapacity)
		hasher.combine(heap.payloadKindCount)
		hasher.combine(heap.registeredRootSourceCount)
		hasher.combine(safepointInterval)
	}

	// The tables of the runtime, in the order of their declaration. A
	// table without an order of its own is read in the order of its keys.
	func digestTables(into hasher: inout StateHasher) {
		// The structures read as bytes hold numbers of 32 bits and
		// nothing else.
		hasher.combineBytes(of: core)
		hasher.combineBytes(of: names)
		hasher.combine(noZeroArgumentMeaning.raw)

		hasher.combine(operatorValues.count)
		for key in operatorValues.keys.sorted() {
			hasher.combine(key)
			hasher.combine(operatorValues[key]!.raw)
		}
		hasher.combine(routines.count)
		for key in routines.keys.sorted(by: { $0.id < $1.id }) {
			hasher.combine(key.id)
			hasher.combine(routines[key]!.raw)
		}
		hasher.combine(identities.count)
		for key in identities.keys.sorted(by: { $0.raw < $1.raw }) {
			hasher.combine(key.raw)
			switch identities[key]! {
			case .int(let number):
				hasher.combine(0)
				hasher.combine(UInt64(bitPattern: number))
			case .num(let number):
				hasher.combine(1)
				hasher.combine(number.bitPattern)
			case .string(let text):
				hasher.combine(2)
				hasher.combine(text)
			}
		}
		digestRoots(of: globals, into: &hasher)
		digestRoots(of: stashes, into: &hasher)
		hasher.combine(routineSignatures.count)
		for key in routineSignatures.keys.sorted(by: { $0.raw < $1.raw }) {
			let signature = routineSignatures[key]!
			hasher.combine(key.raw)
			hasher.combine(signature.shown)
			hasher.combine(signature.required)
			hasher.combine(signature.most ?? -1)
			hasher.combine(signature.parameters.count)
			for parameter in signature.parameters {
				hasher.combine(parameter)
			}
		}
		hasher.combine(builtinRoles.count)
		for key in builtinRoles.keys.sorted() {
			hasher.combine(key)
			hasher.combine(String(describing: builtinRoles[key]!))
		}
		hasher.combine(builtinRoleDoers.count)
		for doer in builtinRoleDoers {
			hasher.combine(doer.type.raw)
			hasher.combine(String(describing: doer.role))
		}
		digestTypes(of: objectHashKeyTypes, into: &hasher)
		hasher.combine(coercionRecords.count)
		for key in coercionRecords.keys.sorted() {
			// The index by content holds the same pairs the other way
			// round.
			let record = coercionRecords[key]!
			hasher.combine(key)
			hasher.combine(record.target.raw)
			hasher.combine(record.source.raw)
			hasher.combine(UInt64(record.definedness.rawValue))
		}
		hasher.combine(iteratorType.raw)
		hasher.combine(iterationEndType.raw)
		hasher.combine(predictiveIteratorType.raw)
		digestTypes(of: containerElementTypes, into: &hasher)
		hasher.combine(containerParameterizations.count)
		for key in containerParameterizations.keys.sorted() {
			hasher.combine(key)
			hasher.combine(containerParameterizations[key]!.raw)
		}
		hasher.combine(containerElementDefinedness.count)
		for key in containerElementDefinedness.keys.sorted() {
			hasher.combine(key)
			hasher.combine(UInt64(containerElementDefinedness[key]!.rawValue))
		}
		hasher.combine(typeNames.count)
		for key in typeNames.keys.sorted(by: { $0.id < $1.id }) {
			hasher.combine(key.id)
			hasher.combine(typeNames[key]!.raw)
		}
		hasher.combine(endPhasers.count)
		for root in endPhasers {
			hasher.combine(root.raw)
		}
		hasher.combine(moduleExports.count)
		for key in moduleExports.keys.sorted() {
			let exports = moduleExports[key]!
			hasher.combine(key)
			hasher.combine(exports.count)
			for export in exports {
				hasher.combine(export.name)
				hasher.combine(export.root.raw)
			}
		}

		hasher.combineBytes(of: controlSupport)
		hasher.combineBytes(of: classSupport)
		hasher.combine(backtraceSupport.backtraceType.raw)
		hasher.combine(backtraceSupport.frameType.raw)
		hasher.combine(junctionSupport.type.raw)
		hasher.combine(junctionSupport.refusal.raw)
		hasher.combine(junctionSupport.refusals.count)
		for refusal in junctionSupport.refusals {
			hasher.combine(refusal)
		}
		hasher.combine(Int(junctionSupport.routineDriver?.raw ?? UInt32.max))
		hasher.combine(Int(junctionSupport.methodDriver?.raw ?? UInt32.max))
		hasher.combine(warningSupport.mark.raw)
		hasher.combine(warningSupport.caller.raw)
		hasher.combine(Int(deferralSupport.calleeDriver?.raw ?? UInt32.max))
		// The automata of regexes are made again from the method tables
		// whenever they are asked for; only the counter of places is
		// state.
		hasher.combine(regexSupport.grammarType.raw)
		hasher.combine(regexSupport.lastSite)
		hasher.combine(Int(compileTimeExceptionRoot?.raw ?? UInt32.max))

		hasher.combine(moduleRegistry.libraries)
		hasher.combine(moduleRegistry.records.count)
		for key in moduleRegistry.records.keys.sorted() {
			let record = moduleRegistry.records[key]!
			hasher.combine(key)
			hasher.combine(String(describing: record.state))
			hasher.combine(record.sourceName)
			hasher.combine(record.exports.count)
			for entry in record.exports {
				hasher.combine(entry.package)
				hasher.combine(entry.name)
				hasher.combine(entry.kind.rawValue)
				hasher.combine(entry.tags)
				hasher.combine(entry.root.raw)
			}
			hasher.combine(Int(record.exportRoutine?.raw ?? UInt32.max))
			hasher.combine(record.endPhasers.count)
			for root in record.endPhasers {
				hasher.combine(root.raw)
			}
			hasher.combine(record.dependencies)
			hasher.combine(record.isArmed)
		}
	}

	func digestRoots(of table: [Symbol: RootIndex], into hasher: inout StateHasher) {
		hasher.combine(table.count)
		for key in table.keys.sorted(by: { $0.id < $1.id }) {
			hasher.combine(key.id)
			hasher.combine(table[key]!.raw)
		}
	}

	func digestTypes(of table: [UInt32: TypeID], into hasher: inout StateHasher) {
		hasher.combine(table.count)
		for key in table.keys.sorted() {
			hasher.combine(key)
			hasher.combine(table[key]!.raw)
		}
	}
}

extension SymbolTable {
	// The names in the order of their numbers.
	func digest(into hasher: inout StateHasher) {
		hasher.combine(names)
	}
}
