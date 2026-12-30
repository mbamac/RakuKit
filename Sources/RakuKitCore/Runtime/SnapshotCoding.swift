// A snapshot as a run of bytes, and back: what lets a process start from
// the state another process of the same program has reached.
//
// The bytes are for the very build that wrote them and for nothing else.
// Plain values are written as they lie in memory, numbers of types, names
// and native functions as they are: whoever stores the bytes keeps them
// under a key that names the build and how the runtime started out, and
// never hands them to a runtime with another key. So there is no version
// of the layout to keep readable, and nothing is bound by name.
//
// Three things in a snapshot are not plain values and are written by
// their meaning: the texts of strings, the code behind code objects, and
// the producers of sequences that have not started. Reading makes each of
// them anew, and then sets right the one address a cell holds that leads
// to them: the instructions in the entry of code every closure carries.
// The address of the constant pool is set right whenever an image is
// placed in a heap, as it is for an image that never left the process.
//
// The bytes are trusted as far as their writer is: a reader checks that
// nothing reaches beyond their end or beyond the spaces of the image, and
// gives up when something does, but it does not examine the cells.
// Whoever stores the bytes keeps them where nobody else can write and
// checks their sum.

// Thrown when bytes are not a snapshot this build can have written.
struct SnapshotCodingFailure: Error {}

// Collects the bytes of a snapshot.
struct SnapshotWriter {
	var bytes: [UInt8] = []
	// Set when something in the snapshot has no written form; the bytes
	// are of no use then.
	var failed = false

	mutating func plain<T: BitwiseCopyable>(_ value: T) {
		withUnsafeBytes(of: value) { bytes.append(contentsOf: $0) }
	}

	mutating func int(_ value: Int) {
		plain(Int64(value))
	}

	mutating func flag(_ value: Bool) {
		bytes.append(value ? 1 : 0)
	}

	mutating func raw(_ memory: UnsafeRawPointer, byteCount: Int) {
		bytes.append(contentsOf: UnsafeRawBufferPointer(start: memory, count: byteCount))
	}

	mutating func text(_ value: String) {
		var copy = value
		copy.withUTF8 { utf8 in
			int(utf8.count)
			bytes.append(contentsOf: utf8)
		}
	}

	mutating func optionalText(_ value: String?) {
		flag(value != nil)
		if let value {
			text(value)
		}
	}

	mutating func texts(_ values: [String]) {
		int(values.count)
		for value in values {
			text(value)
		}
	}

	mutating func list<T: BitwiseCopyable>(_ values: [T]) {
		int(values.count)
		for value in values {
			plain(value)
		}
	}

	mutating func table<Key: BitwiseCopyable & Hashable, Element: BitwiseCopyable>(_ values: [Key: Element]) {
		int(values.count)
		for (key, value) in values {
			plain(key)
			plain(value)
		}
	}

	mutating func root(_ value: RootIndex?) {
		flag(value != nil)
		if let value {
			plain(value)
		}
	}

	// Ends a part of the snapshot. A reader that is out of step with the
	// writer finds out here and not in the middle of the next part.
	mutating func mark(_ part: UInt32) {
		plain(SnapshotWriter.markBase &+ part)
	}

	static let markBase: UInt32 = 0x534E_4100
}

// Reads the bytes of a snapshot. Every read checks that it stays inside.
struct SnapshotReader {
	let base: UnsafeRawPointer
	let count: Int
	var offset = 0

	init(_ bytes: UnsafeRawBufferPointer) {
		// An empty buffer may have no address; nothing is read of it.
		base = bytes.baseAddress ?? UnsafeRawPointer(bitPattern: 16)!
		count = bytes.baseAddress == nil ? 0 : bytes.count
	}

	var isAtEnd: Bool { offset == count }

	mutating func plain<T: BitwiseCopyable>(_ type: T.Type) throws(SnapshotCodingFailure) -> T {
		let size = MemoryLayout<T>.size
		guard count - offset >= size else {
			throw SnapshotCodingFailure()
		}
		let value = base.loadUnaligned(fromByteOffset: offset, as: type)
		offset += size
		return value
	}

	mutating func int() throws(SnapshotCodingFailure) -> Int {
		Int(try plain(Int64.self))
	}

	// A count of things that take at least a byte each.
	mutating func length() throws(SnapshotCodingFailure) -> Int {
		let value = try int()
		guard value >= 0, value <= count - offset else {
			throw SnapshotCodingFailure()
		}
		return value
	}

	mutating func flag() throws(SnapshotCodingFailure) -> Bool {
		try plain(UInt8.self) != 0
	}

	// The next bytes, where they lie.
	mutating func slice(_ byteCount: Int) throws(SnapshotCodingFailure) -> UnsafeRawPointer {
		guard byteCount >= 0, byteCount <= count - offset else {
			throw SnapshotCodingFailure()
		}
		let start = base + offset
		offset += byteCount
		return start
	}

	mutating func text() throws(SnapshotCodingFailure) -> String {
		let byteCount = try length()
		let start = try slice(byteCount)
		return String(decoding: UnsafeRawBufferPointer(start: start, count: byteCount), as: UTF8.self)
	}

	mutating func optionalText() throws(SnapshotCodingFailure) -> String? {
		if try flag() {
			return try text()
		}
		return nil
	}

	mutating func texts() throws(SnapshotCodingFailure) -> [String] {
		let total = try length()
		var values: [String] = []
		values.reserveCapacity(total)
		var index = 0
		while index < total {
			values.append(try text())
			index += 1
		}
		return values
	}

	mutating func list<T: BitwiseCopyable>(_ type: T.Type) throws(SnapshotCodingFailure) -> [T] {
		let total = try length()
		var values: [T] = []
		values.reserveCapacity(total)
		var index = 0
		while index < total {
			values.append(try plain(type))
			index += 1
		}
		return values
	}

	mutating func table<Key: BitwiseCopyable & Hashable, Element: BitwiseCopyable>(
		_ key: Key.Type, _ element: Element.Type
	) throws(SnapshotCodingFailure) -> [Key: Element] {
		let total = try length()
		var values: [Key: Element] = [:]
		values.reserveCapacity(total)
		var index = 0
		while index < total {
			let name = try plain(key)
			values[name] = try plain(element)
			index += 1
		}
		return values
	}

	mutating func root() throws(SnapshotCodingFailure) -> RootIndex? {
		if try flag() {
			return try plain(RootIndex.self)
		}
		return nil
	}

	mutating func mark(_ part: UInt32) throws(SnapshotCodingFailure) {
		guard try plain(UInt32.self) == SnapshotWriter.markBase &+ part else {
			throw SnapshotCodingFailure()
		}
	}

	// A buffer of its own with a copy of what `slice` gave. At least one
	// element, so that the buffer is always valid to deallocate.
	static func buffer<T: BitwiseCopyable>(of type: T.Type, from source: UnsafeRawPointer, count: Int) -> UnsafeMutablePointer<T> {
		let buffer = UnsafeMutablePointer<T>.allocate(capacity: max(count, 1))
		UnsafeMutableRawPointer(buffer).copyMemory(from: source, byteCount: count * MemoryLayout<T>.stride)
		return buffer
	}
}

// The parts of a snapshot, in the order they are written.
enum SnapshotPart {
	static let names: UInt32 = 1
	static let types: UInt32 = 2
	static let tables: UInt32 = 3
	static let heap: UInt32 = 4
	static let payloads: UInt32 = 5
	static let end: UInt32 = 6
}

// MARK: - The snapshot as a whole

extension Runtime {
	/// Writes a snapshot as bytes, for a later process of the same build
	/// to read with ``decodeSnapshot(_:baseline:)``.
	///
	/// The bytes mean something only to a runtime of the very same build
	/// whose baseline equals the baseline of the snapshot: whoever stores
	/// them keeps them under a key that tells both, checks their sum when
	/// reading them back, and keeps them where nobody else can write.
	///
	/// - Parameter snapshot: A snapshot of a runtime set up like this one.
	/// - Returns: The bytes; `nil` when the snapshot holds something that
	///   has no written form (a Swift payload of a kind other than the
	///   three the runtime registers itself).
	public func encodeSnapshot(_ snapshot: RuntimeSnapshot) -> [UInt8]? {
		var writer = SnapshotWriter()
		writer.bytes.reserveCapacity(snapshot.heap.byteCount + (1 << 20))
		writer.texts(snapshot.symbolNames)
		writer.mark(SnapshotPart.names)
		snapshot.types.encode(into: &writer)
		writer.mark(SnapshotPart.types)
		snapshot.tables.encode(into: &writer)
		writer.mark(SnapshotPart.tables)
		snapshot.heap.encode(into: &writer, producerKind: producers.kind.raw)
		writer.mark(SnapshotPart.end)
		return writer.failed ? nil : writer.bytes
	}

