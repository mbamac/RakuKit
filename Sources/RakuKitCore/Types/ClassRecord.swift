// What a class declared by a program adds to an internal type: attributes,
// submethods, the layout of its instances and the plan of their
// construction.
//
// A class is declared in two steps. While the program is compiled, the type
// and its attributes are declared: the compiler needs the number of the type
// and the place of every attribute to compile the body. While the program
// runs, the body of the class adds what only exists then: the closures of the
// methods and of the default values of attributes.
//
// An instance is a header and a row of slots. The slots of the attributes a
// class declares are consecutive; the rows of the classes of the method
// resolution order follow each other, the most distant ancestor first. A
// class with one parent therefore has the slots of the parent where the
// parent has them; with several parents the row of a class can lie elsewhere
// in an instance of a derived class, which is why an attribute is addressed
// by its class and its index in that class, and the place of the row is
// looked up in the layout of the instance's own type.
//
// The layout and the plan are computed when first asked for and remembered;
// a change of any class (an attribute, a submethod, a method, a default
// value) makes every remembered one stale, and it is computed again on its
// next use.

/// The declaration of one attribute of a class.
public struct AttributeDeclaration: Sendable, Equatable {
	/// The name without sigil and twigil: `x` for `$!x` and for `$.x`.
	public var name: String
	/// The sigil: what the attribute holds.
	public var sigil: ParameterInfo.Sigil
	/// Whether the attribute was declared with the twigil `.`: the default
	/// constructor then takes its value from the named argument of the same
	/// name. An attribute declared with `!` is never set from outside.
	public var isPublic: Bool
	/// Whether the accessor gives the container (`is rw`). The accessor
	/// itself is a method the compiler adds; this is kept for
	/// introspection.
	public var isRW: Bool
	/// The native type of the attribute; only with the sigil `$`.
	public var native: ParameterInfo.Native
	/// The type a value has to have to be stored: of the attribute for the
	/// sigil `$`, of its elements for `@` and `%`. `Mu` when the
	/// declaration names none.
	public var type: TypeID

	/// Describes an attribute.
	public init(
		name: String,
		sigil: ParameterInfo.Sigil = .scalar,
		isPublic: Bool = false,
		isRW: Bool = false,
		native: ParameterInfo.Native = .none,
		type: TypeID = .mu
	) {
		self.name = name
		self.sigil = sigil
		self.isPublic = isPublic
		self.isRW = isRW
		self.native = native
		self.type = type
	}

	/// The name as the body of the class writes it and as messages show
	/// it: with the sigil and the twigil `!`.
	public var variableName: String {
		let mark: String
		switch sigil {
		case .scalar: mark = "$"
		case .array: mark = "@"
		case .hash: mark = "%"
		case .code: mark = "&"
		}
		return "\(mark)!\(name)"
	}
}

// An attribute as a class keeps it. The references are to objects of the
// heap; the class is their root.
struct AttributeRecord {
	var declaration: AttributeDeclaration
	// The symbol of the bare name: what a named argument of the default
	// constructor is matched by.
	var symbol: Symbol
	// For the sigil `$`: the descriptor of the attribute's container once
	// it has been given a value. For `@` and `%`: the descriptor of the
	// element containers, null for the default one.
	var descriptor: ObjRef
	// For the sigil `$` without a native type: the descriptor a container
	// of the attribute starts with, which tells that nothing has been
	// stored yet. Null otherwise.
	var freshDescriptor: ObjRef
	// The closure that computes the default value; null without one. It
	// takes the object being constructed as its one argument.
	var defaultThunk: ObjRef
	// The role whose composition declared the attribute; null for an
	// attribute the class declares itself.
	var sourceRole: TypeID = .null
	// For `@` and `%` declared with `is Type`: the type object of the
	// type the attribute of every new object is an object of; null for
	// an attribute that is an `Array` or a `Hash`.
	var containerType: ObjRef = .null
}

/// One step of the construction of an object.
///
/// The plan of a class is the row of steps the default constructor carries
/// out on a new instance, for every class of the method resolution order
/// from the most distant ancestor to the class itself.
public struct ConstructionStep: Sendable, Equatable {
	/// What a step does.
	public enum Kind: UInt8, Sendable {
		/// Gives every public attribute of ``ConstructionStep/type`` the
		/// named argument of its name, where one was passed. A class has
		/// this step only when it has no `BUILD`.
		case initialize = 0
		/// Calls ``ConstructionStep/callee``, the `BUILD` of
		/// ``ConstructionStep/type``, with the object and the named
		/// arguments.
		case build = 1
		/// Unless the attribute has been given a value: calls
		/// ``ConstructionStep/callee`` with the object and assigns what it
		/// returns to the attribute.
		case applyDefault = 2
		/// Calls ``ConstructionStep/callee``, the `TWEAK` of
		/// ``ConstructionStep/type``, with the object and the named
		/// arguments.
		case tweak = 3
		/// Makes the attribute a new object of the type whose type
		/// object is ``ConstructionStep/callee``, for an attribute
		/// declared with `is Type`. The steps of this kind come first
		/// among those of a class: whatever runs later finds the object.
		case makeContainer = 4
	}

