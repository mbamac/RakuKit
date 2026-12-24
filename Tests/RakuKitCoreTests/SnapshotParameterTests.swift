// Tests that what a description of a parameter and the notes of a signature
// say survives writing a snapshot and reading it back, and that the digest
// of the state sees it.
//
// The expected values are those the code was assembled with.

import RakuKitCore
import Testing

// Fields of a description that are beyond the older ones, each set on its
// own by one change.
enum ParameterChange: CaseIterable, Sendable, CustomTestStringConvertible {
	case copy, raw, twigil, multiInvocant, typeCaptures, defaultCode, constraint, checksElements, keepsArgument, shape

	var testDescription: String {
		"\(self)"
	}

	func apply(_ info: inout ParameterInfo, constant: Int32) {
		switch self {
		case .copy: info.isCopy = true
		case .raw: info.isRaw = true
		case .twigil: info.twigil = UInt8(ascii: "!")
		case .multiInvocant: info.isMultiInvocant = false
		case .typeCaptures: info.typeCaptureNames = ["T", "U"]
		case .defaultCode: info.defaultCode = constant
		case .constraint: info.constraint = constant
		case .checksElements: info.checksElements = true
		case .keepsArgument: info.keepsArgument = true
		case .shape: info.hasShape = true
		}
	}
}

private func makeDescribed(_ runtime: inout Runtime, changes: [ParameterChange], notes: SignatureNotes? = nil) throws -> Value {
	var builder = CodeBuilder(name: "described", parameterCount: 1)
	builder.bindsSignature = true
	let constant = Int32(builder.constant(int: 9).index)
	var info = ParameterInfo(name: "@a")
	info.sigil = .array
	info.kind = .positional
	for change in changes {
		change.apply(&info, constant: constant)
	}
	builder.declareParameter(0, info)
	if var notes {
		notes.returnConstraint = constant
		builder.signatureNotes = notes
	}
	builder.emit(.ret, builder.parameter(0))
	return try assembleCode(&runtime, builder)
}

private func sampleNotes() -> SignatureNotes {
	var notes = SignatureNotes()
	notes.multiInvocantCount = 0
	notes.returnsValue = true
	notes.returnShown = "9"
	return notes
}

@Suite("Snapshot: descriptions of parameters")
struct SnapshotParameterTests {
	@Test("every field and the notes come back from bytes", arguments: HeapMode.allCases)
	func roundTrip(_ mode: HeapMode) throws {
		var source = try makeVMRuntime(mode)
		let described: NativeFunction = { _, _ in Value.int(1) }
		let native = source.registerRoutine("described-routine", described)
		let baseline = source.captureBaseline()
		let code = try makeDescribed(&source, changes: ParameterChange.allCases, notes: sampleNotes())
		var routineInfo = ParameterInfo(name: "$a", type: .int)
		routineInfo.typeCaptureNames = ["T"]
		routineInfo.isRaw = true
		let signature = RoutineSignature("(Int $a)", required: 1, most: 1, parameters: [routineInfo])
		source.declareSignature(of: "described-routine", signature)
		let parameters = source.heap.parameters(of: source.heap.code(of: code.ref))
		let notes = source.heap.signatureNotes(ofCode: source.heap.code(of: code.ref))
		let snapshot = try source.captureSnapshot(baseline: baseline)
		let encoded = source.encodeSnapshot(snapshot)
		let bytes = try #require(encoded, "the snapshot has a written form")
		let digest = source.stateDigest()

		var copy = try makeVMRuntime(mode)
		_ = copy.registerRoutine("described-routine", described)
		let copyBaseline = copy.captureBaseline()
		let decoded = decodeBytes(bytes, by: copy, baseline: copyBaseline)
		let image = try #require(decoded, "the bytes are a snapshot")
		try copy.adopt(image, baseline: copyBaseline)
		let same = copy.stateDigest() == digest
		#expect(same)
		copy.heap.collect()
		let restored = copy.heap.parameters(of: copy.heap.code(of: code.ref))
		#expect(restored == parameters)
		let restoredNotes = copy.heap.signatureNotes(ofCode: copy.heap.code(of: code.ref))
		#expect(restoredNotes == notes)
		let restoredSignature = copy.signature(ofRoutine: native)
		#expect(restoredSignature == signature)
	}

	@Test("the digest tells a description with a field changed from one without", arguments: ParameterChange.allCases)
	func digestSeesEveryField(_ change: ParameterChange) throws {
		var plain = try makeVMRuntime(.plain)
		_ = try makeDescribed(&plain, changes: [])
		var changed = try makeVMRuntime(.plain)
		_ = try makeDescribed(&changed, changes: [change])
		let differ = plain.stateDigest() != changed.stateDigest()
		#expect(differ)
	}

	@Test("the digest tells the notes of a signature")
	func digestSeesNotes() throws {
		var plain = try makeVMRuntime(.plain)
		_ = try makeDescribed(&plain, changes: [])
		var noted = try makeVMRuntime(.plain)
		_ = try makeDescribed(&noted, changes: [], notes: sampleNotes())
		let differ = plain.stateDigest() != noted.stateDigest()
		#expect(differ)
	}
}