	/// Makes a snapshot of bytes ``encodeSnapshot(_:)`` wrote in a process
	/// of the same build, for a runtime that started out the same.
	///
	/// The runtime is only read: it tells the shape of its heap. The
	/// snapshot is placed with ``adopt(_:baseline:)`` like any other, in
	/// this runtime and in every later one of the process.
	///
	/// - Parameters:
	///   - bytes: The bytes, whole and unchanged; whoever stored them has
	///     checked that.
	///   - baseline: What ``captureBaseline()`` returned for this runtime.
	///     The caller has made sure that it equals the baseline of the
	///     runtime the bytes were written for.
	/// - Returns: The snapshot; `nil` when the bytes are not a snapshot
	///   for a heap of this shape.
	public func decodeSnapshot(_ bytes: UnsafeRawBufferPointer, baseline: RuntimeBaseline) -> RuntimeSnapshot? {
		var reader = SnapshotReader(bytes)
		do throws(SnapshotCodingFailure) {
			let names = try reader.texts()
			try reader.mark(SnapshotPart.names)
			guard !names.isEmpty else {
				return nil
			}
			let types = try TypeTableImage.decode(&reader)
			try reader.mark(SnapshotPart.types)
			let tables = try RuntimeTables.decode(&reader)
			try reader.mark(SnapshotPart.tables)
			let image = try heap.decodeImage(&reader, producerKind: producers.kind.raw)
			try reader.mark(SnapshotPart.end)
			guard reader.isAtEnd else {
				return nil
			}
			// The numbers of the names are their places; place 0 is no
			// name.
			var numbers: [String: UInt32] = [:]
			numbers.reserveCapacity(names.count)
			var index = 1
			while index < names.count {
				numbers[names[index]] = UInt32(index)
				index += 1
			}
			return RuntimeSnapshot(
				baseline: baseline, heap: image, types: types, symbolNames: names, symbolNumbers: numbers, tables: tables)
		} catch {
			return nil
		}
	}
}

// MARK: - Types

extension SnapshotWriter {
	mutating func methods(_ entries: [Symbol: MethodEntry], order: [Symbol]) {
		table(entries)
		list(order)
	}

	mutating func attribute(_ attribute: AttributeRecord) {
		text(attribute.declaration.name)
		plain(attribute.declaration.sigil.rawValue)
		flag(attribute.declaration.isPublic)
		flag(attribute.declaration.isRW)
		plain(attribute.declaration.native.rawValue)
		plain(attribute.declaration.type)
		plain(attribute.symbol)
		plain(attribute.descriptor)
		plain(attribute.freshDescriptor)
		plain(attribute.defaultThunk)
		plain(attribute.sourceRole)
		plain(attribute.containerType)
		flag(attribute.declaration.isReadonly)
		plain(attribute.lateOrder)
		flag(attribute.isRequired)
		text(attribute.requiredReason)
		plain(attribute.declaration.definedness.rawValue)
		flag(attribute.delegatesAll)
		plain(attribute.declaration.build.rawValue)
		plain(attribute.object)
	}

	mutating func classRecord(_ info: ClassRecord) {
		int(info.attributes.count)
		for attribute in info.attributes {
			self.attribute(attribute)
		}
		methods(info.submethods, order: info.submethodOrder)
		flag(info.isComposed)
		int(info.firstSlot)
		flag(info.isInstantiable)
		plain(info.form.rawValue)
		plain(info.formBase)
		list(info.roles)
		list(info.composedRoles)
		plain(info.memberRole)
		int(info.roleMethods.count)
		for method in info.roleMethods {
			plain(method.role)
			plain(method.name)
			plain(method.code)
		}
		int(info.roleAskers.count)
		for link in info.roleAskers {
			plain(link.role)
			plain(link.asker)
		}
		int(info.tiedConstructors.count)
		for tied in info.tiedConstructors {
			plain(tied.name)
			plain(tied.first)
			plain(tied.code)
		}
		plain(info.punOf)
		plain(info.mixinBase)
		plain(info.metaOwner)
		plain(info.layoutEpoch)
		list(info.layoutTypes)
		int(info.layoutBases.count)
		for base in info.layoutBases {
			int(base)
		}
		int(info.slotCount)
		list(info.layoutLate)
		flag(info.isLaidOut)
		plain(info.declarationState.rawValue)
		flag(info.isRW)
		flag(info.isHidden)
		list(info.hides)
		plain(info.planMethodEpoch)
		plain(info.planClassEpoch)
		int(info.plan.count)
		for step in info.plan {
			plain(step.kind.rawValue)
			plain(step.type)
			int(step.attribute)
			plain(step.callee)
		}
		int(info.lateMembers.count)
		for member in info.lateMembers {
			plain(member.kind.rawValue)
			plain(member.name)
			plain(member.number)
			plain(member.code)
		}
		int(info.privateMethods.count)
		for method in info.privateMethods {
			plain(method.name)
			plain(method.code)
			plain(method.role)
			flag(method.isLate)
		}
		list(info.trusted)
		flag(info.trustsGlobal)
		flag(info.ignoresFallback)
		plain(info.primitive)
	}

	mutating func typesByText(_ table: [String: TypeID]) {
		int(table.count)
		for (key, type) in table {
			text(key)
			plain(type)
		}
	}

	mutating func roleRecord(_ info: RoleRecord) {
		plain(info.group)
		list(info.arguments)
		plain(info.dispatcher)
		typesByText(info.parameterizations)
		plain(info.pun)
		typesByText(info.mixins)
		plain(info.bodyGeneration)
		list(info.parents)
		list(info.parentVariants)
		plain(info.facts != nil)
		if let facts = info.facts {
			texts(facts.given)
			list(facts.givenOrigins)
			texts(facts.required)
			texts(facts.attributes)
			texts(facts.multis)
			texts(facts.stubbedMultis)
			texts(facts.typeParameters)
		}
		list(info.variants)
		plain(info.variantPlace)
		int(info.lateMethods.count)
		for method in info.lateMethods {
			plain(method.name)
			plain(method.code)
			plain(method.place)
			flag(method.isMulti)
		}
		list(info.namedArguments)
		list(info.argumentNames)
	}

	mutating func typeVersions(_ table: [UInt32: TypeVersion]) {
		int(table.count)
		for (type, version) in table {
			plain(type)
			plain(version.version)
			text(version.authority)
			text(version.api)
		}
	}
}

extension SnapshotReader {
	mutating func attribute() throws(SnapshotCodingFailure) -> AttributeRecord {
		let name = try text()
		let sigil = ParameterInfo.Sigil(rawValue: try plain(UInt8.self))
		let isPublic = try flag()
		let isRW = try flag()
		let native = ParameterInfo.Native(rawValue: try plain(UInt8.self))
		let type = try plain(TypeID.self)
		guard let sigil, let native else {
			throw SnapshotCodingFailure()
		}
		let declaration = AttributeDeclaration(name: name, sigil: sigil, isPublic: isPublic, isRW: isRW, native: native, type: type)
		let symbol = try plain(Symbol.self)
		let descriptor = try plain(ObjRef.self)
		let freshDescriptor = try plain(ObjRef.self)
		let defaultThunk = try plain(ObjRef.self)
		let sourceRole = try plain(TypeID.self)
		let containerType = try plain(ObjRef.self)
		var declared = declaration
		declared.isReadonly = try flag()
		var record = AttributeRecord(
			declaration: declared,
			symbol: symbol,
			descriptor: descriptor,
			freshDescriptor: freshDescriptor,
			defaultThunk: defaultThunk,
			sourceRole: sourceRole,
			containerType: containerType
		)
		record.lateOrder = try plain(UInt32.self)
		record.isRequired = try flag()
		record.requiredReason = try text()
		guard let definedness = ParameterInfo.Definedness(rawValue: try plain(UInt8.self)) else {
			throw SnapshotCodingFailure()
		}
		record.declaration.definedness = definedness
		record.delegatesAll = try flag()
		guard let build = AttributeBuild(rawValue: try plain(UInt8.self)) else {
			throw SnapshotCodingFailure()
		}
		record.declaration.build = build
		record.object = try plain(ObjRef.self)
		return record
	}