	/// What the step does.
	public var kind: Kind
	/// The class the step belongs to.
	public var type: TypeID
	/// For ``Kind/applyDefault`` and ``Kind/makeContainer``: the index of
	/// the attribute among those of ``type``; 0 otherwise.
	public var attribute: Int
	/// The code to call; null for ``Kind/initialize``. For
	/// ``Kind/makeContainer``, a type object instead.
	public var callee: ObjRef

	/// Describes a step.
	public init(kind: Kind, type: TypeID, attribute: Int = 0, callee: ObjRef = .null) {
		self.kind = kind
		self.type = type
		self.attribute = attribute
		self.callee = callee
	}
}

struct ClassRecord {
	var attributes: [AttributeRecord] = []
	// Methods that answer for this class alone.
	var submethods: [Symbol: MethodEntry] = [:]
	var submethodOrder: [Symbol] = []
	// Set when the body of the class has run to its end.
	var isComposed = false
	// Number of slots an instance starts with that are not attributes: the
	// fields of the built-in representation the class inherits.
	var firstSlot: Int
	// False for a class that inherits from a built-in type whose values
	// are not a row of slots; such a class can be declared and its methods
	// called, but the default constructor cannot make an instance.
	var isInstantiable: Bool
	// The roles composed into the class directly, in the order their
	// composition began.
	var roles: [TypeID] = []
	// Every role composed into the class since its body last began, the
	// ones its roles asked for included: a role is composed once.
	var composedRoles: [TypeID] = []
	// The role whose body is adding its methods to the class right now;
	// null at any other time.
	var memberRole: TypeID = .null
	// Every method a role has brought, with its role, whether or not the
	// class still has it under its name: a call that names the role
	// (`$o.R::m`) finds it here. The class keeps the code alive.
	var roleMethods: [(role: TypeID, name: Symbol, code: ObjRef)] = []
	// For the class that stands in for a role used as a class: the role.
	var punOf: TypeID = .null
	// For a class made by mixing roles into a value: the type of that
	// value.
	var mixinBase: TypeID = .null

	// The layout of an instance, valid while `layoutEpoch` is the class
	// epoch of the table: the classes of the linearization that have
	// attributes, each with the slot of its first attribute, and the
	// number of slots.
	var layoutEpoch: UInt64 = 0
	var layoutTypes: [UInt32] = []
	var layoutBases: [Int] = []
	var slotCount = 0

	// The plan of construction, valid while both epochs of the table are
	// the ones it was computed at: the one of methods, because the plan
	// names `BUILD` and `TWEAK`, and the one of classes.
	var planMethodEpoch: UInt64 = 0
	var planClassEpoch: UInt64 = 0
	var plan: [ConstructionStep] = []

	init(firstSlot: Int, isInstantiable: Bool) {
		self.firstSlot = firstSlot
		self.isInstantiable = isInstantiable
	}

	// Marks what the class keeps alive: descriptors, the closures of
	// default values and of submethods.
	static func scanRoots(_ info: UnsafeMutablePointer<ClassRecord>, _ heap: inout Heap) {
		var index = 0
		while index < info.pointee.attributes.count {
			let descriptor = info.pointee.attributes[index].descriptor
			if !descriptor.isNull {
				heap.markRoot(.object(descriptor))
			}
			let fresh = info.pointee.attributes[index].freshDescriptor
			if !fresh.isNull {
				heap.markRoot(.object(fresh))
			}
			let thunk = info.pointee.attributes[index].defaultThunk
			if !thunk.isNull {
				heap.markRoot(.object(thunk))
			}
			let container = info.pointee.attributes[index].containerType
			if !container.isNull {
				heap.markRoot(.object(container))
			}
			index += 1
		}
		for method in info.pointee.submethods.values where method.kind == .code {
			heap.markRoot(.object(method.code))
		}
		index = 0
		while index < info.pointee.roleMethods.count {
			heap.markRoot(.object(info.pointee.roleMethods[index].code))
			index += 1
		}
	}
}

