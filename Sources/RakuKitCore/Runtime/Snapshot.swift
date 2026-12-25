// The snapshot of a runtime: the whole state one runtime has reached, kept
// apart from it, and the way to bring another runtime to the same state
// without running what the first one ran.
//
// A snapshot binds nothing by name. The numbers in it (types, symbols,
// native functions, root slots, granules) are those of the runtime it was
// taken of, and they are right for another runtime exactly when that one
// started out the same: native functions keep such numbers in what they
// capture, and those are never part of a snapshot. So a runtime tells how
// it started out (its baseline, a digest of its state right after it was
// set up), a snapshot remembers the baseline of its source, and it is
// placed only in a runtime whose baseline is equal.
//
// Three things make a state: the heap (`HeapImage`), the type table
// (`TypeTableImage`) and the tables of the runtime, which are plain values
// and are copied. Everything else a runtime has stays its own; the list
// at the end of this file says for every field which it is.

/// Why a snapshot was not taken, or not placed. None of these is a failure
/// of the program: whoever asked goes on the way it would have gone
/// without snapshots.
public enum SnapshotRefusal: Error, Sendable, Equatable {
	/// Native functions were registered since the baseline was taken. A
	/// runtime that starts out with the baseline does not have them.
	case nativesChanged(baseline: Int, now: Int)
	/// Payload kinds were registered since the baseline was taken.
	case payloadKindsChanged
	/// Root sources were added or removed since the baseline was taken.
	case rootSourcesChanged
	/// Producers (`gather`) are in the middle of their code.
	case liveProducers(count: Int)
	/// Native code holds scoped roots: the runtime is inside a call.
	case scopedRootsInUse(count: Int)
	/// The task has frames, running handler blocks or unwindings.
	case framesInUse(count: Int)
	/// A failure is on its way to a handler.
	case pendingFault
	/// A field that is empty between calls is not; the name is that of
	/// the field.
	case notAtRest(field: String)
	/// The program has been given the environment or the arguments of
	/// the process: the state holds what belongs to one run.
	case processStateRead
	/// A live object carries a Swift payload of a kind that was
	/// registered without a copier.
	case uncopyablePayload(kind: UInt8)
	/// A live object carries a Swift payload that cannot be copied in
	/// the state it is in.
	case payloadInUse(kind: UInt8)
	/// A closure holds an entry of code that does not lead to the code
	/// object in its first field.
	case foreignCodeEntry
	/// The heap of the runtime has another shape than the heap the
	/// snapshot was taken of: another configuration or other payload
	/// kinds.
	case heapMismatch
	/// The runtime did not start out like the source of the snapshot;
	/// the names are those of the parts of the digest that differ.
	case baselineMismatch(sections: [String])
	/// The runtime is no longer in the state its baseline describes.
	case baselineStale
}

/// How a runtime started out: the digest of its state right after it was
/// set up, with a few counts that tell cheaply whether the runtime is
/// still in that state.
public struct RuntimeBaseline: Sendable, Hashable {
	/// The digest of the state.
	public let digest: StateDigest
	/// Number of native functions.
	public let nativeCount: Int
	/// Number of interned names.
	public let symbolCount: Int
	/// Number of types.
	public let typeCount: Int
	/// Number of payload kinds of the heap, the unused kind 0 included.
	public let payloadKindCount: Int
	/// Number of root sources of the heap.
	public let rootSourceCount: Int
	/// Number of objects allocated so far.
	public let allocatedObjects: Int
}

/// The state of a runtime, kept apart from it.
///
/// A snapshot never changes, and placing it only reads it: one snapshot
/// serves any number of runtimes, on any threads, at the same time. It
/// lives as long as something refers to it, and holds a copy of the heap
/// content of its source for that long.
public final class RuntimeSnapshot: @unchecked Sendable {
	/// How the source of the snapshot started out. The snapshot is placed
	/// only in a runtime with an equal baseline.
	public let baseline: RuntimeBaseline
	let heap: HeapImage
	let types: TypeTableImage
	let symbolNames: [String]
	let symbolNumbers: [String: UInt32]
	let tables: RuntimeTables

	init(
		baseline: RuntimeBaseline,
		heap: HeapImage,
		types: TypeTableImage,
		symbolNames: [String],
		symbolNumbers: [String: UInt32],
		tables: RuntimeTables
	) {
		self.baseline = baseline
		self.heap = heap
		self.types = types
		self.symbolNames = symbolNames
		self.symbolNumbers = symbolNumbers
		self.tables = tables
	}