	mutating func classRecord() throws(SnapshotCodingFailure) -> ClassRecord {
		var attributes: [AttributeRecord] = []
		var total = try length()
		var index = 0
		while index < total {
			attributes.append(try attribute())
			index += 1
		}
		let submethods = try table(Symbol.self, MethodEntry.self)
		let submethodOrder = try list(Symbol.self)
		let isComposed = try flag()
		let firstSlot = try int()
		let isInstantiable = try flag()
		var info = ClassRecord(firstSlot: firstSlot, isInstantiable: isInstantiable)
		guard let form = InstanceForm(rawValue: try plain(UInt8.self)) else {
			throw SnapshotCodingFailure()
		}
		info.form = form
		info.formBase = try plain(TypeID.self)
		info.attributes = attributes
		info.submethods = submethods
		info.submethodOrder = submethodOrder
		info.isComposed = isComposed
		info.roles = try list(TypeID.self)
		info.composedRoles = try list(TypeID.self)
		info.memberRole = try plain(TypeID.self)
		total = try length()
		index = 0
		while index < total {
			let role = try plain(TypeID.self)
			let name = try plain(Symbol.self)
			let code = try plain(ObjRef.self)
			info.roleMethods.append((role: role, name: name, code: code))
			index += 1
		}
		total = try length()
		index = 0
		while index < total {
			let role = try plain(TypeID.self)
			let asker = try plain(TypeID.self)
			info.roleAskers.append((role: role, asker: asker))
			index += 1
		}
		total = try length()
		index = 0
		while index < total {
			let name = try plain(Symbol.self)
			let first = try plain(ObjRef.self)
			let code = try plain(ObjRef.self)
			info.tiedConstructors.append((name: name, first: first, code: code))
			index += 1
		}
		info.punOf = try plain(TypeID.self)
		info.mixinBase = try plain(TypeID.self)
		info.metaOwner = try plain(TypeID.self)
		info.layoutEpoch = try plain(UInt64.self)
		info.layoutTypes = try list(UInt32.self)
		total = try length()
		index = 0
		while index < total {
			info.layoutBases.append(try int())
			index += 1
		}
		info.slotCount = try int()
		info.layoutLate = try list(UInt32.self)
		info.isLaidOut = try flag()
		guard let state = ClassDeclarationState(rawValue: try plain(UInt8.self)) else {
			throw SnapshotCodingFailure()
		}
		info.declarationState = state
		info.isRW = try flag()
		info.isHidden = try flag()
		info.hides = try list(TypeID.self)
		info.planMethodEpoch = try plain(UInt64.self)
		info.planClassEpoch = try plain(UInt64.self)
		total = try length()
		index = 0
		while index < total {
			let kind = ConstructionStep.Kind(rawValue: try plain(UInt8.self))
			let type = try plain(TypeID.self)
			let attribute = try int()
			let callee = try plain(ObjRef.self)
			guard let kind else {
				throw SnapshotCodingFailure()
			}
			info.plan.append(ConstructionStep(kind: kind, type: type, attribute: attribute, callee: callee))
			index += 1
		}
		total = try length()
		index = 0
		while index < total {
			let kind = LateMember.Kind(rawValue: try plain(UInt8.self))
			let name = try plain(Symbol.self)
			let number = try plain(UInt32.self)
			let code = try plain(ObjRef.self)
			guard let kind else {
				throw SnapshotCodingFailure()
			}
			info.lateMembers.append(LateMember(kind: kind, name: name, number: number, code: code))
			index += 1
		}
		total = try length()
		index = 0
		while index < total {
			let name = try plain(Symbol.self)
			let code = try plain(ObjRef.self)
			let role = try plain(TypeID.self)
			let isLate = try flag()
			info.privateMethods.append(PrivateMethod(name: name, code: code, role: role, isLate: isLate))
			index += 1
		}
		info.trusted = try list(TypeID.self)
		info.trustsGlobal = try flag()
		info.ignoresFallback = try flag()
		info.primitive = try plain(UInt16.self)
		return info
	}

	mutating func typesByText() throws(SnapshotCodingFailure) -> [String: TypeID] {
		let total = try length()
		var values: [String: TypeID] = [:]
		values.reserveCapacity(total)
		var index = 0
		while index < total {
			let key = try text()
			values[key] = try plain(TypeID.self)
			index += 1
		}
		return values
	}

	mutating func roleRecord() throws(SnapshotCodingFailure) -> RoleRecord {
		var info = RoleRecord(group: try plain(TypeID.self))
		info.arguments = try list(Value.self)
		info.dispatcher = try plain(ObjRef.self)
		info.parameterizations = try typesByText()
		info.pun = try plain(TypeID.self)
		info.mixins = try typesByText()
		info.bodyGeneration = try plain(UInt32.self)
		info.parents = try list(TypeID.self)
		info.parentVariants = try list(RoleParentVariant.self)
		if try plain(Bool.self) {
			var facts = RoleFacts()
			facts.given = try texts()
			facts.givenOrigins = try list(TypeID.self)
			facts.required = try texts()
			facts.attributes = try texts()
			facts.multis = try texts()
			facts.stubbedMultis = try texts()
			facts.typeParameters = try texts()
			info.facts = facts
		}
		info.variants = try list(TypeID.self)
		info.variantPlace = try plain(UInt32.self)
		let lateCount = try length()
		var lateIndex = 0
		while lateIndex < lateCount {
			let name = try plain(Symbol.self)
			let code = try plain(ObjRef.self)
			let place = try plain(UInt32.self)
			let isMulti = try flag()
			info.lateMethods.append(RoleLateMethod(name: name, code: code, place: place, isMulti: isMulti))
			lateIndex += 1
		}
		info.namedArguments = try list(Value.self)
		info.argumentNames = try list(Symbol.self)
		return info
	}

	mutating func typeVersions() throws(SnapshotCodingFailure) -> [UInt32: TypeVersion] {
		let total = try length()
		var values: [UInt32: TypeVersion] = [:]
		values.reserveCapacity(total)
		var index = 0
		while index < total {
			let type = try plain(UInt32.self)
			let version = try plain(Value.self)
			let authority = try text()
			values[type] = TypeVersion(version: version, authority: authority, api: try text())
			index += 1
		}
		return values
	}
}

extension TypeTableImage {
	func encode(into writer: inout SnapshotWriter) {
		writer.plain(epoch)
		writer.plain(classEpoch)
		writer.int(records.count)
		for record in records {
			writer.text(record.name)
			writer.list(record.parents)
			writer.list(record.conformances)
			writer.int(record.mroCount)
			writer.plain(record.typeObject)
			writer.methods(record.ownMethods, order: record.ownMethodOrder)
			writer.int(record.codeMethodCount)
			writer.plain(record.fallback)
			writer.plain(record.metaObject)
			writer.flag(record.classInfo != nil)
			if let info = record.classInfo {
				writer.classRecord(info)
			}
			writer.flag(record.roleInfo != nil)
			if let info = record.roleInfo {
				writer.roleRecord(info)
			}
			writer.flag(record.subsetInfo != nil)
			if let info = record.subsetInfo {
				writer.plain(info.base)
				writer.plain(info.refinement)
			}
		}
		writer.typeVersions(versions)
	}