extension TypeTable {
	// MARK: Classes

	/// Tells whether a type is a class declared with its attributes: a
	/// type made by ``Runtime/declareClass(name:parents:)``.
	public func isClass(_ type: TypeID) -> Bool {
		record(type).pointee.classInfo != nil
	}

	// Makes a type a class. Done once, right after the type is defined.
	mutating func makeClass(_ type: TypeID, firstSlot: Int, isInstantiable: Bool) {
		let target = record(type)
		precondition(target.pointee.classInfo == nil, "the type is a class already")
		let info = UnsafeMutablePointer<ClassRecord>.allocate(capacity: 1)
		info.initialize(to: ClassRecord(firstSlot: firstSlot, isInstantiable: isInstantiable))
		target.pointee.classInfo = info
	}

	func classInfo(_ type: TypeID) -> UnsafeMutablePointer<ClassRecord>? {
		record(type).pointee.classInfo
	}

	// Every remembered layout and plan is stale from now on.
	func classesChanged() {
		storage.pointee.classEpoch &+= 1
	}

	/// The declarations of the attributes of a class, in declaration
	/// order; empty for a type that is not a class.
	public func attributes(of type: TypeID) -> [AttributeDeclaration] {
		guard let info = classInfo(type) else {
			return []
		}
		return info.pointee.attributes.map { $0.declaration }
	}

	/// The index of an attribute among those a class declares itself.
	///
	/// - Parameters:
	///   - name: The name without sigil and twigil.
	///   - sigil: The sigil; `$!x` and `@!x` are two attributes.
	///   - type: The class.
	/// - Returns: The index, or `nil` when the class declares no such
	///   attribute. The attributes of its parents are not looked at.
	public func attributeIndex(named name: String, sigil: ParameterInfo.Sigil, in type: TypeID) -> Int? {
		guard let info = classInfo(type) else {
			return nil
		}
		return info.pointee.attributes.firstIndex { $0.declaration.name == name && $0.declaration.sigil == sigil }
	}

	/// What a type declares itself under a method name, without looking at
	/// the types it inherits from and without its submethods.
	///
	/// - Returns: The entry, or ``MethodEntry/absent``.
	public func ownMethod(_ name: Symbol, of type: TypeID) -> MethodEntry {
		record(type).pointee.ownMethods[name] ?? .absent
	}

	/// The names of the submethods of a class, in declaration order.
	public func submethodNames(of type: TypeID) -> [Symbol] {
		classInfo(type)?.pointee.submethodOrder ?? []
	}

	// Adds a submethod: a method that answers for `type` alone and is not
	// inherited.
	mutating func addSubmethod(_ entry: MethodEntry, named name: Symbol, to type: TypeID) {
		precondition(name.id != 0, "a method needs a name")
		precondition(entry.isPresent, "an absent entry is not a method")
		guard let info = classInfo(type) else {
			preconditionFailure("a submethod added to a type that is not a class")
		}
		var stored = entry
		stored.owner = type
		if info.pointee.submethods.updateValue(stored, forKey: name) == nil {
			info.pointee.submethodOrder.append(name)
		}
		storage.pointee.epoch &+= 1
		classesChanged()
	}

	// Takes from a class everything its body gives it while it runs: the
	// methods, the submethods and the default values. What was declared
	// while the program was compiled, the attributes, stays.
	mutating func clearClassBody(_ type: TypeID) {
		let target = record(type)
		guard let info = target.pointee.classInfo else {
			return
		}
		target.pointee.ownMethods = [:]
		target.pointee.ownMethodOrder = []
		target.pointee.codeMethodCount = 0
		info.pointee.submethods = [:]
		info.pointee.submethodOrder = []
		// The bodies of the roles run again with the body of the class.
		info.pointee.roles = []
		info.pointee.composedRoles = []
		info.pointee.memberRole = .null
		info.pointee.roleMethods = []
		var index = 0
		while index < info.pointee.attributes.count {
			info.pointee.attributes[index].defaultThunk = .null
			info.pointee.attributes[index].containerType = .null
			index += 1
		}
		info.pointee.isComposed = false
		storage.pointee.epoch &+= 1
		classesChanged()
	}

	// MARK: Layout

