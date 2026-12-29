// Roles mixed into the container of a variable or of an attribute.
//
// `$x.VAR` gives the cell of the variable as an object, and `does` on that
// object changes the cell itself: its type becomes the class of the mixin,
// and the attributes of the roles get their slots in a cell beside it
// (`SlotExtensions.swift`). The cell stays the container it was, because a
// container is told by the reference to it and not by its type: what is
// assigned to the variable later goes into the same cell, and `.VAR` of
// the variable finds the roles there. A cell nothing was mixed into is
// never looked at here.
//
// The container of an attribute is another one in every object. When the
// cell that got the roles is one `Attribute.container` handed out, it
// becomes the model of the attribute (the place of the type of an
// attribute declared `is Type`): the plan of construction of the class
// then has a step for the attribute, which gives every new object a cell
// of the type of the model that shares what the attributes of the roles
// hold with it. An attribute without a model has no such step.

extension Runtime {
	// Whether an object is a container cell seen as an object: what
	// `.VAR` of a `$` variable gives, with or without roles.
	func isContainerCell(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		return !header.isTypeObject && header.payloadKind == .null && types.isSubtype(header.typeID, of: .scalar)
			&& Int(header.fieldCount) >= ScalarLayout.fieldCount
	}

	// `applyMixin` for the cell of a container: see the top of the file.
	// The cell is rooted by the caller. `but`, which would need a second
	// cell nothing refers to, is refused.
	@inline(never)
	mutating func applyMixinToContainer(_ cell: Value, to type: TypeID, inPlace: Bool) throws(Raise) -> Value {
		guard inPlace else {
			throw raise(.notYetImplemented, "Mixing a role into a copy of a container not yet implemented. Sorry.")
		}
		if types.slotCount(of: type) != 0 {
			_ = extendSlots(of: cell.ref, type)
		}
		heap.headerPointer(Int(cell.ref.index)).pointee.typeID = type
		adoptContainerModel(cell.ref)
		return cell
	}

	// Makes a cell with roles the model of the attribute it was made
	// for, when it was made for one: the attribute whose containers start
	// with the descriptor the cell has. The class keeps the model alive.
	@inline(never)
	mutating func adoptContainerModel(_ cell: ObjRef) {
		let held = heap.field(cell, ScalarLayout.descriptor)
		guard held.isObject else {
			return
		}
		let descriptor = held.ref
		var number = 1
		while number < types.count {
			let type = TypeID(raw: UInt32(number))
			number += 1
			guard let info = types.classInfo(type) else {
				continue
			}
			var index = 0
			while index < info.pointee.attributes.count {
				let record = info.pointee.attributes[index]
				let sigil = record.declaration.sigil
				if sigil == .scalar || sigil == .code,
					record.descriptor.index == descriptor.index || record.freshDescriptor.index == descriptor.index,
					record.containerType.isNull || isContainerCell(.object(record.containerType))
				{
					info.pointee.attributes[index].containerType = cell
					types.classesChanged()
					return
				}
				index += 1
			}
		}
	}

	// Whether a container cell holds itself, seen as an object: the mark
	// of the model of an attribute declared with roles (`has $.x does
	// R`), and what a container made from that model holds until
	// something is assigned to it. Such a container reads as an object
	// of its own class, so the methods of the roles answer on what the
	// attribute gives, and nothing assigned to it later loses the roles.
	func containerHoldsItself(_ cell: ObjRef) -> Bool {
		let held = heap.field(cell, ScalarLayout.value)
		return held.isObject && held.ref.index == cell.index
	}

	// `has $.x does R`: makes the model of the containers of a `$`
	// attribute from the class made for `Scalar` and the roles. The
	// model holds itself, which tells it from a container a trait mixed
	// roles into: the containers made from it share nothing with it.
	@inline(never)
	mutating func setContainerRoles(_ mixed: TypeID, forAttribute index: Int, of owner: TypeID) throws(Raise) {
		guard let info = types.classInfo(owner), index >= 0, index < info.pointee.attributes.count,
			types.isSubtype(mixed, of: .scalar), mixed != .scalar
		else {
			throw fail(.invalidOperand, "The container of a '$' attribute is a Scalar with roles on it")
		}
		let fresh = info.pointee.attributes[index].freshDescriptor
		let start = fresh.isNull ? info.pointee.attributes[index].descriptor : fresh
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let cell = heap.keep(makeScalar(descriptor: start))
		if types.slotCount(of: mixed) != 0 {
			_ = extendSlots(of: cell.ref, mixed)
		}
		heap.headerPointer(Int(cell.ref.index)).pointee.typeID = mixed
		heap.setField(cell.ref, ScalarLayout.value, .object(cell.ref))
		// The record is asked for anew: the allocations above may have
		// moved the table.
		guard let record = types.classInfo(owner) else {
			return
		}
		record.pointee.attributes[index].containerType = cell.ref
		types.classesChanged()
		noteLateMember(.attribute, number: UInt32(index), in: owner)
	}

