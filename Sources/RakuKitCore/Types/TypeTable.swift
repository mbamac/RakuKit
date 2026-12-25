// Internal types: name, parents, linearization, method table and the
// per-type method cache.

/// What a method name resolves to on a type.
public struct MethodEntry: BitwiseCopyable, Sendable {
	/// How the method is implemented.
	public enum Kind: UInt8, Sendable, BitwiseCopyable {
		/// The type has no such method.
		case absent = 0
		/// A function written in Swift; see ``MethodEntry/native``.
		case native = 1
		/// A code object on the heap; see ``MethodEntry/code``.
		case code = 2
	}

	/// How the method is implemented.
	public var kind: Kind
	/// The native function, for `Kind.native`.
	public var native: NativeID
	/// The code object, for `Kind.code`.
	public var code: ObjRef
	/// The type that declares the method.
	public var owner: TypeID

	/// Creates an entry.
	public init(kind: Kind, native: NativeID, code: ObjRef, owner: TypeID) {
		self.kind = kind
		self.native = native
		self.code = code
		self.owner = owner
	}

	/// The entry that says "no such method".
	public static var absent: MethodEntry {
		MethodEntry(kind: .absent, native: NativeID(raw: 0), code: .null, owner: .null)
	}

	/// An entry for a native function. The owner is filled in when the entry
	/// is added to a type.
	public static func nativeFunction(_ id: NativeID) -> MethodEntry {
		MethodEntry(kind: .native, native: id, code: .null, owner: .null)
	}

	/// An entry for a code object. The owner is filled in when the entry is
	/// added to a type.
	public static func codeObject(_ ref: ObjRef) -> MethodEntry {
		MethodEntry(kind: .code, native: NativeID(raw: 0), code: ref, owner: .null)
	}

	/// True unless the entry says "no such method".
	public var isPresent: Bool { kind != .absent }
}

/// A failure to define a type.
public enum TypeDefinitionError: Error, Sendable, Equatable {
	/// A parent is not a type of this table.
	case unknownParent(TypeID)
	/// The parents cannot be put into one consistent order.
	case inconsistentHierarchy(name: String)
}

struct MethodCacheSlot: BitwiseCopyable {
	// 0 marks an empty slot; `Symbol.null` is never a method name.
	var symbol: UInt32
	var entry: MethodEntry
}

struct TypeRecord {
	var name: String
	var parents: [TypeID]
	var typeObject: ObjRef
	// The linearization, the type itself first. Kept in unmanaged memory
	// because subtype tests and method lookups read it on every call.
	var mro: UnsafeMutablePointer<TypeID>
	var mroCount: Int
	// The types a value of this type passes for: the linearization, and
	// after it, in the same memory, the roles the type and the types it
	// inherits from do. A subtype test walks all of them; a method lookup
	// stops at `mroCount`.
	var conformCount: Int
	var conformCapacity: Int
	var ownMethods: [Symbol: MethodEntry]
	var ownMethodOrder: [Symbol]
	// Number of own methods that are code objects; lets the root scan skip
	// types that have none.
	var codeMethodCount: Int
	// What a call of a method the type does not have runs instead of
	// failing; absent for almost every type. It is inherited like a method.
	var fallback: MethodEntry
	// Open-addressing table from method name to the entry found by walking
	// the linearization; misses are cached too.
	var cache: UnsafeMutablePointer<MethodCacheSlot>?
	var cacheCapacity: Int
	var cacheCount: Int
	var cacheEpoch: UInt64
	// What a class declared by a program has beyond a type of the runtime:
	// attributes, submethods, the layout of its instances and the plan of
	// their construction. Nil for every other type, so that the root scan
	// and the method lookup pass those by with one test.
	var classInfo: UnsafeMutablePointer<ClassRecord>?
	// The metaobject, made the first time a program asks for it; null
	// until then.
	var metaObject: ObjRef
	// What makes a type a role, see `RoleRecord`; nil for every other type.
	var roleInfo: UnsafeMutablePointer<RoleRecord>?
	// What makes a type a subset, see `SubsetRecord`; nil for every other
	// type.
	var subsetInfo: UnsafeMutablePointer<SubsetRecord>?
}