	// Computes the layout of the instances of a class, unless the
	// remembered one is current.
	func refreshLayout(_ type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>) {
		let table = storage.pointee
		if info.pointee.layoutEpoch == table.classEpoch {
			return
		}
		let entry = table.records + Int(type.raw)
		var types: [UInt32] = []
		var bases: [Int] = []
		var next = info.pointee.firstSlot
		// From the most distant ancestor to the class itself.
		var index = entry.pointee.mroCount - 1
		while index >= 0 {
			let member = entry.pointee.mro[index]
			if let declared = table.records[Int(member.raw)].classInfo, !declared.pointee.attributes.isEmpty {
				types.append(member.raw)
				bases.append(next)
				next += declared.pointee.attributes.count
			}
			index -= 1
		}
		info.pointee.layoutTypes = types
		info.pointee.layoutBases = bases
		info.pointee.slotCount = next
		info.pointee.layoutEpoch = table.classEpoch
	}

	/// Number of slots of an instance of a class: the attributes of all
	/// the classes it inherits from and its own, after the fields of the
	/// built-in representation it starts with.
	///
	/// - Returns: The number; 0 for a type that is not a class.
	public func slotCount(of type: TypeID) -> Int {
		guard let info = classInfo(type) else {
			return 0
		}
		refreshLayout(type, info)
		return info.pointee.slotCount
	}

	/// The slot of an attribute in an instance.
	///
	/// - Parameters:
	///   - index: The index of the attribute among those of `owner`.
	///   - owner: The class that declares the attribute.
	///   - type: The type of the instance: `owner` or a class derived from
	///     it.
	/// - Returns: The slot, or -1 when instances of `type` have no such
	///   attribute.
	public func slot(ofAttribute index: Int, declaredBy owner: TypeID, in type: TypeID) -> Int {
		guard let info = classInfo(type) else {
			return -1
		}
		refreshLayout(type, info)
		// The class itself is the last entry: the usual question, about an
		// instance of the very class whose method asks, ends at once.
		var position = info.pointee.layoutTypes.count - 1
		while position >= 0 {
			if info.pointee.layoutTypes[position] == owner.raw {
				guard let declared = classInfo(owner), index >= 0, index < declared.pointee.attributes.count else {
					return -1
				}
				return info.pointee.layoutBases[position] + index
			}
			position -= 1
		}
		return -1
	}

	// MARK: The plan of construction

	// Computes the plan of a class, unless the remembered one is current.
	// `build` and `tweak` are the names of the two methods the plan looks
	// for.
	func refreshPlan(_ type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>, build: Symbol, tweak: Symbol) {
		// The two epochs are compared one by one: no number made of both
		// tells every pair apart.
		let methodEpoch = storage.pointee.epoch
		let classEpoch = storage.pointee.classEpoch
		if info.pointee.planMethodEpoch == methodEpoch && info.pointee.planClassEpoch == classEpoch {
			return
		}
		var plan: [ConstructionStep] = []
		let members = mro(of: type)
		var index = members.count - 1
		while index >= 0 {
			let member = members[index]
			index -= 1
			guard let declared = classInfo(member) else {
				continue
			}
			var attribute = 0
			while attribute < declared.pointee.attributes.count {
				let container = declared.pointee.attributes[attribute].containerType
				if !container.isNull {
					plan.append(ConstructionStep(kind: .makeContainer, type: member, attribute: attribute, callee: container))
				}
				attribute += 1
			}
			// The lookup is that of a method call on the class: its own
			// submethod first, then a method by its linearization. Only
			// code written in the language takes part.
			let builder = findMethod(build, in: member)
			if builder.kind == .code {
				plan.append(ConstructionStep(kind: .build, type: member, callee: builder.code))
			} else if declared.pointee.attributes.contains(where: { $0.declaration.isPublic }) {
				plan.append(ConstructionStep(kind: .initialize, type: member))
			}
			attribute = 0
			while attribute < declared.pointee.attributes.count {
				let thunk = declared.pointee.attributes[attribute].defaultThunk
				if !thunk.isNull {
					plan.append(ConstructionStep(kind: .applyDefault, type: member, attribute: attribute, callee: thunk))
				}
				attribute += 1
			}
			let tweaker = findMethod(tweak, in: member)
			if tweaker.kind == .code {
				plan.append(ConstructionStep(kind: .tweak, type: member, callee: tweaker.code))
			}
		}
		info.pointee.plan = plan
		info.pointee.planMethodEpoch = methodEpoch
		info.pointee.planClassEpoch = classEpoch
	}

	// MARK: Metaobjects

	func metaObject(of type: TypeID) -> ObjRef {
		record(type).pointee.metaObject
	}

	func setMetaObject(_ object: ObjRef, of type: TypeID) {
		record(type).pointee.metaObject = object
	}
}
