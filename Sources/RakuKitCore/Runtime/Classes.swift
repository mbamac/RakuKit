// Classes declared by a program: declaration, attributes, construction,
// cloning and the metaobject.
//
// The data of a class is in `Types/ClassRecord.swift`; this file is what
// the runtime does with it.
//
// Attributes. A slot of an instance is empty until the attribute is first
// asked for; it then gets what the attribute holds: a `Scalar` for the sigil
// `$`, an `Array` for `@`, a `Hash` for `%`. An object whose attributes are
// never touched costs one cell.
//
// Whether an attribute has been given a value decides whether its default
// value is computed, and reading does not count. So the container a `$`
// attribute starts with carries a descriptor of its own, marked
// `uninitialized`, which the first accepted assignment replaces with the
// descriptor the attribute was declared with (`Runtime.assign`); an array and
// a hash carry a mark in their header until they are assigned to as a whole,
// and count as given a value as soon as they hold an element.
// A binding replaces the content of the slot, which is then no such fresh
// container any more. A natively typed attribute has no state to tell "never
// assigned" by: it counts as not given a value while it holds the zero of its
// type.
//
// Construction. `new` and `bless` are one piece of bytecode, assembled here,
// that walks the plan of the class: the steps that need no call (creating the
// object, taking named arguments for attributes) are native functions, and
// the steps that run code of the program (`BUILD`, `TWEAK`, default values)
// are calls made by that bytecode, in frames of the virtual machine like any
// other call. Nothing of a construction waits on the native stack.

/// The mark an `Array` or a `Hash` made for an attribute carries in the
/// free bits of its header until it is assigned to as a whole.
enum AttributeMark {
	static let unassigned: UInt16 = 1 << 15
	/// The mark of an instance whose slots were moved out of it: its one
	/// remaining field refers to the cell that holds them.
	static let relocated: UInt16 = 1 << 14
}

extension DescriptorFlags {
	/// The descriptor of the container of an attribute that has not been
	/// given a value. Such a descriptor is never `unconstrained`, so the
	/// inline path of an assignment leaves the container to the full one,
	/// which gives it the descriptor in ``DescriptorLayout/settled``.
	public static let uninitialized = DescriptorFlags(rawValue: 1 << 6)
}

extension DescriptorLayout {
	/// Only in a descriptor marked ``DescriptorFlags/uninitialized``: the
	/// descriptor the container takes with its first value.
	@inlinable @inline(__always)
	public static var settled: Int { 3 }

	/// Number of fields of a descriptor marked
	/// ``DescriptorFlags/uninitialized``.
	@inlinable @inline(__always)
	public static var uninitializedFieldCount: Int { 4 }
}

/// Field indices of a metaobject: the object `.HOW` gives.
public enum MetaObjectLayout {
	/// The type object of the type the metaobject describes.
	@inlinable @inline(__always)
	public static var type: Int { 0 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 1 }
}

/// The native functions compiled code calls for classes. None of them is a
/// routine: no name in a program reaches them.
///
/// A class is named by its type object, which compiled code holds as a
/// constant. An attribute is named by a key, an `Int` made by
/// ``Runtime/attributeKey(declaredBy:index:)`` from the class that declares
/// it and its index in that class.
public struct ClassIntrinsics: BitwiseCopyable, Sendable {
	/// What the body of a class calls first. One argument: the class. A
	/// class whose body has run before loses what that run gave it.
	/// Returns the class.
	public var beginClass: NativeID
	/// Adds a method. Three arguments: the class, the name, a string, and
	/// the closure. Returns the closure.
	public var addMethod: NativeID
	/// Adds a submethod. The arguments and the result of ``addMethod``.
	public var addSubmethod: NativeID
	/// Adds a `multi` candidate to the dispatcher the class has under the
	/// name, which is made on the way, with the candidates the class
	/// inherits. Three arguments: the class, the name, the closure. Returns
	/// the dispatcher.
	public var addMultiMethod: NativeID
	/// The dispatcher a class has under a method name, made if need be:
	/// what a `proto` is given to with ``CoreIntrinsics/setProto``. Two
	/// arguments: the class and the name.
	public var methodDispatcher: NativeID
	/// Gives an attribute its default value. Three arguments: the class,
	/// the index of the attribute among those of the class, and a closure
	/// that takes the object being constructed and returns the value.
	/// Returns the closure.
	public var setAttributeDefault: NativeID
	/// What the body of a class calls last. One argument: the class.
	/// Returns the class.
	public var composeClass: NativeID
	/// An attribute as it is: the container, the array or the hash. Two
	/// arguments: the object and the key of the attribute. Fails for a
	/// type object.
	public var attribute: NativeID
	/// The value of an attribute: as ``attribute``, without the container.
	/// Reading a `$` attribute that was never touched makes nothing.
	public var attributeValue: NativeID
	/// `$!x := value`. Three arguments: the object, the key, and what the
	/// attribute stands for from now on, as it is. Returns the third.
	public var bindAttribute: NativeID
	/// What a method name known only when the call runs resolves to, as
	/// something to call with the invocant as the first argument. Two
	/// arguments: the invocant and the name, a string. Returns the code of
	/// a method written in the language; ``Value/absent`` when there is no
	/// such method or it is written in Swift, which leaves the call to
	/// ``CoreIntrinsics/callMethodNamed``.
	public var methodCallable: NativeID
	/// `.WHAT`: the type object of a value's type. One argument. A program
	/// cannot give the word another meaning, so it is no method call.
	public var what: NativeID
	/// `.HOW`: the metaobject of a value's type. One argument. Like
	/// ``what``, not a method call.
	public var how: NativeID
	/// What compiled code calls for a routine named with its package
	/// (`XYZ::foo(…)`) when the package holds no routine of the name. Two
	/// arguments: the name of the routine and the name of the package,
	/// strings. Always fails.
	public var missingSymbol: NativeID

	/// Creates a set of zero identifiers; `Runtime.init` fills them in.
	public init() {
		missingSymbol = NativeID(raw: 0)
		methodCallable = NativeID(raw: 0)
		what = NativeID(raw: 0)
		how = NativeID(raw: 0)
		beginClass = NativeID(raw: 0)
		addMethod = NativeID(raw: 0)
		addSubmethod = NativeID(raw: 0)
		addMultiMethod = NativeID(raw: 0)
		methodDispatcher = NativeID(raw: 0)
		setAttributeDefault = NativeID(raw: 0)
		composeClass = NativeID(raw: 0)
		attribute = NativeID(raw: 0)
		attributeValue = NativeID(raw: 0)
		bindAttribute = NativeID(raw: 0)
	}
}

// What the runtime keeps at hand for classes.
struct ClassSupport: BitwiseCopyable {
	// The names of the two methods a construction plan looks for.
	var build = Symbol.null
	var tweak = Symbol.null
	// `new`, for a construction started from Swift.
	var new = Symbol.null
	// `sink`, and the number of methods of that name code of a program
	// has given to classes so far. While it is 0 no value nobody reads
	// is asked whether it has such a method.
	var sink = Symbol.null
	var sinkMethodCount: Int32 = 0
	// `defined`, and the number of methods of that name code of a
	// program has given to classes so far. While it is 0 no value is
	// asked through a method whether it is defined.
	var defined = Symbol.null
	var definedMethodCount: Int32 = 0
	// The methods a class answers a subscript with, and the number of
	// methods with such a name (one that ends in `-KEY` or `-POS`) code
	// of a program has given to classes so far. While it is 0 no
	// subscript looks for one. See `Runtime/Subscripts.swift`.
	var atKey = Symbol.null
	var atPos = Symbol.null
	var assignKey = Symbol.null
	var assignPos = Symbol.null
	var existsKey = Symbol.null
	var existsPos = Symbol.null
	var deleteKey = Symbol.null
	var deletePos = Symbol.null
	var subscriptMethodCount: Int32 = 0
	// `WHICH`, counted the same way: the identity of a value is asked of
	// a method only once a class has one.
	var which = Symbol.null
	var whichMethodCount: Int32 = 0
	// `iterator` and `list`, and the number of methods `iterator` given
	// to classes so far: a `for` loop walks an object of a class with
	// one through its `list`, and asks no object before there is one.
	var iterator = Symbol.null
	var list = Symbol.null
	var iteratorMethodCount: Int32 = 0
	// The type of the values `Type:D` and `Type:U` stand for, once the
	// first of them has been made (`Runtime.definiteTypeType`).
	var definiteType = TypeID.null
	// The type of metaobjects.
	var metaType = TypeID.null
	// The types of the metaobjects of roles, subsets and enumerations,
	// each derived from `metaType`, and the type every enumeration is
	// derived from.
	var roleMetaType = TypeID.null
	var subsetMetaType = TypeID.null
	var enumMetaType = TypeID.null
	var enumerationType = TypeID.null
	// The type of the objects that describe attributes.
	var attributeType = TypeID.null
	// The types that stand for the roles the sigils `@`, `%` and `&` ask
	// for.
	var positionalRole = TypeID.any
	var associativeRole = TypeID.any
	var callableRole = TypeID.any
	// `CALL-ME`, and the code that calls that method on a value that is
	// called without being code; a permanent root of its closure. See
	// `enterCallMe`.
	var callMe = Symbol.null
	var callMeDriver: RootIndex? = nil
}