// What the declaration of a type says about which version of it this is
// (`class A:ver<1.2>:auth<me>:api<2>`).
struct TypeVersion {
	// The version as the declaration gave it, an object the table keeps
	// alive; absent when the declaration named none.
	var version: Value
	// Who the type is by and the interface it promises; empty when the
	// declaration named none.
	var authority: String
	var api: String
}

// The table proper lives at a fixed address, because the collector reaches it
// through the context pointer of a root source while the owning struct is
// free to move.
struct TypeTableStorage {
	var records: UnsafeMutablePointer<TypeRecord>
	var count: Int
	var capacity: Int
	// Bumped whenever a method is added; a cache from an older epoch is
	// discarded on its next use.
	var epoch: UInt64
	// Bumped whenever a class changes in a way that moves attribute slots
	// or changes how instances are constructed; the layouts and the plans
	// the classes remember are computed again on their next use.
	var classEpoch: UInt64 = 1
	// Where the fields that subtype tests and method lookups need lie in
	// a record. Those paths read the fields at these places: reading them
	// through the record as a value copies the whole record, strings and
	// tables included. The numbers are kept here, as plain fields beside
	// the pointer to the records, so that reading one is a load and not a
	// lazily initialized global. They are computed once, when the table is
	// created; a field whose place cannot be told stops the process there,
	// because a read at a made-up place would return another field.
	var mroOffset = TypeTableStorage.place(of: \TypeRecord.mro, "mro")
	var mroCountOffset = TypeTableStorage.place(of: \TypeRecord.mroCount, "mroCount")
	var conformCountOffset = TypeTableStorage.place(of: \TypeRecord.conformCount, "conformCount")
	var typeObjectOffset = TypeTableStorage.place(of: \TypeRecord.typeObject, "typeObject")
	var cacheOffset = TypeTableStorage.place(of: \TypeRecord.cache, "cache")
	var cacheCapacityOffset = TypeTableStorage.place(of: \TypeRecord.cacheCapacity, "cacheCapacity")
	var cacheEpochOffset = TypeTableStorage.place(of: \TypeRecord.cacheEpoch, "cacheEpoch")
	// Which types have instances to finalize, and the objects that wait
	// for it; see `FinalizationState`. A block of its own, because the
	// collector is handed its address. The last field: nothing a lookup
	// reads moves.
	var finalization: UnsafeMutablePointer<FinalizationState>
	// Number of attributes that were added to a class after instances of
	// it could exist; each has its number in `AttributeRecord.lateOrder`.
	// Behind everything a lookup reads, like the field above.
	var lateAttributes: UInt32 = 0
	// What the declarations of types said about their version, by the
	// number of the type; only the few types declared with one have an
	// entry. A block of its own, so that this structure stays plain
	// memory that is copied without counting references; behind
	// everything a lookup reads as well.
	var versions = TypeTableStorage.makeVersions()

	static func makeVersions() -> UnsafeMutablePointer<[UInt32: TypeVersion]> {
		let versions = UnsafeMutablePointer<[UInt32: TypeVersion]>.allocate(capacity: 1)
		versions.initialize(to: [:])
		return versions
	}

	// The place of a stored field in a type record, in bytes from its
	// start.
	static func place(of field: PartialKeyPath<TypeRecord>, _ name: String) -> Int {
		guard let offset = MemoryLayout<TypeRecord>.offset(of: field) else {
			fatalError("RakuKit: the field '\(name)' of a type record has no fixed place")
		}
		return offset
	}
}

/// The internal types of one interpreter.
///
/// An internal type is what the runtime needs to execute: a name, parents,
/// the method resolution order computed by C3, and a method table. The Raku
/// view of a type (its metaobject) is a separate object created on demand.
///
/// Reading is not `mutating` even where it fills a method cache: the caches
/// are private memory of the table, and lookups have to be possible wherever
/// the runtime is only borrowed.
public struct TypeTable: ~Copyable {
	let storage: UnsafeMutablePointer<TypeTableStorage>

