// The image of a type table: every record as plain values, kept apart from
// the table, and the way to give another table the same records.
//
// The references in a record are numbers of granules and of types, which
// mean the same in every runtime that holds the same heap content, so an
// image is a copy of the values. What a record owns in unmanaged memory is
// made anew for every table; the method caches are left out, because a
// lookup fills them again.

// One record of an image.
struct TypeRecordImage {
	var name: String
	var parents: [TypeID]
	// The linearization and, behind it, the roles the type passes for.
	var conformances: [TypeID]
	var mroCount: Int
	var typeObject: ObjRef
	var ownMethods: [Symbol: MethodEntry]
	var ownMethodOrder: [Symbol]
	var codeMethodCount: Int
	var fallback: MethodEntry
	var metaObject: ObjRef
	var classInfo: ClassRecord?
	var roleInfo: RoleRecord?
	var subsetInfo: SubsetRecord?
}

// The records never change once the image is made: tables of several
// threads can be filled from one image at the same time.
final class TypeTableImage: @unchecked Sendable {
	// Record 0, which stands for no type, included.
	let records: [TypeRecordImage]
	let epoch: UInt64
	let classEpoch: UInt64
	// The versions the declarations of types named, by the number of the
	// type.
	let versions: [UInt32: TypeVersion]

	init(records: [TypeRecordImage], epoch: UInt64, classEpoch: UInt64, versions: [UInt32: TypeVersion]) {
		self.records = records
		self.epoch = epoch
		self.classEpoch = classEpoch
		self.versions = versions
	}
}

extension TypeTable {
	// Makes the image of the table as it is.
	func makeImage() -> TypeTableImage {
		let table = storage.pointee
		var records: [TypeRecordImage] = []
		records.reserveCapacity(table.count)
		var index = 0
		while index < table.count {
			let entry = table.records + index
			var conformances: [TypeID] = []
			conformances.reserveCapacity(entry.pointee.conformCount)
			var position = 0
			while position < entry.pointee.conformCount {
				conformances.append(entry.pointee.mro[position])
				position += 1
			}
			records.append(
				TypeRecordImage(
					name: entry.pointee.name,
					parents: entry.pointee.parents,
					conformances: conformances,
					mroCount: entry.pointee.mroCount,
					typeObject: entry.pointee.typeObject,
					ownMethods: entry.pointee.ownMethods,
					ownMethodOrder: entry.pointee.ownMethodOrder,
					codeMethodCount: entry.pointee.codeMethodCount,
					fallback: entry.pointee.fallback,
					metaObject: entry.pointee.metaObject,
					classInfo: entry.pointee.classInfo?.pointee,
					roleInfo: entry.pointee.roleInfo?.pointee,
					subsetInfo: entry.pointee.subsetInfo?.pointee
				))
			index += 1
		}
		return TypeTableImage(records: records, epoch: table.epoch, classEpoch: table.classEpoch, versions: table.versions.pointee)
	}

	// Replaces every record of the table by the records of an image. The
	// storage of the table stays where it is: the collector reaches the
	// table through its address.
	//
	// The layouts and construction plans the classes remember go along
	// with the epochs they were computed at, so they stay valid. The
	// method caches start empty.
	func place(_ image: TypeTableImage) {
		TypeTable.releaseRecords(storage.pointee)
		storage.pointee.count = 0
		if image.records.count > storage.pointee.capacity {
			storage.pointee.records.deallocate()
			storage.pointee.records = UnsafeMutablePointer<TypeRecord>.allocate(capacity: image.records.count)
			storage.pointee.capacity = image.records.count
		}
		var index = 0
		while index < image.records.count {
			let saved = image.records[index]
			let capacity = max(saved.conformances.count, 1)
			let mro = UnsafeMutablePointer<TypeID>.allocate(capacity: capacity)
			var position = 0
			while position < saved.conformances.count {
				mro[position] = saved.conformances[position]
				position += 1
			}
			var classInfo: UnsafeMutablePointer<ClassRecord>? = nil
			if let info = saved.classInfo {
				classInfo = UnsafeMutablePointer<ClassRecord>.allocate(capacity: 1)
				classInfo?.initialize(to: info)
			}
			var roleInfo: UnsafeMutablePointer<RoleRecord>? = nil
			if let info = saved.roleInfo {
				roleInfo = UnsafeMutablePointer<RoleRecord>.allocate(capacity: 1)
				roleInfo?.initialize(to: info)
			}
			var subsetInfo: UnsafeMutablePointer<SubsetRecord>? = nil
			if let info = saved.subsetInfo {
				subsetInfo = UnsafeMutablePointer<SubsetRecord>.allocate(capacity: 1)
				subsetInfo?.initialize(to: info)
			}
			(storage.pointee.records + index).initialize(
				to: TypeRecord(
					name: saved.name,
					parents: saved.parents,
					typeObject: saved.typeObject,
					mro: mro,
					mroCount: saved.mroCount,
					conformCount: saved.conformances.count,
					conformCapacity: capacity,
					ownMethods: saved.ownMethods,
					ownMethodOrder: saved.ownMethodOrder,
					codeMethodCount: saved.codeMethodCount,
					fallback: saved.fallback,
					cache: nil,
					cacheCapacity: 0,
					cacheCount: 0,
					cacheEpoch: 0,
					classInfo: classInfo,
					metaObject: saved.metaObject,
					roleInfo: roleInfo,
					subsetInfo: subsetInfo
				))
			index += 1
		}
		storage.pointee.count = image.records.count
		storage.pointee.epoch = image.epoch
		storage.pointee.classEpoch = image.classEpoch
		storage.pointee.versions.pointee = image.versions
		// Which classes have a class in use below them is not in the image
		// either: the linearizations say it. Before the flags of
		// finalization, which read the records only.
		rebuildHeirs()
		// Nor which classes have a type below them at all.
		rebuildDescendants()
		// The image holds no flags of finalization: the method tables it
		// brought say which types have a destroyer.
		rebuildFinalization()
		// Nor the number of attributes added late: the records say it.
		rebuildLateAttributes()
	}