	static func decode(_ reader: inout SnapshotReader) throws(SnapshotCodingFailure) -> TypeTableImage {
		let epoch = try reader.plain(UInt64.self)
		let classEpoch = try reader.plain(UInt64.self)
		let total = try reader.length()
		var records: [TypeRecordImage] = []
		records.reserveCapacity(total)
		var index = 0
		while index < total {
			let name = try reader.text()
			let parents = try reader.list(TypeID.self)
			let conformances = try reader.list(TypeID.self)
			let mroCount = try reader.int()
			guard mroCount >= 0, mroCount <= conformances.count else {
				throw SnapshotCodingFailure()
			}
			let typeObject = try reader.plain(ObjRef.self)
			let ownMethods = try reader.table(Symbol.self, MethodEntry.self)
			let ownMethodOrder = try reader.list(Symbol.self)
			let codeMethodCount = try reader.int()
			let fallback = try reader.plain(MethodEntry.self)
			let metaObject = try reader.plain(ObjRef.self)
			var classInfo: ClassRecord? = nil
			if try reader.flag() {
				classInfo = try reader.classRecord()
			}
			var roleInfo: RoleRecord? = nil
			if try reader.flag() {
				roleInfo = try reader.roleRecord()
			}
			var subsetInfo: SubsetRecord? = nil
			if try reader.flag() {
				let base = try reader.plain(TypeID.self)
				subsetInfo = SubsetRecord(base: base, refinement: try reader.plain(ObjRef.self))
			}
			records.append(
				TypeRecordImage(
					name: name,
					parents: parents,
					conformances: conformances,
					mroCount: mroCount,
					typeObject: typeObject,
					ownMethods: ownMethods,
					ownMethodOrder: ownMethodOrder,
					codeMethodCount: codeMethodCount,
					fallback: fallback,
					metaObject: metaObject,
					classInfo: classInfo,
					roleInfo: roleInfo,
					subsetInfo: subsetInfo
				))
			index += 1
		}
		// Record 0 stands for no type and is always there.
		guard !records.isEmpty else {
			throw SnapshotCodingFailure()
		}
		let versions = try reader.typeVersions()
		return TypeTableImage(records: records, epoch: epoch, classEpoch: classEpoch, versions: versions)
	}
}

// MARK: - The tables of the runtime

extension BuiltinRole {
	// The number a role is written as.
	var snapshotCode: UInt8 {
		switch self {
		case .numeric: return 0
		case .real: return 1
		case .stringy: return 2
		case .positional: return 3
		case .associative: return 4
		case .callable: return 5
		case .iterable: return 6
		case .rational: return 7
		}
	}

	init?(snapshotCode: UInt8) {
		switch snapshotCode {
		case 0: self = .numeric
		case 1: self = .real
		case 2: self = .stringy
		case 3: self = .positional
		case 4: self = .associative
		case 5: self = .callable
		case 6: self = .iterable
		case 7: self = .rational
		default: return nil
		}
	}
}

extension SnapshotWriter {
	mutating func coercion(_ record: CoercionRecord) {
		plain(record.target)
		plain(record.source)
		plain(record.definedness.rawValue)
	}

	mutating func moduleRecord(_ record: ModuleRecord) {
		switch record.state {
		case .loading:
			plain(0 as UInt8)
		case .loaded:
			plain(1 as UInt8)
		case .failed(let typeName, let message):
			plain(2 as UInt8)
			text(typeName)
			text(message)
		case .parked(let digest, let failure):
			plain(3 as UInt8)
			plain(digest.low)
			plain(digest.high)
			optionalText(failure)
		}
		text(record.sourceName)
		int(record.exports.count)
		for entry in record.exports {
			text(entry.package)
			text(entry.name)
			int(entry.kind.rawValue)
			texts(entry.tags)
			plain(entry.root)
		}
		root(record.exportRoutine)
		list(record.endPhasers)
		texts(record.dependencies)
		flag(record.isArmed)
	}
}

extension SnapshotReader {
	mutating func coercion() throws(SnapshotCodingFailure) -> CoercionRecord {
		let target = try plain(TypeID.self)
		let source = try plain(TypeID.self)
		guard let definedness = ParameterInfo.Definedness(rawValue: try plain(UInt8.self)) else {
			throw SnapshotCodingFailure()
		}
		return CoercionRecord(target: target, source: source, definedness: definedness)
	}

	mutating func moduleRecord() throws(SnapshotCodingFailure) -> ModuleRecord {
		let state: ModuleState
		switch try plain(UInt8.self) {
		case 0:
			state = .loading
		case 1:
			state = .loaded
		case 2:
			let typeName = try text()
			state = .failed(typeName: typeName, message: try text())
		case 3:
			let low = try plain(UInt64.self)
			let high = try plain(UInt64.self)
			state = .parked(text: TextDigest(low: low, high: high), failure: try optionalText())
		default:
			throw SnapshotCodingFailure()
		}
		var record = ModuleRecord(sourceName: try text())
		record.state = state
		let total = try length()
		var index = 0
		while index < total {
			let package = try text()
			let name = try text()
			let kind = ExportKind(rawValue: try int())
			let tags = try texts()
			let root = try plain(RootIndex.self)
			guard let kind else {
				throw SnapshotCodingFailure()
			}
			record.exports.append(ModuleRecord.Entry(package: package, name: name, kind: kind, tags: tags, root: root))
			index += 1
		}
		record.exportRoutine = try root()
		record.endPhasers = try list(RootIndex.self)
		record.dependencies = try texts()
		record.isArmed = try flag()
		return record
	}
}

extension RuntimeTables {
	// The fields in the order of their declaration. A table without an
	// order of its own is written in whatever order it gives its entries:
	// the reader makes a table of them again.
	func encode(into writer: inout SnapshotWriter) {
		writer.plain(core)
		writer.table(operatorValues)
		writer.plain(controlSupport)
		writer.table(routines)
		writer.int(identities.count)
		for (native, identity) in identities {
			writer.plain(native)
			switch identity {
			case .int(let number):
				writer.plain(0 as UInt8)
				writer.plain(number)
			case .num(let number):
				writer.plain(1 as UInt8)
				writer.plain(number.bitPattern)
			case .string(let text):
				writer.plain(2 as UInt8)
				writer.text(text)
			}
		}
		writer.table(globals)
		writer.table(stashes)
		writer.int(routineSignatures.count)
		for (native, signature) in routineSignatures {
			writer.plain(native)
			writer.text(signature.shown)
			writer.int(signature.required)
			writer.flag(signature.most != nil)
			writer.int(signature.most ?? 0)
			writer.int(signature.parameters.count)
			for parameter in signature.parameters {
				writer.parameter(parameter)
			}
		}
		writer.int(builtinRoles.count)
		for (type, role) in builtinRoles {
			writer.plain(type)
			writer.plain(role.snapshotCode)
		}
		writer.int(builtinRoleDoers.count)
		for doer in builtinRoleDoers {
			writer.plain(doer.type)
			writer.plain(doer.role.snapshotCode)
		}
		writer.table(objectHashKeyTypes)
		writer.int(coercionRecords.count)
		for (type, record) in coercionRecords {
			writer.plain(type)
			writer.coercion(record)
		}
		writer.int(coercionIndex.count)
		for (record, type) in coercionIndex {
			writer.coercion(record)
			writer.plain(type)
		}
		writer.plain(iteratorType)
		writer.plain(iterationEndType)
		writer.plain(predictiveIteratorType)
		writer.table(containerElementTypes)
		writer.table(containerParameterizations)
		writer.int(containerElementDefinedness.count)
		for (type, definedness) in containerElementDefinedness {
			writer.plain(type)
			writer.plain(definedness.rawValue)
		}
		writer.table(typeNames)
		writer.list(endPhasers)
		writer.int(moduleExports.count)
		for (module, exports) in moduleExports {
			writer.text(module)
			writer.int(exports.count)
			for export in exports {
				writer.text(export.name)
				writer.plain(export.root)
			}
		}
		writer.plain(classSupport)
		writer.plain(regexGrammarType)
		writer.plain(regexLastSite)
		writer.texts(moduleRegistry.libraries)
		writer.int(moduleRegistry.records.count)
		for (name, record) in moduleRegistry.records {
			writer.text(name)
			writer.moduleRecord(record)
		}
		writer.plain(backtraceSupport.backtraceType)
		writer.plain(backtraceSupport.frameType)
		writer.root(compileTimeExceptionRoot)
		writer.plain(junctionSupport.type)
		writer.plain(junctionSupport.refusal)
		writer.list(junctionSupport.refusals)
		writer.root(junctionSupport.routineDriver)
		writer.root(junctionSupport.methodDriver)
		writer.plain(warningMark)
		writer.plain(warningCaller)
		writer.root(deferralDriver)
	}