	/// Creates a table that holds no types.
	public init() {
		let records = UnsafeMutablePointer<TypeRecord>.allocate(capacity: 64)
		// Record 0 stands for `TypeID.null`, so that the number of a real
		// type is never 0.
		records.initialize(to: TypeTable.makeRecord(name: "", parents: [], linearization: []))
		storage = UnsafeMutablePointer<TypeTableStorage>.allocate(capacity: 1)
		storage.initialize(to: TypeTableStorage(records: records, count: 1, capacity: 64, epoch: 1, finalization: FinalizationState.create()))
	}

	deinit {
		let table = storage.pointee
		FinalizationState.release(table.finalization)
		TypeTable.releaseRecords(table)
		table.records.deallocate()
		table.versions.deinitialize(count: 1)
		table.versions.deallocate()
		storage.deallocate()
	}

	// Frees what the records of a table own and ends the records; the
	// memory of the records themselves stays.
	static func releaseRecords(_ table: TypeTableStorage) {
		var index = 0
		while index < table.count {
			table.records[index].mro.deallocate()
			table.records[index].cache?.deallocate()
			if let info = table.records[index].classInfo {
				info.deinitialize(count: 1)
				info.deallocate()
			}
			if let info = table.records[index].roleInfo {
				info.deinitialize(count: 1)
				info.deallocate()
			}
			if let info = table.records[index].subsetInfo {
				info.deinitialize(count: 1)
				info.deallocate()
			}
			index += 1
		}
		table.records.deinitialize(count: table.count)
	}

	static func makeRecord(name: String, parents: [TypeID], linearization: [TypeID]) -> TypeRecord {
		// At least one element is allocated so that the pointer is always
		// valid to deallocate.
		let mro = UnsafeMutablePointer<TypeID>.allocate(capacity: max(linearization.count, 1))
		var index = 0
		while index < linearization.count {
			mro[index] = linearization[index]
			index += 1
		}
		return TypeRecord(
			name: name,
			parents: parents,
			typeObject: .null,
			mro: mro,
			mroCount: linearization.count,
			conformCount: linearization.count,
			conformCapacity: max(linearization.count, 1),
			ownMethods: [:],
			ownMethodOrder: [],
			codeMethodCount: 0,
			fallback: .absent,
			cache: nil,
			cacheCapacity: 0,
			cacheCount: 0,
			cacheEpoch: 0,
			classInfo: nil,
			metaObject: .null,
			roleInfo: nil,
			subsetInfo: nil
		)
	}

	@inline(__always)
	func record(_ type: TypeID) -> UnsafeMutablePointer<TypeRecord> {
		assert(isValid(type), "type identifier out of range")
		return storage.pointee.records + Int(type.raw)
	}

	// MARK: Definition

	/// Defines a type.
	///
	/// - Parameters:
	///   - name: The name of the type, for messages and introspection.
	///   - parents: The direct parents in declaration order; empty only for
	///     the root of the hierarchy.
	/// - Returns: The identifier of the new type. Identifiers are handed out
	///   in order, starting at 1.
	/// - Throws: ``TypeDefinitionError`` when a parent is unknown or when C3
	///   finds no consistent linearization.
	public mutating func define(name: String, parents: [TypeID]) throws -> TypeID {
		for parent in parents where !isValid(parent) {
			throw TypeDefinitionError.unknownParent(parent)
		}
		let id = TypeID(raw: UInt32(storage.pointee.count))
		guard let linearization = linearize(id, parents: parents) else {
			throw TypeDefinitionError.inconsistentHierarchy(name: name)
		}
		if storage.pointee.count == storage.pointee.capacity {
			let newCapacity = storage.pointee.capacity * 2
			let grown = UnsafeMutablePointer<TypeRecord>.allocate(capacity: newCapacity)
			grown.moveInitialize(from: storage.pointee.records, count: storage.pointee.count)
			storage.pointee.records.deallocate()
			storage.pointee.records = grown
			storage.pointee.capacity = newCapacity
		}
		(storage.pointee.records + storage.pointee.count).initialize(
			to: TypeTable.makeRecord(name: name, parents: parents, linearization: linearization)
		)
		storage.pointee.count += 1
		// What the parents pass for as roles, the new type passes for too.
		for parent in parents {
			for role in conformances(of: parent) {
				appendConformance(role, to: id)
			}
		}
		markDescendant(id)
		inheritFinalization(id)
		return id
	}

