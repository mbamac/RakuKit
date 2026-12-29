// Slots outside an object that has no room for them.
//
// An object whose fields are read by their numbers (a hash, an array, a
// range, a closure) cannot move them to a cell of their own the way a row
// of slots does (`AttributeMark.relocated`), and a cell cannot grow. When a
// role with attributes is mixed into such an object in place, the slots of
// the attributes go to a cell the runtime keeps for the object
// (`AttributeMark.extended`). The cell has a field for every slot of the
// type, under the number the type gives the slot, so everything that reads
// a slot through `Runtime.slotHolder(of:)` finds it there; the fields in
// front of the first attribute stay unused.
//
// Nothing in the object refers to the cell. The table that says which cell
// belongs to which object lies beside the producers of sequences, and the
// scanner of those reports the cell of every object that is reached: a cell
// lives exactly as long as its owner, and what it holds may in turn be what
// keeps a producer or another owner alive, which is why the two share one
// round. The cell carries a payload whose end takes the entry out of the
// table, so an owner that is freed leaves nothing behind.

// What ties a cell of slots to its owner: the payload of the cell.
final class SlotExtensionLink {
	weak var registry: ProducerRegistry?
	// The place of the owner, and of the cell itself.
	let owner: UInt32
	var cell: UInt32 = 0

	init(registry: ProducerRegistry, owner: UInt32) {
		self.registry = registry
		self.owner = owner
	}

	deinit {
		// A cell that was replaced by a longer one is not the one the
		// table names any more.
		if let registry, registry.extensions[owner] == cell {
			registry.extensions[owner] = nil
		}
	}
}

// The Swift payload of a cell of slots. It has no copier: a heap that
// holds such a cell has no image.
struct SlotExtensionPayload {
	let link: SlotExtensionLink
}

extension ProducerRegistry {
	// The cell that holds the slots of an object marked as extended; the
	// object itself when the table has no cell for it (a copy somebody
	// made field by field, mark included).
	@inline(never)
	func slotExtension(of object: ObjRef) -> ObjRef {
		guard let cell = extensions[object.index] else {
			return object
		}
		return ObjRef(index: cell)
	}

	// Reports the cells of the owners that are marked. Returns true when
	// a cell was reported that had no mark before: what it holds has to
	// be traced, and may be an owner itself.
	func reportSlotExtensions(_ heap: inout Heap) -> Bool {
		if extensions.isEmpty {
			return false
		}
		var foundMore = false
		for (owner, cell) in extensions {
			let reference = ObjRef(index: cell)
			if heap.isMarked(ObjRef(index: owner)) && !heap.isMarked(reference) {
				heap.markReference(cell)
				foundMore = true
			}
		}
		return foundMore
	}
}

extension Runtime {
	/// Makes the kind of the cells of this file known to the heap. Called
	/// once, when the runtime is created, behind everything else of the
	/// core that registers a kind.
	mutating func installCoreSlotExtensions() {
		producers.extensionKind = heap.registerPayloadKind(SlotExtensionPayload.self)
	}

	// Gives an object a cell with room for every slot `type` has, and
	// carries over what its attributes hold now: from the object itself,
	// behind the fields of its form, or from the shorter cell it had.
	// The object keeps the type it has; the caller changes it. The object
	// is rooted by the caller. Returns the cell.
	@inline(never)
	mutating func extendSlots(of object: ObjRef, _ type: TypeID) -> ObjRef {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(object))
		let needed = max(types.slotCount(of: type), 1)
		let link = SlotExtensionLink(registry: producers, owner: object.index)
		let cell = heap.allocateWithPayload(
			type: .storage,
			payload: SlotExtensionPayload(link: link),
			kind: producers.extensionKind,
			fieldCount: needed
		)
		link.cell = cell.index
		let header = heap.header(of: object)
		let old = slotHolder(of: object)
		let held = Int(heap.header(of: old).fieldCount)
		var slot = 0
		if old.index == object.index {
			if header.payloadKind == .closure || header.payloadKind == .dispatcher {
				// What a routine holds is its code and what it closed
				// over, never an attribute.
				slot = held
			} else {
				// Behind the fields of the form, when the type has a
				// record that says where they end.
				slot = types.classInfo(header.typeID)?.pointee.firstSlot ?? held
			}
		}
		while slot < held && slot < needed {
			heap.setField(cell, slot, heap.field(old, slot))
			slot += 1
		}
		producers.extensions[object.index] = cell.index
		heap.setAux(of: object, to: heap.aux(of: object) | AttributeMark.extended)
		return cell
	}

	// Gives the copy of a routine the attributes of the original, as
	// `clone` copies them: every `Scalar` gets a copy of its own. Both
	// are rooted by the caller; `type` is the type the copy has or is
	// about to get.
	@inline(never)
	mutating func copySlotExtension(of source: ObjRef, to copy: ObjRef, _ type: TypeID) {
		let cell = extendSlots(of: copy, type)
		guard heap.aux(of: source) & AttributeMark.extended != 0 else {
			return
		}
		let old = slotHolder(of: source)
		guard old.index != source.index else {
			return
		}
		let count = min(Int(heap.header(of: old).fieldCount), Int(heap.header(of: cell).fieldCount))
		var slot = 0
		while slot < count {
			let content = heap.field(old, slot)
			if content.isContainer && heap.typeID(of: content) == .scalar {
				// The cell is reached through its owner, which is rooted.
				let container = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
				heap.setField(container, ScalarLayout.value, heap.field(content.ref, ScalarLayout.value))
				heap.setField(container, ScalarLayout.descriptor, heap.field(content.ref, ScalarLayout.descriptor))
				heap.setField(cell, slot, .container(container))
			} else {
				heap.setField(cell, slot, content)
			}
			slot += 1
		}
	}
}