	/// The memory the copy of the heap content takes, in bytes; for
	/// measurements.
	public var heapByteCount: Int { heap.byteCount }

	/// Number of types in the snapshot.
	public var typeCount: Int { types.records.count - 1 }

	/// Number of interned names in the snapshot.
	public var symbolCount: Int { symbolNames.count - 1 }
}

// The tables of a runtime that are part of a snapshot: plain values, each
// under the name of its field.
struct RuntimeTables {
	var core: CoreObjects
	var operatorValues: [UInt32: RootIndex]
	var controlSupport: ControlSupport
	var routines: [Symbol: NativeID]
	var identities: [NativeID: OperatorIdentity]
	var globals: [Symbol: RootIndex]
	var stashes: [Symbol: RootIndex]
	var routineSignatures: [NativeID: RoutineSignature]
	var builtinRoles: [UInt32: BuiltinRole]
	var builtinRoleDoers: [(type: TypeID, role: BuiltinRole)]
	var objectHashKeyTypes: [UInt32: TypeID]
	var coercionRecords: [UInt32: CoercionRecord]
	var coercionIndex: [CoercionRecord: TypeID]
	var iteratorType: TypeID
	var iterationEndType: TypeID
	var predictiveIteratorType: TypeID
	var containerElementTypes: [UInt32: TypeID]
	var containerParameterizations: [UInt64: TypeID]
	var containerElementDefinedness: [UInt32: ParameterInfo.Definedness]
	var typeNames: [Symbol: TypeID]
	var endPhasers: [RootIndex]
	var moduleExports: [String: [(name: String, root: RootIndex)]]
	var classSupport: ClassSupport
	var regexGrammarType: TypeID
	var regexLastSite: UInt32
	var moduleRegistry: ModuleRegistry
	var backtraceSupport: BacktraceSupport
	var compileTimeExceptionRoot: RootIndex?
	var junctionSupport: JunctionSupport
	var warningMark: RootIndex
	var warningCaller: RootIndex
	var deferralDriver: RootIndex?
}

/// Where the cells of two heaps first differ; see
/// ``Runtime/firstHeapDifference(from:)``.
public struct HeapDifference: Sendable, Equatable {
	/// The granule the differing cell starts at.
	public let granule: Int
	/// The name of the type of the object there in the runtime that was
	/// asked; empty when no object starts there.
	public let typeName: String
	/// The same for the other runtime.
	public let otherTypeName: String
	/// For a string its text and for code its name, in the runtime that
	/// was asked; `nil` for anything else.
	public let text: String?
	/// The same for the other runtime.
	public let otherText: String?
}

extension Runtime {
	// MARK: Baseline

	/// Describes the state the runtime is in, as the state it started out
	/// with. Whoever sets a runtime up calls this once, when everything
	/// that registers native functions has run and nothing of a program
	/// has.
	///
	/// The state is only read.
	public func captureBaseline() -> RuntimeBaseline {
		RuntimeBaseline(
			digest: stateDigest(),
			nativeCount: natives.count,
			symbolCount: symbols.count,
			typeCount: types.count,
			payloadKindCount: heap.payloadKindCount,
			rootSourceCount: heap.registeredRootSourceCount,
			allocatedObjects: heap.statistics.allocatedObjects
		)
	}

	// MARK: Rest

	// Why the runtime is not between two calls; nil when it is. What is
	// checked is what would be lost or left dangling: frames, roots of
	// native code, a failure on its way. Flags that are only read while
	// a failure is pending may hold what the last one left.
	func restingRefusal() -> SnapshotRefusal? {
		if pendingFault != nil {
			return .pendingFault
		}
		if heap.scopedRootCount != 0 {
			return .scopedRootsInUse(count: heap.scopedRootCount)
		}
		if task.pointee.frameCount != 0 || task.pointee.activationCount != 0 || task.pointee.unwindingCount != 0
			|| task.pointee.resumePC != nil
		{
			return .framesInUse(count: task.pointee.frameCount)
		}
		if !writingObjects.isEmpty {
			return .notAtRest(field: "writingObjects")
		}
		if runningInitPhasers {
			return .notAtRest(field: "runningInitPhasers")
		}
		if nativeNamed.owner != nil {
			return .notAtRest(field: "nativeNamed")
		}
		if !warningSupport.running.isEmpty {
			return .notAtRest(field: "warningSupport")
		}
		if deferralSupport.wrappedCount != 0 {
			// A wrapped routine is not what a runtime starts with: the
			// wrappers of a built-in one stand in the table of native
			// functions, which no snapshot carries.
			return .notAtRest(field: "deferralSupport")
		}
		if intWorkspace.current != 0 || intWorkspace.used != 0 {
			return .notAtRest(field: "intWorkspace")
		}
		if environmentIsLoaded || argumentsAreLoaded {
			return .processStateRead
		}
		// A module in the middle of its unit belongs to a compilation in
		// progress; one that is part of the program that runs has its
		// `END` blocks in the queue of that program.
		for record in moduleRegistry.records.values where record.state == .loading || record.isArmed {
			return .notAtRest(field: "moduleRegistry")
		}
		return nil
	}