/// The native side of classes, and the pattern for the methods every
/// object has.
///
/// **A method of `Mu` or `Any` written in Swift** follows the pattern of
/// ``CoreMethods``, with two things to keep in mind because programs
/// declare classes:
///
/// - the invocant can be an instance of a class of the program. It is an
///   object without a payload whose fields are the slots of its
///   attributes; ``Runtime/publicAttributes(of:)`` lists the public ones
///   with their values, for a method that shows an object (`gist`, `raku`);
/// - a class of the program can declare the same method, and then that one
///   is called: a built-in must not assume it is the only answer to its
///   name. In particular the fast paths that skip the method lookup for
///   exact core types must stay limited to those exact types.
///
/// A built-in method cannot take named arguments. The three methods of
/// `Mu` that have to (`new`, `bless`, `clone`) are bytecode assembled in
/// this file around a native function.
enum CoreClasses {
	// The type an argument stands for: the type of the value, which for a
	// type object is the type itself.
	static func typeArgument(_ runtime: inout Runtime, _ argument: Value, _ function: String) throws(Raise) -> TypeID {
		let type = runtime.heap.typeID(of: runtime.heap.decont(argument))
		guard type != .null else {
			throw runtime.fail(.invalidOperand, "\(function) needs a type")
		}
		return type
	}

	static func nameArgument(_ runtime: inout Runtime, _ argument: Value, _ function: String) throws(Raise) -> String {
		let value = runtime.heap.decont(argument)
		guard runtime.heap.isStr(value) else {
			throw runtime.fail(.invalidOperand, "\(function) needs a name")
		}
		return runtime.heap.string(of: value)
	}

	// The class and the index of an attribute key.
	static func keyArgument(_ runtime: inout Runtime, _ argument: Value, _ function: String) throws(Raise) -> (owner: TypeID, index: Int) {
		guard argument.isInt, argument.intValue >= 0 else {
			throw runtime.fail(.invalidOperand, "\(function) needs the key of an attribute")
		}
		let bits = UInt64(bitPattern: argument.intValue)
		let owner = TypeID(raw: UInt32(truncatingIfNeeded: bits >> 32))
		guard runtime.types.isValid(owner) else {
			throw runtime.fail(.invalidOperand, "\(function) needs the key of an attribute")
		}
		return (owner: owner, index: Int(bits & 0xFFFF_FFFF))
	}

	// MARK: Declaration

