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

/// What the declaration of an attribute says about the named argument of
/// the default constructor that carries the attribute's name (`is built`).
public enum AttributeBuild: UInt8, Sendable {
	/// Nothing is said: an attribute with an accessor takes the argument,
	/// any other does not.
	case byAccessor = 0
	/// The argument is assigned to the attribute, with or without an
	/// accessor.
	case always = 1
	/// The argument is passed by, with or without an accessor.
	case never = 2
	/// The argument is bound to an attribute that holds one value, so the
	/// attribute is the very container or value that was passed, and so is
	/// what the default value gives; an array, a hash and a natively typed
	/// attribute are assigned to as with ``always``.
	case bound = 3
}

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
	/// Whether the attribute was declared `is readonly`: its accessor
	/// gives the value also in a class that is `is rw` as a whole.
	public var isReadonly: Bool
	/// Whether a value stored has to be an instance (`Int:D`) or a type
	/// object (`Int:U`): of the attribute for the sigil `$`, of its
	/// elements for `@` and `%`. The container checks it on every
	/// assignment, the ones the constructor makes included; an attribute
	/// nothing was stored in still reads as the type object of ``type``.
	public var definedness: ParameterInfo.Definedness
	/// What the declaration says about the named argument of the default
	/// constructor; see ``AttributeBuild``. It decides nothing about the
	/// accessor, which ``isPublic`` tells.
	public var build = AttributeBuild.byAccessor

	/// Whether the default constructor gives the attribute the named
	/// argument of its name, and a method that shows an object lists it.
	public var isBuilt: Bool {
		build == .byAccessor ? isPublic : build != .never
	}

	/// Whether the argument of the constructor and the default value are
	/// bound to the attribute instead of being assigned to it.
	public var bindsArgument: Bool {
		build == .bound && (sigil == .scalar || sigil == .code) && native == .none
	}

	/// Describes an attribute.
	public init(
		name: String,
		sigil: ParameterInfo.Sigil = .scalar,
		isPublic: Bool = false,
		isRW: Bool = false,
		native: ParameterInfo.Native = .none,
		type: TypeID = .mu,
		isReadonly: Bool = false,
		definedness: ParameterInfo.Definedness = .any
	) {
		self.name = name
		self.sigil = sigil
		self.isPublic = isPublic
		self.isRW = isRW
		self.native = native
		self.type = type
		self.isReadonly = isReadonly
		self.definedness = definedness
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
	// 0 for an attribute declared before any instance of the class or of
	// a class derived from it could exist: it lies in the row of its
	// class. Otherwise the attribute was added later, and this is its
	// number among all such attributes of the table, counted from 1: its
	// slot lies behind every row, in the order of these numbers, so that
	// no slot an existing object holds changes its meaning.
	var lateOrder: UInt32 = 0
	// Whether an object cannot be constructed without a value for the
	// attribute (`is required`), and the reason the declaration gives,
	// empty for none.
	var isRequired = false
	var requiredReason = ""
	// Whether the attribute was declared `handles *`: a call of a method
	// the class does not have goes to the value of the attribute when
	// that has the method.
	var delegatesAll = false
	// The object that describes the attribute to a program: the one a
	// trait of the declaration is given and every `.^attributes` lists.
	// Null until it is first asked for.
	var object: ObjRef = .null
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
		/// Fails unless the attribute has been given a value: the
		/// attribute is declared `is required`. The steps of this kind
		/// come behind the `BUILD` of a class, or behind the step that
		/// takes the named arguments, and before its default values.
		case require = 5
		/// Calls ``ConstructionStep/callee``, a `multi` candidate of the
		/// `BUILD` of ``ConstructionStep/type`` that a role brought with
		/// the very signature a candidate of another role has, when the
		/// `BUILD` step before it chose that other candidate.
		/// ``ConstructionStep/attribute`` is the index of the pair among
		/// those the class remembers.
		case buildTied = 6
		/// The same for `TWEAK`.
		case tweakTied = 7
	}

	/// What the step does.
	public var kind: Kind
	/// The class the step belongs to.
	public var type: TypeID
	/// For ``Kind/applyDefault``, ``Kind/makeContainer`` and
	/// ``Kind/require``: the index of the attribute among those of
	/// ``type``; 0 otherwise.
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

