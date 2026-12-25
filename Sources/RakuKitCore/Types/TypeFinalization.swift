// Which types have instances to finalize.
//
// A type is flagged when it, or a type of its linearization, declares a
// method or a submethod under the name of the destroyer. The flag is set
// where the method is added, for the type and for every type that inherits
// from it, so it does not matter whether the method comes with the body of
// the class, from a role composed into it, with a mixin, or long after the
// class and its subclasses were made. A type defined later takes the flag
// from its linearization. A flag is never cleared: an instance of a type
// that lost the method is queued and then has nothing called on it.
//
// The flags are computed from the method tables alone, so no image of the
// table carries them: they are worked out again when an image is placed.

extension TypeTable {
	/// Tells the table under which name a destroyer is declared. Methods
	/// added before are not looked at again: whoever owns the table says
	/// the name before it defines the types of a program.
	///
	/// - Parameter name: The symbol of the method name.
	public mutating func setDestroyerName(_ name: Symbol) {
		storage.pointee.finalization.pointee.destroyName = name
	}

	/// Whether the instances of a type are finalized: the type or one it
	/// inherits from declares a destroyer.
	public func hasDestroyer(_ type: TypeID) -> Bool {
		guard isValid(type) else {
			return false
		}
		let state = storage.pointee.finalization
		return Int(type.raw) < state.pointee.typeCapacity && state.pointee.destroyTypes[Int(type.raw)] != 0
	}

	// Tells whether no instance of a type can have been made so far, so
	// that a collection need not look for one: the type is a class whose
	// number of slots nobody has asked for, and its instances are a row
	// of slots and nothing else.
	//
	// Only for such a class is the number of slots the question every
	// way of making an instance begins with. An object of a type the
	// runtime defines, or of a class that inherits from one, is made in
	// many places that never ask it, so such a type counts as having
	// instances from the start.
	func isDormant(_ type: TypeID) -> Bool {
		let entry = record(type)
		guard let info = entry.pointee.classInfo, !info.pointee.isLaidOut, info.pointee.firstSlot == 0, info.pointee.isInstantiable else {
			return false
		}
		var position = 1
		while position < entry.pointee.mroCount {
			let member = entry.pointee.mro[position]
			if member != .mu && member != .any && member != .cool {
				guard let parent = classInfo(member), parent.pointee.firstSlot == 0, parent.pointee.isInstantiable else {
					return false
				}
			}
			position += 1
		}
		return true
	}

	// The number of slots of a class was asked for the first time: when
	// the class is flagged, a collection looks for its instances from
	// now on.
	func noteInstances(of type: TypeID) {
		let state = storage.pointee.finalization
		let index = Int(type.raw)
		if state.pointee.flaggedTypes != 0 && index < state.pointee.typeCapacity && state.pointee.destroyTypes[index] == FinalizationState.dormant {
			FinalizationState.flag(state, index, isLive: true)
		}
	}

	// A type that was just defined has become a class. Its flag was set
	// when nothing told it from a type of the runtime; no instance of it
	// exists yet, so this is the one place where a flag goes back to
	// dormant.
	func settleFinalization(of type: TypeID) {
		let state = storage.pointee.finalization
		let index = Int(type.raw)
		if index < state.pointee.typeCapacity && state.pointee.destroyTypes[index] == FinalizationState.live && isDormant(type) {
			state.pointee.destroyTypes[index] = FinalizationState.dormant
			state.pointee.liveTypes -= 1
		}
	}

	// A new type, or one whose parents were replaced, takes the flag of
	// the types it inherits from; one that is flagged already is looked
	// at again, because what it inherits from decides whether instances
	// of it are looked for.
	func inheritFinalization(_ type: TypeID) {
		let state = storage.pointee.finalization
		FinalizationState.reserveTypes(state, storage.pointee.count)
		if state.pointee.flaggedTypes == 0 {
			return
		}
		let entry = record(type)
		var index = 0
		while index < entry.pointee.mroCount {
			if state.pointee.destroyTypes[Int(entry.pointee.mro[index].raw)] != 0 {
				FinalizationState.flag(state, Int(type.raw), isLive: !isDormant(type))
				return
			}
			index += 1
		}
	}

	// A destroyer was added to `type`: the type and every type that has
	// it in its linearization are flagged.
	func noteDestroyer(of type: TypeID) {
		let state = storage.pointee.finalization
		let count = storage.pointee.count
		let records = storage.pointee.records
		FinalizationState.reserveTypes(state, count)
		var index = 1
		while index < count {
			if state.pointee.destroyTypes[index] == 0 {
				let entry = records + index
				var position = 0
				while position < entry.pointee.mroCount {
					if entry.pointee.mro[position] == type {
						FinalizationState.flag(state, index, isLive: !isDormant(TypeID(raw: UInt32(index))))
						break
					}
					position += 1
				}
			}
			index += 1
		}
	}

	// Works the flags out from the method tables, for a table whose
	// records were just replaced. Nothing waits in the queue afterwards.
	func rebuildFinalization() {
		let state = storage.pointee.finalization
		let count = storage.pointee.count
		let records = storage.pointee.records
		let name = state.pointee.destroyName
		FinalizationState.reset(state)
		FinalizationState.reserveTypes(state, count)
		if name.id == 0 {
			return
		}
		// First the types that declare the method themselves, then the
		// types that inherit from one of those.
		var index = 1
		while index < count {
			let entry = records + index
			var declares = entry.pointee.ownMethods[name]?.kind == .code
			if !declares, let info = entry.pointee.classInfo {
				declares = info.pointee.submethods[name]?.kind == .code
			}
			if declares {
				// Marked with 2 so that the second pass tells a declaring
				// type from one flagged by inheritance.
				state.pointee.destroyTypes[index] = 2
			}
			index += 1
		}
		index = 1
		while index < count {
			let entry = records + index
			var position = 0
			var found = false
			while position < entry.pointee.mroCount && !found {
				found = state.pointee.destroyTypes[Int(entry.pointee.mro[position].raw)] == 2
				position += 1
			}
			if found && state.pointee.destroyTypes[index] == 0 {
				state.pointee.destroyTypes[index] = 1
			}
			index += 1
		}
		// The marks of the passes above give way to the flags proper.
		index = 1
		while index < count {
			if state.pointee.destroyTypes[index] != 0 {
				state.pointee.destroyTypes[index] = 0
				FinalizationState.flag(state, index, isLive: !isDormant(TypeID(raw: UInt32(index))))
			}
			index += 1
		}
	}
}