	static func beginClass(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "begin-class", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "begin-class")
		runtime.beginClassBody(type)
		return arguments[0]
	}

	static func addMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-method", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "add-method")
		let name = try nameArgument(&runtime,arguments[1], "add-method")
		try runtime.addCodeMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	static func addSubmethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-submethod", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "add-submethod")
		let name = try nameArgument(&runtime,arguments[1], "add-submethod")
		try runtime.addSubmethod(name, to: type, arguments[2])
		return arguments[2]
	}

	static func addMultiMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-multi-method", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "add-multi-method")
		let name = try nameArgument(&runtime,arguments[1], "add-multi-method")
		return try runtime.addMultiMethod(name, to: type, arguments[2])
	}

	static func methodDispatcher(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "method-dispatcher", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "method-dispatcher")
		let name = try nameArgument(&runtime,arguments[1], "method-dispatcher")
		// Asked for by the `proto` of the class itself.
		return try runtime.methodDispatcher(named: name, in: type, inheriting: false)
	}

	static func setAttributeDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "set-attribute-default", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "set-attribute-default")
		guard arguments[1].isInt else {
			throw runtime.fail(.invalidOperand, "set-attribute-default needs the index of an attribute")
		}
		try runtime.setAttributeDefault(arguments[2], forAttribute: Int(arguments[1].intValue), of: type)
		return arguments[2]
	}

	static func composeClass(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "compose-class", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "compose-class")
		runtime.composeClass(type)
		return arguments[0]
	}

	// MARK: Attributes

	static func attribute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "attribute", &runtime)
		let key = try keyArgument(&runtime,arguments[1], "attribute")
		return try runtime.attribute(of: arguments[0], declaredBy: key.owner, index: key.index)
	}

	static func attributeValue(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "attribute-value", &runtime)
		let key = try keyArgument(&runtime,arguments[1], "attribute-value")
		return try runtime.attributeValue(of: arguments[0], declaredBy: key.owner, index: key.index)
	}

	static func bindAttribute(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "bind-attribute", &runtime)
		let key = try keyArgument(&runtime,arguments[1], "bind-attribute")
		try runtime.bindAttribute(of: arguments[0], declaredBy: key.owner, index: key.index, to: arguments[2])
		return arguments[2]
	}

	// MARK: Calls

	static func methodCallable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "method-callable", &runtime)
		let text = try runtime.stringify(arguments[1])
		guard let name = runtime.symbols.lookup(text) else {
			return .absent
		}
		let entry = runtime.findMethod(name, on: arguments[0])
		return entry.kind == .code ? .object(entry.code) : .absent
	}

	static func missingSymbol(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "missing-symbol", &runtime)
		let routine = try nameArgument(&runtime, arguments[0], "missing-symbol")
		let package = try nameArgument(&runtime, arguments[1], "missing-symbol")
		throw runtime.raise(.adHoc, "Could not find symbol '&\(routine)' in '\(package)'")
	}

	// `Mu.hash`, which is what `%( … )` calls: a hash is the answer
	// itself; anything else gives a new hash, filled by the rule of
	// assignment to a hash. Braces flatten what they hold and this does
	// not: `%( a => 1, <b c> )` has a list for a key. A type object and
	// `Nil` hold nothing, and give an empty hash.
	static func muHash(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(1, arguments, "hash", &runtime)
		let value = runtime.heap.decont(arguments[0])
		if runtime.heap.isHash(value) {
			return value
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let hash = runtime.heap.keep(runtime.makeHash())
		if value.isObject, runtime.heap.header(of: value.ref).isTypeObject {
			return hash
		}
		try runtime.hashAssign(hash.ref, from: arguments[0])
		return hash
	}

	// MARK: Construction

	// The steps of the constructor's bytecode. Each takes the object in
	// argument 0.

	// A new instance of the type of the invocant, with nothing set.
	static func create(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try typeArgument(&runtime,arguments[0], "CREATE")
		return try runtime.makeInstance(of: type)
	}

	// Number of steps of the object's construction plan. Arguments: the
	// object and the hash of named arguments.
	//
	// What an `X::AdHoc` carries is a field of the machine, not an
	// attribute a step of the plan could fill: the argument `payload`
	// goes there now.
	static func planLength(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = runtime.heap.typeID(of: arguments[0])
		if arguments.count > 1, runtime.types.isSubtype(type, of: .adHoc), runtime.isException(arguments[0]) {
			let named = runtime.heap.decont(arguments[1])
			if runtime.heap.isHash(named) {
				let found = runtime.hashFind(named.ref, "payload")
				if !found.isAbsent {
					runtime.heap.setField(arguments[0].ref, ExceptionLayout.payload, runtime.heap.decont(found))
				}
			}
		}
		return .int(Int64(runtime.constructionStepCount(of: type)))
	}

	// Carries out step `arguments[2]` of the plan as far as that needs no
	// call. Arguments: the object, the hash of named arguments, the number
	// of the step. Returns 0 when the step is done, 1 when the bytecode
	// has to call its code with the object and the named arguments, 2 when
	// it has to call its code with the object and store the result as the
	// default value of the step's attribute.
	static func constructStep(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let object = arguments[0]
		guard let step = runtime.constructionStep(of: object, arguments[2]) else {
			return .int(0)
		}
		switch step.kind {
		case .initialize:
			try runtime.initializeAttributes(of: object, declaredBy: step.type, from: arguments[1])
			return .int(0)
		case .build, .tweak:
			return .int(1)
		case .applyDefault:
			let isSet = try runtime.isAttributeSet(of: object, declaredBy: step.type, index: step.attribute)
			return .int(isSet ? 0 : 2)
		case .makeContainer:
			try runtime.makeAttributeContainer(
				of: object, declaredBy: step.type, index: step.attribute, type: .object(step.callee), from: .absent)
			return .int(0)
		}
	}

	// The code of a step. Arguments: the object and the number of the
	// step.
	static func constructCallee(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let step = runtime.constructionStep(of: arguments[0], arguments[1]), !step.callee.isNull else {
			throw runtime.fail(.invalidOperand, "The construction plan has no code at this step")
		}
		return .object(step.callee)
	}

	// Assigns the default value a step has computed. Arguments: the
	// object, the number of the step, the value. Returns the object.
	static func storeDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let step = runtime.constructionStep(of: arguments[0], arguments[1]), step.kind == .applyDefault else {
			throw runtime.fail(.invalidOperand, "The construction plan has no default value at this step")
		}
		let target = try runtime.attribute(of: arguments[0], declaredBy: step.type, index: step.attribute)
		try runtime.assign(arguments[2], to: target)
		return arguments[0]
	}

	// `clone`. Arguments: the invocant and the hash of named arguments.
	static func cloneWith(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try runtime.clone(arguments[0], replacing: arguments.count > 1 ? arguments[1] : .absent)
	}

	// MARK: Methods of every object

	// `Mu.HOW`: the metaobject of the invocant's type.
	static func muHow(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = try typeArgument(&runtime,arguments[0], "HOW")
		return runtime.metaObject(of: type)
	}

	// `Mu.WHERE`: a number that tells two objects apart for as long as
	// both are alive. Objects never move, so the place of an object is one.
	static func muWhere(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		return .int(invocant.holdsReference ? Int64(invocant.ref.index) << 4 : 0)
	}

	// `Mu.WHICH`: the identity of a value as text. An object is told by
	// its type and its place; a value that is what it holds (a number, a
	// string) by its type and its text.
	static func muWhich(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = arguments[0]
		let name = runtime.typeName(of: invocant)
		if invocant.isObject && runtime.heap.header(of: invocant.ref).isTypeObject {
			return runtime.heap.makeStr("\(name)|U\(invocant.ref.index)")
		}
		if runtime.heap.isStr(invocant) || runtime.heap.isInteger(invocant) || invocant.isNum || invocant.isBool {
			let text = try runtime.stringify(invocant)
			return runtime.heap.makeStr("\(name)|\(text)")
		}
		return runtime.heap.makeStr("\(name)|\(invocant.holdsReference ? Int(invocant.ref.index) : 0)")
	}

	// `Mu.REPR`: the name of the representation. Every object answers
	// with the one name programs test for.
	static func muRepr(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		runtime.heap.makeStr("P6opaque")
	}

	// MARK: Methods of the metaobject

	// The type a method of the metaobject is asked about: that of its
	// argument, or the one the metaobject describes when it was given none.
	static func subject(_ runtime: inout Runtime, _ arguments: Arguments) -> TypeID {
		if arguments.count > 1 {
			let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[1]))
			if type != .null {
				return type
			}
		}
		let how = arguments[0]
		if how.isObject, Int(runtime.heap.header(of: how.ref).fieldCount) >= MetaObjectLayout.fieldCount {
			return runtime.heap.typeID(of: runtime.heap.field(how.ref, MetaObjectLayout.type))
		}
		return runtime.heap.typeID(of: how)
	}

	// `.^name`.
	static func howName(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var type = subject(&runtime, arguments)
		if arguments.count > 1 {
			// An array or a hash declared with a type for its elements is
			// named after that type, as its `.WHAT` is.
			let asked = runtime.heap.decont(arguments[1])
			if asked.isObject, type != .null, type == runtime.classSupport.definiteType,
				!runtime.heap.header(of: asked.ref).isTypeObject
			{
				// A type narrowed by `:D` or `:U` is a value that holds
				// the type; its name is the name it is written with.
				return runtime.heap.makeStr(CoreCaptures.definiteText(&runtime, asked))
			}
			if asked.isObject, runtime.heap.isList(asked) || runtime.heap.isHash(asked),
				let typed = runtime.typedContainerObject(of: asked)
			{
				type = runtime.heap.typeID(of: typed)
			}
		}
		return runtime.heap.makeStr(runtime.types.name(of: type))
	}

	// `.^find_method(name)`: the method as something to call with an
	// invocant; the type object `Mu` when there is none.
	static func howFindMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "find_method", &runtime)
		let text = try runtime.stringify(arguments[2])
		let missing = Value.object(runtime.types.typeObject(of: .mu))
		guard let name = runtime.symbols.lookup(text) else {
			return missing
		}
		let type = subject(&runtime, arguments)
		let entry = runtime.types.findMethod(name, in: type)
		switch entry.kind {
		case .code:
			return .object(entry.code)
		case .native:
			// Code that hands whatever it is called with, the invocant
			// first, the arguments passed by name included, to the
			// function: made once for each function and kept.
			guard let callable = runtime.callableValue(of: entry.native, named: text) else {
				throw runtime.raise(.notYetImplemented, "The built-in method '\(text)' as a value not yet implemented. Sorry.")
			}
			return callable
		case .absent:
			return missing
		}
	}

	// `.HOW.isa(object, type)`.
	static func howIsa(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "isa", &runtime)
		let wanted = runtime.heap.typeID(of: runtime.heap.decont(arguments[2]))
		guard wanted != .null else {
			return .int(0)
		}
		let type = subject(&runtime, arguments)
		// The metaobject answers with a number, unlike the method `isa`.
		return .int(runtime.types.isSubtype(type, of: wanted) ? 1 : 0)
	}

	// `.^mro`: the type objects of the method resolution order.
	static func howMro(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = subject(&runtime, arguments)
		let members = runtime.types.mro(of: type)
		return typeObjects(&runtime, members)
	}

	// A `List` of the type objects of some types. Type objects are kept
	// alive by their types, so the row needs no roots of its own.
	static func typeObjects(_ runtime: inout Runtime, _ members: [TypeID]) -> Value {
		var objects: [Value] = []
		objects.reserveCapacity(members.count)
		for member in members {
			objects.append(.object(runtime.types.typeObject(of: member)))
		}
		return runtime.makeList(objects)
	}
}

extension Runtime {
	// MARK: Declaring a class

	/// Declares a class: a type whose instances are a row of attribute
	/// slots.
	///
	/// This is the first step of a class declaration, done while the
	/// program is compiled; the attributes follow with
	/// ``declareAttribute(_:in:)``. Methods and default values are added
	/// when the body of the class runs.
	///
	/// - Parameters:
	///   - name: The name of the class.
	///   - parents: The direct parents in declaration order; `Any` when
	///     empty.
	/// - Returns: The type.
	/// - Throws: ``TypeDefinitionError`` when a parent is unknown or the
	///   parents have no consistent linearization.
	public mutating func declareClass(name: String, parents: [TypeID] = []) throws -> TypeID {
		let type = try defineType(name: name, parents: parents.isEmpty ? [.any] : parents)
		makeClass(of: type)
		return type
	}