	// C3: repeatedly take the first head of the parents' linearizations (and
	// of the parent list itself) that does not appear later in any of them.
	func linearize(_ id: TypeID, parents: [TypeID]) -> [TypeID]? {
		var sequences: [[TypeID]] = []
		for parent in parents {
			sequences.append(mro(of: parent))
		}
		sequences.append(parents)
		var positions = [Int](repeating: 0, count: sequences.count)
		var result = [id]
		while true {
			var candidate: TypeID? = nil
			var exhausted = true
			for source in 0..<sequences.count where positions[source] < sequences[source].count {
				exhausted = false
				let head = sequences[source][positions[source]]
				var appearsLater = false
				for other in 0..<sequences.count where !appearsLater {
					var position = positions[other] + 1
					while position < sequences[other].count {
						if sequences[other][position] == head {
							appearsLater = true
							break
						}
						position += 1
					}
				}
				if !appearsLater {
					candidate = head
					break
				}
			}
			if exhausted {
				return result
			}
			guard let next = candidate else {
				return nil
			}
			result.append(next)
			for source in 0..<sequences.count where positions[source] < sequences[source].count && sequences[source][positions[source]] == next {
				positions[source] += 1
			}
		}
	}

	func setTypeObject(_ object: ObjRef, of type: TypeID) {
		record(type).pointee.typeObject = object
	}

	// MARK: Queries

	/// Number of defined types.
	public var count: Int { storage.pointee.count - 1 }

	/// Tells whether an identifier names a type of this table.
	public func isValid(_ type: TypeID) -> Bool {
		type.raw != 0 && Int(type.raw) < storage.pointee.count
	}

	/// The name of a type.
	public func name(of type: TypeID) -> String {
		record(type).pointee.name
	}

	/// The names of all defined types with their identifiers, in definition
	/// order. For the compiler, which decides by them whether a bare name is
	/// a type.
	public var namedTypes: [(name: String, id: TypeID)] {
		let table = storage.pointee
		var result: [(name: String, id: TypeID)] = []
		result.reserveCapacity(table.count - 1)
		var index = 1
		while index < table.count {
			result.append((name: table.records[index].name, id: TypeID(raw: UInt32(index))))
			index += 1
		}
		return result
	}

	/// The direct parents of a type, in declaration order.
	public func parents(of type: TypeID) -> [TypeID] {
		record(type).pointee.parents
	}

	/// The method resolution order of a type: the type itself first, the
	/// root of the hierarchy last.
	public func mro(of type: TypeID) -> [TypeID] {
		let entry = record(type)
		var result: [TypeID] = []
		result.reserveCapacity(entry.pointee.mroCount)
		var index = 0
		while index < entry.pointee.mroCount {
			result.append(entry.pointee.mro[index])
			index += 1
		}
		return result
	}

	// The method resolution order of a type where it lies, for a caller
	// that walks it on a path taken often: no array is made. The pointer
	// holds until the next type is defined or changed. Both fields are
	// read at their places, for the reason given in `isSubtype`.
	@inline(__always)
	func linearization(of type: TypeID) -> (members: UnsafeMutablePointer<TypeID>, count: Int) {
		let entry = UnsafeRawPointer(storage.pointee.records + Int(type.raw))
		let members = entry.load(fromByteOffset: storage.pointee.mroOffset, as: UnsafeMutablePointer<TypeID>.self)
		let count = entry.load(fromByteOffset: storage.pointee.mroCountOffset, as: Int.self)
		return (members, count)
	}