	static func decode(_ reader: inout SnapshotReader) throws(SnapshotCodingFailure) -> RuntimeTables {
		let core = try reader.plain(CoreObjects.self)
		let operatorValues = try reader.table(UInt32.self, RootIndex.self)
		let controlSupport = try reader.plain(ControlSupport.self)
		let routines = try reader.table(Symbol.self, NativeID.self)
		var identities: [NativeID: OperatorIdentity] = [:]
		var total = try reader.length()
		var index = 0
		while index < total {
			let native = try reader.plain(NativeID.self)
			switch try reader.plain(UInt8.self) {
			case 0:
				identities[native] = .int(try reader.plain(Int64.self))
			case 1:
				identities[native] = .num(Double(bitPattern: try reader.plain(UInt64.self)))
			case 2:
				identities[native] = .string(try reader.text())
			default:
				throw SnapshotCodingFailure()
			}
			index += 1
		}
		let globals = try reader.table(Symbol.self, RootIndex.self)
		let stashes = try reader.table(Symbol.self, RootIndex.self)
		var routineSignatures: [NativeID: RoutineSignature] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let native = try reader.plain(NativeID.self)
			let shown = try reader.text()
			let required = try reader.int()
			let isLimited = try reader.flag()
			let most = try reader.int()
			let parameterTotal = try reader.length()
			var parameters: [ParameterInfo] = []
			var read = 0
			while read < parameterTotal {
				parameters.append(try reader.parameter())
				read += 1
			}
			routineSignatures[native] = RoutineSignature(shown, required: required, most: isLimited ? most : nil, parameters: parameters)
			index += 1
		}
		var builtinRoles: [UInt32: BuiltinRole] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let type = try reader.plain(UInt32.self)
			guard let role = BuiltinRole(snapshotCode: try reader.plain(UInt8.self)) else {
				throw SnapshotCodingFailure()
			}
			builtinRoles[type] = role
			index += 1
		}
		var builtinRoleDoers: [(type: TypeID, role: BuiltinRole)] = []
		total = try reader.length()
		index = 0
		while index < total {
			let type = try reader.plain(TypeID.self)
			guard let role = BuiltinRole(snapshotCode: try reader.plain(UInt8.self)) else {
				throw SnapshotCodingFailure()
			}
			builtinRoleDoers.append((type: type, role: role))
			index += 1
		}
		let objectHashKeyTypes = try reader.table(UInt32.self, TypeID.self)
		var coercionRecords: [UInt32: CoercionRecord] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let type = try reader.plain(UInt32.self)
			coercionRecords[type] = try reader.coercion()
			index += 1
		}
		var coercionIndex: [CoercionRecord: TypeID] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let record = try reader.coercion()
			coercionIndex[record] = try reader.plain(TypeID.self)
			index += 1
		}
		let iteratorType = try reader.plain(TypeID.self)
		let iterationEndType = try reader.plain(TypeID.self)
		let predictiveIteratorType = try reader.plain(TypeID.self)
		let containerElementTypes = try reader.table(UInt32.self, TypeID.self)
		let containerParameterizations = try reader.table(UInt64.self, TypeID.self)
		var containerElementDefinedness: [UInt32: ParameterInfo.Definedness] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let type = try reader.plain(UInt32.self)
			guard let definedness = ParameterInfo.Definedness(rawValue: try reader.plain(UInt8.self)) else {
				throw SnapshotCodingFailure()
			}
			containerElementDefinedness[type] = definedness
			index += 1
		}
		let typeNames = try reader.table(Symbol.self, TypeID.self)
		let endPhasers = try reader.list(RootIndex.self)
		var moduleExports: [String: [(name: String, root: RootIndex)]] = [:]
		total = try reader.length()
		index = 0
		while index < total {
			let module = try reader.text()
			var exports: [(name: String, root: RootIndex)] = []
			let exportCount = try reader.length()
			var position = 0
			while position < exportCount {
				let name = try reader.text()
				exports.append((name: name, root: try reader.plain(RootIndex.self)))
				position += 1
			}
			moduleExports[module] = exports
			index += 1
		}
		let classSupport = try reader.plain(ClassSupport.self)
		let regexGrammarType = try reader.plain(TypeID.self)
		let regexLastSite = try reader.plain(UInt32.self)
		var moduleRegistry = ModuleRegistry()
		moduleRegistry.libraries = try reader.texts()
		total = try reader.length()
		index = 0
		while index < total {
			let name = try reader.text()
			moduleRegistry.records[name] = try reader.moduleRecord()
			index += 1
		}
		var backtraceSupport = BacktraceSupport()
		backtraceSupport.backtraceType = try reader.plain(TypeID.self)
		backtraceSupport.frameType = try reader.plain(TypeID.self)
		let compileTimeExceptionRoot = try reader.root()
		var junctionSupport = JunctionSupport()
		junctionSupport.type = try reader.plain(TypeID.self)
		junctionSupport.refusal = try reader.plain(NativeID.self)
		junctionSupport.refusals = try reader.list(UInt32.self)
		junctionSupport.routineDriver = try reader.root()
		junctionSupport.methodDriver = try reader.root()
		let warningMark = try reader.plain(RootIndex.self)
		let warningCaller = try reader.plain(RootIndex.self)
		let deferralDriver = try reader.root()
		return RuntimeTables(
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
			regexGrammarType: regexGrammarType,
			regexLastSite: regexLastSite,
			moduleRegistry: moduleRegistry,
			backtraceSupport: backtraceSupport,
			compileTimeExceptionRoot: compileTimeExceptionRoot,
			junctionSupport: junctionSupport,
			warningMark: warningMark,
			warningCaller: warningCaller,
			deferralDriver: deferralDriver
		)
	}
}

// MARK: - Code

extension SnapshotWriter {
	mutating func parameter(_ parameter: ParameterInfo) {
		text(parameter.name)
		plain(parameter.type)
		plain(parameter.kind.rawValue)
		plain(parameter.sigil.rawValue)
		flag(parameter.isOptional)
		flag(parameter.hasDefault)
		list(parameter.names)
		plain(parameter.absentType)
		plain(parameter.native.rawValue)
		flag(parameter.isDynamic)
		text(parameter.shown)
		plain(parameter.definedness.rawValue)
		flag(parameter.isInvocant)
		flag(parameter.isConstrained)
		flag(parameter.isLiteral)
		flag(parameter.isRW)
		plain(parameter.slurp.rawValue)
		plain(parameter.subSignature)
		// What nearly no parameter says: one byte stands for all of it
		// when every field is as a parameter starts out. The reader
		// leaves the fields as `ParameterInfo` makes them.
		let saysMore = parameter.isCopy || parameter.isRaw || parameter.twigil != 0 || !parameter.isMultiInvocant
			|| !parameter.typeCaptureNames.isEmpty || parameter.defaultCode != -1 || parameter.constraint != -1
			|| parameter.checksElements || parameter.keepsArgument || parameter.hasShape
		flag(saysMore)
		guard saysMore else {
			return
		}
		flag(parameter.isCopy)
		flag(parameter.isRaw)
		plain(parameter.twigil)
		flag(parameter.isMultiInvocant)
		int(parameter.typeCaptureNames.count)
		for name in parameter.typeCaptureNames {
			text(name)
		}
		plain(parameter.defaultCode)
		plain(parameter.constraint)
		flag(parameter.checksElements)
		flag(parameter.keepsArgument)
		flag(parameter.hasShape)
	}

	mutating func signatureNotes(_ notes: SignatureNotes) {
		// One byte for code that notes nothing, which is most code.
		let saysMore = notes != SignatureNotes()
		flag(saysMore)
		guard saysMore else {
			return
		}
		plain(notes.multiInvocantCount)
		plain(notes.returnConstraint)
		flag(notes.returnsValue)
		text(notes.returnShown)
	}