	// MARK: Taking a snapshot

	/// Takes a snapshot of the state of the runtime.
	///
	/// The runtime has to be between two calls: no frame, no scoped root,
	/// no pending failure. The heap is collected first, so that the
	/// snapshot holds what is alive; apart from that the runtime stays as
	/// it is and can be used further.
	///
	/// - Parameter baseline: What ``captureBaseline()`` returned for this
	///   runtime before anything was run in it.
	/// - Returns: The snapshot.
	/// - Throws: ``SnapshotRefusal`` when the state cannot be given to
	///   another runtime; nothing is changed then, except that the heap
	///   may have been collected.
	public mutating func captureSnapshot(baseline: RuntimeBaseline) throws(SnapshotRefusal) -> RuntimeSnapshot {
		if let refusal = restingRefusal() {
			throw refusal
		}
		guard natives.count == baseline.nativeCount else {
			throw SnapshotRefusal.nativesChanged(baseline: baseline.nativeCount, now: natives.count)
		}
		guard heap.payloadKindCount == baseline.payloadKindCount else {
			throw SnapshotRefusal.payloadKindsChanged
		}
		guard heap.registeredRootSourceCount == baseline.rootSourceCount else {
			throw SnapshotRefusal.rootSourcesChanged
		}
		heap.collect()
		// The collection has told which producers lost their sequence;
		// one that is left with a task is in the middle of its code.
		reclaimProducers()
		guard producers.producers.isEmpty else {
			throw SnapshotRefusal.liveProducers(count: producers.producers.count)
		}
		// An object that waits for its destroyers belongs to the run
		// that left it: another runtime would call them once more.
		guard pendingDestroyCount == 0 else {
			throw SnapshotRefusal.notAtRest(field: "finalizationQueue")
		}
		let image = try heap.makeImage()
		return RuntimeSnapshot(
			baseline: baseline,
			heap: image,
			types: types.makeImage(),
			symbolNames: symbols.names,
			symbolNumbers: symbols.ids,
			tables: RuntimeTables(
				core: core,
				operatorValues: operatorValues,
				controlSupport: controlSupport,
				routines: routines,
				identities: identities,
				globals: globals,
				stashes: stashes,
				routineSignatures: routineSignatures,
				builtinRoles: builtinRoles,
				builtinRoleDoers: builtinRoleDoers,
				objectHashKeyTypes: objectHashKeyTypes,
				coercionRecords: coercionRecords,
				coercionIndex: coercionIndex,
				iteratorType: iteratorType,
				iterationEndType: iterationEndType,
				predictiveIteratorType: predictiveIteratorType,
				containerElementTypes: containerElementTypes,
				containerParameterizations: containerParameterizations,
				containerElementDefinedness: containerElementDefinedness,
				typeNames: typeNames,
				endPhasers: endPhasers,
				moduleExports: moduleExports,
				classSupport: classSupport,
				regexGrammarType: regexSupport.grammarType,
				regexLastSite: regexSupport.lastSite,
				moduleRegistry: moduleRegistry,
				backtraceSupport: backtraceSupport,
				compileTimeExceptionRoot: compileTimeExceptionRoot,
				junctionSupport: junctionSupport,
				warningMark: warningSupport.mark,
				warningCaller: warningSupport.caller,
				deferralDriver: deferralSupport.calleeDriver
			)
		)
	}

	// MARK: Placing a snapshot