	/// The type object of a type: its undefined instance.
	public func typeObject(of type: TypeID) -> ObjRef {
		// Read at its place, for the reason given in `isSubtype`.
		UnsafeRawPointer(record(type)).load(fromByteOffset: storage.pointee.typeObjectOffset, as: ObjRef.self)
	}

	/// Tells whether the fields of a type's record that subtype tests and
	/// method lookups read at their places in memory are the fields the
	/// record has there: the linearization and its length, the type
	/// object, and the method cache with its capacity and its epoch.
	///
	/// The answer is always true in a correct build; the function exists
	/// so that a test can ask it for types in every state a record goes
	/// through (just defined, with methods, with a filled cache, with a
	/// cache from an older epoch).
	///
	/// - Parameter type: A defined type.
	public func recordFieldsAreInPlace(_ type: TypeID) -> Bool {
		let table = storage.pointee
		let entry = table.records + Int(type.raw)
		let raw = UnsafeRawPointer(entry)
		return raw.load(fromByteOffset: table.mroOffset, as: UnsafeMutablePointer<TypeID>.self) == entry.pointee.mro
			&& raw.load(fromByteOffset: table.mroCountOffset, as: Int.self) == entry.pointee.mroCount
			&& raw.load(fromByteOffset: table.conformCountOffset, as: Int.self) == entry.pointee.conformCount
			&& raw.load(fromByteOffset: table.typeObjectOffset, as: ObjRef.self) == entry.pointee.typeObject
			&& raw.load(fromByteOffset: table.cacheOffset, as: UnsafeMutablePointer<MethodCacheSlot>?.self) == entry.pointee.cache
			&& raw.load(fromByteOffset: table.cacheCapacityOffset, as: Int.self) == entry.pointee.cacheCapacity
			&& raw.load(fromByteOffset: table.cacheEpochOffset, as: UInt64.self) == entry.pointee.cacheEpoch
	}

	/// Tells whether `type` is `ancestor`, inherits from it, or does it as
	/// a role.
	public func isSubtype(_ type: TypeID, of ancestor: TypeID) -> Bool {
		if type.raw == ancestor.raw {
			return true
		}
		// The two fields are read at their places in the record. Reading
		// them through the record as a value makes a copy of the whole
		// record, strings and tables included, for every test. The roles
		// lie behind the linearization, so one walk covers both.
		let entry = UnsafeRawPointer(storage.pointee.records + Int(type.raw))
		let mro = entry.load(fromByteOffset: storage.pointee.mroOffset, as: UnsafeMutablePointer<TypeID>.self)
		let count = entry.load(fromByteOffset: storage.pointee.conformCountOffset, as: Int.self)
		var index = 1
		while index < count {
			if mro[index].raw == ancestor.raw {
				return true
			}
			index += 1
		}
		return false
	}

	// MARK: Methods

	/// Adds a method to a type, replacing a method of the same name declared
	/// by the same type.
	///
	/// - Parameters:
	///   - entry: The implementation; its `owner` is set to `type`.
	///   - name: The method name.
	///   - type: The type that declares the method.
	public mutating func addMethod(_ entry: MethodEntry, named name: Symbol, to type: TypeID) {
		precondition(isValid(type), "method added to an unknown type")
		precondition(name.id != 0, "a method needs a name")
		precondition(entry.isPresent, "an absent entry is not a method")
		var stored = entry
		stored.owner = type
		let target = record(type)
		let previous = target.pointee.ownMethods.updateValue(stored, forKey: name)
		if let previous {
			if previous.kind == .code {
				target.pointee.codeMethodCount -= 1
			}
		} else {
			target.pointee.ownMethodOrder.append(name)
		}
		if stored.kind == .code {
			target.pointee.codeMethodCount += 1
		}
		// A new method can change what any subtype resolves, so every cache
		// is stale now.
		storage.pointee.epoch &+= 1
		if stored.kind == .code && name.id == storage.pointee.finalization.pointee.destroyName.id {
			noteDestroyer(of: type)
		}
	}