	// The code behind a code object: the numbers of its payload, what its
	// owner knows, and the tables both point at, each as it lies.
	mutating func code(_ payload: CodePayload) {
		let owner = payload.owner
		plain(payload.entry.registerCount)
		plain(payload.entry.parameterCount)
		plain(payload.instructionCount)
		plain(payload.requiredParameterCount)
		plain(payload.positionalCount)
		plain(payload.slotCount)
		plain(payload.signatureFlags)
		plain(payload.returnRegister)
		// Both parts of the table of variables in one count: the entries
		// say themselves which part they belong to.
		let listedCount = payload.dynamicCount + Int32(owner.lexicalCount)
		plain(listedCount)
		plain(payload.captureCount)
		plain(payload.handlerCount)
		plain(payload.leaveCount)
		plain(payload.closureType)
		plain(payload.matchRegister)
		text(owner.name)
		text(owner.sourceName)
		plain(owner.returnType)
		signatureNotes(owner.signatureNotes)
		list(owner.lines)
		int(owner.parameters.count)
		var nameCount = 0
		for parameter in owner.parameters {
			self.parameter(parameter)
			nameCount += parameter.names.count
		}
		raw(payload.entry.instructions, byteCount: Int(payload.instructionCount) * MemoryLayout<UInt64>.stride)
		raw(payload.captureSources, byteCount: Int(payload.captureCount) * MemoryLayout<UInt32>.stride)
		raw(payload.handlers, byteCount: Int(payload.handlerCount) * MemoryLayout<HandlerInfo>.stride)
		raw(payload.leaves, byteCount: Int(payload.leaveCount) * MemoryLayout<LeaveInfo>.stride)
		raw(payload.dynamics, byteCount: Int(listedCount) * MemoryLayout<DynamicInfo>.stride)
		// The three tables of the binding have their lengths from the
		// parameters: two words, one entry, and its names for each.
		raw(payload.quickParameters, byteCount: owner.parameters.count * 2 * MemoryLayout<UInt32>.stride)
		raw(payload.bindings, byteCount: owner.parameters.count * MemoryLayout<ParameterBinding>.stride)
		raw(payload.bindingNames, byteCount: nameCount * MemoryLayout<UInt32>.stride)
	}
}

extension SnapshotReader {
	mutating func parameter() throws(SnapshotCodingFailure) -> ParameterInfo {
		let name = try text()
		var parameter = ParameterInfo(name: name, type: try plain(TypeID.self))
		let kind = ParameterInfo.Kind(rawValue: try plain(UInt8.self))
		let sigil = ParameterInfo.Sigil(rawValue: try plain(UInt8.self))
		parameter.isOptional = try flag()
		parameter.hasDefault = try flag()
		parameter.names = try list(Symbol.self)
		parameter.absentType = try plain(TypeID.self)
		let native = ParameterInfo.Native(rawValue: try plain(UInt8.self))
		parameter.isDynamic = try flag()
		parameter.shown = try text()
		let definedness = ParameterInfo.Definedness(rawValue: try plain(UInt8.self))
		parameter.isInvocant = try flag()
		parameter.isConstrained = try flag()
		parameter.isLiteral = try flag()
		parameter.isRW = try flag()
		let slurp = ParameterInfo.Slurp(rawValue: try plain(UInt8.self))
		parameter.subSignature = try plain(Int32.self)
		// See the writer: the fields below are written only for a
		// parameter that has one of them set.
		if try flag() {
			parameter.isCopy = try flag()
			parameter.isRaw = try flag()
			parameter.twigil = try plain(UInt8.self)
			parameter.isMultiInvocant = try flag()
			let captureCount = try length()
			var captured = 0
			while captured < captureCount {
				parameter.typeCaptureNames.append(try text())
				captured += 1
			}
			parameter.defaultCode = try plain(Int32.self)
			parameter.constraint = try plain(Int32.self)
			parameter.checksElements = try flag()
			parameter.keepsArgument = try flag()
			parameter.hasShape = try flag()
		}
		guard let kind, let sigil, let native, let definedness, let slurp else {
			throw SnapshotCodingFailure()
		}
		parameter.kind = kind
		parameter.sigil = sigil
		parameter.native = native
		parameter.definedness = definedness
		parameter.slurp = slurp
		return parameter
	}

	mutating func signatureNotes() throws(SnapshotCodingFailure) -> SignatureNotes {
		var notes = SignatureNotes()
		guard try flag() else {
			return notes
		}
		notes.multiInvocantCount = try plain(Int32.self)
		notes.returnConstraint = try plain(Int32.self)
		notes.returnsValue = try flag()
		notes.returnShown = try text()
		return notes
	}

	// Makes the payload of a code object of what `SnapshotWriter.code`
	// wrote, with an owner and tables of its own. The address of the
	// constant pool is not known here; whoever places the image the
	// payload goes into sets it.
	mutating func code() throws(SnapshotCodingFailure) -> CodePayload {
		let registerCount = try plain(Int32.self)
		let parameterCount = try plain(Int32.self)
		let instructionCount = try plain(Int32.self)
		let requiredParameterCount = try plain(Int32.self)
		let positionalCount = try plain(Int32.self)
		let slotCount = try plain(Int32.self)
		let signatureFlags = try plain(UInt32.self)
		let returnRegister = try plain(Int32.self)
		let listedCount = try plain(Int32.self)
		let captureCount = try plain(Int32.self)
		let handlerCount = try plain(Int32.self)
		let leaveCount = try plain(Int32.self)
		let closureType = try plain(TypeID.self)
		let matchRegister = try plain(Int32.self)
		guard instructionCount >= 0, listedCount >= 0, captureCount >= 0, handlerCount >= 0, leaveCount >= 0 else {
			throw SnapshotCodingFailure()
		}
		let name = try text()
		let sourceName = try text()
		let returnType = try plain(TypeID.self)
		let signatureNotes = try self.signatureNotes()
		let lines = try list(UInt32.self)
		let parameterTotal = try length()
		var parameters: [ParameterInfo] = []
		parameters.reserveCapacity(parameterTotal)
		var nameCount = 0
		var index = 0
		while index < parameterTotal {
			let parameter = try self.parameter()
			nameCount += parameter.names.count
			parameters.append(parameter)
			index += 1
		}
		// Every read that can fail comes before the first buffer is made:
		// nothing is left behind by bytes that end early.
		let instructionBytes = try slice(Int(instructionCount) * MemoryLayout<UInt64>.stride)
		let captureBytes = try slice(Int(captureCount) * MemoryLayout<UInt32>.stride)
		let handlerBytes = try slice(Int(handlerCount) * MemoryLayout<HandlerInfo>.stride)
		let leaveBytes = try slice(Int(leaveCount) * MemoryLayout<LeaveInfo>.stride)
		let dynamicBytes = try slice(Int(listedCount) * MemoryLayout<DynamicInfo>.stride)
		let quickBytes = try slice(parameterTotal * 2 * MemoryLayout<UInt32>.stride)
		let bindingBytes = try slice(parameterTotal * MemoryLayout<ParameterBinding>.stride)
		let bindingNameBytes = try slice(nameCount * MemoryLayout<UInt32>.stride)

		let instructions = SnapshotReader.buffer(of: UInt64.self, from: instructionBytes, count: Int(instructionCount))
		let captureSources = SnapshotReader.buffer(of: UInt32.self, from: captureBytes, count: Int(captureCount))
		let handlers = SnapshotReader.buffer(of: HandlerInfo.self, from: handlerBytes, count: Int(handlerCount))
		let leaves = SnapshotReader.buffer(of: LeaveInfo.self, from: leaveBytes, count: Int(leaveCount))
		let dynamics = SnapshotReader.buffer(of: DynamicInfo.self, from: dynamicBytes, count: Int(listedCount))
		// The dynamic variables come first; the rest is listed by name only.
		var dynamicCount: Int32 = 0
		while dynamicCount < listedCount && dynamics[Int(dynamicCount)].isAlways & DynamicInfo.lexicalOnly == 0 {
			dynamicCount += 1
		}
		let quickParameters = SnapshotReader.buffer(of: UInt32.self, from: quickBytes, count: parameterTotal * 2)
		let bindings = SnapshotReader.buffer(of: ParameterBinding.self, from: bindingBytes, count: parameterTotal)
		let bindingNames = SnapshotReader.buffer(of: UInt32.self, from: bindingNameBytes, count: nameCount)
		// From here on the buffers belong to the owner.
		let owner = CodeOwner(
			bindings: bindings,
			bindingNames: bindingNames,
			dynamics: dynamics,
			lexicalCount: Int(listedCount - dynamicCount),
			quickParameters: quickParameters,
			instructions: instructions,
			instructionCount: Int(instructionCount),
			name: name,
			sourceName: sourceName,
			lines: lines,
			parameters: parameters,
			captureSources: captureSources,
			handlers: handlers,
			leaves: leaves,
			returnType: returnType,
			signatureNotes: signatureNotes
		)
		return CodePayload(
			entry: CodeEntry(
				instructions: instructions,
				// Stands in until the image is placed in a heap.
				constants: UnsafeRawPointer(instructions).assumingMemoryBound(to: Value.self),
				registerCount: registerCount,
				parameterCount: parameterCount
			),
			instructionCount: instructionCount,
			requiredParameterCount: requiredParameterCount,
			positionalCount: positionalCount,
			slotCount: slotCount,
			signatureFlags: signatureFlags,
			returnRegister: returnRegister,
			dynamicCount: dynamicCount,
			dynamics: dynamics,
			quickParameters: quickParameters,
			bindings: bindings,
			bindingNames: bindingNames,
			captureCount: captureCount,
			captureSources: captureSources,
			handlerCount: handlerCount,
			handlers: handlers,
			leaveCount: leaveCount,
			leaves: leaves,
			closureType: closureType,
			matchRegister: matchRegister,
			owner: owner
		)
	}
}

