// Roles and subsets as internal types.
//
// A role is a type that is never instantiated: it has a type object, the
// linearization `[role, Any, Mu]`, and no methods of its own. What it gives
// a class it gives when it is composed: its body, a piece of code, runs once
// for every class that does the role, with the class as its first argument,
// and adds the methods and attributes to that class. At run time there is
// nothing left of a role but the entry in the list of types the class passes
// for, which is what a type check reads.
//
// A role declared under a name is a group of candidates: several bodies with
// different signatures (`role R[::T]`, `role R[$a, $b]`). `R[Int]` is a type
// of its own, a parameterization, which remembers its group and its
// arguments; the same arguments give the same type every time.
//
// A subset is a type that is never the type of a value: it names a base type
// and a piece of code that refines it.

struct RoleRecord {
	// The role a parameterization was made from; the role itself for a
	// group.
	var group: TypeID
	// The arguments of a parameterization, each kept alive by the role.
	var arguments: [Value] = []
	// For a group: the dispatcher that holds the bodies as its candidates;
	// null until the first body is added.
	var dispatcher: ObjRef = .null
	// For a group: the parameterizations made so far, by the key of their
	// arguments.
	var parameterizations: [String: TypeID] = [:]
	// The class that stands in for the role when the role is used as one;
	// null until that first happens.
	var pun: TypeID = .null
	// The classes made by mixing roles into values, this role first among
	// them: by the type of the value and the roles.
	var mixins: [String: TypeID] = [:]
	// For a group: how many times a body of the role was given again as a
	// closure over a scope entered anew (a role declared in a loop). A
	// class made by mixing the role in is one of a generation: its methods
	// see the variables of the scope the body closed over then.
	var bodyGeneration: UInt32 = 0
	// For a group: the classes the role was declared to inherit from
	// (`role R is P`). A role inherits nothing itself; a class that does
	// the role, and the class that stands in for it, get them as parents.
	var parents: [TypeID] = []
	// For a group: which of `parents` belong to which body. Several
	// bodies under one name may each name parents of their own (`role R
	// is A`, `role R[::T] is B`); a body is told from the others by the
	// number of arguments it takes. Empty while no body was declared with
	// a parent, and for parents given without saying to which body they
	// belong: every use of the role brings all of `parents` then.
	var parentVariants: [RoleParentVariant] = []
	// For a group: what the compiler that declared the role saw it give,
	// kept for the compilers of later units; nil for a role nobody
	// described, and for one with several bodies.
	var facts: RoleFacts?
	// For a group: the types that stand for its bodies one by one, in the
	// order of the bodies; null in the place of a body nobody has asked
	// for. Empty for nearly every role: such a type is made the first
	// time a program looks at one body alone.
	var variants: [TypeID] = []
	// For a type that stands for one body of its group: the place of the
	// body among the bodies, counted from 1; 0 for every other role.
	var variantPlace: UInt32 = 0
	// For a group: the methods its bodies were given after they were
	// declared, each kept alive by the role.
	var lateMethods: [RoleLateMethod] = []
	// For a parameterization: the arguments given by name, in the order
	// of their names, and the names; `arguments` holds none of them. Each
	// value is kept alive by the role.
	var namedArguments: [Value] = []
	var argumentNames: [Symbol] = []

	init(group: TypeID) {
		self.group = group
	}

	static func scanRoots(_ info: UnsafeMutablePointer<RoleRecord>, _ heap: inout Heap) {
		if !info.pointee.dispatcher.isNull {
			heap.markRoot(.object(info.pointee.dispatcher))
		}
		var index = 0
		while index < info.pointee.arguments.count {
			heap.markRoot(info.pointee.arguments[index])
			index += 1
		}
		index = 0
		while index < info.pointee.namedArguments.count {
			heap.markRoot(info.pointee.namedArguments[index])
			index += 1
		}
		index = 0
		while index < info.pointee.lateMethods.count {
			heap.markRoot(.object(info.pointee.lateMethods[index].code))
			index += 1
		}
	}
}