	/// Gives a type a fallback: what runs when a method is called that
	/// neither the type nor any of its ancestors has. Types derived from
	/// the type inherit it. A lookup of a missing method then answers with
	/// this entry instead of ``MethodEntry/absent``.
	///
	/// - Parameters:
	///   - entry: The implementation; its `owner` is set to `type`. It gets
	///     the invocant and the arguments of the call, not the name.
	///   - type: The type.
	public mutating func setFallback(_ entry: MethodEntry, for type: TypeID) {
		precondition(isValid(type), "fallback set on an unknown type")
		precondition(entry.isPresent, "an absent entry is not a fallback")
		var stored = entry
		stored.owner = type
		record(type).pointee.fallback = stored
		// What every cache remembers as missing may now be found.
		storage.pointee.epoch &+= 1
	}

	/// The names of the methods a type declares itself, in declaration order.
	public func ownMethodNames(of type: TypeID) -> [Symbol] {
		record(type).pointee.ownMethodOrder
	}

	/// Resolves a method name on a type by its method resolution order.
	///
	/// - Returns: The entry of the first type in the order that declares the
	///   method, or ``MethodEntry/absent``.
	public func findMethod(_ name: Symbol, in type: TypeID) -> MethodEntry {
		let table = storage.pointee
		assert(type.raw != 0 && Int(type.raw) < table.count, "type identifier out of range")
		// The three fields of the record the lookup needs are read at their
		// places. Reading them through the record as a value copies the
		// whole record for every method call.
		let entry = UnsafeRawPointer(table.records + Int(type.raw))
		if entry.load(fromByteOffset: table.cacheEpochOffset, as: UInt64.self) == table.epoch,
			let cache = entry.load(fromByteOffset: table.cacheOffset, as: UnsafeMutablePointer<MethodCacheSlot>?.self)
		{
			let mask = entry.load(fromByteOffset: table.cacheCapacityOffset, as: Int.self) - 1
			var slot = Int(name.id) & mask
			while true {
				let candidate = cache[slot]
				if candidate.symbol == name.id {
					return candidate.entry
				}
				if candidate.symbol == 0 {
					break
				}
				slot = (slot + 1) & mask
			}
		}
		return resolveMethod(name, in: type)
	}

	@inline(never)
	func resolveMethod(_ name: Symbol, in type: TypeID) -> MethodEntry {
		let table = storage.pointee
		let entry = table.records + Int(type.raw)
		if entry.pointee.cacheEpoch != table.epoch {
			if let cache = entry.pointee.cache {
				var slot = 0
				while slot < entry.pointee.cacheCapacity {
					cache[slot] = MethodCacheSlot(symbol: 0, entry: .absent)
					slot += 1
				}
			}
			entry.pointee.cacheCount = 0
			entry.pointee.cacheEpoch = table.epoch
		}

		var found = MethodEntry.absent
		var index = 0
		// A submethod answers for its own class alone: it is looked for in
		// the type asked, never in the types it inherits from.
		if let info = entry.pointee.classInfo, let submethod = info.pointee.submethods[name] {
			found = submethod
			index = entry.pointee.mroCount
		}
		if index == 0, let subset = entry.pointee.subsetInfo, entry.pointee.ownMethods[name] == nil,
			isValid(subset.pointee.base), subset.pointee.base.raw != type.raw
		{
			// A subset has no methods of its own: a method called on its
			// type object is one of the type it refines, a fallback of
			// that type included, and the subset stays the invocant. The
			// answer is cached below like any other; the search of the
			// base goes through the cache of the base.
			found = findMethod(name, in: subset.pointee.base)
			index = entry.pointee.mroCount
			if found.isPresent {
				TypeTable.cache(found, for: name, in: entry)
				return found
			}
		}
		while index < entry.pointee.mroCount {
			let owner = entry.pointee.mro[index]
			if let declared = table.records[Int(owner.raw)].ownMethods[name] {
				found = declared
				break
			}
			index += 1
		}
		if !found.isPresent {
			// No type of the linearization has the method; the nearest
			// one with a fallback answers for it.
			index = 0
			while index < entry.pointee.mroCount {
				let fallback = table.records[Int(entry.pointee.mro[index].raw)].fallback
				if fallback.isPresent {
					found = fallback
					break
				}
				index += 1
			}
		}

		TypeTable.cache(found, for: name, in: entry)
		return found
	}