/// How far the declaration of a class has come.
public enum ClassDeclarationState: UInt8, Sendable {
	/// Declared without a body (`class A { ... }`): a later declaration
	/// of the name fills in this very type.
	case stub = 0
	/// The body is being read: the class cannot be inherited from yet.
	case open = 1
	/// The declaration is complete.
	case closed = 2
}

// Something a class was given while its body was not running: by a body
// that adds to the class after its declaration, or by a caller in Swift.
// The body of the class, when it runs again, takes back what it gave the
// class the last time and leaves these.
struct LateMember: BitwiseCopyable {
	enum Kind: UInt8, BitwiseCopyable {
		// The method under `name`, unless it is a dispatcher made for
		// `multi` candidates.
		case method = 0
		// The submethod under `name`.
		case submethod = 1
		// The `multi` candidate `code` of the method `name`.
		case candidate = 2
		// The role whose type has the number `number`, composed into the
		// class, and the methods remembered as brought by it.
		case role = 3
		// The default value and the type of the object of the attribute
		// with the index `number`.
		case attribute = 4
	}

	var kind: Kind
	var name: Symbol
	var number: UInt32
	var code: ObjRef
}

// A private method of a class.
struct PrivateMethod: BitwiseCopyable {
	var name: Symbol
	// A closure or a code object; the class keeps it alive.
	var code: ObjRef
	// The role whose body gave the class the method, null for one the
	// class declares itself: that one stays when a role brings the name.
	var role: TypeID
	// Given while the body of the class was not running, so the body
	// leaves it when it runs again; see `LateMember`.
	var isLate: Bool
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
	// What the instances are made of, and the built-in type that says so;
	// null for a row of slots. Worked out from the linearization together
	// with the two fields above, and anew wherever they are: whoever
	// makes an object reads it here instead of walking the linearization.
	var form = InstanceForm.slots
	var formBase = TypeID.null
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
	// The roles whose bodies are running for the class right now, the
	// innermost last: a role that does another runs the body of that one
	// inside its own. Empty at any other time, and never kept in a
	// snapshot.
	var composing: [TypeID] = []
	// Which role asked for which: `role` was composed because the body of
	// `asker` does it. A call that names a role from inside the body of
	// another (`self.R::m`) looks among the roles its own role asked for
	// first.
	var roleAskers: [(role: TypeID, asker: TypeID)] = []
	// The `multi` candidates of `BUILD` and `TWEAK` that a role brought
	// with the signature of a candidate another role had brought: `code`
	// is no candidate of the dispatcher, where it would tie with `first`,
	// and is called behind `first` whenever construction chooses that.
	// Empty for nearly every class.
	var tiedConstructors: [(name: Symbol, first: ObjRef, code: ObjRef)] = []
	// For the class that stands in for a role used as a class: the role.
	var punOf: TypeID = .null
	// For a class made by mixing roles into a value: the type of that
	// value.
	var mixinBase: TypeID = .null
	// For the class that holds the methods a type declares for its
	// metaobject (`method ^name`): that type. The metaobject of the type
	// is an instance of this class, and so is that of every class derived
	// from the type that declares none of its own.
	var metaOwner: TypeID = .null