	// The records by their meaning. Tables without an order of their own
	// are read in the order of their keys; what is computed from the rest
	// and remembered (method caches, layouts, construction plans) is
	// passed by.
	func digest(into hasher: inout StateHasher) {
		let table = storage.pointee
		hasher.combine(table.count)
		hasher.combine(table.epoch)
		hasher.combine(table.classEpoch)
		var index = 1
		while index < table.count {
			let entry = table.records + index
			hasher.combine(entry.pointee.name)
			TypeTable.digest(entry.pointee.parents, into: &hasher)
			hasher.combine(entry.pointee.mroCount)
			hasher.combine(entry.pointee.conformCount)
			var position = 0
			while position < entry.pointee.conformCount {
				hasher.combine(entry.pointee.mro[position].raw)
				position += 1
			}
			hasher.combine(entry.pointee.typeObject.index)
			hasher.combine(entry.pointee.metaObject.index)
			TypeTable.digest(entry.pointee.ownMethods, order: entry.pointee.ownMethodOrder, into: &hasher)
			hasher.combine(entry.pointee.codeMethodCount)
			hasher.combine(entry.pointee.fallback)
			if let info = entry.pointee.classInfo {
				hasher.combine(1)
				TypeTable.digest(info, into: &hasher)
			} else {
				hasher.combine(0)
			}
			if let info = entry.pointee.roleInfo {
				hasher.combine(1)
				TypeTable.digest(info, into: &hasher)
			} else {
				hasher.combine(0)
			}
			if let info = entry.pointee.subsetInfo {
				hasher.combine(1)
				hasher.combine(info.pointee.base.raw)
				hasher.combine(info.pointee.refinement.index)
			} else {
				hasher.combine(0)
			}
			index += 1
		}
		let versions = table.versions.pointee
		hasher.combine(versions.count)
		for type in versions.keys.sorted() {
			hasher.combine(type)
			if let version = versions[type] {
				hasher.combine(version.version)
				hasher.combine(version.authority)
				hasher.combine(version.api)
			}
		}
	}

	static func digest(_ types: [TypeID], into hasher: inout StateHasher) {
		hasher.combine(types.count)
		for type in types {
			hasher.combine(type.raw)
		}
	}

	static func digest(_ methods: [Symbol: MethodEntry], order: [Symbol], into hasher: inout StateHasher) {
		hasher.combine(order.count)
		for name in order {
			hasher.combine(name.id)
		}
		hasher.combine(methods.count)
		for name in methods.keys.sorted(by: { $0.id < $1.id }) {
			hasher.combine(name.id)
			hasher.combine(methods[name] ?? .absent)
		}
	}

