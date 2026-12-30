// `Stash`: what a package holds, as a value (`A::`, `A.WHO`).
//
// A `Stash` is a hash of a type of its own, one per package and the same
// object every time it is asked for. Its keys are the names as the package
// knows them, sigil included (`$x`, `&foo`), and its slots are the very
// containers of the variables; types declared inside the package are there
// under their short names.
//
// **Two ways to one variable.** Code names a variable of a package by its
// full name (`$A::x`), and the compiler resolves such a name once, to the
// container, through the table of the runtime that knows every variable by
// its full name. The `Stash` holds the same container under the short
// name. Whatever is stored through either way lands in that one container.
//
// **The `Stash` decides.** A program can also change which container a
// name stands for, and it can do so behind the back of the table: bind a
// key of the `Stash`, remove one, store under a key that did not exist.
// The two are brought together whenever one is asked about a name
// (`settleVariable`): what the `Stash` holds under a key is the variable,
// the table follows, and a key that was in the `Stash` and no longer is
// makes the table forget the variable. This happens when the `Stash` is
// asked for, and when a variable is looked up by its full name
// (`globalVariable(_:)`), which is when code is compiled or a name is
// resolved while the program runs; it costs nothing where a compiled
// name is used.
//
// **What code already compiled holds.** A container that was resolved
// before a key was bound or removed stays where it was resolved to. The
// compiler therefore looks a name up each time it is used wherever the
// unit itself binds or removes it (`packageVariableRoutineName`).
//
// **Which keys were there.** To tell a key that was removed from one that
// has not been shown yet, each `Stash` has a second, plain hash beside it
// with the keys it has been given. A variable enters the `Stash` when it
// is made, when the `Stash` is asked for, or when it is declared.

extension Runtime {
	/// The name of the type of the objects ``stash(ofPackage:)`` gives.
	public static let stashTypeName = "Stash"

	/// The name of the package a name without a package belongs to.
	public static let globalPackageName = "GLOBAL"

	// What follows the name of a package in the name the hash of the keys
	// its `Stash` has been given is kept under. No package has a space in
	// its name.
	static let shownKeysSuffix = " keys shown"

	/// The name of the routine that gives a variable of a package by its
	/// full name each time it is called, made when nothing has made it
	/// yet. One argument: the symbol of the full name with its sigil
	/// (`$A::x`; `$x` for one of `GLOBAL`), as an `Int`. A second
	/// argument, whatever it is, says that the caller stores into the
	/// variable: the package shows it from then on. No program can write
	/// the name.
	public static let packageVariableRoutineName = "variable of a package"

	/// The name of the routine that binds a variable of a package. Two
	/// arguments: the symbol of the full name with its sigil, as an `Int`,
	/// and what the name stands for from now on, as it is. Gives the
	/// second argument. No program can write the name.
	public static let bindPackageVariableRoutineName = "bind a variable of a package"

	/// The name of the routine that removes a variable of a package. One
	/// argument: the symbol of the full name with its sigil, as an `Int`.
	/// Gives what the variable held, and the type object of `Any` when
	/// there was none. No program can write the name.
	public static let removePackageVariableRoutineName = "remove a variable of a package"

	/// The name of the routine that says whether a package has a variable.
	/// One argument: the symbol of the full name with its sigil, as an
	/// `Int`. Asking makes nothing. No program can write the name.
	public static let packageVariableExistsRoutineName = "whether a package has a variable"

	/// Takes the full name of a variable apart: the package and the name
	/// the package knows the variable under, sigil included.
	///
	/// - Parameter full: The name a variable is kept under (`$A::B::x`,
	///   `&f`, `A::K` for a constant).
	/// - Returns: The parts (`A::B` and `$x`; `GLOBAL` and `&f`; `A` and
	///   `K`); nil for a name no package shows: one with a space or a
	///   vertical bar in it, which no program can write and which stands
	///   for something kept on the program's behalf, and one without both
	///   a sigil and a package.
	public static func packageAndKey(ofVariable full: String) -> (package: String, key: String)? {
		guard let first = full.unicodeScalars.first else {
			return nil
		}
		let hasSigil = first == "$" || first == "@" || first == "%" || first == "&"
		let body = hasSigil ? full.dropFirst() : Substring(full)
		// Where the last pair of colons ends.
		var cut: Substring.Index? = nil
		var previous: Character = " "
		var index = body.startIndex
		while index < body.endIndex {
			let character = body[index]
			if character == " " || character == "|" {
				return nil
			}
			if character == ":" && previous == ":" {
				cut = index
				previous = " "
			} else {
				previous = character
			}
			index = body.index(after: index)
		}
		guard let cut else {
			return hasSigil && !body.isEmpty ? (package: Runtime.globalPackageName, key: full) : nil
		}
		let package = body[..<body.index(before: cut)]
		let short = body[body.index(after: cut)...]
		guard !package.isEmpty, !short.isEmpty else {
			return nil
		}
		return (package: String(package), key: hasSigil ? String(first) + short : String(short))
	}