	// Whether an object is an array or a hash roles were mixed into in
	// place: what the model of the containers of an `@` or `%` attribute
	// is when a trait mixed a role into what `Attribute.container` gave.
	// A type object is none: that is the type of an attribute declared
	// `does R`, whose objects get the defaults of the role.
	func isMixedContainerModel(_ value: Value) -> Bool {
		guard value.isObject, !heap.header(of: value.ref).isTypeObject, heap.isList(value) || heap.isHash(value),
			let info = types.classInfo(heap.typeID(of: value))
		else {
			return false
		}
		return info.pointee.mixinBase != .null
	}

	// Makes an array or a hash with roles the model of the containers of
	// one attribute, when the attribute has none yet. The class keeps
	// the model alive.
	@inline(never)
	mutating func adoptContainerModel(_ model: ObjRef, forAttribute index: Int, of owner: TypeID) {
		guard let info = types.classInfo(owner), index >= 0, index < info.pointee.attributes.count,
			info.pointee.attributes[index].containerType.isNull
		else {
			return
		}
		let sigil = info.pointee.attributes[index].declaration.sigil
		guard sigil == .array || sigil == .hash else {
			return
		}
		info.pointee.attributes[index].containerType = model
		types.classesChanged()
	}

	// Gives a fresh object of the type of a model with roles the slots
	// of the roles as the model holds them: the attributes of the roles
	// are shared with the model, as those of a cell are
	// (`makeScalar(like:declaredBy:index:)`). Both lie in rooted memory.
	@inline(never)
	mutating func shareRoleSlots(of model: Value, with made: Value) throws(Raise) {
		guard made.isObject, heap.typeID(of: made) == heap.typeID(of: model) else {
			return
		}
		for member in types.mro(of: heap.typeID(of: model)) {
			guard let info = types.classInfo(member), info.pointee.mixinBase != .null else {
				continue
			}
			let count = info.pointee.attributes.count
			var index = 0
			while index < count {
				let source = try attributeSlot(model, member, index)
				let held = heap.field(source.holder, source.slot)
				let target = try attributeSlot(made, member, index)
				heap.setField(target.holder, target.slot, held)
				index += 1
			}
		}
	}

	// A new container for an attribute whose model is a cell with roles:
	// of the type of the model, with the descriptor a container of the
	// attribute starts with, and with the slots of the roles holding
	// what those of the model hold. The model is kept alive by its
	// class. Returns the container; not rooted.
	@inline(never)
	mutating func makeScalar(like model: ObjRef, declaredBy owner: TypeID, index: Int) -> Value {
		var start = heap.field(model, ScalarLayout.descriptor).ref
		if let info = types.classInfo(owner), index < info.pointee.attributes.count {
			let fresh = info.pointee.attributes[index].freshDescriptor
			start = fresh.isNull ? info.pointee.attributes[index].descriptor : fresh
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let made = heap.keep(makeScalar(descriptor: start))
		let type = heap.header(of: model).typeID
		if containerHoldsItself(model) {
			// The model of an attribute declared with the roles: the
			// container gets slots of its own for what the roles
			// brought, and reads as itself until something is assigned.
			if types.slotCount(of: type) != 0 {
				_ = extendSlots(of: made.ref, type)
			}
			heap.setField(made.ref, ScalarLayout.value, .object(made.ref))
		} else if heap.aux(of: model) & AttributeMark.extended != 0 {
			let source = slotHolder(of: model)
			let cell = extendSlots(of: made.ref, type)
			let count = min(Int(heap.header(of: source).fieldCount), Int(heap.header(of: cell).fieldCount))
			var slot = 0
			while slot < count {
				heap.setField(cell, slot, heap.field(source, slot))
				slot += 1
			}
		}
		heap.headerPointer(Int(made.ref.index)).pointee.typeID = type
		return made
	}
}