	/// Brings the runtime to the state of a snapshot.
	///
	/// The runtime has to be as it was when its baseline was taken:
	/// nothing run, nothing registered since. Its heap content, its
	/// types, its names and its tables are replaced by those of the
	/// snapshot; its native functions, its task and everything its host
	/// has set stay as they are.
	///
	/// No collection runs here. Under the stress configuration of the
	/// heap, whoever places a snapshot collects once afterwards
	/// (``Heap/collect()``): a reference the new state leaves dangling
	/// is then found at once.
	///
	/// - Parameters:
	///   - snapshot: The snapshot.
	///   - baseline: What ``captureBaseline()`` returned for this runtime.
	/// - Throws: ``SnapshotRefusal`` when the snapshot does not fit the
	///   runtime. The runtime is unchanged then.
	public mutating func adopt(_ snapshot: RuntimeSnapshot, baseline: RuntimeBaseline) throws(SnapshotRefusal) {
		guard baseline == snapshot.baseline else {
			throw SnapshotRefusal.baselineMismatch(sections: baseline.digest.differingSections(from: snapshot.baseline.digest))
		}
		guard natives.count == baseline.nativeCount, symbols.count == baseline.symbolCount, types.count == baseline.typeCount,
			heap.payloadKindCount == baseline.payloadKindCount, heap.registeredRootSourceCount == baseline.rootSourceCount,
			heap.statistics.allocatedObjects == baseline.allocatedObjects
		else {
			throw SnapshotRefusal.baselineStale
		}
		if let refusal = restingRefusal() {
			throw refusal
		}
		reclaimProducers()
		guard producers.producers.isEmpty else {
			throw SnapshotRefusal.liveProducers(count: producers.producers.count)
		}
		if let refusal = heap.refusal(toPlace: snapshot.heap) {
			throw refusal
		}

		// Nothing fails from here on.
		heap.place(snapshot.heap)
		types.place(snapshot.types)
		symbols.names = snapshot.symbolNames
		symbols.ids = snapshot.symbolNumbers
		place(snapshot.tables)
		// The registers below the top of a task without frames belong to
		// nobody, but the collector reads them: what they hold are
		// references into the content that is gone.
		task.pointee.registers.update(repeating: .absent, count: task.pointee.top)
		task.pointee.yielded = .absent
	}

	mutating func place(_ tables: RuntimeTables) {
		core = tables.core
		operatorValues = tables.operatorValues
		controlSupport = tables.controlSupport
		routines = tables.routines
		identities = tables.identities
		globals = tables.globals
		stashes = tables.stashes
		routineSignatures = tables.routineSignatures
		builtinRoles = tables.builtinRoles
		builtinRoleDoers = tables.builtinRoleDoers
		objectHashKeyTypes = tables.objectHashKeyTypes
		coercionRecords = tables.coercionRecords
		coercionIndex = tables.coercionIndex
		iteratorType = tables.iteratorType
		iterationEndType = tables.iterationEndType
		predictiveIteratorType = tables.predictiveIteratorType
		containerElementTypes = tables.containerElementTypes
		containerParameterizations = tables.containerParameterizations
		containerElementDefinedness = tables.containerElementDefinedness
		typeNames = tables.typeNames
		endPhasers = tables.endPhasers
		moduleExports = tables.moduleExports
		classSupport = tables.classSupport
		// The automata of regexes are made from the method tables when
		// they are asked for; those of the old state go.
		regexSupport = RegexSupport()
		regexSupport.grammarType = tables.regexGrammarType
		regexSupport.lastSite = tables.regexLastSite
		moduleRegistry = tables.moduleRegistry
		backtraceSupport = tables.backtraceSupport
		compileTimeExceptionRoot = tables.compileTimeExceptionRoot
		junctionSupport = tables.junctionSupport
		warningSupport = WarningSupport()
		warningSupport.mark = tables.warningMark
		warningSupport.caller = tables.warningCaller
		deferralSupport.calleeDriver = tables.deferralDriver
	}

	// MARK: Diagnostics

	/// Finds the first cell in which the heap of this runtime and the
	/// heap of another differ, by the content the digest reads. For
	/// finding out why two runtimes that should be in the same state are
	/// not.
	///
	/// - Parameter other: The runtime to compare with.
	/// - Returns: The place and what lies there in either heap; `nil`
	///   when every cell agrees.
	public func firstHeapDifference(from other: borrowing Runtime) -> HeapDifference? {
		guard let granule = heap.firstDifferingCell(from: other.heap) else {
			return nil
		}
		let mine = describeCell(at: granule)
		let theirs = other.describeCell(at: granule)
		return HeapDifference(granule: granule, typeName: mine.typeName, otherTypeName: theirs.typeName, text: mine.text, otherText: theirs.text)
	}