	/// The full name of a variable of a package: the reverse of
	/// ``packageAndKey(ofVariable:)``.
	///
	/// - Parameters:
	///   - key: The name as the package knows it, sigil included.
	///   - package: The full name of the package.
	public static func variableName(_ key: String, inPackage package: String) -> String {
		if package == Runtime.globalPackageName {
			return key
		}
		guard let first = key.unicodeScalars.first, first == "$" || first == "@" || first == "%" || first == "&" else {
			return package + "::" + key
		}
		return String(first) + package + "::" + key.dropFirst()
	}

	// The `Stash` of a package as it is, made empty when the package has
	// none yet; the runtime keeps it alive. Nothing is brought up to date.
	mutating func stashObject(ofPackage name: String) -> Value {
		let symbol = symbols.intern(name)
		if let slot = stashes[symbol] {
			return heap.permanentRoot(slot)
		}
		let type = findType(named: Runtime.stashTypeName) ?? .hash
		let stash = makeHash(type: type)
		stashes[symbol] = heap.addPermanentRoot(stash)
		// A `Stash` made anew has been given no key, whatever one of the
		// same package before it was given.
		let shown = symbols.intern(name + Runtime.shownKeysSuffix)
		if let slot = stashes[shown] {
			// What stays are the names that were only named in the
			// source: they have not been given either.
			let kept = heap.permanentRoot(slot)
			if kept.isObject, heap.isHash(kept) {
				var given: [String] = []
				var entry = 0
				let count = heap.hashEntryCount(kept.ref)
				while entry < count {
					let key = heap.hashEntryKey(kept.ref, entry)
					entry += 1
					if !key.isAbsent, heap.isStr(key), hashFind(kept.ref, heap.string(of: key)) != .bool(false) {
						given.append(heap.string(of: key))
					}
				}
				for key in given {
					_ = hashDelete(kept.ref, key)
				}
			} else {
				heap.setPermanentRoot(slot, to: makeHash())
			}
		}
		return stash
	}

	// The hash of the keys the `Stash` of a package has been given, made
	// when there is none; the runtime keeps it alive.
	mutating func shownKeys(ofPackage name: String) -> Value {
		let symbol = symbols.intern(name + Runtime.shownKeysSuffix)
		if let slot = stashes[symbol] {
			return heap.permanentRoot(slot)
		}
		let shown = makeHash()
		stashes[symbol] = heap.addPermanentRoot(shown)
		return shown
	}

	// Whether a slot of a `Stash` can be the variable of a key as it is:
	// a container for `$` and `&`, an array for `@`, a hash for `%`.
	func isVariableStorage(_ slot: Value, forKey key: String) -> Bool {
		switch key.unicodeScalars.first {
		case "@":
			return slot.isObject && heap.isArray(slot)
		case "%":
			return slot.isObject && heap.isHash(slot)
		default:
			return slot.isContainer
		}
	}