// MARK: - The heap

extension HeapImage {
	// The first granule behind the space a cell that starts at a granule
	// lies in, as far as the tables of the image tell: the end of the
	// small space, or of the live run of the large space that starts
	// there. Nil for a granule no cell can start at.
	func limit(ofCellAt granule: Int) -> Int? {
		if granule >= Heap.firstGranule && granule < smallTop {
			return smallTop
		}
		for record in largeRecords where Int(record.start) == granule && record.state == LargeRecord.live {
			return granule + Int(record.granules)
		}
		return nil
	}

	// The bytes of the two spaces, the tables that describe them, and then
	// what the cells with a Swift payload hold, by its meaning. The bytes
	// of such a payload in the cell itself are written too, and mean
	// nothing.
	func encode(into writer: inout SnapshotWriter, producerKind: UInt8) {
		writer.int(reservedGranules)
		writer.int(smallTop)
		writer.int(largeBottom)
		writer.int(smallHighWater)
		writer.int(largeLowWater)
		writer.raw(small, byteCount: smallTop << 4)
		writer.int(largeRecords.count)
		for record in largeRecords {
			writer.plain(record)
			writer.raw(
				pointer(toGranule: Int(record.start)),
				byteCount: HeapImage.keptBytes(of: record, poisoned: configuration.poisonFreedCells))
		}
		writer.int(freeLargeRecords)
		writer.list(freeHeads)
		writer.list(freeTails)
		writer.plain(nonEmptyClasses)
		writer.int(allocatedSinceCollection)
		writer.int(threshold)
		writer.int(statistics.collections)
		writer.int(statistics.allocatedObjects)
		writer.int(statistics.allocatedBytes)
		writer.int(statistics.freedObjects)
		writer.int(statistics.finalizedPayloads)
		writer.int(statistics.liveObjectsAfterLastCollection)
		writer.int(statistics.liveBytesAfterLastCollection)
		writer.int(statistics.markStackHighWater)
		writer.list(permanentRoots)
		writer.int(permanentFreeHead)
		writer.int(permanentLive)
		writer.mark(SnapshotPart.heap)

		writer.int(payloadCells.count)
		for cell in payloadCells {
			let granule = Int(cell)
			let header = pointer(toGranule: granule).load(as: ObjectHeader.self)
			let payload = pointer(toGranule: granule + 1 + Int(header.fieldCount))
			let kind = header.payloadKind.raw
			writer.plain(cell)
			if kind == PayloadKind.str.raw {
				let text = payload.assumingMemoryBound(to: StrPayload.self)
				writer.text(text.pointee.string)
				writer.int(text.pointee.graphemeCount)
			} else if kind == PayloadKind.code.raw {
				writer.code(payload.assumingMemoryBound(to: CodePayload.self).pointee)
			} else if kind == producerKind {
				// An image holds only producers without a task: one that
				// has not started, or one that is over.
				let producer = payload.assumingMemoryBound(to: ProducerPayload.self).pointee.link.producer
				switch producer.state {
				case .fresh:
					writer.plain(0 as UInt8)
				case .done:
					writer.plain(1 as UInt8)
				case .suspended, .running:
					writer.failed = true
				}
				writer.plain(producer.owner)
			} else {
				writer.failed = true
			}
		}
		writer.list(codeCells)
		writer.mark(SnapshotPart.payloads)
	}
}

extension Heap {
	// Makes an image of what `HeapImage.encode` wrote, for a heap of the
	// shape of this one. The image owns its Swift payloads like one that
	// was made of a heap, and is placed the same way.
	func decodeImage(_ reader: inout SnapshotReader, producerKind: UInt8) throws(SnapshotCodingFailure) -> HeapImage {
		let reserved = try reader.int()
		let imageSmallTop = try reader.int()
		let imageLargeBottom = try reader.int()
		let imageSmallHighWater = try reader.int()
		let imageLargeLowWater = try reader.int()
		guard reserved == reservedGranules, imageSmallTop >= Heap.firstGranule, imageSmallTop <= imageLargeBottom,
			imageLargeBottom <= reserved
		else {
			throw SnapshotCodingFailure()
		}
		let smallBytes = try reader.slice(imageSmallTop << 4)
		let recordCount = try reader.length()
		var records: [LargeRecord] = []
		var runs: [UnsafeRawPointer] = []
		records.reserveCapacity(recordCount)
		runs.reserveCapacity(recordCount)
		var index = 0
		while index < recordCount {
			let record = try reader.plain(LargeRecord.self)
			let start = Int(record.start)
			guard start >= imageLargeBottom, record.granules > 0, Int(record.granules) <= reserved - start else {
				throw SnapshotCodingFailure()
			}
			records.append(record)
			runs.append(try reader.slice(HeapImage.keptBytes(of: record, poisoned: configuration.poisonFreedCells)))
			index += 1
		}
		let imageFreeLargeRecords = try reader.int()
		let imageFreeHeads = try reader.list(UInt32.self)
		let imageFreeTails = try reader.list(UInt32.self)
		guard imageFreeHeads.count == Heap.sizeClassCount, imageFreeTails.count == Heap.sizeClassCount else {
			throw SnapshotCodingFailure()
		}
		let imageNonEmptyClasses = try reader.plain(UInt64.self)
		let imageAllocatedSinceCollection = try reader.int()
		let imageThreshold = try reader.int()
		var imageStatistics = HeapStatistics()
		imageStatistics.collections = try reader.int()
		imageStatistics.allocatedObjects = try reader.int()
		imageStatistics.allocatedBytes = try reader.int()
		imageStatistics.freedObjects = try reader.int()
		imageStatistics.finalizedPayloads = try reader.int()
		imageStatistics.liveObjectsAfterLastCollection = try reader.int()
		imageStatistics.liveBytesAfterLastCollection = try reader.int()
		imageStatistics.markStackHighWater = try reader.int()
		let imagePermanentRoots = try reader.list(Value.self)
		let imagePermanentFreeHead = try reader.int()
		let imagePermanentLive = try reader.int()
		try reader.mark(SnapshotPart.heap)

		// Nothing above has made anything; from here on the image owns
		// the memory, and frees it with whatever payloads it has got when
		// the bytes turn out to end early.
		let smallMemory = UnsafeMutableRawPointer.allocate(byteCount: max(imageSmallTop, 1) << 4, alignment: Heap.granuleBytes)
		smallMemory.copyMemory(from: smallBytes, byteCount: imageSmallTop << 4)
		let largeMemory = UnsafeMutableRawPointer.allocate(
			byteCount: max(reserved - imageLargeBottom, 1) << 4, alignment: Heap.granuleBytes)
		index = 0
		while index < records.count {
			let record = records[index]
			(largeMemory + ((Int(record.start) - imageLargeBottom) << 4)).copyMemory(
				from: runs[index], byteCount: HeapImage.keptBytes(of: record, poisoned: configuration.poisonFreedCells))
			index += 1
		}
		var kinds: [PayloadEntry] = []
		index = 1
		while index < payloadKindCount {
			kinds.append(payloadEntries[index])
			index += 1
		}
		let image = HeapImage(
			configuration: configuration,
			reservedGranules: reserved,
			smallTop: imageSmallTop,
			largeBottom: imageLargeBottom,
			smallHighWater: imageSmallHighWater,
			largeLowWater: imageLargeLowWater,
			small: smallMemory,
			large: largeMemory,
			largeRecords: records,
			freeLargeRecords: imageFreeLargeRecords,
			freeHeads: imageFreeHeads,
			freeTails: imageFreeTails,
			nonEmptyClasses: imageNonEmptyClasses,
			allocatedSinceCollection: imageAllocatedSinceCollection,
			threshold: imageThreshold,
			statistics: imageStatistics,
			permanentRoots: imagePermanentRoots,
			permanentFreeHead: imagePermanentFreeHead,
			permanentLive: imagePermanentLive,
			entries: kinds
		)

		// The Swift payloads, each made anew in its cell.
		var codeObjects = Set<UInt32>()
		let payloadCount = try reader.length()
		index = 0
		while index < payloadCount {
			let cell = try reader.plain(UInt32.self)
			let granule = Int(cell)
			guard let limit = image.limit(ofCellAt: granule) else {
				throw SnapshotCodingFailure()
			}
			let header = image.pointer(toGranule: granule).load(as: ObjectHeader.self)
			let kind = header.payloadKind.raw
			guard header.isObject, header.isFinalizable, kind != 0, Int(kind) < payloadKindCount else {
				throw SnapshotCodingFailure()
			}
			let payloadGranule = granule + 1 + Int(header.fieldCount)
			guard (payloadGranule << 4) + payloadEntries[Int(kind)].stride <= limit << 4 else {
				throw SnapshotCodingFailure()
			}
			let target = image.pointer(toGranule: payloadGranule)
			if kind == PayloadKind.str.raw {
				var payload = StrPayload(string: try reader.text())
				payload.graphemeCount = try reader.int()
				target.initializeMemory(as: StrPayload.self, repeating: payload, count: 1)
			} else if kind == PayloadKind.code.raw {
				let payload = try reader.code()
				target.initializeMemory(as: CodePayload.self, repeating: payload, count: 1)
				codeObjects.insert(cell)
			} else if kind == producerKind {
				let state = try reader.plain(UInt8.self)
				let producer = Producer()
				producer.state = state == 0 ? .fresh : .done
				producer.owner = try reader.plain(ObjRef.self)
				guard state <= 1 else {
					throw SnapshotCodingFailure()
				}
				target.initializeMemory(as: ProducerPayload.self, repeating: ProducerPayload(link: ProducerLink(producer)), count: 1)
			} else {
				throw SnapshotCodingFailure()
			}
			// The image owns the payload from here on.
			image.payloadCells.append(cell)
			index += 1
		}

		// The cells that hold an entry of code. A closure carries a copy
		// of the entry of its code object, whose first word is the
		// address of the instructions: those were made anew above.
		let codeCells = try reader.list(UInt32.self)
		for cell in codeCells {
			let granule = Int(cell)
			guard let limit = image.limit(ofCellAt: granule) else {
				throw SnapshotCodingFailure()
			}
			let header = image.pointer(toGranule: granule).load(as: ObjectHeader.self)
			if header.payloadKind.raw == PayloadKind.code.raw {
				guard codeObjects.contains(cell) else {
					throw SnapshotCodingFailure()
				}
				continue
			}
			let payloadGranule = granule + 1 + Int(header.fieldCount)
			guard Heap.holdsCodeEntry(header), Int(header.fieldCount) > ClosureLayout.code,
				(payloadGranule << 4) + MemoryLayout<CodeEntry>.stride <= limit << 4
			else {
				throw SnapshotCodingFailure()
			}
			let code = image.pointer(toGranule: granule + 1 + ClosureLayout.code).load(as: Value.self)
			guard code.isObject, codeObjects.contains(code.ref.index) else {
				throw SnapshotCodingFailure()
			}
			let codeGranule = Int(code.ref.index)
			let codeHeader = image.pointer(toGranule: codeGranule).load(as: ObjectHeader.self)
			let entry = image.pointer(toGranule: codeGranule + 1 + Int(codeHeader.fieldCount)).assumingMemoryBound(to: CodePayload.self)
			image.pointer(toGranule: payloadGranule).storeBytes(
				of: entry.pointee.entry.instructions, as: UnsafeMutablePointer<UInt64>.self)
		}
		image.codeCells = codeCells
		try reader.mark(SnapshotPart.payloads)
		guard image.rehashAssociativeObjects() else {
			throw SnapshotCodingFailure()
		}
		return image
	}
}