	// Makes a type that has just been defined a class.
	mutating func makeClass(of type: TypeID) {
		var instantiable = true
		for member in types.mro(of: type) where member != type {
			if !types.isClass(member) && !hasSlotRepresentation(member) {
				instantiable = false
			}
		}
		var firstSlot = types.isSubtype(type, of: .exception) ? ExceptionLayout.fieldCount : 0
		if types.isSubtype(type, of: .match) {
			// A grammar: its instances are matches.
			firstSlot = MatchLayout.fieldCount
		}
		if deferralSupport.proxyType != .null && types.isSubtype(type, of: deferralSupport.proxyType) {
			// A `Proxy`: what makes it a container lies in front of the
			// attributes.
			firstSlot = ProxyLayout.fieldCount
		}
		types.makeClass(type, firstSlot: firstSlot, isInstantiable: instantiable)
	}

	// Whether the values of a built-in type are a row of fields, so that a
	// class can inherit from the type and add its attributes after them.
	func hasSlotRepresentation(_ type: TypeID) -> Bool {
		type == .mu || type == .any || type == .cool
			|| types.isSubtype(type, of: .exception)
			|| types.isSubtype(type, of: .match)
			|| builtinRoles[type.raw] != nil
	}

	/// Declares an attribute of a class.
	///
	/// - Parameters:
	///   - declaration: The attribute.
	///   - type: A class made by ``declareClass(name:parents:)``.
	/// - Returns: The index of the attribute among those of the class,
	///   which together with the class names it from then on; `nil` when
	///   the class already declares an attribute of that name and sigil.
	@discardableResult
	public mutating func declareAttribute(_ declaration: AttributeDeclaration, in type: TypeID) -> Int? {
		guard let info = types.classInfo(type) else {
			preconditionFailure("an attribute declared in a type that is not a class")
		}
		if types.attributeIndex(named: declaration.name, sigil: declaration.sigil, in: type) != nil {
			return nil
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var record = AttributeRecord(
			declaration: declaration,
			symbol: symbols.intern(declaration.name),
			descriptor: .null,
			freshDescriptor: .null,
			defaultThunk: .null
		)
		let name = declaration.variableName
		let holdsOneValue = declaration.sigil == .scalar || declaration.sigil == .code
		if holdsOneValue && declaration.native != .none {
			record.descriptor = makeNativeDescriptor(declaration.native, name: name)
		} else {
			// An untyped attribute holds `Any` until it is given a value, a
			// typed one the type object of its type. An untyped array or
			// hash gets a descriptor too, like the one of a variable: it
			// carries the name the attribute was declared with.
			let initial = types.typeObject(of: declaration.type == .mu ? .any : declaration.type)
			record.descriptor = makeDescriptor(constraint: declaration.type, defaultValue: .object(initial), name: name)
		}
		if holdsOneValue && declaration.native == .none {
			heap.protect(.object(record.descriptor))
			// The same constraint, default and name, so that everything
			// that reads a descriptor reads this one alike; and the
			// descriptor to change to.
			record.freshDescriptor = makeUninitializedDescriptor(settlingTo: record.descriptor)
		}
		// Nothing allocates between the last descriptor and this line,
		// from which on the class keeps both alive.
		info.pointee.attributes.append(record)
		types.classesChanged()
		return info.pointee.attributes.count - 1
	}

	/// The key compiled code names an attribute by when it calls
	/// ``ClassIntrinsics/attribute`` and its kin.
	///
	/// - Parameters:
	///   - owner: The class that declares the attribute.
	///   - index: What ``declareAttribute(_:in:)`` returned.
	public static func attributeKey(declaredBy owner: TypeID, index: Int) -> Int64 {
		Int64(owner.raw) << 32 | Int64(UInt32(truncatingIfNeeded: index))
	}

	// MARK: The body of a class

	/// Starts the body of a class. A class whose body has run to its end
	/// before loses the methods, the submethods and the default values that
	/// run gave it: the body about to run gives them anew.
	public mutating func beginClassBody(_ type: TypeID) {
		if let info = types.classInfo(type), info.pointee.isComposed {
			types.clearClassBody(type)
		}
	}

	// What a method table can hold: a closure, a code object or a
	// dispatcher.
	mutating func methodCode(_ callable: Value, _ name: String) throws(Raise) -> ObjRef {
		let code = heap.decont(callable)
		guard heap.isInvocable(code) || heap.isDispatcher(code) else {
			throw fail(.invalidOperand, "The method '\(name)' has to be code")
		}
		return code.ref
	}

	/// Adds a method written in the language to a type.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The type that declares the method.
	///   - callable: A closure, a code object or a dispatcher; its first
	///     parameter is the invocant. The type keeps it alive.
	/// - Throws: ``Raise`` when `callable` is not code.
	public mutating func addCodeMethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		types.addMethod(.codeObject(code), named: symbols.intern(name), to: type)
		noteRoleMethod(code, named: name, in: type)
	}

	// Remembers a method as brought by the role whose body is adding its
	// methods to the class, if one is.
	mutating func noteRoleMethod(_ code: ObjRef, named name: String, in type: TypeID) {
		// Every way code becomes a method of a class comes through here.
		if name == "sink" {
			classSupport.sinkMethodCount += 1
		}
		if name == "defined" {
			classSupport.definedMethodCount += 1
		}
		if name.hasSuffix("-KEY") || name.hasSuffix("-POS") {
			classSupport.subscriptMethodCount += 1
		}
		if name == "WHICH" {
			classSupport.whichMethodCount += 1
		}
		if name == "iterator" {
			classSupport.iteratorMethodCount += 1
		}
		guard let info = types.classInfo(type), info.pointee.memberRole != .null else {
			return
		}
		info.pointee.roleMethods.append((role: info.pointee.memberRole, name: symbols.intern(name), code: code))
	}

	/// Adds a submethod to a class: a method that answers for the class
	/// alone and is not inherited. `BUILD` and `TWEAK` are submethods.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: A class.
	///   - callable: A closure or a code object; its first parameter is
	///     the invocant.
	/// - Throws: ``Raise`` when `callable` is not code or `type` is not a
	///   class.
	public mutating func addSubmethod(_ name: String, to type: TypeID, _ callable: Value) throws(Raise) {
		let code = try methodCode(callable, name)
		guard types.isClass(type) else {
			throw fail(.invalidOperand, "The submethod '\(name)' has to be added to a class")
		}
		types.addSubmethod(.codeObject(code), named: symbols.intern(name), to: type)
		noteRoleMethod(code, named: name, in: type)
	}