	// Brings the table of variables and a `Stash` together for one name.
	//
	// - Parameters:
	//   - key: The name as the package knows it, with its sigil.
	//   - symbol: The full name, as the table of variables knows it.
	//   - stash: The `Stash` of the package.
	//   - shown: The hash of the keys the `Stash` has been given.
	// - Returns: The variable, which the table and the `Stash` now both
	//   hold; nil when the package has none under the name, also when it
	//   had one that was removed from the `Stash`.
	//   - asMention: The question comes from code that only names the
	//     variable, or from a listing of the package: a variable that
	//     has only been named so far stays out of the `Stash`. Any other
	//     question (a declaration, a binding) makes it one the package
	//     shows.
	@inline(never)
	mutating func settleVariable(_ key: String, _ symbol: Symbol, of stash: ObjRef, shown: ObjRef, asMention: Bool = false) -> Value? {
		let found = hashFind(stash, key)
		if found.isAbsent {
			guard let slot = globals[symbol] else {
				return nil
			}
			let mark = hashFind(shown, key)
			if mark == .bool(false) {
				// Only named in the source so far. It becomes a variable
				// the package shows once something was stored in it.
				let held = heap.permanentRoot(slot)
				if asMention && holdsNothing(held) {
					return held
				}
			} else if !mark.isAbsent {
				// The key was there and was removed: the variable is gone.
				globals[symbol] = nil
				heap.removePermanentRoot(slot)
				_ = hashDelete(shown, key)
				return nil
			}
			let held = heap.permanentRoot(slot)
			hashBind(stash, key: key, held)
			hashBind(shown, key: key, .bool(true))
			return held
		}
		if let slot = globals[symbol] {
			let held = heap.permanentRoot(slot)
			if held == found {
				hashBind(shown, key: key, .bool(true))
				return held
			}
			if isVariableStorage(found, forKey: key) {
				// The key was bound to another container.
				heap.setPermanentRoot(slot, to: found)
				hashBind(shown, key: key, .bool(true))
				return found
			}
			// A value stored under the key as it is: the variable takes
			// it and stays the variable.
			if held.isContainer {
				do {
					try assign(found, to: held)
				} catch {
					clearPendingFailure()
				}
			}
			hashBind(stash, key: key, held)
			hashBind(shown, key: key, .bool(true))
			return held
		}
		// A key the `Stash` was given directly: a variable from now on.
		var storage = found
		if !isVariableStorage(found, forKey: key) {
			guard let sigil = key.unicodeScalars.first, sigil == "$" || sigil == "&" else {
				// No array and no hash: whoever names the variable makes
				// one, which takes the place of what is there.
				return nil
			}
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: key)
			heap.protect(.object(descriptor))
			storage = heap.keep(makeScalar(descriptor: descriptor))
			do {
				try assign(found, to: storage)
			} catch {
				clearPendingFailure()
			}
			hashBind(stash, key: key, storage)
		}
		globals[symbol] = heap.addPermanentRoot(storage)
		hashBind(shown, key: key, .bool(true))
		return storage
	}

	// What `settleVariable` gives for a variable named in full, when its
	// package has a `Stash`; nil when the package has none, and then the
	// table of variables alone knows the variable.
	@inline(never)
	mutating func settledPackageVariable(_ name: String, _ symbol: Symbol, asMention: Bool = false) -> Value? {
		guard let parts = Runtime.packageAndKey(ofVariable: name), let package = symbols.lookup(parts.package),
			let slot = stashes[package]
		else {
			return nil
		}
		let stash = heap.permanentRoot(slot)
		guard stash.isObject, heap.isHash(stash) else {
			return nil
		}
		let shown = shownKeys(ofPackage: parts.package)
		return settleVariable(parts.key, symbol, of: stash.ref, shown: shown.ref, asMention: asMention)
	}

	// Whether the storage of a variable holds nothing: a container
	// without a defined value, an array or a hash without elements.
	func holdsNothing(_ storage: Value) -> Bool {
		if storage.isContainer {
			return !heap.isDefined(heap.decont(storage))
		}
		guard storage.isObject else {
			return false
		}
		if heap.isHash(storage) {
			return heap.hashEntryCount(storage.ref) == 0
		}
		if heap.isArray(storage) {
			return heap.reifiedCount(storage.ref) == 0
		}
		return false
	}

	/// Whether a variable has only been named in the source so far and
	/// holds nothing: no package shows such a variable. Asking makes
	/// nothing.
	///
	/// - Parameter name: The full name with its sigil.
	public func isOnlyMentioned(_ name: String) -> Bool {
		guard let symbol = symbols.lookup(name), let slot = globals[symbol], let parts = Runtime.packageAndKey(ofVariable: name),
			let marks = symbols.lookup(parts.package + Runtime.shownKeysSuffix), let held = stashes[marks]
		else {
			return false
		}
		let shown = heap.permanentRoot(held)
		guard shown.isObject, heap.isHash(shown), hashFind(shown.ref, parts.key) == .bool(false) else {
			return false
		}
		return holdsNothing(heap.permanentRoot(slot))
	}

	/// The variable of a package for code that only names it
	/// (`$Foo::x` where nothing declares the variable): made when there
	/// is none, like ``globalVariable(_:)``, but kept out of what the
	/// package shows (its `Stash`, `:exists`) for as long as it holds
	/// nothing and nothing declares or binds it. The name alone makes no
	/// variable a program can find.
	///
	/// - Parameter name: The full name with its sigil.
	/// - Returns: The variable; the runtime keeps it alive.
	public mutating func mentionedPackageVariable(_ name: String) -> Value {
		let symbol = symbols.intern(name)
		if !stashes.isEmpty, let settled = settledPackageVariable(name, symbol, asMention: true) {
			return settled
		}
		if let slot = globals[symbol] {
			return heap.permanentRoot(slot)
		}
		guard let parts = Runtime.packageAndKey(ofVariable: name) else {
			return globalVariable(name)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let descriptor = makeDescriptor(constraint: .mu, defaultValue: .object(core.anyObject), name: name)
		heap.protect(.object(descriptor))
		let storage: Value
		if name.hasPrefix("@") {
			storage = makeArray(descriptor: descriptor)
		} else if name.hasPrefix("%") {
			storage = makeHash(descriptor: descriptor)
		} else {
			storage = makeScalar(descriptor: descriptor)
		}
		globals[symbol] = heap.addPermanentRoot(storage)
		// The mark lies with the keys the `Stash` has been given: a key
		// with `False` has been named and not shown.
		let shown = shownKeys(ofPackage: parts.package)
		hashBind(shown.ref, key: parts.key, .bool(false))
		return storage
	}

	/// Says of a variable of a package that it is declared: a variable
	/// that was only named until now is one the package shows from here
	/// on, whatever it holds.
	///
	/// - Parameter name: The full name with its sigil.
	public mutating func confirmPackageVariable(_ name: String) {
		guard let parts = Runtime.packageAndKey(ofVariable: name),
			let marks = symbols.lookup(parts.package + Runtime.shownKeysSuffix), let held = stashes[marks]
		else {
			return
		}
		let shown = heap.permanentRoot(held)
		if shown.isObject, heap.isHash(shown), hashFind(shown.ref, parts.key) == .bool(false) {
			_ = hashDelete(shown.ref, parts.key)
		}
	}

	// Gives the `Stash` of a package, when it has one, a variable that
	// was just made or bound under its full name. `variable` lies in
	// rooted memory.
	@inline(never)
	mutating func showPackageVariable(_ name: String, _ variable: Value) {
		guard let parts = Runtime.packageAndKey(ofVariable: name), let package = symbols.lookup(parts.package),
			let slot = stashes[package]
		else {
			return
		}
		let stash = heap.permanentRoot(slot)
		guard stash.isObject, heap.isHash(stash) else {
			return
		}
		let shown = shownKeys(ofPackage: parts.package)
		hashBind(stash.ref, key: parts.key, variable)
		hashBind(shown.ref, key: parts.key, .bool(true))
	}

	/// Binds a variable of a package: the name stands for `value` from
	/// now on, in the table of variables and in the `Stash` of the
	/// package. Code that resolved the name earlier keeps what it
	/// resolved to.
	///
	/// - Parameters:
	///   - name: The full name with its sigil.
	///   - value: What to bind, as it is, in rooted memory: a container
	///     makes the name that variable.
	public mutating func bindPackageVariable(_ name: String, to value: Value) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let bound = heap.keep(boundElement(value))
		let symbol = symbols.intern(name)
		if let slot = globals[symbol] {
			heap.setPermanentRoot(slot, to: bound)
		} else {
			globals[symbol] = heap.addPermanentRoot(bound)
		}
		guard let parts = Runtime.packageAndKey(ofVariable: name) else {
			return
		}
		// The package shows the name even when what is bound holds
		// nothing yet.
		let stash = stashObject(ofPackage: parts.package)
		let shown = shownKeys(ofPackage: parts.package)
		hashBind(stash.ref, key: parts.key, bound)
		hashBind(shown.ref, key: parts.key, .bool(true))
	}

	/// Removes a variable of a package from the table of variables and
	/// from the `Stash` of the package. Code that resolved the name
	/// earlier keeps the container.
	///
	/// - Parameter name: The full name with its sigil.
	/// - Returns: What the name stood for, not rooted; ``Value/absent``
	///   when the package had no such variable.
	public mutating func removePackageVariable(_ name: String) -> Value {
		let symbol = symbols.intern(name)
		var removed = Value.absent
		if !stashes.isEmpty, let settled = settledPackageVariable(name, symbol) {
			removed = settled
		} else if let slot = globals[symbol] {
			removed = heap.permanentRoot(slot)
		}
		if let slot = globals.removeValue(forKey: symbol) {
			heap.removePermanentRoot(slot)
		}
		if let parts = Runtime.packageAndKey(ofVariable: name), let package = symbols.lookup(parts.package),
			let slot = stashes[package]
		{
			let stash = heap.permanentRoot(slot)
			if stash.isObject, heap.isHash(stash) {
				_ = hashDelete(stash.ref, parts.key)
				let shown = shownKeys(ofPackage: parts.package)
				_ = hashDelete(shown.ref, parts.key)
			}
		}
		return removed
	}

	/// Whether a package has a variable under a full name. Asking makes
	/// nothing.
	///
	/// - Parameter name: The full name with its sigil.
	public mutating func hasPackageVariable(_ name: String) -> Bool {
		guard let symbol = symbols.lookup(name) else {
			return false
		}
		if !stashes.isEmpty, isOnlyMentioned(name) {
			return false
		}
		if !stashes.isEmpty, settledPackageVariable(name, symbol, asMention: true) != nil {
			return true
		}
		return globals[symbol] != nil
	}

	/// Whether anything is known of a package: it has a `Stash`, or a
	/// variable or a type is kept under a name that starts with its own.
	/// A package exists as soon as something in it does.
	///
	/// - Parameter name: The full name of the package (`A::B`).
	public func isKnownPackage(_ name: String) -> Bool {
		if let symbol = symbols.lookup(name), stashes[symbol] != nil {
			return true
		}
		let prefix = name + "::"
		for global in globals.keys {
			let full = symbols.name(of: global)
			guard let first = full.unicodeScalars.first else {
				continue
			}
			let hasSigil = first == "$" || first == "@" || first == "%" || first == "&"
			if (hasSigil ? full.dropFirst() : Substring(full)).hasPrefix(prefix) {
				return true
			}
		}
		for known in types.namedTypes where known.name.hasPrefix(prefix) {
			return true
		}
		return false
	}

	/// The `Stash` of a package: the same object every time, brought
	/// together with the variables the package has and given the types
	/// declared in it.
	///
	/// - Parameter name: The full name of the package (`A`, `A::B`,
	///   `GLOBAL`). It does not have to be declared: a package exists as
	///   soon as something in it does.
	/// - Returns: The `Stash`; the runtime keeps it alive.
	public mutating func stash(ofPackage name: String) -> Value {
		let stash = stashObject(ofPackage: name)
		let shown = shownKeys(ofPackage: name)
		var variables: [(key: String, symbol: Symbol)] = []
		var constants: [(key: String, slot: Value)] = []
		// The packages directly inside this one that exist because
		// something in them does.
		var inner: Set<String> = []
		let isGlobal = name == Runtime.globalPackageName
		let prefix = name + "::"
		for (global, slot) in globals {
			guard let parts = Runtime.packageAndKey(ofVariable: symbols.name(of: global)) else {
				continue
			}
			guard parts.package == name else {
				if isGlobal {
					inner.insert(String(parts.package.prefix(while: { $0 != ":" })))
				} else if parts.package.hasPrefix(prefix) {
					inner.insert(String(parts.package.dropFirst(prefix.count).prefix(while: { $0 != ":" })))
				}
				continue
			}
			guard let sigil = parts.key.unicodeScalars.first, sigil == "$" || sigil == "@" || sigil == "%" || sigil == "&" else {
				// A name without a sigil: a constant of the package,
				// kept among the variables under its bare name. A name
				// that was only asked about holds nothing.
				if heap.isDefined(heap.permanentRoot(slot)) {
					constants.append((key: parts.key, slot: heap.permanentRoot(slot)))
				}
				continue
			}
			variables.append((key: parts.key, symbol: global))
		}
		// The table has no order; the keys are to come out the same way
		// every time the program runs.
		variables.sort { $0.key < $1.key }
		constants.sort { $0.key < $1.key }
		for entry in variables {
			// Listing the package declares nothing: a variable that
			// was only named stays out.
			_ = settleVariable(entry.key, entry.symbol, of: stash.ref, shown: shown.ref, asMention: true)
		}
		for entry in constants where hashFind(stash.ref, entry.key).isAbsent {
			hashBind(stash.ref, key: entry.key, entry.slot)
		}
		// The keys the `Stash` was given directly become variables.
		var given: [String] = []
		var entry = 0
		let count = heap.hashEntryCount(stash.ref)
		while entry < count {
			let key = heap.hashEntryKey(stash.ref, entry)
			entry += 1
			guard !key.isAbsent, heap.isStr(key) else {
				continue
			}
			let text = heap.string(of: key)
			if let sigil = text.unicodeScalars.first, sigil == "$" || sigil == "@" || sigil == "%" || sigil == "&" {
				given.append(text)
			}
		}
		for key in given {
			let symbol = symbols.intern(Runtime.variableName(key, inPackage: name))
			if globals[symbol] == nil {
				_ = settleVariable(key, symbol, of: stash.ref, shown: shown.ref)
			}
		}
		var found: [(key: String, slot: Value)] = []
		var raw: UInt32 = 1
		// The types of the outermost package are found by their names,
		// which is where the library keeps its own as well: they are not
		// listed.
		while !isGlobal && types.isValid(TypeID(raw: raw)) {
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
		found.sort { $0.key < $1.key }
		for entry in found where hashFind(stash.ref, entry.key).isAbsent {
			// Alive through the table of types. A key that is there
			// stays what the program made it.
			hashBind(stash.ref, key: entry.key, entry.slot)
		}
		for child in inner.sorted() where !child.isEmpty && hashFind(stash.ref, child).isAbsent {
			let full = isGlobal ? child : prefix + child
			var type = findType(named: full) ?? .null
			if type == .null || type == .storage {
				do {
					type = try packageObjectType(named: full)
				} catch {
					clearPendingFailure()
					continue
				}
			}
			let object = types.typeObject(of: type)
			if !object.isNull {
				hashBind(stash.ref, key: child, .object(object))
			}
		}
		if !isGlobal {
			bindEnumerationKeys(ofPackage: name, into: stash.ref)
		}
		return stash
	}

	// The keys of an enumeration are names of its package, also a key no
	// program can write behind the name of the enumeration (`'b c'`,
	// `'+'`): each is put into the table, which is kept alive by the
	// runtime, unless the table has the key already.
	mutating func bindEnumerationKeys(ofPackage name: String, into stash: ObjRef) {
		var owner = findType(named: name)
		if owner == nil || enumerationRecord(owner ?? .null) == nil {
			// An enumeration calls itself by its name as written.
			owner = nil
			if let written = CoreWalkedNames.parts(of: name).last {
				owner = findType(named: written)
			}
		}
		guard let owner, owner != .null, enumerationRecord(owner) != nil, enumerationPath(of: owner) == name,
			let count = enumerationCount(of: owner)
		else {
			return
		}
		var index = 0
		while index < count {
			let key = heap.string(of: enumerationKey(of: owner, at: index))
			if hashFind(stash, key).isAbsent {
				// The value is kept alive by the enumeration.
				hashBind(stash, key: key, enumerationValue(of: owner, at: index))
			}
			index += 1
		}
	}

	/// The full name of the package a `Stash` belongs to.
	///
	/// - Parameter stash: A value outside of a container.
	/// - Returns: The name; nil for a `Stash` that is that of no package,
	///   and for any other value.
	public func packageName(ofStash stash: Value) -> String? {
		guard stash.isObject else {
			return nil
		}
		for (symbol, slot) in stashes where heap.permanentRoot(slot) == stash {
			let name = symbols.name(of: symbol)
			return name.hasSuffix(Runtime.shownKeysSuffix) ? nil : name
		}
		return nil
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

	// Registers the routines that reach a variable of a package by its
	// name while the program runs, and the methods that show a `Stash` as
	// the name of its package. Called once, when the runtime is created,
	// behind everything else, so that the native functions before these
	// keep their numbers.
	mutating func installCorePackageStores() {
		registerRoutine(Runtime.packageVariableRoutineName, CoreStashes.packageVariable)
		registerRoutine(Runtime.bindPackageVariableRoutineName, CoreStashes.bindPackageVariable)
		registerRoutine(Runtime.removePackageVariableRoutineName, CoreStashes.removePackageVariable)
		registerRoutine(Runtime.packageVariableExistsRoutineName, CoreStashes.packageVariableExists)
		if let type = findType(named: Runtime.stashTypeName) {
			addMethod("gist", to: type, CoreStashes.stashGist)
			addMethod("Str", to: type, CoreStashes.stashStr)
		}
		installCorePackageInstances()
	}
}

enum CoreStashes {
	// `Mu.WHO`: the `Stash` of the package the invocant's type is.
	static func muWho(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try CoreClasses.typeArgument(&runtime, arguments[0], "WHO")
		let invocant = runtime.heap.decont(arguments[0])
		if invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject,
			type == runtime.findType(named: Runtime.stashTypeName) || type == runtime.findType(named: Runtime.pseudoStashTypeName)
		{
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

	// The full name an argument of a routine of this file stands for: the
	// symbol of the name, as an `Int`.
	static func nameArgument(_ runtime: inout Runtime, _ arguments: Arguments, _ routine: String) throws(Raise) -> String {
		guard arguments.count > 0, arguments[0].isInt, let id = UInt32(exactly: arguments[0].intValue) else {
			throw runtime.fail(.invalidOperand, "\(routine) needs the symbol of a name")
		}
		return runtime.symbols.name(of: Symbol(id: id))
	}

	// See `Runtime.packageVariableRoutineName`.
	static func packageVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let name = try nameArgument(&runtime, arguments, Runtime.packageVariableRoutineName)
		if arguments.count > 1 {
			// Code that stores into the variable: the package shows it
			// from here on, whatever it holds. The runtime keeps the
			// variable alive.
			let variable = runtime.globalVariable(name)
			runtime.confirmPackageVariable(name)
			return variable
		}
		// Code that names the variable: naming alone shows nothing.
		return runtime.mentionedPackageVariable(name)
	}

	// See `Runtime.bindPackageVariableRoutineName`.
	static func bindPackageVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let name = try nameArgument(&runtime, arguments, Runtime.bindPackageVariableRoutineName)
		guard arguments.count == 2 else {
			throw runtime.fail(.invalidOperand, "\(Runtime.bindPackageVariableRoutineName) needs a name and a value")
		}
		runtime.bindPackageVariable(name, to: arguments[1])
		return arguments[1]
	}

	// See `Runtime.removePackageVariableRoutineName`.
	static func removePackageVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let name = try nameArgument(&runtime, arguments, Runtime.removePackageVariableRoutineName)
		let removed = runtime.removePackageVariable(name)
		if removed.isAbsent {
			return .object(runtime.core.anyObject)
		}
		return removed.isContainer ? runtime.heap.decont(removed) : removed
	}

	// See `Runtime.packageVariableExistsRoutineName`.
	static func packageVariableExists(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let name = try nameArgument(&runtime, arguments, Runtime.packageVariableExistsRoutineName)
		return .bool(runtime.hasPackageVariable(name))
	}

	// What a `Stash` shows itself as: the full name of its package; one
	// that is that of no package has no name. Nil for the type object.
	static func shownName(_ runtime: inout Runtime, _ arguments: Arguments) -> String? {
		let invocant = runtime.heap.decont(arguments[0])
		guard invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject else {
			return nil
		}
		return runtime.packageName(ofStash: invocant) ?? "<anon>"
	}

	// `Stash.gist`.
	static func stashGist(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let name = shownName(&runtime, arguments) else {
			let invocant = runtime.heap.decont(arguments[0])
			return runtime.heap.makeStr("(" + runtime.types.name(of: runtime.heap.typeID(of: invocant)) + ")")
		}
		return runtime.heap.makeStr(name)
	}

	// `Stash.Str`.
	static func stashStr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr(shownName(&runtime, arguments) ?? "")
	}
}