// A method a body of a role was given after its declaration: every class
// that takes the body in from then on gets the method when the body has run.
struct RoleLateMethod: BitwiseCopyable {
	var name: Symbol
	// A closure, a code object or a dispatcher.
	var code: ObjRef
	// The place of the body among the bodies of the group, from 1.
	var place: UInt32
	// Whether the method is one candidate of a `multi`.
	var isMulti: Bool
}

// The parents of one body of a role: a run of `RoleRecord.parents`, and the
// numbers of arguments the body takes.
struct RoleParentVariant: BitwiseCopyable, Hashable {
	// The fewest and the most arguments the body takes; `UInt32.max` for
	// a body that takes any number.
	var minimum: UInt32
	var maximum: UInt32
	// Where the parents of the body start in `RoleRecord.parents`, and
	// how many they are.
	var first: UInt32
	var count: UInt32
}

/// What the text of a role shows about the role: the names it gives a
/// class and the names it asks for. A compiler records it where it declares
/// the role (``Runtime/setRoleFacts(_:of:)``), so that a unit compiled
/// later, which has no text of the role, can still refuse a class that
/// does the role wrongly before any code runs.
public struct RoleFacts {
	/// The methods the role gives, those of the roles it does included:
	/// a private one under its name with `!` in front.
	public var given: [String] = []
	/// For each name of ``given``, the role that declares the method.
	public var givenOrigins: [TypeID] = []
	/// The methods the role only asks for.
	public var required: [String] = []
	/// The attributes the role declares, as methods name them (`$!x`).
	public var attributes: [String] = []
	/// The `multi` methods the role gives with a body: the name, a blank,
	/// and the signature without its parentheses.
	public var multis: [String] = []
	/// The `multi` methods the role only asks for, written the same way.
	public var stubbedMultis: [String] = []
	/// The names of the types the role takes as parameters (`::T`).
	public var typeParameters: [String] = []

	/// Creates facts that say the role gives and asks for nothing.
	public init() {}
}

struct SubsetRecord {
	// The type the subset refines: a class, a role or another subset.
	var base: TypeID
	// The code that tells whether a value of the base type belongs to the
	// subset; null for a subset declared without a condition, and until
	// the scope that declares the subset is entered.
	var refinement: ObjRef = .null
}

extension TypeTable {
	// MARK: Roles

	/// Tells whether a type is a role: a group or a parameterization.
	public func isRole(_ type: TypeID) -> Bool {
		record(type).pointee.roleInfo != nil
	}

	func roleInfo(_ type: TypeID) -> UnsafeMutablePointer<RoleRecord>? {
		record(type).pointee.roleInfo
	}

	// Makes a type a role. Done once, right after the type is defined.
	mutating func makeRole(_ type: TypeID, group: TypeID) {
		let target = record(type)
		precondition(target.pointee.roleInfo == nil, "the type is a role already")
		let info = UnsafeMutablePointer<RoleRecord>.allocate(capacity: 1)
		info.initialize(to: RoleRecord(group: group))
		target.pointee.roleInfo = info
	}

	/// The role a parameterization was made from; the role itself when it
	/// is not a parameterization, and `TypeID.null` for a type that is not
	/// a role.
	public func roleGroup(of type: TypeID) -> TypeID {
		roleInfo(type)?.pointee.group ?? .null
	}

	/// Tells whether a type is the class that stands in for a role used as
	/// a class.
	public func isPun(_ type: TypeID) -> Bool {
		guard let info = classInfo(type) else {
			return false
		}
		return info.pointee.punOf != .null
	}

	/// The roles composed into a class directly, in the order they were
	/// composed; empty for a type that is not a class.
	public func roles(of type: TypeID) -> [TypeID] {
		classInfo(type)?.pointee.roles ?? []
	}