// MARK: - Hash codes

// An associative object finds a key by the hash code of its text, and the
// codes of texts differ from process to process. The entries of an image
// that was read hold the codes of the process that wrote it, and its
// index tables are laid out by them: both are made anew here, in place,
// with the codes of this process. Nothing is allocated and no cell changes
// its length, so the image stays the copy of a heap it was.
extension HeapImage {
	// The fields of the cell at a granule, when a whole cell of that many
	// fields can lie there.
	func fields(ofCellAt granule: Int) -> (start: UnsafeMutablePointer<Value>, count: Int)? {
		guard let end = limit(ofCellAt: granule) else {
			return nil
		}
		let header = pointer(toGranule: granule).load(as: ObjectHeader.self)
		guard header.isObject, granule + 1 + Int(header.fieldCount) <= end else {
			return nil
		}
		return (pointer(toGranule: granule + 1).assumingMemoryBound(to: Value.self), Int(header.fieldCount))
	}

	// The text of a string object at a granule; nil when none lies there.
	func text(ofCellAt granule: Int) -> String? {
		guard let end = limit(ofCellAt: granule) else {
			return nil
		}
		let header = pointer(toGranule: granule).load(as: ObjectHeader.self)
		let payload = granule + 1 + Int(header.fieldCount)
		guard header.isObject, header.isFinalizable, header.payloadKind.raw == PayloadKind.str.raw,
			(payload << 4) + MemoryLayout<StrPayload>.stride <= end << 4
		else {
			return nil
		}
		return pointer(toGranule: payload).assumingMemoryBound(to: StrPayload.self).pointee.string
	}

	// Gives one associative object the hash codes of this process. False
	// when the cell is not laid out like one.
	func rehashAssociativeObject(at granule: Int) -> Bool {
		guard let object = fields(ofCellAt: granule), object.count >= HashLayout.fieldCount else {
			return false
		}
		let entriesValue = object.start[HashLayout.entries]
		let indexValue = object.start[HashLayout.index]
		let usedValue = object.start[HashLayout.used]
		// An object that has never held a key has neither table.
		guard entriesValue.isObject, indexValue.isObject else {
			return true
		}
		guard usedValue.isInt, let entries = fields(ofCellAt: Int(entriesValue.ref.index)),
			let table = fields(ofCellAt: Int(indexValue.ref.index))
		else {
			return false
		}
		let used = Int(usedValue.intValue)
		// The length of the index is a power of two, and it is never
		// full: a search ends at an empty place.
		guard used >= 0, used * HashLayout.entryStride <= entries.count, table.count > used, table.count & (table.count - 1) == 0 else {
			return false
		}
		let mask = table.count - 1
		var place = 0
		while place < table.count {
			table.start[place] = .absent
			place += 1
		}
		var entry = 0
		while entry < used {
			let base = entry * HashLayout.entryStride
			let key = entries.start[base]
			var code: Int
			if key.isAbsent {
				// The entry of a removed key keeps a place in the index;
				// any place does, so it stays under the code it has.
				guard entries.start[base + 2].isInt else {
					return false
				}
				code = Int(entries.start[base + 2].intValue)
			} else {
				guard key.isObject, let keyText = text(ofCellAt: Int(key.ref.index)) else {
					return false
				}
				code = keyText.hashValue
				entries.start[base + 2] = .int(Int64(code))
			}
			var probe = code & mask
			while !table.start[probe].isAbsent {
				probe = (probe + 1) & mask
			}
			table.start[probe] = .int(Int64(entry + 1))
			entry += 1
		}
		return true
	}

	// Gives every associative object of the image the hash codes of this
	// process. False when the cells of the image cannot be walked or one
	// of the objects is not laid out as such objects are.
	func rehashAssociativeObjects() -> Bool {
		var granule = Heap.firstGranule
		while granule < smallTop {
			let header = pointer(toGranule: granule).load(as: ObjectHeader.self)
			guard header.sizeGranules > 0 else {
				return false
			}
			if HeapImage.isAssociative(header) && !rehashAssociativeObject(at: granule) {
				return false
			}
			granule += Int(header.sizeGranules)
		}
		for record in largeRecords where record.state == LargeRecord.live {
			let start = Int(record.start)
			if HeapImage.isAssociative(pointer(toGranule: start).load(as: ObjectHeader.self)) && !rehashAssociativeObject(at: start) {
				return false
			}
		}
		return true
	}

	static func isAssociative(_ header: ObjectHeader) -> Bool {
		header.isObject && header.payloadKind.raw == PayloadKind.hash.raw && !header.isTypeObject
	}
}