	// The layout of an instance, valid while `layoutEpoch` is the class
	// epoch of the table: the classes of the linearization that have
	// attributes, each with the slot of its first attribute, and the
	// number of slots.
	var layoutEpoch: UInt64 = 0
	var layoutTypes: [UInt32] = []
	var layoutBases: [Int] = []
	var slotCount = 0
	// The attributes of the linearization that were added late, in the
	// order of their slots: the class, the index and the slot of each,
	// three numbers in a row.
	var layoutLate: [UInt32] = []
	// Set once the number of slots has been asked for, which is what the
	// making of an object begins with: an instance of the class may exist
	// from then on, so an attribute added to the class, or to a class it
	// inherits from, has to leave every slot where it is. Finding the
	// slot of an attribute does not set it.
	var isLaidOut = false
	// Set for a class and for every class it inherits from when
	// `isLaidOut` is set: an instance of this class or of one derived
	// from it may exist. It answers `mayHaveInstances` without a look at
	// the other types. Worked out from `isLaidOut` and the
	// linearizations, so no image of the table carries it.
	var hasLaidOutHeir = false
	// How far the declaration of the class has come; see
	// `ClassDeclarationState`.
	var declarationState = ClassDeclarationState.closed
	// Whether the class was declared `is rw`: the accessors of its
	// attributes give the container unless an attribute says otherwise.
	var isRW = false
	// Whether the class was declared `is hidden`, and the classes it was
	// declared to hide (`hides`): a method that hands a call on to the
	// next one in line passes those by.
	var isHidden = false
	var hides: [TypeID] = []
	// What the class was given while its body was not running; see
	// `LateMember`. The class keeps the candidates alive.
	var lateMembers: [LateMember] = []
	// Set from the start of the body to its end. False in every image of
	// the table: none is taken in between.
	var bodyIsOpen = false
	// Set when the class is given a `multi` candidate, until its body
	// ends the next time: the classes that inherit the candidates are
	// told then. Like `bodyIsOpen`, in no image.
	var candidatesChanged = false
	// Set once another type has this class in its linearization or among
	// what it passes for; never cleared. A class without the mark has
	// nobody to hand its candidates down to, and says so without a look
	// at the other types. Worked out from the linearizations, so no image
	// of the table carries it.
	var hasDescendant = false

	// The plan of construction, valid while both epochs of the table are
	// the ones it was computed at: the one of methods, because the plan
	// names `BUILD` and `TWEAK`, and the one of classes.
	var planMethodEpoch: UInt64 = 0
	var planClassEpoch: UInt64 = 0
	var plan: [ConstructionStep] = []

	// The private methods of the class (`method !name`), in the order they
	// were added: names of their own, which no method call by name, no
	// derived class and no introspection of methods sees. A row and not a
	// table, because a class has few and a call of one walks it each time.
	var privateMethods: [PrivateMethod] = []
	// The types whose code may call the private methods of the class by a
	// qualified name (`trusts Type`), and whether code outside of every
	// package may.
	var trusted: [TypeID] = []
	var trustsGlobal = false