	func describeCell(at granule: Int) -> (typeName: String, text: String?) {
		let ref = ObjRef(index: UInt32(granule))
		guard heap.isLiveObject(ref) else {
			return ("", nil)
		}
		let header = heap.header(of: ref)
		let typeName = types.isValid(header.typeID) ? types.name(of: header.typeID) : ""
		var text: String? = nil
		if header.isFinalizable {
			if header.payloadKind.raw == PayloadKind.str.raw {
				text = heap.payload(of: ref, as: StrPayload.self).pointee.string
			} else if header.payloadKind.raw == PayloadKind.code.raw {
				text = heap.codePayload(ref).pointee.owner.name
			}
		}
		return (typeName, text)
	}

	// MARK: The fields of a runtime

	/// What a snapshot does with a stored field of a runtime.
	public enum SnapshotTreatment: String, Sendable {
		/// The heap: its content is part of the snapshot, its memory is
		/// the runtime's own.
		case heap
		/// Part of the snapshot: placing one replaces the field.
		case snapshot
		/// Set when the runtime is set up and the same for every runtime
		/// with the same baseline; a snapshot leaves it alone.
		case baseline
		/// Belongs to a call in progress, or counts what has run; a
		/// snapshot is taken and placed between calls and leaves it
		/// alone.
		case transient
		/// Set by the host of the runtime; a snapshot leaves it alone.
		case host
	}

	/// Every stored field of a runtime by name, in the order of the
	/// declaration, with what a snapshot does with it. A field that is
	/// added to the runtime is added here, with the code that carries
	/// out what the list says (``captureSnapshot(baseline:)``,
	/// ``adopt(_:baseline:)``, ``stateDigest()``).
	public static let snapshotTreatments: [(field: String, treatment: SnapshotTreatment)] = [
		("heap", .heap),
		("symbols", .snapshot),
		("types", .snapshot),
		("natives", .baseline),
		("core", .snapshot),
		("pendingFault", .transient),
		("pendingThrowDepth", .transient),
		("returnEndedLoop", .transient),
		("pendingCategory", .transient),
		("pendingResumable", .transient),
		("pendingSearchedFloor", .transient),
		("abandonedPC", .transient),
		("searchIsOver", .transient),
		("resumeRecord", .transient),
		("taking", .transient),
		("sourceIsBusy", .transient),
		("failureIsPending", .transient),
		("environmentProvider", .host),
		("environmentIsLoaded", .transient),
		("operatorValues", .snapshot),
		("producers", .baseline),
		("controlSupport", .snapshot),
		("intrinsics", .baseline),
		("names", .baseline),
		("vmStatistics", .transient),
		("outputHandler", .host),
		("intWorkspace", .baseline),
		("maximumIntLimbs", .host),
		("task", .baseline),
		("safepointInterval", .baseline),
		("routines", .snapshot),
		("identities", .snapshot),
		("noZeroArgumentMeaning", .baseline),
		("globals", .snapshot),
		("stashes", .snapshot),
		("routineSignatures", .snapshot),
		("builtinRoles", .snapshot),
		("builtinRoleDoers", .snapshot),
		("objectHashKeyTypes", .snapshot),
		("coercionRecords", .snapshot),
		("coercionIndex", .snapshot),
		("iteratorType", .snapshot),
		("iterationEndType", .snapshot),
		("predictiveIteratorType", .snapshot),
		("containerElementTypes", .snapshot),
		("containerParameterizations", .snapshot),
		("containerElementDefinedness", .snapshot),
		("writingObjects", .transient),
		("typeNames", .snapshot),
		("endPhasers", .snapshot),
		("runningInitPhasers", .transient),
		("exitStatus", .host),
		("moduleExports", .snapshot),
		("classIntrinsics", .baseline),
		("classSupport", .snapshot),
		("roleIntrinsics", .baseline),
		("nativeNamed", .transient),
		("regexSupport", .snapshot),
		("host", .host),
		("inputProvider", .host),
		("argumentsAreLoaded", .transient),
		("moduleRegistry", .snapshot),
		("moduleIntrinsics", .baseline),
		("bindingIntrinsics", .baseline),
		("throwerResumes", .transient),
		("endPhasersFailed", .transient),
		("backtraceSupport", .snapshot),
		("pendingRethrown", .transient),
		("compileTimeExceptionRoot", .snapshot),
		("junctionIsPending", .transient),
		("junctionSupport", .snapshot),
		("warningSupport", .snapshot),
		("infixAssociativity", .host),
		("random", .transient),
		("deferralSupport", .snapshot),
		("routineCandidates", .baseline),
		("nativeStack", .transient),
	]
}
