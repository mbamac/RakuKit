// `Stash`: what a package holds, as a value (`A::`, `A.WHO`).
//
// The variables and routines of packages live in one table of the runtime,
// each under its full name (`$A::x`, `&A::foo`), because that is how code
// names them and the compiler resolves such a name once, to the container.
// A `Stash` is a view of that table for one package: a hash of a type of
// its own whose keys are the names as the package knows them, sigil
// included (`$x`, `&foo`), and whose slots are the very containers of the
// table. Types declared inside the package are there under their short
// names.
//
// **One per package.** The `Stash` of a package is made the first time it
// is asked for and is the same object from then on.
//
// **Kept up on asking.** Every `WHO` brings the `Stash` up to what the
// table holds at that moment, which costs a walk over the table; nothing
// is paid when a variable is created or used. A `Stash` kept in a variable
// therefore does not see what was created after it was last asked for, and
// a key stored into it creates no variable of the package.

extension Runtime {
	/// The name of the type of the objects ``stash(ofPackage:)`` gives.
	public static let stashTypeName = "Stash"

	/// The `Stash` of a package: the same object every time, brought up to
	/// the variables, routines and types the package holds now.
	///
	/// - Parameter name: The full name of the package (`A`, `A::B`). It
	///   does not have to be declared: a package exists as soon as
	///   something in it does.
	/// - Returns: The `Stash`; the runtime keeps it alive.
	public mutating func stash(ofPackage name: String) -> Value {
		let symbol = symbols.intern(name)
		let stash: Value
		if let slot = stashes[symbol] {
			stash = heap.permanentRoot(slot)
		} else {
			let type = findType(named: Runtime.stashTypeName) ?? .hash
			stash = makeHash(type: type)
			stashes[symbol] = heap.addPermanentRoot(stash)
		}
		let prefix = name + "::"
		var found: [(key: String, slot: Value)] = []
		for (global, slot) in globals {
			let full = symbols.name(of: global)
			guard let sigil = full.first else {
				continue
			}
			guard sigil == "$" || sigil == "@" || sigil == "%" || sigil == "&" else {
				// A name without a sigil: a constant of the package,
				// kept among the variables under its bare name.
				// A name that was only asked about holds nothing.
				if let short = Runtime.shortName(Substring(full), inPackage: prefix), heap.isDefined(heap.permanentRoot(slot)) {
					found.append((key: short, slot: heap.permanentRoot(slot)))
				}
				continue
			}
			guard let short = Runtime.shortName(full.dropFirst(), inPackage: prefix) else {
				continue
			}
			found.append((key: String(sigil) + short, slot: heap.permanentRoot(slot)))
		}
		var raw: UInt32 = 1
		while types.isValid(TypeID(raw: raw)) {
			let type = TypeID(raw: raw)
			raw += 1
			guard let short = Runtime.shortName(Substring(types.name(of: type)), inPackage: prefix) else {
				continue
			}
			let object = types.typeObject(of: type)
			if !object.isNull {
				found.append((key: short, slot: .object(object)))
			}
		}
		// The table has no order; the keys are to come out the same way
		// every time the program runs.
		found.sort { $0.key < $1.key }
		for entry in found {
			// Everything stored is alive through the table of variables or
			// that of types. A key that is there already gets the slot
			// anew: a variable may have been made again since.
			hashBind(stash.ref, key: entry.key, entry.slot)
		}
		return stash
	}

	// The name a package knows one of its own things under: what follows
	// the prefix (`A::`), when the full name starts with it and names
	// nothing of a package further inside; nil otherwise.
	static func shortName(_ full: Substring, inPackage prefix: String) -> String? {
		guard full.hasPrefix(prefix) else {
			return nil
		}
		let short = full.dropFirst(prefix.count)
		if short.isEmpty {
			return nil
		}
		var previous: Character = " "
		for character in short {
			if character == ":" && previous == ":" {
				return nil
			}
			previous = character
		}
		return String(short)
	}

	/// Installs the type and the method of this file. Called once, when
	/// the runtime is created.
	mutating func installCoreStashes() {
		if findType(named: Runtime.stashTypeName) == nil {
			guard (try? defineType(name: Runtime.stashTypeName, parents: [.hash])) != nil else {
				fatalError("RakuKit: the type Stash cannot be defined")
			}
		}
		addMethod("WHO", to: .mu, CoreStashes.muWho)
	}
}

enum CoreStashes {
	// `Mu.WHO`: the `Stash` of the package the invocant's type is.
	static func muWho(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "WHO")
		let invocant = runtime.heap.decont(arguments[0])
		if invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject, type == runtime.findType(named: Runtime.stashTypeName) {
			// The table of a package, which is what stands for a package
			// that is no type: the package it is the table of.
			return invocant
		}
		var name = runtime.types.name(of: type)
		if let owner = runtime.enumeration(of: type) {
			// An enumeration calls itself by its name as written, and
			// keeps its keys under its name with the packages around it
			// (`module M { enum E … }`: `M::E::key`).
			let path = runtime.enumerationPath(of: owner)
			if !path.isEmpty {
				name = path
			}
		}
		return runtime.stash(ofPackage: name)
	}
}