	// Remembers what a name resolved to on a type, until the epoch moves.
	static func cache(_ found: MethodEntry, for name: Symbol, in entry: UnsafeMutablePointer<TypeRecord>) {
		// `Symbol.null` cannot be cached: its number marks an empty slot.
		guard name.id != 0 else {
			return
		}
		if entry.pointee.cache == nil || (entry.pointee.cacheCount + 1) * 2 > entry.pointee.cacheCapacity {
			TypeTable.growCache(of: entry)
		}
		if let cache = entry.pointee.cache {
			TypeTable.insert(MethodCacheSlot(symbol: name.id, entry: found), into: cache, capacity: entry.pointee.cacheCapacity)
			entry.pointee.cacheCount += 1
		}
	}

	static func insert(_ slot: MethodCacheSlot, into cache: UnsafeMutablePointer<MethodCacheSlot>, capacity: Int) {
		let mask = capacity - 1
		var position = Int(slot.symbol) & mask
		while cache[position].symbol != 0 {
			position = (position + 1) & mask
		}
		cache[position] = slot
	}

	static func growCache(of entry: UnsafeMutablePointer<TypeRecord>) {
		let oldCapacity = entry.pointee.cacheCapacity
		// Always a power of two: the probe sequence masks instead of dividing.
		let newCapacity = max(16, oldCapacity * 2)
		let grown = UnsafeMutablePointer<MethodCacheSlot>.allocate(capacity: newCapacity)
		grown.initialize(repeating: MethodCacheSlot(symbol: 0, entry: .absent), count: newCapacity)
		if let old = entry.pointee.cache {
			var position = 0
			while position < oldCapacity {
				if old[position].symbol != 0 {
					insert(old[position], into: grown, capacity: newCapacity)
				}
				position += 1
			}
			old.deallocate()
		}
		entry.pointee.cache = grown
		entry.pointee.cacheCapacity = newCapacity
	}

	// MARK: Roots

	// The root scanner of the table: type objects and the code objects of
	// methods are kept alive by the types that refer to them.
	static func scanRoots(_ context: UnsafeMutableRawPointer?, _ heap: inout Heap) {
		guard let context else {
			return
		}
		let table = context.assumingMemoryBound(to: TypeTableStorage.self).pointee
		var index = 1
		while index < table.count {
			let entry = table.records + index
			heap.markRoot(.object(entry.pointee.typeObject))
			if entry.pointee.fallback.kind == .code {
				heap.markRoot(.object(entry.pointee.fallback.code))
			}
			if entry.pointee.codeMethodCount > 0 {
				for method in entry.pointee.ownMethods.values where method.kind == .code {
					heap.markRoot(.object(method.code))
				}
			}
			if !entry.pointee.metaObject.isNull {
				heap.markRoot(.object(entry.pointee.metaObject))
			}
			if let info = entry.pointee.classInfo {
				ClassRecord.scanRoots(info, &heap)
			}
			if let info = entry.pointee.roleInfo {
				RoleRecord.scanRoots(info, &heap)
			}
			if let info = entry.pointee.subsetInfo, !info.pointee.refinement.isNull {
				heap.markRoot(.object(info.pointee.refinement))
			}
			index += 1
		}
		for version in table.versions.pointee.values where version.version.holdsReference {
			heap.markRoot(version.version)
		}
	}
}