	// MARK: Conformance

	/// The roles a type passes for: its own and those of the types it
	/// inherits from, without the types of its linearization.
	public func conformances(of type: TypeID) -> [TypeID] {
		let entry = record(type)
		var result: [TypeID] = []
		var index = entry.pointee.mroCount
		while index < entry.pointee.conformCount {
			result.append(entry.pointee.mro[index])
			index += 1
		}
		return result
	}

	// Adds one role to what a single type passes for, unless it is there.
	func appendConformance(_ role: TypeID, to type: TypeID) {
		let entry = record(type)
		var index = 0
		while index < entry.pointee.conformCount {
			if entry.pointee.mro[index] == role {
				return
			}
			index += 1
		}
		if entry.pointee.conformCount == entry.pointee.conformCapacity {
			let capacity = entry.pointee.conformCapacity * 2 + 2
			let grown = UnsafeMutablePointer<TypeID>.allocate(capacity: capacity)
			grown.moveInitialize(from: entry.pointee.mro, count: entry.pointee.conformCount)
			entry.pointee.mro.deallocate()
			entry.pointee.mro = grown
			entry.pointee.conformCapacity = capacity
		}
		entry.pointee.mro[entry.pointee.conformCount] = role
		entry.pointee.conformCount += 1
		// What is passed for is seldom a class; one that is has a type
		// below it now.
		if let info = classInfo(role) {
			info.pointee.hasDescendant = true
		}
	}

	/// Makes a type pass for some roles: a subtype test of the type, and
	/// of every type that inherits from it, against one of the roles is
	/// true from now on. What the roles pass for themselves (the roles a
	/// role does, the group of a parameterization) is included.
	///
	/// - Parameters:
	///   - roles: The roles.
	///   - type: The type that does them.
	public func addConformance(_ roles: [TypeID], to type: TypeID) {
		var all: [TypeID] = []
		for role in roles {
			all.append(role)
			all.append(contentsOf: conformances(of: role))
		}
		let table = storage.pointee
		var index = 1
		while index < table.count {
			let candidate = TypeID(raw: UInt32(index))
			index += 1
			let entry = record(candidate)
			var inherits = false
			var position = 0
			// What passes for the type without inheriting from it counts
			// as well: a role declared with a parent passes for that
			// class, and for the roles the class does later.
			while position < entry.pointee.conformCount {
				if entry.pointee.mro[position] == type {
					inherits = true
					break
				}
				position += 1
			}
			if inherits {
				for role in all where role != candidate {
					appendConformance(role, to: candidate)
				}
			}
		}
	}

	// MARK: Subsets

	/// Tells whether a type is a subset.
	public func isSubset(_ type: TypeID) -> Bool {
		record(type).pointee.subsetInfo != nil
	}

	func subsetInfo(_ type: TypeID) -> UnsafeMutablePointer<SubsetRecord>? {
		record(type).pointee.subsetInfo
	}

	mutating func makeSubset(_ type: TypeID, base: TypeID) {
		let target = record(type)
		precondition(target.pointee.subsetInfo == nil, "the type is a subset already")
		let info = UnsafeMutablePointer<SubsetRecord>.allocate(capacity: 1)
		info.initialize(to: SubsetRecord(base: base))
		target.pointee.subsetInfo = info
	}

	/// The type a subset stands for when types are compared by name: its
	/// base, followed through subsets of subsets. A type that is not a
	/// subset is its own.
	public func subsetBase(of type: TypeID) -> TypeID {
		var current = type
		while let info = subsetInfo(current) {
			current = info.pointee.base
		}
		return current
	}

	/// The type a subset was declared `of`, which may be a subset itself;
	/// `TypeID.null` for a type that is not a subset.
	public func directSubsetBase(of type: TypeID) -> TypeID {
		subsetInfo(type)?.pointee.base ?? .null
	}
}