	/// The dispatcher a class has under a method name. When the class has
	/// none of its own, one is made and becomes the method of that name: it
	/// starts with the candidates, and the `proto`, of the dispatcher the
	/// class inherits under the name.
	///
	/// - Returns: The dispatcher; the class keeps it alive.
	/// - Parameters:
	///   - name: The method name.
	///   - type: The class.
	///   - inheriting: Whether a dispatcher made now starts with what the
	///     class inherits. A class that declares a `proto` of its own asks
	///     without: its `proto` and its candidates are all there is.
	public mutating func methodDispatcher(named name: String, in type: TypeID, inheriting: Bool = true) throws(Raise) -> Value {
		let symbol = symbols.intern(name)
		let own = types.ownMethod(symbol, of: type)
		if own.kind == .code && heap.isDispatcher(.object(own.code)) {
			return .object(own.code)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let dispatcher = heap.keep(makeDispatcher(name: name))
		// What the class inherits under the name is what the nearest
		// ancestor that declares the name has: a dispatcher hands on its
		// `proto` and its candidates, which include the ones it inherited
		// itself; a method that is no dispatcher hides everything behind it.
		let members = types.mro(of: type)
		var position = 1
		while inheriting && position < members.count {
			let inherited = types.ownMethod(symbol, of: members[position])
			position += 1
			guard inherited.isPresent else {
				continue
			}
			if inherited.kind == .code && heap.isDispatcher(.object(inherited.code)) {
				heap.setField(dispatcher.ref, DispatcherLayout.proto, heap.field(inherited.code, DispatcherLayout.proto))
				let list = heap.field(inherited.code, DispatcherLayout.candidates).ref
				var index = 0
				while index < heap.listCount(list) {
					try addCandidate(heap.listSlot(list, Int64(index)), to: dispatcher)
					index += 1
				}
			}
			break
		}
		types.addMethod(.codeObject(dispatcher.ref), named: symbol, to: type)
		return dispatcher
	}

	/// Adds a `multi` candidate to a method of a class.
	///
	/// - Parameters:
	///   - name: The method name.
	///   - type: The class.
	///   - candidate: A closure or a code object whose first parameter is
	///     the invocant, typed with the class.
	/// - Returns: The dispatcher that is the method of that name.
	@discardableResult
	public mutating func addMultiMethod(_ name: String, to type: TypeID, _ candidate: Value) throws(Raise) -> Value {
		let dispatcher = try methodDispatcher(named: name, in: type)
		// The class keeps the dispatcher alive.
		try addCandidate(candidate, to: dispatcher)
		let code = heap.decont(candidate)
		if code.isObject {
			noteRoleMethod(code.ref, named: name, in: type)
		}
		return dispatcher
	}

	/// Gives an attribute the code of its default value.
	///
	/// - Parameters:
	///   - thunk: A closure or a code object that takes the object being
	///     constructed and returns the value.
	///   - index: The index of the attribute among those of the class.
	///   - type: The class.
	/// - Throws: ``Raise`` when there is no such attribute or `thunk` is
	///   not code.
	public mutating func setAttributeDefault(_ thunk: Value, forAttribute index: Int, of type: TypeID) throws(Raise) {
		let code = heap.decont(thunk)
		guard let info = types.classInfo(type), index >= 0, index < info.pointee.attributes.count, heap.isInvocable(code) else {
			throw fail(.invalidOperand, "A default value needs an attribute of the class and code that computes it")
		}
		info.pointee.attributes[index].defaultThunk = code.ref
		types.classesChanged()
	}

	/// Ends the body of a class: the class is complete, and the plan of
	/// constructing its instances is computed.
	public mutating func composeClass(_ type: TypeID) {
		guard let info = types.classInfo(type) else {
			return
		}
		info.pointee.isComposed = true
		types.classesChanged()
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
	}

	/// The plan of constructing an instance of a class: what the default
	/// constructor does after it has made the object, in order.
	///
	/// - Returns: The steps; empty for a type that is not a class.
	public func constructionPlan(of type: TypeID) -> [ConstructionStep] {
		guard types.isValid(type), let info = types.classInfo(type) else {
			return []
		}
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
		return info.pointee.plan
	}

	func constructionStepCount(of type: TypeID) -> Int {
		guard type != .null, let info = types.classInfo(type) else {
			return 0
		}
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
		return info.pointee.plan.count
	}

	// Step `number` of the plan of an object's class; nil when the plan
	// has no such step.
	func constructionStep(of object: Value, _ number: Value) -> ConstructionStep? {
		let type = heap.typeID(of: object)
		guard type != .null, number.isInt, let info = types.classInfo(type) else {
			return nil
		}
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
		guard number.intValue >= 0, number.intValue < Int64(info.pointee.plan.count) else {
			return nil
		}
		return info.pointee.plan[Int(number.intValue)]
	}

	// MARK: Attributes

	// The cell that holds the slots of an instance: the object itself, or,
	// for an object that roles were mixed into after it was made and that
	// had no room for their attributes, the cell its slots were moved to.
	@inline(__always)
	func slotHolder(of object: ObjRef) -> ObjRef {
		if heap.aux(of: object) & AttributeMark.relocated != 0 {
			return heap.field(object, 0).ref
		}
		return object
	}

	// The slot of an attribute in an object, and the cell the slot is in.
	// Fails for a type object and for an object that has no such attribute.
	mutating func attributeSlot(_ object: Value, _ owner: TypeID, _ index: Int) throws(Raise) -> (holder: ObjRef, slot: Int) {
		guard object.isObject else {
			throw fail(.invalidOperand, "Attributes can be looked up only in an object, not in \(typeName(of: object))")
		}
		let header = heap.header(of: object.ref)
		if header.isTypeObject {
			throw raise(.adHoc, "Cannot look up attributes in a \(types.name(of: header.typeID)) type object. Did you forget a '.new'?")
		}
		let slot = types.slot(ofAttribute: index, declaredBy: owner, in: header.typeID)
		let holder = slotHolder(of: object.ref)
		guard slot >= 0, slot < Int(heap.header(of: holder).fieldCount) else {
			throw fail(
				.invalidOperand,
				"An object of type \(types.name(of: header.typeID)) has no attribute \(index) of \(types.name(of: owner))"
			)
		}
		return (holder: holder, slot: slot)
	}

	// Gives an empty slot what its attribute holds. The object is rooted
	// by the caller.
	mutating func vivifyAttribute(_ object: ObjRef, slot: Int, _ owner: TypeID, _ index: Int) -> Value {
		guard let info = types.classInfo(owner) else {
			preconditionFailure("an attribute of a type that is not a class")
		}
		let sigil = info.pointee.attributes[index].declaration.sigil
		let descriptor = info.pointee.attributes[index].descriptor
		let fresh = info.pointee.attributes[index].freshDescriptor
		let made: Value
		switch sigil {
		case .array:
			let native = info.pointee.attributes[index].declaration.native
			let model = info.pointee.attributes[index].containerType
			if !model.isNull && isShapeModel(.object(model)) {
				// `has @.a[2;3]`: an array made from the model the body
				// of the class left. The sizes were checked when the
				// object was made; a failure here leaves a plain array.
				do {
					made = try makeArray(fromShapeModel: model)
				} catch {
					clearPendingFailure()
					made = makeArray(descriptor: descriptor)
				}
			} else if !model.isNull && heap.isShaped(.object(model)) {
				made = emptyShapedArray(like: model)
			} else if native != .none {
				// `has int @.a`: an array without containers, of the type
				// the declaration names its elements with.
				made = makeDeclaredNativeArray(
					element: native, elementType: info.pointee.attributes[index].declaration.type,
					name: info.pointee.attributes[index].declaration.variableName)
			} else {
				made = makeArray(descriptor: descriptor)
			}
			heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | AttributeMark.unassigned)
		case .hash:
			made = makeHash(descriptor: descriptor)
			heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | AttributeMark.unassigned)
		case .scalar, .code:
			made = makeScalar(descriptor: fresh.isNull ? descriptor : fresh)
		}
		heap.setField(object, slot, made)
		return made
	}

	/// An attribute of an object as it is: the container of a `$`
	/// attribute, the array of `@`, the hash of `%`, or whatever the
	/// attribute was bound to. An attribute that was never touched gets its
	/// container, array or hash now.
	///
	/// - Parameters:
	///   - object: The object, in rooted memory.
	///   - owner: The class that declares the attribute.
	///   - index: The index of the attribute among those of `owner`.
	/// - Throws: ``Raise`` for a type object and for an object that is not
	///   an instance of `owner`.
	public mutating func attribute(of object: Value, declaredBy owner: TypeID, index: Int) throws(Raise) -> Value {
		let place = try attributeSlot(object, owner, index)
		let content = heap.field(place.holder, place.slot)
		if !content.isAbsent {
			// An attribute bound to a `Proxy` says what it holds now.
			return try handOut(content)
		}
		return vivifyAttribute(place.holder, slot: place.slot, owner, index)
	}

	/// The value of an attribute: as ``attribute(of:declaredBy:index:)``,
	/// without the container. A `$` attribute that was never touched is
	/// read without making its container.
	public mutating func attributeValue(of object: Value, declaredBy owner: TypeID, index: Int) throws(Raise) -> Value {
		let place = try attributeSlot(object, owner, index)
		let content = heap.field(place.holder, place.slot)
		if !content.isAbsent {
			if content.isProxy {
				// The slot of the object roots it.
				return try fetchProxy(content.ref)
			}
			return heap.decont(content)
		}
		if let info = types.classInfo(owner) {
			let sigil = info.pointee.attributes[index].declaration.sigil
			if sigil == .scalar || sigil == .code {
				return heap.field(info.pointee.attributes[index].descriptor, DescriptorLayout.defaultValue)
			}
		}
		return vivifyAttribute(place.holder, slot: place.slot, owner, index)
	}

	/// Binds an attribute: the slot holds `value` itself from now on, a
	/// container or a value that cannot be assigned to.
	public mutating func bindAttribute(of object: Value, declaredBy owner: TypeID, index: Int, to value: Value) throws(Raise) {
		let place = try attributeSlot(object, owner, index)
		heap.setField(place.holder, place.slot, value)
	}

	/// Tells whether an attribute has been given a value: by an
	/// assignment, a binding, or a named argument of the constructor.
	/// Reading does not count. A natively typed attribute counts as given
	/// a value when it holds anything but the zero of its type.
	public mutating func isAttributeSet(of object: Value, declaredBy owner: TypeID, index: Int) throws(Raise) -> Bool {
		let place = try attributeSlot(object, owner, index)
		let content = heap.field(place.holder, place.slot)
		if content.isAbsent {
			return false
		}
		if content.isContainer {
			guard heap.typeID(of: content) == .scalar else {
				return true
			}
			let flags = DescriptorFlags(rawValue: heap.aux(of: heap.field(content.ref, ScalarLayout.descriptor).ref))
			if flags.contains(.uninitialized) {
				return false
			}
			let value = heap.field(content.ref, ScalarLayout.value)
			if flags.contains(.nativeInt) {
				return !(value.isInt && value.intValue == 0)
			}
			if flags.contains(.nativeNum) {
				return !(value.isNum && value.numValue == 0)
			}
			if flags.contains(.nativeStr) {
				return !(heap.isStr(value) && heap.string(of: value).isEmpty)
			}
			return true
		}
		// An array or a hash has been given a value when it was assigned to
		// as a whole, or holds something: an element stored into it counts.
		if heap.isList(content) {
			return heap.aux(of: content.ref) & AttributeMark.unassigned == 0 || heap.reifiedCount(content.ref) > 0
		}
		if heap.isHash(content) {
			return heap.aux(of: content.ref) & AttributeMark.unassigned == 0 || heap.hashCount(content.ref) > 0
		}
		return true
	}

	/// The public attributes of an object with their values, those of its
	/// own class first and then those of each class it inherits from, in
	/// the method resolution order: what a method that shows an object
	/// lists.
	///
	/// - Parameter object: An instance of a class; anything else has none.
	/// - Returns: The bare names and the values without containers. An
	///   array or a hash that was never touched is ``Value/absent``; nothing
	///   is made for the answer.
	public func publicAttributes(of object: Value) -> [(name: String, value: Value)] {
		let subject = heap.decont(object)
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject else {
			return []
		}
		let type = heap.typeID(of: subject)
		let holder = slotHolder(of: subject.ref)
		let fieldCount = Int(heap.header(of: holder).fieldCount)
		var result: [(name: String, value: Value)] = []
		for member in types.mro(of: type) {
			guard let info = types.classInfo(member) else {
				continue
			}
			var index = 0
			while index < info.pointee.attributes.count {
				let declaration = info.pointee.attributes[index].declaration
				let slot = types.slot(ofAttribute: index, declaredBy: member, in: type)
				if declaration.isPublic && slot >= 0 && slot < fieldCount {
					var value = heap.decont(heap.field(holder, slot))
					if value.isAbsent && (declaration.sigil == .scalar || declaration.sigil == .code) {
						value = heap.field(info.pointee.attributes[index].descriptor, DescriptorLayout.defaultValue)
					}
					result.append((name: declaration.name, value: value))
				}
				index += 1
			}
		}
		return result
	}

	// MARK: Construction

	/// Makes an instance of a type with nothing set: no attribute has a
	/// value, and no code of the class has run.
	///
	/// - Parameter type: A class, or one of the built-in types whose
	///   values are a row of fields (`Mu`, `Any`, `Cool`, exceptions).
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` for a type whose values this cannot make.
	public mutating func makeInstance(of type: TypeID) throws(Raise) -> Value {
		if let info = types.classInfo(type) {
			if !info.pointee.isInstantiable && types.slotCount(of: type) == 0 {
				// A class without attributes of its own that inherits from
				// an array or a hash: an empty one of the class, which is
				// an array or a hash by what it holds.
				if types.isSubtype(type, of: .list) {
					return makeEmptyList(type: type)
				}
				if types.isSubtype(type, of: .map) {
					return makeHash(type: type)
				}
			}
			guard info.pointee.isInstantiable else {
				throw raise(
					.notYetImplemented,
					"Instances of the class \(types.name(of: type)), which inherits from a built-in type with a representation of its own, not yet implemented. Sorry."
				)
			}
			// At least one slot, so that an object without attributes can
			// still be given some: when roles with attributes are mixed
			// into it, its one slot leads to where they are.
			return .object(heap.allocate(type: type, fieldCount: max(types.slotCount(of: type), 1)))
		}
		if types.isSubtype(type, of: .exception) {
			return .object(heap.allocate(type: type, fieldCount: ExceptionLayout.fieldCount))
		}
		guard type == .mu || type == .any || type == .cool else {
			throw raise(.notYetImplemented, "The default constructor of \(types.name(of: type)) not yet implemented. Sorry.")
		}
		return .object(heap.allocate(type: type))
	}

	// The step of a construction that takes the named arguments of the
	// constructor for the public attributes one class declares.
	mutating func initializeAttributes(of object: Value, declaredBy owner: TypeID, from initializers: Value) throws(Raise) {
		let named = heap.decont(initializers)
		guard heap.isHash(named), heap.hashCount(named.ref) > 0, let info = types.classInfo(owner) else {
			return
		}
		var index = 0
		while index < info.pointee.attributes.count {
			let declaration = info.pointee.attributes[index].declaration
			index += 1
			guard declaration.isPublic else {
				continue
			}
			// The argument stays in the hash, and the hash in the
			// constructor's register, for as long as it is used here.
			let found = hashFind(named.ref, declaration.name)
			if found.isAbsent {
				continue
			}
			let container = info.pointee.attributes[index - 1].containerType
			if !container.isNull {
				// Declared with `is Type`: the object is made of the value.
				try makeAttributeContainer(
					of: object, declaredBy: owner, index: index - 1, type: .object(container), from: heap.decont(found))
				continue
			}
			let target = try attribute(of: object, declaredBy: owner, index: index - 1)
			try assign(heap.decont(found), to: target)
		}
	}

	/// Constructs an object from Swift code: calls the method `new` of a
	/// type with named arguments, as `Type.new(name => value, …)` does.
	///
	/// - Parameters:
	///   - type: The type.
	///   - initializers: The named arguments.
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` when the construction fails.
	public mutating func instantiate(_ type: TypeID, _ initializers: [(name: String, value: Value)] = []) throws(Raise) -> Value {
		let invocant = Value.object(types.typeObject(of: type))
		let entry = types.findMethod(classSupport.new, in: type)
		switch entry.kind {
		case .code:
			return try call(.object(entry.code), [invocant], named: initializers)
		case .native:
			guard initializers.isEmpty else {
				throw raise(.notYetImplemented, "Named arguments to the built-in method 'new' not yet implemented. Sorry.")
			}
			return try callMethod(classSupport.new, on: invocant)
		case .absent:
			throw methodNotFound(classSupport.new, invocant)
		}
	}

	/// Calls a callable value from Swift code with positional and named
	/// arguments.
	///
	/// The callee and the arguments are protected for the duration of the
	/// call; the result is not rooted.
	///
	/// - Parameters:
	///   - callee: A closure, a code object or a dispatcher; a container is
	///     replaced by its content.
	///   - positional: The positional arguments.
	///   - named: The arguments passed by name.
	/// - Returns: What the code returned.
	/// - Throws: ``Raise``, in the cases of ``call(_:_:)`` and when the
	///   callee does not take the named arguments.
	public mutating func call(_ callee: Value, _ positional: [Value], named: [(name: String, value: Value)]) throws(Raise) -> Value {
		let target = heap.decont(callee)
		guard target.isObject else {
			throw notCallable(target)
		}
		// A loop on the native stack, as in `callCode`.
		try requireNativeStack()
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// Roots protected in a row are adjacent: the callee, then the
		// positional arguments, then the named ones.
		let first = heap.protect(target)
		for argument in positional {
			heap.protect(argument)
		}
		for argument in named {
			heap.protect(argument.value)
		}
		let names = UnsafeMutablePointer<UInt32>.allocate(capacity: max(named.count, 1))
		defer { names.deallocate() }
		for (index, argument) in named.enumerated() {
			names[index] = symbols.intern(argument.name).id
		}
		let rooted = UnsafePointer(heap.scopedRootPointer(first))
		let arguments = CallArguments(
			positional: rooted + 1,
			positionalCount: positional.count,
			names: UnsafePointer(names),
			named: rooted + 1 + positional.count,
			namedCount: named.count
		)
		// What `callCode` does, with a call that is bound instead of a row
		// of positional arguments.
		let task = self.task
		let savedTop = task.pointee.top
		let savedDepth = task.pointee.frameCount
		let registers = task.pointee.registers
		let resultSlot = savedTop
		let base = savedTop + 1
		if base + positional.count > task.pointee.registerCapacity {
			throw stackExhausted()
		}
		registers[resultSlot] = target
		do {
			_ = try enterFrameBinding(task, target, arguments, base: base, resultSlot: resultSlot, returnPC: nil)
			try execute(task)
		} catch {
			abandonFrames(task, to: savedDepth)
			task.pointee.top = savedTop
			throw Raise()
		}
		let result = registers[resultSlot]
		task.pointee.top = savedTop
		return result
	}

	// MARK: Cloning

	/// A shallow copy of an object: a new object of the same type whose
	/// slots hold what the slots of the original hold, except that every
	/// `Scalar` gets a copy of its own. Arrays and hashes are shared with
	/// the original. A type object, and a value that cannot change (a
	/// number, a string), is its own clone.
	///
	/// - Parameters:
	///   - value: What to clone, in rooted memory.
	///   - replacements: A hash of new values for public attributes, by
	///     name, or absent.
	/// - Returns: The clone; not rooted.
	/// - Throws: ``Raise`` for an object with a representation this does
	///   not copy, and when a replacement fails the type check of its
	///   attribute.
	public mutating func clone(_ value: Value, replacing replacements: Value = .absent) throws(Raise) -> Value {
		let source = heap.decont(value)
		guard source.isObject else {
			return source
		}
		let header = heap.header(of: source.ref)
		if header.isTypeObject {
			let named = heap.decont(replacements)
			if heap.isHash(named) && heap.hashCount(named.ref) > 0 {
				throw raise(.adHoc, "Cannot set attribute values when cloning a type object")
			}
			return source
		}
		if heap.isStr(source) || heap.isInteger(source) || heap.isRational(source) || heap.isComplex(source) {
			return source
		}
		guard header.payloadKind == .null else {
			throw raise(.notYetImplemented, "Cloning an object of type \(types.name(of: header.typeID)) not yet implemented. Sorry.")
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(source)
		heap.protect(replacements)
		// The copy holds its slots itself, wherever the original has them.
		let holder = slotHolder(of: source.ref)
		let count = Int(heap.header(of: holder).fieldCount)
		let copy = heap.keep(.object(heap.allocate(
			type: header.typeID,
			fieldCount: count,
			aux: header.aux & ~AttributeMark.relocated
		)))
		var slot = 0
		while slot < count {
			let content = heap.field(holder, slot)
			if content.isContainer && heap.typeID(of: content) == .scalar {
				let container = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
				// A container that stands for an element not yet in its
				// array has nothing a copy could be put into.
				var descriptor = heap.field(content.ref, ScalarLayout.descriptor)
				if DescriptorFlags(rawValue: heap.aux(of: descriptor.ref)).contains(.vivifying) {
					descriptor = .object(core.defaultDescriptor)
				}
				heap.setField(container, ScalarLayout.value, heap.field(content.ref, ScalarLayout.value))
				heap.setField(container, ScalarLayout.descriptor, descriptor)
				heap.setField(copy.ref, slot, .container(container))
			} else {
				heap.setField(copy.ref, slot, content)
			}
			slot += 1
		}
		let named = heap.decont(replacements)
		if heap.isHash(named) && heap.hashCount(named.ref) > 0 {
			try replaceAttributes(of: copy, from: named)
		}
		return copy
	}

	// Gives the public attributes of a fresh clone the values passed for
	// them by name. An array or a hash is replaced, not assigned to: the
	// one in the slot is still the original's.
	mutating func replaceAttributes(of copy: Value, from named: Value) throws(Raise) {
		let type = heap.typeID(of: copy)
		for member in types.mro(of: type) {
			guard let info = types.classInfo(member) else {
				continue
			}
			var index = 0
			while index < info.pointee.attributes.count {
				let declaration = info.pointee.attributes[index].declaration
				index += 1
				guard declaration.isPublic else {
					continue
				}
				let found = hashFind(named.ref, declaration.name)
				if found.isAbsent {
					continue
				}
				if declaration.sigil == .array || declaration.sigil == .hash {
					let place = try attributeSlot(copy, member, index - 1)
					heap.setField(place.holder, place.slot, .absent)
				}
				let target = try attribute(of: copy, declaredBy: member, index: index - 1)
				try assign(heap.decont(found), to: target)
			}
		}
	}

	// MARK: Metaobjects

	/// The metaobject of a type: what `.HOW` gives. It is made the first
	/// time it is asked for and is the same object from then on.
	///
	/// - Returns: The metaobject; the type keeps it alive.
	public mutating func metaObject(of type: TypeID) -> Value {
		let existing = types.metaObject(of: type)
		if !existing.isNull {
			return .object(existing)
		}
		var metaType = classSupport.metaType
		if types.isSubset(type) {
			metaType = classSupport.subsetMetaType
		} else if types.isRole(type) || builtinRoles[type.raw] != nil {
			metaType = classSupport.roleMetaType
		} else if type != classSupport.enumerationType && types.isSubtype(type, of: classSupport.enumerationType) {
			metaType = classSupport.enumMetaType
		}
		let object = heap.allocate(type: metaType, fieldCount: MetaObjectLayout.fieldCount)
		heap.setField(object, MetaObjectLayout.type, .object(types.typeObject(of: type)))
		types.setMetaObject(object, of: type)
		return .object(object)
	}

	/// Declares an enumeration: a type of its own, derived from
	/// `Enumeration`, whose metaobject says that it is one. The values of
	/// its keys are kept by the code that declares it.
	///
	/// - Parameter name: The name with the packages around it.
	/// - Returns: The type.
	/// - Throws: ``TypeDefinitionError`` when the type cannot be defined.
	public mutating func declareEnumeration(name: String) throws -> TypeID {
		try declareClass(name: name, parents: [classSupport.enumerationType])
	}

	// MARK: Installation

	// The code of `new` and `bless`: makes the object and walks the plan
	// of its class. The steps that run code of the program are calls of
	// this code, so that they run in frames of their own like any call.
	static func assembleConstructor(create: NativeID, planLength: NativeID, step: NativeID, callee: NativeID, store: NativeID) -> CodeBuilder {
		var builder = CodeBuilder(name: "new", parameterCount: 2)
		builder.closureType = .method
		builder.bindsSignature = true
		builder.declareParameter(0, ParameterInfo(name: "self", type: .mu))
		var rest = ParameterInfo(name: "%_", type: .mu)
		rest.kind = .slurpyNamed
		rest.sigil = .hash
		builder.declareParameter(1, rest)
		let invocant = builder.parameter(0)
		let initializers = builder.parameter(1)
		let object = builder.newRegister()
		let count = builder.newRegister()
		let number = builder.newRegister()
		let kind = builder.newRegister()
		let zero = builder.newRegister()
		let one = builder.newRegister()
		// The callee and the arguments of every call; nothing above it
		// survives one.
		let window = builder.newRegisters(4)
		let second = window.advanced(by: 1)
		let third = window.advanced(by: 2)
		let body = builder.newLabel()
		let test = builder.newLabel()
		let next = builder.newLabel()
		let withArguments = builder.newLabel()
		let site = builder.constant(callSite: [.positional, .flattened])

		builder.emit(.move, window, invocant)
		builder.emitCallNative(create, window, argumentCount: 1)
		builder.emit(.move, object, window)
		builder.emit(.move, second, initializers)
		builder.emitCallNative(planLength, window, argumentCount: 2)
		builder.emit(.move, count, window)
		builder.emitLoadInt(number, 0)
		builder.emitLoadInt(zero, 0)
		builder.emitLoadInt(one, 1)
		builder.emitJump(to: test)

		builder.bind(body)
		builder.emit(.move, window, object)
		builder.emit(.move, second, initializers)
		builder.emit(.move, third, number)
		builder.emitCallNative(step, window, argumentCount: 3)
		builder.emitJump(.jumpIfEq, window, zero, to: next)
		builder.emit(.move, kind, window)
		builder.emit(.move, window, object)
		builder.emit(.move, second, number)
		builder.emitCallNative(callee, window, argumentCount: 2)
		builder.emitJump(.jumpIfEq, kind, one, to: withArguments)
		// A default value: its code takes the object, and what it returns
		// is assigned to the attribute.
		builder.emit(.move, second, object)
		builder.emitCall(window, argumentCount: 1)
		builder.emit(.move, third, window)
		builder.emit(.move, window, object)
		builder.emit(.move, second, number)
		builder.emitCallNative(store, window, argumentCount: 3)
		builder.emitJump(to: next)

		// `BUILD` and `TWEAK`: the object and the named arguments of the
		// constructor.
		builder.bind(withArguments)
		builder.emit(.move, second, object)
		builder.emit(.move, third, initializers)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)

		builder.bind(next)
		builder.emit(.addImm, number, number, immediate: 1)
		builder.bind(test)
		builder.emitJump(.jumpIfLt, number, count, to: body)
		builder.emit(.ret, object)
		return builder
	}

	// The code of `clone`: the native function with the named arguments
	// as a hash.
	static func assembleClone(_ native: NativeID) -> CodeBuilder {
		var builder = CodeBuilder(name: "clone", parameterCount: 2)
		builder.closureType = .method
		builder.bindsSignature = true
		builder.declareParameter(0, ParameterInfo(name: "self", type: .mu))
		var rest = ParameterInfo(name: "%_", type: .mu)
		rest.kind = .slurpyNamed
		rest.sigil = .hash
		builder.declareParameter(1, rest)
		let invocant = builder.parameter(0)
		let replacements = builder.parameter(1)
		let window = builder.newRegisters(2)
		builder.emit(.move, window, invocant)
		builder.emit(.move, window.advanced(by: 1), replacements)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.ret, window)
		return builder
	}

	// Makes a method of a type, `Mu` unless another is named, out of
	// assembled code, under each of the names.
	mutating func installAssembledMethod(_ builder: CodeBuilder, as names: [String], to type: TypeID = .mu) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			fatalError("RakuKit: a built-in method cannot be assembled: \(error)")
		}
		heap.protect(.object(code))
		let closure = makeClosure(of: code)
		for name in names {
			// The type keeps the closure alive from the first name on, and
			// interning a name allocates nothing on the heap.
			types.addMethod(.codeObject(closure.ref), named: symbols.intern(name), to: type)
		}
	}

	/// Installs what classes need: the type of metaobjects, the native
	/// functions compiled code calls, and the methods every object has.
	/// Called once, when the runtime is created.
	mutating func installCoreClasses() {
		classSupport.build = symbols.intern("BUILD")
		classSupport.tweak = symbols.intern("TWEAK")
		classSupport.new = symbols.intern("new")
		classSupport.sink = symbols.intern("sink")
		classSupport.defined = symbols.intern("defined")
		guard let metaType = try? defineType(name: "Perl6::Metamodel::ClassHOW", parents: [.any]) else {
			fatalError("RakuKit: the type of metaobjects cannot be defined")
		}
		classSupport.metaType = metaType
		// The metaobject of a role, a subset and an enumeration is of a
		// type of its own, which has every method of the type above. All
		// four are also known under the short names programs write.
		let kinds: [(name: String, place: WritableKeyPath<ClassSupport, TypeID>)] = [
			("ParametricRoleGroupHOW", \.roleMetaType), ("SubsetHOW", \.subsetMetaType), ("EnumHOW", \.enumMetaType),
		]
		for kind in kinds {
			guard let type = try? defineType(name: "Perl6::Metamodel::" + kind.name, parents: [metaType]) else {
				fatalError("RakuKit: the type of metaobjects cannot be defined")
			}
			classSupport[keyPath: kind.place] = type
			typeNames[symbols.intern("Metamodel::" + kind.name)] = type
		}
		typeNames[symbols.intern("Metamodel::ClassHOW")] = metaType
		guard let enumeration = try? defineType(name: "Enumeration", parents: [.any]) else {
			fatalError("RakuKit: the type Enumeration cannot be defined")
		}
		classSupport.enumerationType = enumeration

		classIntrinsics.beginClass = natives.register(name: "begin-class", CoreClasses.beginClass)
		classIntrinsics.addMethod = natives.register(name: "add-method", CoreClasses.addMethod)
		classIntrinsics.addSubmethod = natives.register(name: "add-submethod", CoreClasses.addSubmethod)
		classIntrinsics.addMultiMethod = natives.register(name: "add-multi-method", CoreClasses.addMultiMethod)
		classIntrinsics.methodDispatcher = natives.register(name: "method-dispatcher", CoreClasses.methodDispatcher)
		classIntrinsics.setAttributeDefault = natives.register(name: "set-attribute-default", CoreClasses.setAttributeDefault)
		classIntrinsics.composeClass = natives.register(name: "compose-class", CoreClasses.composeClass)
		classIntrinsics.attribute = natives.register(name: "attribute", CoreClasses.attribute)
		classIntrinsics.attributeValue = natives.register(name: "attribute-value", CoreClasses.attributeValue)
		classIntrinsics.bindAttribute = natives.register(name: "bind-attribute", CoreClasses.bindAttribute)

		let create = addMethod("CREATE", to: .mu, CoreClasses.create)
		let planLength = natives.register(name: "construct-plan-length", CoreClasses.planLength)
		let step = natives.register(name: "construct-step", CoreClasses.constructStep)
		let callee = natives.register(name: "construct-callee", CoreClasses.constructCallee)
		let store = natives.register(name: "construct-store-default", CoreClasses.storeDefault)
		let constructor = Runtime.assembleConstructor(create: create, planLength: planLength, step: step, callee: callee, store: store)
		installAssembledMethod(constructor, as: ["new", "bless"])
		let cloneWith = natives.register(name: "clone-with", CoreClasses.cloneWith)
		installAssembledMethod(Runtime.assembleClone(cloneWith), as: ["clone"])

		classIntrinsics.methodCallable = natives.register(name: "method-callable", CoreClasses.methodCallable)
		classIntrinsics.missingSymbol = natives.register(name: "missing-symbol", CoreClasses.missingSymbol)
		// What `@( … )` and `%( … )` call. A positional object is its own
		// list, a hash gives its pairs, and anything else is a list of
		// that one value: what a `for` loop walks.
		addMethod("list", to: .mu, CoreHashes.forSource)
		addMethod("hash", to: .mu, CoreClasses.muHash)
		// The method `WHAT` is registered with the first methods of `Mu`;
		// compiled code reaches the same function without a lookup.
		classIntrinsics.what = natives.register(name: "what", CoreMethods.muWhat)
		classIntrinsics.how = addMethod("HOW", to: .mu, CoreClasses.muHow)
		addMethod("WHERE", to: .mu, CoreClasses.muWhere)
		addMethod("WHICH", to: .mu, CoreClasses.muWhich)
		addMethod("REPR", to: .mu, CoreClasses.muRepr)

		addMethod("name", to: metaType, CoreClasses.howName)
		addMethod("find_method", to: metaType, CoreClasses.howFindMethod)
		addMethod("isa", to: metaType, CoreClasses.howIsa)
		addMethod("mro", to: metaType, CoreClasses.howMro)
		// `can`, `parents` and what else the metaobject tells about roles,
		// attributes and methods: `installCoreRoles`.
		installCoreRoles(planLength: planLength, callee: callee, store: store)
	}
}