	// Makes the `FALLBACK` of the class answer for no name but its own.
	// Nothing sets it; it keeps its place in the stored image of a class.
	var ignoresFallback = false
	// Not zero for a type `Metamodel::Primitives.create_type` made: the
	// bits of `PrimitiveMark`, and the number of the representation it
	// was made with (`Primitives.swift`).
	var primitive: UInt16 = 0
	// Whether some class of the linearization answers for the methods
	// this one does not have (`FallbackMethods.swift`), valid while
	// `missingEpoch` is the method epoch of the table. In no image.
	var answersMissing = false
	var missingEpoch = UInt64.max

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
			let described = info.pointee.attributes[index].object
			if !described.isNull {
				heap.markRoot(.object(described))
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
		index = 0
		while index < info.pointee.tiedConstructors.count {
			heap.markRoot(.object(info.pointee.tiedConstructors[index].first))
			heap.markRoot(.object(info.pointee.tiedConstructors[index].code))
			index += 1
		}
		index = 0
		while index < info.pointee.lateMembers.count {
			let code = info.pointee.lateMembers[index].code
			if !code.isNull {
				heap.markRoot(.object(code))
			}
			index += 1
		}
		index = 0
		while index < info.pointee.privateMethods.count {
			heap.markRoot(.object(info.pointee.privateMethods[index].code))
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

	// Tells whether the instances of a type are what those of `Range`
	// are: the type is a class that has its form from `Range`. Asked for
	// every row of slots that is tested for being a range, so it reads
	// the record of the class and walks nothing.
	@usableFromInline
	func hasRangeForm(_ type: TypeID) -> Bool {
		guard let info = record(type).pointee.classInfo else {
			return false
		}
		return info.pointee.form == .range
	}

	// Makes a type a class. Done once, right after the type is defined.
	mutating func makeClass(_ type: TypeID, firstSlot: Int, isInstantiable: Bool, form: InstanceForm, formBase: TypeID) {
		let target = record(type)
		precondition(target.pointee.classInfo == nil, "the type is a class already")
		let info = UnsafeMutablePointer<ClassRecord>.allocate(capacity: 1)
		info.initialize(to: ClassRecord(firstSlot: firstSlot, isInstantiable: isInstantiable))
		info.pointee.form = form
		info.pointee.formBase = formBase
		// A type that was not the last one defined may have been
		// inherited from before it became a class.
		info.pointee.hasDescendant = Int(type.raw) != storage.pointee.count - 1
		target.pointee.classInfo = info
		// Whether instances of the type are looked for could not be told
		// before it was known to be a class.
		settleFinalization(of: type)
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
		if stored.kind == .code && name.id == storage.pointee.finalization.pointee.destroyName.id {
			noteDestroyer(of: type)
		}
	}

	// Takes the submethod of a name from a class: a method the class
	// declares itself under the name has hidden the one a role brought.
	mutating func removeSubmethod(_ name: Symbol, of type: TypeID) {
		guard let info = classInfo(type), info.pointee.submethods.removeValue(forKey: name) != nil else {
			return
		}
		info.pointee.submethodOrder.removeAll { $0 == name }
		info.pointee.tiedConstructors.removeAll { $0.name == name }
		storage.pointee.epoch &+= 1
		classesChanged()
	}

	// Takes the method a type declares itself under a name from it: a
	// submethod the class declares itself under the name has hidden the
	// one a role brought.
	mutating func removeOwnMethod(_ name: Symbol, of type: TypeID) {
		let target = record(type)
		guard let previous = target.pointee.ownMethods.removeValue(forKey: name) else {
			return
		}
		target.pointee.ownMethodOrder.removeAll { $0 == name }
		if previous.kind == .code {
			target.pointee.codeMethodCount -= 1
		}
		// What every cache remembers under the name may now be missing.
		storage.pointee.epoch &+= 1
		classesChanged()
	}

	// The private method a class has under a name: its own, or the one a
	// role gave it. Nothing is inherited.
	func privateMethod(_ name: Symbol, of type: TypeID) -> ObjRef {
		guard let info = classInfo(type) else {
			return .null
		}
		var index = 0
		while index < info.pointee.privateMethods.count {
			if info.pointee.privateMethods[index].name == name {
				return info.pointee.privateMethods[index].code
			}
			index += 1
		}
		return .null
	}

	// Gives a class a private method. One the class declares takes the
	// place of whatever stands under the name; one a role brings (`role`
	// is not null) stays out when the class has declared the name itself.
	mutating func addPrivateMethod(_ code: ObjRef, named name: Symbol, to type: TypeID, from role: TypeID, isLate: Bool) {
		precondition(name.id != 0, "a method needs a name")
		guard let info = classInfo(type) else {
			preconditionFailure("a private method added to a type that is not a class")
		}
		let added = PrivateMethod(name: name, code: code, role: role, isLate: isLate)
		var index = 0
		while index < info.pointee.privateMethods.count {
			if info.pointee.privateMethods[index].name == name {
				if role == .null || info.pointee.privateMethods[index].role != .null {
					info.pointee.privateMethods[index] = added
				}
				return
			}
			index += 1
		}
		info.pointee.privateMethods.append(added)
	}

	// Takes from a class everything its body gives it while it runs: the
	// methods, the submethods and the default values. What was declared
	// while the program was compiled, the attributes, stays, and so does
	// what the class was given while its body was not running.
	mutating func clearClassBody(_ type: TypeID) {
		let target = record(type)
		guard let info = target.pointee.classInfo else {
			return
		}
		guard info.pointee.lateMembers.isEmpty else {
			clearClassBodyKeepingLateMembers(type)
			return
		}
		target.pointee.ownMethods = [:]
		target.pointee.ownMethodOrder = []
		target.pointee.codeMethodCount = 0
		info.pointee.submethods = [:]
		info.pointee.submethodOrder = []
		info.pointee.privateMethods.removeAll { !$0.isLate }
		// The bodies of the roles run again with the body of the class.
		info.pointee.roles = []
		info.pointee.composedRoles = []
		info.pointee.memberRole = .null
		info.pointee.roleMethods = []
		info.pointee.composing = []
		info.pointee.roleAskers = []
		info.pointee.tiedConstructors = []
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

	// The same for a class that was given something while its body was not
	// running: those methods, submethods, roles and default values stay.
	// A dispatcher goes even when some of its candidates are of that
	// kind: the body makes it anew, and `Runtime.finishClassBody` puts
	// those candidates back behind the ones the body declares.
	mutating func clearClassBodyKeepingLateMembers(_ type: TypeID) {
		let target = record(type)
		guard let info = target.pointee.classInfo else {
			return
		}
		var methods: Set<Symbol> = []
		var submethods: Set<Symbol> = []
		var roles: Set<UInt32> = []
		var attributes: Set<Int> = []
		for member in info.pointee.lateMembers {
			switch member.kind {
			case .method:
				methods.insert(member.name)
			case .submethod:
				submethods.insert(member.name)
			case .role:
				roles.insert(member.number)
			case .attribute:
				attributes.insert(Int(member.number))
			case .candidate:
				break
			}
		}
		var keptMethods: [Symbol: MethodEntry] = [:]
		var keptOrder: [Symbol] = []
		var codeCount = 0
		for name in target.pointee.ownMethodOrder where methods.contains(name) {
			guard let entry = target.pointee.ownMethods[name] else {
				continue
			}
			keptMethods[name] = entry
			keptOrder.append(name)
			if entry.kind == .code {
				codeCount += 1
			}
		}
		target.pointee.ownMethods = keptMethods
		target.pointee.ownMethodOrder = keptOrder
		target.pointee.codeMethodCount = codeCount
		var keptSubmethods: [Symbol: MethodEntry] = [:]
		var keptSubmethodOrder: [Symbol] = []
		for name in info.pointee.submethodOrder where submethods.contains(name) {
			guard let entry = info.pointee.submethods[name] else {
				continue
			}
			keptSubmethods[name] = entry
			keptSubmethodOrder.append(name)
		}
		info.pointee.submethods = keptSubmethods
		info.pointee.submethodOrder = keptSubmethodOrder
		info.pointee.privateMethods.removeAll { !$0.isLate }
		// A role that stays is not composed again by the body: what it
		// brought is among the methods that stay.
		info.pointee.roles = info.pointee.roles.filter { roles.contains($0.raw) }
		info.pointee.composedRoles = info.pointee.composedRoles.filter { roles.contains($0.raw) }
		info.pointee.memberRole = .null
		info.pointee.roleMethods = info.pointee.roleMethods.filter { roles.contains($0.role.raw) }
		info.pointee.composing = []
		info.pointee.roleAskers = info.pointee.roleAskers.filter { roles.contains($0.role.raw) && roles.contains($0.asker.raw) }
		info.pointee.tiedConstructors = info.pointee.tiedConstructors.filter { keptSubmethods[$0.name] != nil }
		var index = 0
		while index < info.pointee.attributes.count {
			if !attributes.contains(index) {
				info.pointee.attributes[index].defaultThunk = .null
				info.pointee.attributes[index].containerType = .null
			}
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
		if table.lateAttributes != 0 {
			refreshLateLayout(type, info)
			return
		}
		// No class of the table has an attribute added late: every
		// attribute lies in the row of its class. The rows are written
		// into the memory the remembered layout has, so that a class
		// declared again and again asks for none.
		let entry = table.records + Int(type.raw)
		info.pointee.layoutTypes.removeAll(keepingCapacity: true)
		info.pointee.layoutBases.removeAll(keepingCapacity: true)
		var next = info.pointee.firstSlot
		// From the most distant ancestor to the class itself.
		var index = entry.pointee.mroCount - 1
		while index >= 0 {
			let member = entry.pointee.mro[index]
			if let declared = table.records[Int(member.raw)].classInfo, !declared.pointee.attributes.isEmpty {
				info.pointee.layoutTypes.append(member.raw)
				info.pointee.layoutBases.append(next)
				next += declared.pointee.attributes.count
			}
			index -= 1
		}
		if !info.pointee.layoutLate.isEmpty {
			info.pointee.layoutLate = []
		}
		info.pointee.slotCount = next
		info.pointee.layoutEpoch = table.classEpoch
	}

	// `refreshLayout` for a table in which some class has an attribute
	// that was added late. Kept out of line: few programs get here.
	@inline(never)
	func refreshLateLayout(_ type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>) {
		let table = storage.pointee
		let entry = table.records + Int(type.raw)
		var types: [UInt32] = []
		var bases: [Int] = []
		// The attributes added late, by their numbers.
		var late: [(order: UInt32, owner: UInt32, index: UInt32)] = []
		var next = info.pointee.firstSlot
		// From the most distant ancestor to the class itself.
		var index = entry.pointee.mroCount - 1
		while index >= 0 {
			let member = entry.pointee.mro[index]
			if let declared = table.records[Int(member.raw)].classInfo, !declared.pointee.attributes.isEmpty {
				// The attributes added late stand behind the others in
				// their class: the row is what comes before the first.
				var row = 0
				while row < declared.pointee.attributes.count && declared.pointee.attributes[row].lateOrder == 0 {
					row += 1
				}
				var position = row
				while position < declared.pointee.attributes.count {
					late.append((order: declared.pointee.attributes[position].lateOrder, owner: member.raw, index: UInt32(position)))
					position += 1
				}
				if row > 0 {
					types.append(member.raw)
					bases.append(next)
					next += row
				}
			}
			index -= 1
		}
		late.sort { $0.order < $1.order }
		var places: [UInt32] = []
		places.reserveCapacity(late.count * 3)
		for attribute in late {
			places.append(attribute.owner)
			places.append(attribute.index)
			places.append(UInt32(next))
			next += 1
		}
		info.pointee.layoutTypes = types
		info.pointee.layoutBases = bases
		info.pointee.layoutLate = places
		info.pointee.slotCount = next
		info.pointee.layoutEpoch = table.classEpoch
	}

	// Number of attributes of a class that lie in its row: all but those
	// added late.
	func rowLength(_ info: UnsafeMutablePointer<ClassRecord>) -> Int {
		var row = info.pointee.attributes.count
		while row > 0 && info.pointee.attributes[row - 1].lateOrder != 0 {
			row -= 1
		}
		return row
	}

	// Tells whether an attribute added to a class now has to leave the
	// slots of existing objects where they are: the class, or a type
	// that inherits from it, has had its number of slots asked for.
	//
	// A class knows the answer itself: the mark is set on it when the
	// first object of it or of a class below it is about to be made, so
	// declaring an attribute costs the same however many types there
	// are. The mark is never cleared; a class that stopped inheriting
	// from this one leaves it set, which only puts an attribute behind
	// the others where it need not be.
	func mayHaveInstances(_ type: TypeID) -> Bool {
		if let info = classInfo(type) {
			return info.pointee.hasLaidOutHeir
		}
		let table = storage.pointee
		var index = 1
		while index < table.count {
			let entry = table.records + index
			if let info = entry.pointee.classInfo, info.pointee.isLaidOut {
				var position = 0
				while position < entry.pointee.mroCount {
					if entry.pointee.mro[position] == type {
						return true
					}
					position += 1
				}
			}
			index += 1
		}
		return false
	}

	// The number of slots of a class is asked for the first time: an
	// instance may exist from now on. Kept out of line, because it runs
	// once in the life of a class and the question is asked for every
	// object made.
	@inline(never)
	func noteLaidOut(_ type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>) {
		info.pointee.isLaidOut = true
		markHeir(type)
		noteInstances(of: type)
	}

	// Tells every class in the linearization of a class whose layout is
	// in use that it has such a class below it, the class itself
	// included.
	func markHeir(_ type: TypeID) {
		let entry = record(type)
		var position = 0
		while position < entry.pointee.mroCount {
			if let member = classInfo(entry.pointee.mro[position]) {
				member.pointee.hasLaidOutHeir = true
			}
			position += 1
		}
	}

	// Works the marks out anew from the classes whose layout is in use,
	// for a table whose records were just replaced.
	func rebuildHeirs() {
		let table = storage.pointee
		var index = 1
		while index < table.count {
			if let info = table.records[index].classInfo {
				info.pointee.hasLaidOutHeir = false
			}
			index += 1
		}
		index = 1
		while index < table.count {
			if let info = table.records[index].classInfo, info.pointee.isLaidOut {
				markHeir(TypeID(raw: UInt32(index)))
			}
			index += 1
		}
	}

	// Tells every class a type has behind itself in its linearization,
	// or passes for, that a type has it there. Called when the
	// linearization of a type is made or made anew.
	func markDescendant(_ type: TypeID) {
		let entry = record(type)
		var position = 1
		while position < entry.pointee.conformCount {
			if let member = classInfo(entry.pointee.mro[position]) {
				member.pointee.hasDescendant = true
			}
			position += 1
		}
	}

	// Works those marks out anew, for a table whose records were just
	// replaced.
	func rebuildDescendants() {
		let count = storage.pointee.count
		var index = 1
		while index < count {
			if let info = storage.pointee.records[index].classInfo {
				info.pointee.hasDescendant = false
			}
			index += 1
		}
		index = 1
		while index < count {
			markDescendant(TypeID(raw: UInt32(index)))
			index += 1
		}
	}

	// The number the next attribute added late gets.
	func nextLateOrder() -> UInt32 {
		storage.pointee.lateAttributes &+= 1
		return storage.pointee.lateAttributes
	}

	/// Tells whether any class has an attribute that was added after
	/// instances of the class could exist.
	public var hasLateAttributes: Bool {
		storage.pointee.lateAttributes != 0
	}

	// Counts the attributes added late anew, for a table whose records
	// were just replaced.
	func rebuildLateAttributes() {
		let table = storage.pointee
		var highest: UInt32 = 0
		var index = 1
		while index < table.count {
			if let info = table.records[index].classInfo {
				for attribute in info.pointee.attributes where attribute.lateOrder > highest {
					highest = attribute.lateOrder
				}
			}
			index += 1
		}
		storage.pointee.lateAttributes = highest
	}

	// Every attribute an instance of a class has a slot for, with the
	// slot: the rows first, then the attributes added late.
	func attributeSlots(of type: TypeID) -> [(owner: TypeID, index: Int, slot: Int)] {
		guard let info = classInfo(type) else {
			return []
		}
		refreshLayout(type, info)
		var result: [(owner: TypeID, index: Int, slot: Int)] = []
		var position = 0
		while position < info.pointee.layoutTypes.count {
			let owner = TypeID(raw: info.pointee.layoutTypes[position])
			if let declared = classInfo(owner) {
				let row = rowLength(declared)
				var index = 0
				while index < row {
					result.append((owner: owner, index: index, slot: info.pointee.layoutBases[position] + index))
					index += 1
				}
			}
			position += 1
		}
		position = 0
		while position + 2 < info.pointee.layoutLate.count {
			result.append((
				owner: TypeID(raw: info.pointee.layoutLate[position]),
				index: Int(info.pointee.layoutLate[position + 1]),
				slot: Int(info.pointee.layoutLate[position + 2])
			))
			position += 3
		}
		return result
	}

	/// Tells whether an instance of one class keeps every slot where it
	/// is when it becomes an instance of another: each attribute of
	/// `type` has the same slot in `other`.
	public func slotsStayInPlace(from type: TypeID, to other: TypeID) -> Bool {
		for place in attributeSlots(of: type) where slot(ofAttribute: place.index, declaredBy: place.owner, in: other) != place.slot {
			return false
		}
		return true
	}

	/// Number of slots of an instance of a class: the attributes of all
	/// the classes it inherits from and its own, after the fields of the
	/// built-in representation it starts with.
	///
	/// This is the question whoever makes an object asks, and the layout
	/// counts as used from the first time it is asked: an attribute
	/// declared afterwards, in the class or in one it inherits from, gets
	/// a slot behind all the others, so that no slot of an object that may
	/// exist changes its meaning. Asking where an attribute lies
	/// (``slot(ofAttribute:declaredBy:in:)``) does not do that: until the
	/// number of slots has been asked for, a new attribute stands in the
	/// row of its class and the layout is worked out anew.
	///
	/// - Returns: The number; 0 for a type that is not a class.
	public func slotCount(of type: TypeID) -> Int {
		guard let info = classInfo(type) else {
			return 0
		}
		refreshLayout(type, info)
		if !info.pointee.isLaidOut {
			noteLaidOut(type, info)
		}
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
				if declared.pointee.attributes[index].lateOrder != 0 {
					// Added late: not in the row.
					break
				}
				return info.pointee.layoutBases[position] + index
			}
			position -= 1
		}
		position = 0
		while position + 2 < info.pointee.layoutLate.count {
			if info.pointee.layoutLate[position] == owner.raw && Int(info.pointee.layoutLate[position + 1]) == index {
				return Int(info.pointee.layoutLate[position + 2])
			}
			position += 3
		}
		return -1
	}

	// MARK: The plan of construction

	// The steps behind the `BUILD` or the `TWEAK` of a class whose roles
	// brought candidates with one signature: one step for each candidate
	// that stands outside the dispatcher, in the order of the roles.
	@inline(never)
	static func appendTied(
		_ kind: ConstructionStep.Kind,
		named name: Symbol,
		of member: TypeID,
		_ declared: UnsafeMutablePointer<ClassRecord>,
		to plan: inout [ConstructionStep]
	) {
		var index = 0
		while index < declared.pointee.tiedConstructors.count {
			let tied = declared.pointee.tiedConstructors[index]
			if tied.name == name {
				plan.append(ConstructionStep(kind: kind, type: member, attribute: index, callee: tied.code))
			}
			index += 1
		}
	}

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
				if !declared.pointee.tiedConstructors.isEmpty {
					TypeTable.appendTied(.buildTied, named: build, of: member, declared, to: &plan)
				}
			} else if declared.pointee.attributes.contains(where: { $0.declaration.isBuilt }) {
				plan.append(ConstructionStep(kind: .initialize, type: member))
			}
			attribute = 0
			while attribute < declared.pointee.attributes.count {
				if declared.pointee.attributes[attribute].isRequired {
					plan.append(ConstructionStep(kind: .require, type: member, attribute: attribute))
				}
				attribute += 1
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
				if !declared.pointee.tiedConstructors.isEmpty {
					TypeTable.appendTied(.tweakTied, named: tweak, of: member, declared, to: &plan)
				}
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