	static func digest(_ info: UnsafeMutablePointer<ClassRecord>, into hasher: inout StateHasher) {
		hasher.combine(info.pointee.attributes.count)
		for attribute in info.pointee.attributes {
			hasher.combine(attribute.declaration.name)
			hasher.combine(Int(attribute.declaration.sigil.rawValue))
			hasher.combine(attribute.declaration.isPublic)
			hasher.combine(attribute.declaration.isRW)
			hasher.combine(Int(attribute.declaration.native.rawValue))
			hasher.combine(attribute.declaration.type.raw)
			hasher.combine(attribute.symbol.id)
			hasher.combine(attribute.descriptor.index)
			hasher.combine(attribute.freshDescriptor.index)
			hasher.combine(attribute.defaultThunk.index)
			hasher.combine(attribute.object.index)
			hasher.combine(attribute.sourceRole.raw)
			hasher.combine(attribute.containerType.index)
			hasher.combine(attribute.declaration.isReadonly)
			hasher.combine(Int(attribute.lateOrder))
			hasher.combine(attribute.isRequired)
			hasher.combine(attribute.requiredReason)
			hasher.combine(Int(attribute.declaration.definedness.rawValue))
			hasher.combine(attribute.delegatesAll)
			hasher.combine(Int(attribute.declaration.build.rawValue))
		}
		TypeTable.digest(info.pointee.submethods, order: info.pointee.submethodOrder, into: &hasher)
		hasher.combine(info.pointee.isComposed)
		hasher.combine(info.pointee.firstSlot)
		hasher.combine(info.pointee.isInstantiable)
		hasher.combine(Int(info.pointee.form.rawValue))
		hasher.combine(info.pointee.formBase.raw)
		TypeTable.digest(info.pointee.roles, into: &hasher)
		TypeTable.digest(info.pointee.composedRoles, into: &hasher)
		hasher.combine(info.pointee.memberRole.raw)
		hasher.combine(info.pointee.roleMethods.count)
		for method in info.pointee.roleMethods {
			hasher.combine(method.role.raw)
			hasher.combine(method.name.id)
			hasher.combine(method.code.index)
		}
		hasher.combine(info.pointee.roleAskers.count)
		for link in info.pointee.roleAskers {
			hasher.combine(link.role.raw)
			hasher.combine(link.asker.raw)
		}
		hasher.combine(info.pointee.tiedConstructors.count)
		for tied in info.pointee.tiedConstructors {
			hasher.combine(tied.name.id)
			hasher.combine(tied.first.index)
			hasher.combine(tied.code.index)
		}
		hasher.combine(info.pointee.punOf.raw)
		hasher.combine(info.pointee.mixinBase.raw)
		hasher.combine(info.pointee.metaOwner.raw)
		hasher.combine(info.pointee.isLaidOut)
		hasher.combine(Int(info.pointee.declarationState.rawValue))
		hasher.combine(info.pointee.isRW)
		hasher.combine(info.pointee.isHidden)
		TypeTable.digest(info.pointee.hides, into: &hasher)
		hasher.combine(info.pointee.lateMembers.count)
		for member in info.pointee.lateMembers {
			hasher.combine(Int(member.kind.rawValue))
			hasher.combine(member.name.id)
			hasher.combine(member.number)
			hasher.combine(member.code.index)
		}
		hasher.combine(info.pointee.privateMethods.count)
		for method in info.pointee.privateMethods {
			hasher.combine(method.name.id)
			hasher.combine(method.code.index)
			hasher.combine(method.role.raw)
			hasher.combine(method.isLate)
		}
		TypeTable.digest(info.pointee.trusted, into: &hasher)
		hasher.combine(info.pointee.trustsGlobal)
		hasher.combine(info.pointee.ignoresFallback)
		hasher.combine(Int(info.pointee.primitive))
	}

	static func digest(_ info: UnsafeMutablePointer<RoleRecord>, into hasher: inout StateHasher) {
		hasher.combine(info.pointee.group.raw)
		hasher.combine(info.pointee.arguments.count)
		for argument in info.pointee.arguments {
			hasher.combine(argument)
		}
		hasher.combine(info.pointee.dispatcher.index)
		hasher.combine(info.pointee.parameterizations.count)
		for key in info.pointee.parameterizations.keys.sorted() {
			hasher.combine(key)
			hasher.combine(info.pointee.parameterizations[key]?.raw ?? 0)
		}
		hasher.combine(info.pointee.pun.raw)
		hasher.combine(info.pointee.mixins.count)
		for key in info.pointee.mixins.keys.sorted() {
			hasher.combine(key)
			hasher.combine(info.pointee.mixins[key]?.raw ?? 0)
		}
		hasher.combine(info.pointee.bodyGeneration)
		TypeTable.digest(info.pointee.parents, into: &hasher)
		hasher.combine(info.pointee.parentVariants.count)
		for variant in info.pointee.parentVariants {
			hasher.combine(Int(variant.minimum))
			hasher.combine(Int(variant.maximum))
			hasher.combine(Int(variant.first))
			hasher.combine(Int(variant.count))
		}
		hasher.combine(info.pointee.facts != nil)
		if let facts = info.pointee.facts {
			hasher.combine(facts.given)
			TypeTable.digest(facts.givenOrigins, into: &hasher)
			hasher.combine(facts.required)
			hasher.combine(facts.attributes)
			hasher.combine(facts.multis)
			hasher.combine(facts.stubbedMultis)
			hasher.combine(facts.typeParameters)
		}
		TypeTable.digest(info.pointee.variants, into: &hasher)
		hasher.combine(Int(info.pointee.variantPlace))
		hasher.combine(info.pointee.lateMethods.count)
		for method in info.pointee.lateMethods {
			hasher.combine(Int(method.name.id))
			hasher.combine(method.code.index)
			hasher.combine(Int(method.place))
			hasher.combine(method.isMulti)
		}
		hasher.combine(info.pointee.namedArguments.count)
		for argument in info.pointee.namedArguments {
			hasher.combine(argument)
		}
		for name in info.pointee.argumentNames {
			hasher.combine(Int(name.id))
		}
	}
}
