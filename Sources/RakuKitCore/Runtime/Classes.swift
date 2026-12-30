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
// container any more. A natively typed attribute carries the same mark, which
// an assignment through `Runtime.assign` takes off, a zero included; a store
// that goes another way leaves the mark, and the attribute then counts as
// given a value once it holds anything but the zero of its type.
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
	/// The mark of an instance whose fields are those of its form and
	/// cannot move: the slots of its attributes are in a cell the runtime
	/// keeps beside it (`SlotExtensions.swift`).
	static let extended: UInt16 = 1 << 13
}

/// Field indices of the box around a `Num`: the instance of a class
/// derived from `Num`, and a `Num` that a role was mixed into.
public enum NumBoxLayout {
	/// The number, a `Num`.
	@inlinable @inline(__always)
	public static var value: Int { 0 }

	/// Number of fields in front of the attributes.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 1 }
}

/// What the instances of a class are made of, by the built-in type the
/// class inherits from. The form is told from an object by the kind of its
/// payload, never by its type, so an instance of the class is a list, a
/// string or a number to everything that reads one. The one exception is
/// the box around a `Num` (`Runtime.isNumBox(_:)`), which has no payload.
enum InstanceForm: UInt8 {
	/// A row of slots and nothing else: a class of its own, an exception.
	case slots
	/// The fields of a positional object, then the attributes.
	case list
	/// The fields of an associative object, then the attributes.
	case hash
	/// Numerator and denominator, then the attributes.
	case rational
	/// The two parts of a complex number, then the attributes.
	case complex
	/// The attributes, then the text.
	case str
	/// The attributes, then the limbs of the integer.
	case int
	/// The number in a field, then the attributes. A `Num` is a value
	/// without an object; the instance of a class is a box around one.
	case num
	/// Key and value, then the attributes.
	case pair
	/// The two ends, then the attributes; the header says which of the
	/// ends are left out, as that of a `Range` does.
	case range

	/// Number of fields an instance has in front of its attributes. A
	/// positional object counts the fields of its longer layout and an
	/// associative one those of a hash that keeps its keys as objects, so
	/// that an attribute lies in the same slot whichever layout an
	/// instance has.
	var fieldsInFront: Int {
		switch self {
		case .slots, .str, .int:
			return 0
		case .num:
			return NumBoxLayout.fieldCount
		case .list:
			return ExtendedListLayout.fieldCount
		case .hash:
			return HashLayout.objectFieldCount
		case .rational:
			return RationalLayout.fieldCount
		case .complex:
			return ComplexLayout.fieldCount
		case .pair:
			return PairLayout.fieldCount
		case .range:
			return RangeLayout.fieldCount
		}
	}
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
	// methods with such a name (one that ends in `-KEY` or `-POS`, or the
	// operator `[ ]` itself) code of a program has given to classes so
	// far. While it is 0 no subscript looks for one. See
	// `Runtime/Subscripts.swift`.
	//
	// The count also carries `operatorMethodMark`, set once a class has a
	// method named as the operator `[ ]`: a bit of the count, not a field
	// of its own, so that this struct keeps its size and nothing behind it
	// moves. So compare the count with 0 or ask for the bit; the number
	// itself means nothing once the bit is set.
	static let operatorMethodMark: Int32 = 1 << 30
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
	// Whether a built-in type has been given a method written in the
	// language after its declaration (`Runtime.augmentMethod`). While it
	// is false, the short ways that answer for a value of an exact
	// built-in type without a method lookup hold. The last field, one
	// byte in what was padding: nothing behind this struct moves.
	var builtinsAugmented = false
	// Whether code of a program has given a class a method `bless`.
	// While it is false, `new` asks no class for one. One more byte of
	// the same padding.
	var blessDeclared = false
	// Whether a class inherits from the role `Rational` without `Rat`
	// on the way (`is Rational[Int, Int]`). While it is false, the form
	// of a class is told by its built-in parents alone. The last byte of
	// that padding.
	var rationalRoleInherited = false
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
		// A fourth argument, true, says that the method is the accessor
		// of an attribute a role declares.
		if arguments.count != 4 {
			try CoreOperators.expect(3, arguments, "add-method", &runtime)
		}
		let type = try typeArgument(&runtime,arguments[0], "add-method")
		let name = try nameArgument(&runtime,arguments[1], "add-method")
		if arguments.count == 4, arguments[3] == .bool(true), runtime.roleMethodStands(name, in: type) {
			return arguments[2]
		}
		// A class built by a metaclass of the program has a metaobject
		// from its declaration on; that one is told, and does the step.
		if !runtime.types.metaObject(of: type).isNull,
			try runtime.handToMetaclass("add_method", of: type, [arguments[0], arguments[1], arguments[2]])
		{
			return arguments[2]
		}
		try runtime.addCodeMethod(name, to: type, arguments[2])
		return arguments[2]
	}

	static func addSubmethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-submethod", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "add-submethod")
		let name = try nameArgument(&runtime,arguments[1], "add-submethod")
		// A metaclass of the program is told of a submethod as of a
		// method; the code says which of the two it is.
		if !runtime.types.metaObject(of: type).isNull,
			try runtime.handToMetaclass("add_method", of: type, [arguments[0], arguments[1], arguments[2]])
		{
			return arguments[2]
		}
		try runtime.addSubmethod(name, to: type, arguments[2])
		return arguments[2]
	}

	static func addMultiMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "add-multi-method", &runtime)
		let type = try typeArgument(&runtime,arguments[0], "add-multi-method")
		let name = try nameArgument(&runtime,arguments[1], "add-multi-method")
		if !runtime.types.metaObject(of: type).isNull,
			try runtime.handToMetaclass("add_multi_method", of: type, [arguments[0], arguments[1], arguments[2]])
		{
			// The dispatcher the step has put the candidate in.
			return try runtime.methodDispatcher(named: name, in: type)
		}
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
		if !runtime.types.metaObject(of: type).isNull, try runtime.handToMetaclass("compose", of: type, [arguments[0]]) {
			// A metaclass that never reaches the built-in step leaves the
			// body open: the class is complete all the same.
			if let info = runtime.types.classInfo(type), info.pointee.bodyIsOpen {
				try runtime.finishClassBody(type)
			}
			return arguments[0]
		}
		try runtime.finishClassBody(type)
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
		if let info = runtime.types.classInfo(key.owner), key.index >= 0, key.index < info.pointee.attributes.count {
			let declaration = info.pointee.attributes[key.index].declaration
			if declaration.native == .none, declaration.sigil == .scalar || declaration.sigil == .code {
				// `$!a := value` written in a program: the attribute holds
				// one value, which has to be of the type it was declared
				// with, as the value the constructor binds has to be.
				try runtime.bindBuiltAttribute(of: arguments[0], declaredBy: key.owner, index: key.index, to: arguments[2])
				return arguments[2]
			}
		}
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

	static let blessName = "bless"

	// The first step of `new`: the same, unless the class of the invocant
	// has a method `bless` that is not the one every class inherits. Then
	// nothing is made and no value is the answer: the constructor calls
	// that method.
	static func createUnlessBlessed(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		var type = try typeArgument(&runtime, arguments[0], "new")
		if runtime.types.isRole(type) {
			// A role that reached `new` as a value (`type.new`, with the
			// role in a variable): the object is one of the class that
			// stands in for the role, as when the role is written out.
			try runtime.refuseUnmetRequirements(of: type)
			type = try runtime.composedPun(of: type)
		}
		if runtime.classSupport.blessDeclared, runtime.hasOwnBless(type) {
			return .absent
		}
		return try runtime.makeInstance(of: type)
	}

	// The first step of `BUILDALL`: the invocant itself, which has to be
	// an instance for the plan to fill.
	static func existingInstance(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let object = runtime.heap.decont(arguments[0])
		guard object.isObject, !runtime.heap.header(of: object.ref).isTypeObject else {
			throw runtime.raise(
				.adHoc,
				"Cannot look up attributes in a \(runtime.typeName(of: object)) type object. Did you forget a '.new'?")
		}
		return object
	}

	// `Attribute.required`: 1 for an attribute declared `is required`, the
	// reason when the trait gives one, and `Mu` for any other.
	static func attributeRequired(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let invocant = runtime.heap.decont(arguments[0])
		guard invocant.isObject, !runtime.heap.header(of: invocant.ref).isTypeObject,
			Int(runtime.heap.header(of: invocant.ref).fieldCount) >= AttributeObjectLayout.fieldCount
		else {
			throw runtime.raise(.adHoc, "Cannot look up attributes in an Attribute type object")
		}
		let key = runtime.heap.field(invocant.ref, AttributeObjectLayout.key)
		let owner = runtime.heap.typeID(of: runtime.heap.field(invocant.ref, AttributeObjectLayout.package))
		let unrequired = Value.object(runtime.types.typeObject(of: .mu))
		guard key.isInt, let info = runtime.types.classInfo(owner) else {
			return unrequired
		}
		var index = 0
		while index < info.pointee.attributes.count {
			if Runtime.attributeKey(declaredBy: owner, index: index) == key.intValue {
				guard info.pointee.attributes[index].isRequired else {
					return unrequired
				}
				let reason = info.pointee.attributes[index].requiredReason
				return reason.isEmpty ? .int(1) : runtime.heap.makeStr(reason)
			}
			index += 1
		}
		return unrequired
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
		if arguments.count > 1, runtime.heap.isPair(arguments[0]), runtime.types.isClass(type) {
			// An instance of a class derived from `Pair`: the arguments
			// `key` and `value` are what it is a pair of.
			let named = runtime.heap.decont(arguments[1])
			if runtime.heap.isHash(named) {
				let key = runtime.hashFind(named.ref, "key")
				if !key.isAbsent {
					runtime.heap.setField(arguments[0].ref, PairLayout.key, runtime.heap.decont(key))
				}
				let value = runtime.hashFind(named.ref, "value")
				if !value.isAbsent {
					runtime.heap.setField(arguments[0].ref, PairLayout.value, runtime.heap.decont(value))
				}
			}
		}
		if arguments.count > 1, runtime.heap.isStr(arguments[0]), runtime.types.isClass(type) {
			// An instance of a class derived from `Str`: the text is the
			// argument `value`, taken before any step of the plan so that
			// the code of the class sees the string it is.
			let named = runtime.heap.decont(arguments[1])
			if runtime.heap.isHash(named) {
				let found = runtime.hashFind(named.ref, "value")
				if !found.isAbsent {
					// The object and the hash lie in the registers of the
					// constructor for as long as this runs.
					let text = try runtime.stringify(runtime.heap.decont(found))
					runtime.heap.payload(of: arguments[0].ref, as: StrPayload.self).pointee = StrPayload(string: text)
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
		case .buildTied, .tweakTied:
			return .int(try runtime.tiedConstructorRuns(step, on: object, named: arguments[1]) ? 1 : 0)
		case .applyDefault:
			let isSet = try runtime.isAttributeSet(of: object, declaredBy: step.type, index: step.attribute)
			return .int(isSet ? 0 : 2)
		case .makeContainer:
			try runtime.makeAttributeContainer(
				of: object, declaredBy: step.type, index: step.attribute, type: .object(step.callee), from: .absent)
			return .int(0)
		case .require:
			if try !runtime.isAttributeSet(of: object, declaredBy: step.type, index: step.attribute) {
				throw runtime.attributeRequired(step.attribute, of: step.type)
			}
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

	// Takes what the code of a step returned. Arguments: the object, the
	// number of the step, the value. For a default value: assigns it to
	// the attribute and returns 0. For `BUILD` and `TWEAK`: returns 1
	// when the value is a `Failure`, which ends the construction and is
	// its result, and 0 for anything else, which is dropped.
	//
	// The constructor passes what `BUILD` or `TWEAK` returned alone, as
	// the one argument: the step is known to be one of the two, the plan
	// is not looked at, and a `Nil` or a type object costs the reading of
	// one header.
	static func storeDefault(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		if arguments.count == 1 {
			let outcome = runtime.heap.decont(arguments[0])
			guard outcome.isObject else {
				return .int(0)
			}
			let header = runtime.heap.header(of: outcome.ref)
			return .int(header.typeID == .failure && Int(header.fieldCount) >= FailureLayout.fieldCount ? 1 : 0)
		}
		guard let step = runtime.constructionStep(of: arguments[0], arguments[1]) else {
			throw runtime.fail(.invalidOperand, "The construction plan has no such step")
		}
		if step.kind == .build || step.kind == .tweak {
			// An instance of `Failure` carries the mark of a type object in
			// its header, so that tests of definedness see it as undefined:
			// only its fields tell it from the type.
			let outcome = runtime.heap.decont(arguments[2])
			return .int(runtime.isFailure(outcome) ? 1 : 0)
		}
		guard step.kind == .applyDefault else {
			throw runtime.fail(.invalidOperand, "The construction plan has no default value at this step")
		}
		// The two marks are read where they lie, through the type table:
		// a question asked of the runtime as a whole that is not inlined
		// is handed a copy of all of it, for every default of every
		// object.
		if let info = runtime.types.classInfo(step.type), step.attribute >= 0, step.attribute < info.pointee.attributes.count,
			info.pointee.attributes[step.attribute].declaration.build == .bound,
			info.pointee.attributes[step.attribute].declaration.bindsArgument
		{
			// Declared `is built(:bind)`: the attribute is the value the
			// default gave, not a container that holds it.
			try runtime.bindBuiltAttribute(
				of: arguments[0], declaredBy: step.type, index: step.attribute, to: runtime.heap.decont(arguments[2]))
			return .int(0)
		}
		let target = try runtime.attribute(of: arguments[0], declaredBy: step.type, index: step.attribute)
		// A `Failure` the code of a default returned is the value of the
		// attribute like any other.
		try runtime.assign(arguments[2], to: target)
		return .int(0)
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
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		if type != .null, let info = runtime.types.classInfo(type), info.pointee.primitive != 0 {
			// What `create_type` or `new_type` was told.
			return runtime.heap.makeStr(PrimitiveMark.representation(of: info.pointee.primitive))
		}
		return runtime.heap.makeStr("P6opaque")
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
	// invocant; the type object `Mu` when there is none. For a name the
	// type has no method for but answers with `FALLBACK`, something that
	// calls that one.
	static func howFindMethod(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try findMethod(&runtime, arguments, asksFallback: true)
	}

	// `.^lookup(name)`: the same without the `FALLBACK`, which is no
	// method of the name.
	static func howLookup(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try findMethod(&runtime, arguments, asksFallback: false)
	}

	static func findMethod(_ runtime: inout Runtime, _ arguments: Arguments, asksFallback: Bool) throws(Raise) -> Value {
		try CoreOperators.expect(3, arguments, "find_method", &runtime)
		let text = try runtime.stringify(arguments[2])
		let missing = Value.object(runtime.types.typeObject(of: .mu))
		let type = subject(&runtime, arguments)
		// `find_method` may be told to leave `FALLBACK` out; `lookup`
		// never asks it.
		var answers = asksFallback
		if asksFallback, try runtime.namedFlag("no_fallback", of: arguments) {
			answers = false
		}
		guard let name = runtime.symbols.lookup(text) else {
			guard answers, runtime.hasAnswerer(type) else {
				return missing
			}
			return try runtime.answerForMissing(runtime.symbols.intern(text), in: type, on: .absent) ?? missing
		}
		var entry = runtime.types.findMethod(name, in: type)
		// Unlike a call, `lookup` also sees the submethods of the classes
		// inherited from, and the nearest class with either wins.
		if !asksFallback {
			for member in runtime.types.mro(of: type) {
				if runtime.types.ownMethod(name, of: member).isPresent {
					break
				}
				if let info = runtime.types.classInfo(member), let submethod = info.pointee.submethods[name] {
					entry = submethod
					break
				}
			}
		}
		switch entry.kind {
		case .code:
			return .object(entry.code)
		case .native:
			// Code that hands whatever it is called with, the invocant
			// first, the arguments passed by name included, to the
			// function: made once for each function and kept.
			guard let callable = runtime.callableValue(of: entry.native, named: text, ofMethod: true) else {
				throw runtime.raise(.notYetImplemented, "The built-in method '\(text)' as a value not yet implemented. Sorry.")
			}
			return callable
		case .absent:
			guard answers else {
				return missing
			}
			return try runtime.answerForMissing(name, in: type, on: .absent) ?? missing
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
		if runtime.types.isSubtype(type, of: wanted) {
			return .int(1)
		}
		// A role with arguments answers for the parents its body names.
		guard !runtime.types.isRole(wanted) else {
			return .int(0)
		}
		return .int(try runtime.roleConforms(type, to: wanted) ? 1 : 0)
	}

	// `.^mro`: the type objects of the method resolution order; with
	// `:roles` each class followed by the roles it composed.
	static func howMro(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let type = subject(&runtime, arguments)
		var members = runtime.shownAncestors(runtime.types.mro(of: type), of: type)
		if try runtime.namedFlag("roles", of: arguments) {
			var withRoles: [TypeID] = []
			for member in members {
				withRoles.append(member)
				withRoles.append(contentsOf: runtime.introspectRoles(of: member, local: true))
			}
			members = withRoles
		}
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
	///   - isFoundByName: False for a class no lookup by name may give:
	///     one declared `anon`, or in a scope that ends. The name is then
	///     what the class calls itself and nothing else; a type already
	///     known under it stays the one the name stands for.
	/// - Returns: The type.
	/// - Throws: ``TypeDefinitionError`` when a parent is unknown or the
	///   parents have no consistent linearization.
	public mutating func declareClass(name: String, parents: [TypeID] = [], isFoundByName: Bool = true) throws -> TypeID {
		let type = try defineType(name: name, parents: parents.isEmpty ? [.any] : parents, isFoundByName: isFoundByName)
		makeClass(of: type)
		return type
	}

	// Makes a type that has just been defined a class.
	mutating func makeClass(of type: TypeID) {
		let shape = representation(of: type)
		types.makeClass(
			type, firstSlot: shape.firstSlot, isInstantiable: shape.isInstantiable, form: shape.form, formBase: shape.formBase)
	}

	// Works the representation of a class out anew, after its
	// linearization has changed.
	mutating func refreshRepresentation(of type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>) {
		let shape = representation(of: type)
		info.pointee.firstSlot = shape.firstSlot
		info.pointee.isInstantiable = shape.isInstantiable
		info.pointee.form = shape.form
		info.pointee.formBase = shape.formBase
	}

	// What the instances of a class are made of, by what the class
	// inherits from: the number of fields in front of the attributes,
	// whether the default constructor can make an instance at all, and
	// the form with the built-in type that gives it. The linearization
	// is read, not what the record of the class remembers.
	mutating func representation(of type: TypeID) -> (firstSlot: Int, isInstantiable: Bool, form: InstanceForm, formBase: TypeID) {
		if !classSupport.rationalRoleInherited {
			for member in types.mro(of: type) where member != type && builtinRoles[member.raw] == .rational {
				classSupport.rationalRoleInherited = true
			}
		}
		let form = computeInstanceForm(of: type)
		var instantiable = true
		for member in types.mro(of: type) where member != type {
			if types.isClass(member) || hasSlotRepresentation(member) {
				continue
			}
			// A built-in type on the line of the one that gives the
			// instances their form is part of that form; any other has
			// values this class cannot be made of.
			if form.base != .null && (types.isSubtype(form.base, of: member) || types.isSubtype(member, of: form.base)) {
				continue
			}
			// A second parent whose values have a form of their own
			// gives its methods and nothing else: the first such parent
			// decides what the instances are.
			if form.base != .null && computeInstanceForm(of: member).base == member {
				continue
			}
			instantiable = false
		}
		if form.kind != .slots {
			return (firstSlot: form.kind.fieldsInFront, isInstantiable: instantiable, form: form.kind, formBase: form.base)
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
		if let parameter = findType(named: Runtime.parameterTypeName), types.isSubtype(type, of: parameter) {
			// A `Parameter`: the fields that say which parameter of
			// which code it is, empty in an instance a program makes.
			firstSlot = ParameterLayout.fieldCount
		}
		if let fields = describingFieldCount(of: type) {
			// A metaobject or the object of an attribute: what the
			// runtime reads by its number lies in front of the
			// attributes a role or a derived class adds.
			firstSlot = fields
		}
		return (firstSlot: firstSlot, isInstantiable: instantiable, form: .slots, formBase: .null)
	}

	// What the instances of a type are made of: the first type on the way
	// to `Mu` whose values have a form of their own decides. A class that
	// inherits from two such types is a value of the first.
	//
	// A class remembers the answer in its record, so the question costs
	// a read there. Both functions change nothing and are still declared
	// as changing the runtime: a function that only reads it, called
	// without being inlined, is handed a copy of the whole runtime.
	@inline(__always)
	mutating func instanceForm(of type: TypeID) -> (kind: InstanceForm, base: TypeID) {
		if let info = types.classInfo(type) {
			return (kind: info.pointee.form, base: info.pointee.formBase)
		}
		return computeInstanceForm(of: type)
	}

	// The same from the linearization: for a type without the record of
	// a class, and for a class whose record is being filled in.
	@inline(never)
	mutating func computeInstanceForm(of type: TypeID) -> (kind: InstanceForm, base: TypeID) {
		for member in types.mro(of: type) {
			switch member {
			case .list, .array, .slip:
				return (kind: .list, base: member)
			case .map, .hash:
				return (kind: .hash, base: member)
			case .rat, .fatRat:
				return (kind: .rational, base: member)
			case .complex:
				return (kind: .complex, base: member)
			case .str:
				return (kind: .str, base: member)
			case .int:
				return (kind: .int, base: member)
			case .num:
				return (kind: .num, base: member)
			case .pair:
				return (kind: .pair, base: member)
			case .range:
				return (kind: .range, base: member)
			default:
				continue
			}
		}
		if classSupport.rationalRoleInherited {
			// `is Rational[Int, Int]`: the role stands on the way, and
			// the instances are what those of `Rat` are.
			for member in types.mro(of: type) where builtinRoles[member.raw] == .rational {
				return (kind: .rational, base: .rat)
			}
		}
		return (kind: .slots, base: .null)
	}

	// Whether the values of a built-in type are a row of fields, so that a
	// class can inherit from the type and add its attributes after them.
	func hasSlotRepresentation(_ type: TypeID) -> Bool {
		type == .mu || type == .any || type == .cool
			|| types.isSubtype(type, of: .exception)
			|| types.isSubtype(type, of: .match)
			|| builtinRoles[type.raw] != nil
			// An object of a class derived from a type of code is a row
			// of slots that is no code: nothing can be called through it.
			// The constructor of those types refuses to make one; `bless`
			// and `CREATE` do.
			|| types.isSubtype(type, of: .code)
			|| type == findType(named: Runtime.parameterTypeName)
			|| describingFieldCount(of: type) != nil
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
			var constraint = declaration.type
			var initialType = declaration.type == .mu ? TypeID.any : declaration.type
			if isCoercionType(initialType) {
				// `has Int() $.x`: the attribute holds values of the
				// target, and reads as the type object of that until it
				// is given one; the constraint is the coercion.
				initialType = coercionTarget(of: initialType)
			}
			if declaration.sigil == .code && declaration.type == .mu && classSupport.callableRole != .any {
				// The sigil `&` asks for something to call, and reads as
				// that role until it is given one.
				constraint = classSupport.callableRole
				initialType = classSupport.callableRole
			}
			let initial = types.typeObject(of: initialType)
			// A type narrowed by `:D` or `:U` is checked by the container on
			// every assignment; what the attribute reads as before one is
			// the type object all the same.
			record.descriptor = makeDescriptor(
				constraint: constraint, defaultValue: .object(initial), name: name, definedness: declaration.definedness)
		}
		if holdsOneValue {
			heap.protect(.object(record.descriptor))
			// The same constraint, default and name, so that everything
			// that reads a descriptor reads this one alike; and the
			// descriptor to change to. A natively typed attribute has one
			// too: a zero that was assigned is a value.
			record.freshDescriptor = makeUninitializedDescriptor(settlingTo: record.descriptor)
		}
		if types.mayHaveInstances(type) {
			// An object of the class, or of a class derived from it, may
			// exist: the attribute gets a slot behind all the others.
			record.lateOrder = types.nextLateOrder()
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
	/// run gave it: the body about to run gives them anew. What the class
	/// was given while no body of its own was running stays: the methods,
	/// submethods, `multi` candidates, roles and default values added to
	/// the class after its declaration.
	public mutating func beginClassBody(_ type: TypeID) {
		guard let info = types.classInfo(type) else {
			return
		}
		if info.pointee.isComposed {
			types.clearClassBody(type)
		}
		info.pointee.bodyIsOpen = true
	}

	// Remembers something a class is given as coming from outside of its
	// body, unless the body is running. A candidate made of the same code
	// as one remembered takes its place: the code that adds it has run
	// again.
	mutating func noteLateMember(_ kind: LateMember.Kind, name: Symbol = .null, number: UInt32 = 0, code: ObjRef = .null, in type: TypeID) {
		guard let info = types.classInfo(type), !info.pointee.bodyIsOpen else {
			return
		}
		var index = 0
		while index < info.pointee.lateMembers.count {
			let member = info.pointee.lateMembers[index]
			if member.kind == kind && member.name == name && member.number == number {
				guard kind == .candidate else {
					return
				}
				if isSameCode(member.code, code) {
					info.pointee.lateMembers[index].code = code
					return
				}
			}
			index += 1
		}
		info.pointee.lateMembers.append(LateMember(kind: kind, name: name, number: number, code: code))
	}

	// Ends the body of a class. The candidates the class was given from
	// outside of its body go back into the dispatchers the body has made
	// anew, behind the ones it declares, and the classes that inherit the
	// candidates of this one get them as they are now.
	mutating func finishClassBody(_ type: TypeID) throws(Raise) {
		guard let info = types.classInfo(type) else {
			return
		}
		info.pointee.bodyIsOpen = false
		info.pointee.isComposed = true
		types.classesChanged()
		if !info.pointee.lateMembers.isEmpty {
			try restoreLateCandidates(of: type)
		}
		if info.pointee.candidatesChanged {
			info.pointee.candidatesChanged = false
			// A class nothing inherits from, which is every class whose
			// body runs for the first time before another names it, has
			// nobody to hand them down to: the other types are not
			// looked at.
			if info.pointee.hasDescendant {
				try handDownCandidates(of: type)
			}
		}
		types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
	}

	// Puts the candidates a class was given from outside of its body back
	// under their names. A name the body has given a method that is no
	// dispatcher keeps that method.
	@inline(never)
	mutating func restoreLateCandidates(of type: TypeID) throws(Raise) {
		guard let info = types.classInfo(type) else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		var index = 0
		// The row is read at its place each time round: nothing here adds
		// to it, because the body is closed and every candidate is in it.
		while index < info.pointee.lateMembers.count {
			let member = info.pointee.lateMembers[index]
			index += 1
			guard member.kind == .candidate else {
				continue
			}
			let own = types.ownMethod(member.name, of: type)
			if own.isPresent && !(own.kind == .code && heap.isDispatcher(.object(own.code))) {
				continue
			}
			if info.pointee.submethods[member.name] != nil {
				continue
			}
			let dispatcher = heap.keep(try methodDispatcher(named: symbols.name(of: member.name), in: type))
			try putCandidate(.object(member.code), into: dispatcher)
		}
	}

	// Gives the dispatchers of the classes that inherit the `multi`
	// candidates of a class those candidates as they are now. Such a
	// dispatcher was filled when it was made and is not asked again what
	// it inherits: without this it would keep calling the closures an
	// earlier run of the body of `type` made, and would lack the
	// candidates of a body that ran after it was made.
	@inline(never)
	mutating func handDownCandidates(of type: TypeID) throws(Raise) {
		let names = types.ownMethodNames(of: type)
		let count = types.count
		var raw = 1
		while raw <= count {
			let other = TypeID(raw: UInt32(raw))
			raw += 1
			guard other != type, types.isSubtype(other, of: type), types.isClass(other) else {
				continue
			}
			for name in names {
				let own = types.ownMethod(name, of: type)
				guard own.kind == .code, heap.isDispatcher(.object(own.code)), takesCandidates(name, of: other, from: type) else {
					continue
				}
				let heir = types.ownMethod(name, of: other).code
				let started = heap.field(heir, DispatcherLayout.inherited)
				if started.isInt && started.intValue > 0 {
					// It began with the candidates of a routine written in
					// Swift and has put its own in the place of some of
					// them: the row cannot be told apart from here.
					continue
				}
				// The `proto` goes with the candidates, as it does when a
				// dispatcher is made.
				let proto = heap.field(own.code, DispatcherLayout.proto)
				if heap.field(heir, DispatcherLayout.proto) != proto {
					heap.setField(heir, DispatcherLayout.proto, proto)
				}
				// Both dispatchers are kept alive by their classes. The
				// list is asked for each time round: it stays where it
				// is, and only the one of the heir is replaced.
				var index = 0
				while index < heap.listCount(heap.field(own.code, DispatcherLayout.candidates).ref) {
					let candidate = heap.listSlot(heap.field(own.code, DispatcherLayout.candidates).ref, Int64(index))
					try putCandidate(candidate, into: .object(heir))
					index += 1
				}
			}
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
		let symbol = symbols.intern(name)
		if let info = types.classInfo(type), let other = info.pointee.submethods[symbol] {
			// A method and a submethod under one name, one of them from
			// a role: what the class declares itself stays, in whichever
			// order the two arrive.
			let role = info.pointee.memberRole
			let isBrought = other.kind == .code && info.pointee.roleMethods.contains { $0.name == symbol && $0.code == other.code }
			if role == .null && isBrought {
				types.removeSubmethod(symbol, of: type)
			} else if role != .null && !isBrought {
				// A call that names the role still finds it.
				noteRoleMethod(code, named: name, in: type)
				return
			}
		}
		types.addMethod(.codeObject(code), named: symbol, to: type)
		noteRoleMethod(code, named: name, in: type)
		noteLateMember(.method, name: symbol, in: type)
	}

	// Whether a class has, under a name, a method a role wrote out: the
	// accessor of an attribute of another role then gives way to it. A
	// method the role only asks for does not count, since the accessor is
	// what gives it.
	@inline(never)
	mutating func roleMethodStands(_ name: String, in type: TypeID) -> Bool {
		guard let info = types.classInfo(type), let symbol = symbols.lookup(name) else {
			return false
		}
		let own = types.ownMethod(symbol, of: type)
		guard own.kind == .code, let brought = info.pointee.roleMethods.first(where: { $0.name == symbol && $0.code == own.code }) else {
			return false
		}
		let asked = types.roleInfo(types.roleGroup(of: brought.role))?.pointee.facts?.required ?? []
		return !asked.contains(name)
	}

	// Remembers a method as brought by the role whose body is adding its
	// methods to the class, if one is.
	mutating func noteRoleMethod(_ code: ObjRef, named name: String, in type: TypeID) {
		// Every way code becomes a method of a class comes through here.
		if name == "sink" {
			classSupport.sinkMethodCount += 1
		}
		if name == CoreClasses.blessName {
			classSupport.blessDeclared = true
		}
		if name == "defined" {
			classSupport.definedMethodCount += 1
		}
		if name.hasSuffix("-KEY") || name.hasSuffix("-POS") {
			classSupport.subscriptMethodCount += 1
		} else if name == Runtime.positionalSubscriptRoutineName {
			// A method named as the subscript operator itself answers
			// `[ ]` on the objects of its class as well. It is counted
			// like the others and leaves a mark, so that only a program
			// with such a method looks for it.
			classSupport.subscriptMethodCount = (classSupport.subscriptMethodCount &+ 1) | ClassSupport.operatorMethodMark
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
		let symbol = symbols.intern(name)
		let other = types.ownMethod(symbol, of: type)
		if other.kind == .code, let info = types.classInfo(type) {
			// As in `addCodeMethod`, the other way round.
			let role = info.pointee.memberRole
			let isBrought = info.pointee.roleMethods.contains { $0.name == symbol && $0.code == other.code }
			if role == .null && isBrought {
				types.removeOwnMethod(symbol, of: type)
			} else if role != .null && !isBrought {
				noteRoleMethod(code, named: name, in: type)
				return
			}
		}
		types.addSubmethod(.codeObject(code), named: symbol, to: type)
		noteRoleMethod(code, named: name, in: type)
		noteLateMember(.submethod, name: symbol, in: type)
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
		let dispatcher = heap.keep(makeDispatcher(name: name, type: .method))
		// What the class inherits under the name is what the nearest
		// ancestor that declares the name has: a dispatcher hands on its
		// `proto` and its candidates, which include the ones it inherited
		// itself; a method of a program's class that is no dispatcher is
		// passed over on the way to that dispatcher.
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
				// A candidate of last resort it has is one here too.
				inheritBuiltin(from: inherited.code, to: dispatcher.ref)
			} else if inherited.kind == .code && inherited.owner == .mu && symbol == classSupport.new {
				// The constructor every class inherits is one candidate
				// among those the class declares: a call with named
				// arguments alone still constructs.
				try addCandidate(.object(inherited.code), to: dispatcher)
			} else if !types.isClass(inherited.owner) {
				// A method of a built-in type takes any invocant of the
				// type, a type object included, and stands for candidates
				// nobody wrote down: the candidates of the class add to
				// it. It is the candidate of last resort, behind every
				// one of them, so a call none of them takes (`A.gist`
				// beside `multi method gist(A:D:)`) still reaches it. A
				// method of a class of a program that is no dispatcher is
				// different: it has one body, which the candidates hide.
				// So do the built-in methods of one number that are
				// declared with one body: a call none of the candidates
				// takes fails instead of reaching them.
				if Runtime.oneBodyBuiltinMethods.contains(name) {
					break
				}
				if inherited.kind == .code {
					try startFromBuiltin(.object(inherited.code), dispatcher)
				} else if let whole = callableValue(of: inherited.native, named: name, ofMethod: true) {
					let routine = heap.keep(whole)
					try startFromBuiltin(routine, dispatcher)
				}
			} else {
				// A method of a class of a program that is no dispatcher
				// has one body, which the candidates hide: a call none
				// of them takes does not reach it. The candidates the
				// class inherits are those of the nearest dispatcher
				// behind it all the same.
				continue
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
		let code = heap.decont(candidate)
		let symbol = symbols.intern(name)
		if heap.isInvocable(code), yieldsToCandidate(code.ref, named: symbol, in: type, dispatcher) {
			// A call that names the role still finds it.
			noteRoleMethod(code.ref, named: name, in: type)
			return dispatcher
		}
		try addCandidate(candidate, to: dispatcher)
		if code.isObject {
			noteRoleMethod(code.ref, named: name, in: type)
			noteLateMember(.candidate, name: symbol, code: code.ref, in: type)
		}
		if let info = types.classInfo(type) {
			if info.pointee.memberRole == .null && !info.pointee.roleMethods.isEmpty {
				putInFrontOfRoleCandidates(dispatcher.ref, named: symbol, info)
			}
			info.pointee.candidatesChanged = true
		}
		return dispatcher
	}

	// The built-in methods that have one body and no candidates: `multi`
	// candidates a class declares under such a name hide the method, as
	// they hide a method of a parent class that is no dispatcher. Every
	// other built-in method stands behind the candidates of the class.
	static let oneBodyBuiltinMethods: Set<String> = [
		"abs", "sign", "floor", "ceiling", "truncate", "conj", "succ", "pred", "is-prime", "narrow", "lsb", "msb",
		"polymod", "isNaN", "norm", "nude", "cis", "polar", "unpolar", "log10", "log2", "cosec", "cotan",
	]

	// Settles a `multi` candidate that has the very signature of one the
	// class has under the name already, before it is added. Returns true
	// when the candidate does not join the dispatcher.
	//
	// What the class declares itself hides what a role brought, and what
	// a role declares hides what the roles it does brought, in whichever
	// order they arrive. Two roles that know nothing of each other both
	// stay, and so do two candidates of the class: a call that reaches
	// them is ambiguous. A candidate the class inherits is left alone:
	// the type of its invocant tells it apart.
	@inline(never)
	mutating func yieldsToCandidate(_ code: ObjRef, named symbol: Symbol, in type: TypeID, _ dispatcher: Value) -> Bool {
		guard let info = types.classInfo(type), info.pointee.memberRole != .null || !info.pointee.roleMethods.isEmpty else {
			return false
		}
		let role = info.pointee.memberRole
		let added = heap.parameters(of: heap.codeObject(of: code))
		let list = heap.field(dispatcher.ref, DispatcherLayout.candidates).ref
		let count = heap.listCount(list)
		var hidden: [Int] = []
		var index = 0
		while index < count {
			let other = heap.listSlot(list, Int64(index))
			index += 1
			guard other.isObject, heap.isInvocable(other) else {
				continue
			}
			let parameters = heap.parameters(of: heap.codeObject(of: other.ref))
			guard Runtime.haveSameSignature(added, parameters, ignoringInvocant: true) else {
				continue
			}
			var source = TypeID.null
			for entry in info.pointee.roleMethods where entry.name == symbol && entry.code == other.ref {
				source = entry.role
			}
			if source == .null {
				// The class's own, unless it came down from a parent.
				guard let first = parameters.first, first.isInvocant, first.type == type else {
					continue
				}
				if role != .null {
					return true
				}
				continue
			}
			if role == .null {
				hidden.append(index - 1)
				continue
			}
			if source == role {
				continue
			}
			if types.isSubtype(source, of: role) {
				// That of a role built on this one.
				return true
			}
			if types.isSubtype(role, of: source) {
				hidden.append(index - 1)
			}
		}
		if !hidden.isEmpty {
			dropCandidates(hidden, of: dispatcher.ref, in: info)
		}
		return false
	}

	// Moves the candidate added last in front of the first one a role
	// brought: the candidates a class declares come before those of its
	// roles, whichever body ran first. `dispatcher` lies in rooted memory.
	@inline(never)
	mutating func putInFrontOfRoleCandidates(_ dispatcher: ObjRef, named symbol: Symbol, _ info: UnsafeMutablePointer<ClassRecord>) {
		let old = heap.field(dispatcher, DispatcherLayout.candidates).ref
		let count = heap.listCount(old)
		var place = -1
		var index = 0
		while index < count - 1 && place < 0 {
			let other = heap.listSlot(old, Int64(index))
			if other.isObject, info.pointee.roleMethods.contains(where: { $0.name == symbol && $0.code == other.ref }) {
				place = index
			}
			index += 1
		}
		guard place >= 0 else {
			return
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let fresh = heap.keep(makeEmptyList(type: .list, capacity: count))
		index = 0
		while index < count - 1 {
			if index == place {
				listPush(fresh, heap.listSlot(old, Int64(count - 1)))
			}
			listPush(fresh, heap.listSlot(old, Int64(index)))
			index += 1
		}
		heap.setField(dispatcher, DispatcherLayout.candidates, fresh)
		// Both tables describe the old order.
		heap.setField(dispatcher, DispatcherLayout.order, .absent)
		heap.setField(dispatcher, DispatcherLayout.cache, .absent)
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
		noteLateMember(.attribute, number: UInt32(index), in: type)
	}

	/// Ends the body of a class: the class is complete, and the plan of
	/// constructing its instances is computed. The `multi` candidates the
	/// class was given after its declaration are put back behind the ones
	/// the body declared, and the classes that inherit its candidates get
	/// them as they are now.
	public mutating func composeClass(_ type: TypeID) {
		// The two steps that can fail do so only for a value in a
		// dispatcher that is no code, which no way in lets through; a
		// caller in Swift gets the class composed either way.
		do {
			try finishClassBody(type)
		} catch {
			if let info = types.classInfo(type) {
				info.pointee.candidatesChanged = false
				types.refreshPlan(type, info, build: classSupport.build, tweak: classSupport.tweak)
			}
		}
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
		let aux = heap.aux(of: object)
		if aux & (AttributeMark.relocated | AttributeMark.extended) != 0 {
			if aux & AttributeMark.extended != 0 {
				// An object whose own fields stay where they are.
				return producers.slotExtension(of: object)
			}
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
		var holder = slotHolder(of: object.ref)
		if slot >= Int(heap.header(of: holder).fieldCount) {
			holder = try growSlots(of: object.ref, header.typeID)
		}
		guard slot >= 0, slot < Int(heap.header(of: holder).fieldCount) else {
			throw fail(
				.invalidOperand,
				"An object of type \(types.name(of: header.typeID)) has no attribute \(index) of \(types.name(of: owner))"
			)
		}
		return (holder: holder, slot: slot)
	}

	// Gives an object that was made before an attribute was added to its
	// class, or to a class it inherits from, room for every attribute
	// its type has now: the slots move to a cell of their own, as they do
	// when roles with attributes are mixed into an object. The slots the
	// object had keep their numbers, because an attribute added late lies
	// behind every other. Returns the cell that holds the slots.
	@inline(never)
	mutating func growSlots(of object: ObjRef, _ type: TypeID) throws(Raise) -> ObjRef {
		let header = heap.header(of: object)
		let holder = slotHolder(of: object)
		let held = Int(heap.header(of: holder).fieldCount)
		let needed = types.slotCount(of: type)
		guard needed > held else {
			return holder
		}
		if header.aux & AttributeMark.extended != 0 {
			// The slots lie beside the object already: a longer cell
			// takes them over.
			return extendSlots(of: object, type)
		}
		guard let info = types.classInfo(type), info.pointee.firstSlot == 0, header.payloadKind == .null, Int(header.fieldCount) >= 1 else {
			// The fields in front of the attributes are read by their
			// numbers in the object itself; they cannot move.
			throw raise(
				.adHoc,
				"This object of type \(types.name(of: type)) was made before an attribute was added to its class, and has no room for it"
			)
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(.object(object))
		let moved = heap.allocate(type: .storage, fieldCount: needed)
		var slot = 0
		while slot < held {
			heap.setField(moved, slot, heap.field(holder, slot))
			slot += 1
		}
		slot = 1
		while slot < Int(header.fieldCount) {
			heap.setField(object, slot, .absent)
			slot += 1
		}
		heap.setField(object, 0, .object(moved))
		heap.setAux(of: object, to: heap.aux(of: object) | AttributeMark.relocated)
		return moved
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
			let model = info.pointee.attributes[index].containerType
			if !model.isNull && isKeyedHashModel(.object(model)) {
				// `has %.h{Int}` in an object made before the class was
				// told: a hash like the model the body of the class left.
				made = makeHash(like: .object(model))
			} else {
				made = makeHash(descriptor: descriptor)
			}
			heap.setAux(of: made.ref, to: heap.aux(of: made.ref) | AttributeMark.unassigned)
		case .scalar, .code:
			var start = fresh.isNull ? descriptor : fresh
			if info.pointee.attributes[index].declaration.native != .none
				&& !info.pointee.attributes[index].isRequired
				&& info.pointee.attributes[index].defaultThunk.isNull
			{
				// Whether a natively typed attribute was given a value
				// is asked only for one that is required or has a
				// default. Any other starts with the descriptor it was
				// declared with, which the short ways of a store into a
				// native variable know.
				start = descriptor
			}
			made = makeScalar(descriptor: start)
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
	/// a value when it was assigned to, or holds anything but the zero of
	/// its type.
	public mutating func isAttributeSet(of object: Value, declaredBy owner: TypeID, index: Int) throws(Raise) -> Bool {
		let place = try attributeSlot(object, owner, index)
		let content = heap.field(place.holder, place.slot)
		if content.isAbsent {
			return false
		}
		if content.isContainer {
			// A `Scalar` with roles mixed into it is of a class derived
			// from that type.
			guard types.isSubtype(heap.typeID(of: content), of: .scalar) else {
				return true
			}
			let flags = DescriptorFlags(rawValue: heap.aux(of: heap.field(content.ref, ScalarLayout.descriptor).ref))
			guard flags.contains(.uninitialized) else {
				return true
			}
			// Nothing has been assigned on the way that tells. A store
			// into a natively typed attribute that went another way
			// leaves the mark, so there the value decides: anything but
			// the zero of the type was stored.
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
			return false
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
		shownAttributes(of: object).map { (name: $0.name, value: $0.value) }
	}

	/// ``publicAttributes(of:)`` with the sigil of each attribute, which
	/// says what an attribute nobody touched shows as.
	///
	/// - Parameter object: An instance of a class; anything else has none.
	/// - Returns: The bare names, the sigils and the values without
	///   containers; nothing is made for the answer.
	public func shownAttributes(of object: Value) -> [(name: String, sigil: ParameterInfo.Sigil, value: Value)] {
		let subject = heap.decont(object)
		guard subject.isObject, !heap.header(of: subject.ref).isTypeObject else {
			return []
		}
		let type = heap.typeID(of: subject)
		let holder = slotHolder(of: subject.ref)
		let fieldCount = Int(heap.header(of: holder).fieldCount)
		var result: [(name: String, sigil: ParameterInfo.Sigil, value: Value)] = []
		for member in types.mro(of: type) {
			guard let info = types.classInfo(member) else {
				continue
			}
			// Each field is read where it lies: taking the declaration
			// out as a value copies all of it for every attribute.
			var index = 0
			while index < info.pointee.attributes.count {
				if info.pointee.attributes[index].declaration.isBuilt {
					let slot = types.slot(ofAttribute: index, declaredBy: member, in: type)
					if slot >= 0 {
						let sigil = info.pointee.attributes[index].declaration.sigil
						// An object made before the attribute was added has
						// no slot for it: the attribute was never touched.
						var value = slot < fieldCount ? heap.decont(heap.field(holder, slot)) : Value.absent
						if value.isAbsent && (sigil == .scalar || sigil == .code) {
							value = heap.field(info.pointee.attributes[index].descriptor, DescriptorLayout.defaultValue)
						}
						result.append((name: info.pointee.attributes[index].declaration.name, sigil: sigil, value: value))
					}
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
			// One read of the record for the object every program makes
			// most of: a row of slots of a class that can have instances.
			guard info.pointee.form == .slots, info.pointee.isInstantiable else {
				return try makeUncommonInstance(of: type, info)
			}
			// At least one slot, so that an object without attributes can
			// still be given some: when roles with attributes are mixed
			// into it, its one slot leads to where they are.
			return .object(heap.allocate(type: type, fieldCount: max(types.slotCount(of: type), 1)))
		}
		if types.isSubtype(type, of: .exception) {
			return .object(heap.allocate(type: type, fieldCount: ExceptionLayout.fieldCount))
		}
		if type == .str {
			// `Str.new`: the empty string.
			return heap.makeStr("")
		}
		guard type == .mu || type == .any || type == .cool else {
			if let companion = classStandingIn(forBuiltinRole: type) {
				// One of the built-in roles used as a class
				// (`Positional.new`): the type becomes the class that
				// stands in for the role that brings its methods, and is
				// a class from here on.
				_ = try composedPun(of: companion)
				return try makeInstance(of: type)
			}
			throw raise(.notYetImplemented, "The default constructor of \(types.name(of: type)) not yet implemented. Sorry.")
		}
		return .object(heap.allocate(type: type))
	}

	// `makeInstance(of:)` for a class whose instances are no plain row of
	// slots, or that can have none.
	@inline(never)
	mutating func makeUncommonInstance(of type: TypeID, _ info: UnsafeMutablePointer<ClassRecord>) throws(Raise) -> Value {
		if info.pointee.primitive != 0 {
			// A type made of a metaobject alone: it has instances once
			// `compose_type` has said what they hold, when its
			// representation is one that has any. A class `new_type`
			// made with a representation without instances has none,
			// composed or not.
			guard info.pointee.isComposed || info.pointee.primitive & PrimitiveMark.made == 0 else {
				throw raise(.adHoc, "P6opaque: must compose  before allocating")
			}
			throw raise(.adHoc, "You cannot create an instance of this type (\(types.name(of: type)))")
		}
		guard info.pointee.isInstantiable else {
			throw raise(
				.notYetImplemented,
				"Instances of the class \(types.name(of: type)), which inherits from a built-in type with a representation of its own, not yet implemented. Sorry."
			)
		}
		// A class that inherits from a built-in type with a form of its
		// own: the empty value of that type, as an object of the class
		// with room for its attributes.
		return try makeInstance(of: type, holding: .absent)
	}

	// Number of fields of an object of `type` whose built-in form has
	// `own` of them: for a class with attributes, room for them as well.
	// Asked only for a type that is not the built-in one itself. A class
	// without attributes (`Array[Int]`, `class A is Array { }`) has the
	// object of its built-in type and nothing more.
	mutating func instanceFieldCount(of type: TypeID, atLeast own: Int) -> Int {
		guard let info = types.classInfo(type) else {
			return own
		}
		let total = types.slotCount(of: type)
		return total > info.pointee.firstSlot ? max(own, total) : own
	}

	/// Makes an instance of a class derived from a built-in type whose
	/// values have a form of their own (a list, a hash, a rational or
	/// complex number, a string, an `Int`, a `Num`) out of a value of that
	/// built-in type. No attribute of the class has a value, and no code of
	/// the class has run.
	///
	/// The instance takes over what a list or a hash holds: its elements
	/// are those of `value`, not copies, so `value` has to be one made for
	/// this call and dropped after it.
	///
	/// - Parameters:
	///   - type: The class.
	///   - value: A value of the built-in type the class inherits from, of
	///     any type with that form, in rooted memory; ``Value/absent`` for
	///     the empty one (no elements, zero, the empty string).
	/// - Returns: The object; not rooted.
	/// - Throws: ``Raise`` when the class has no such form, or `value` is
	///   of another.
	public mutating func makeInstance(of type: TypeID, holding value: Value) throws(Raise) -> Value {
		let form = instanceForm(of: type).kind
		let given = heap.decont(value)
		switch form {
		case .slots:
			throw fail(.invalidOperand, "The type \(types.name(of: type)) inherits from no built-in type a value could be taken from")
		case .list:
			if given.isAbsent {
				return makeEmptyList(type: type)
			}
			guard heap.isList(given), heap.isArray(given) == types.isSubtype(type, of: .array) else {
				throw wrongForm(given, type)
			}
			var flags = heap.aux(of: given.ref) & ~(AttributeMark.unassigned | ListFlags.slip.rawValue)
			if types.isSubtype(type, of: .slip) {
				flags |= ListFlags.slip.rawValue
			}
			return adoptFields(of: given.ref, as: type, kind: .list, aux: flags)
		case .hash:
			if given.isAbsent {
				return makeHash(type: type)
			}
			guard heap.isHash(given) else {
				throw wrongForm(given, type)
			}
			return adoptFields(of: given.ref, as: type, kind: .hash, aux: heap.aux(of: given.ref) & ~AttributeMark.unassigned)
		case .rational:
			let fat = types.isSubtype(type, of: .fatRat)
			if given.isAbsent {
				let made = heap.allocate(
					type: type, fieldCount: instanceFieldCount(of: type, atLeast: RationalLayout.fieldCount), payloadKind: .rational,
					aux: fat ? RationalLayout.fatFlag : 0)
				heap.setField(made, RationalLayout.numerator, .int(0))
				heap.setField(made, RationalLayout.denominator, .int(1))
				return .object(made)
			}
			guard heap.isRational(given) else {
				throw wrongForm(given, type)
			}
			return adoptFields(of: given.ref, as: type, kind: .rational, aux: fat ? RationalLayout.fatFlag : 0)
		case .complex:
			if given.isAbsent {
				let made = heap.allocate(
					type: type, fieldCount: instanceFieldCount(of: type, atLeast: ComplexLayout.fieldCount), payloadKind: .complex)
				heap.setField(made, ComplexLayout.real, .num(0))
				heap.setField(made, ComplexLayout.imaginary, .num(0))
				return .object(made)
			}
			guard heap.isComplex(given) else {
				throw wrongForm(given, type)
			}
			return adoptFields(of: given.ref, as: type, kind: .complex, aux: 0)
		case .str:
			if given.isAbsent {
				let scope = heap.openScope()
				defer { heap.closeScope(scope) }
				let text = heap.makeStr("")
				let empty = heap.keep(text)
				return mixIntoValue(empty, type)
			}
			guard heap.isStr(given) else {
				throw wrongForm(given, type)
			}
			return mixIntoValue(given, type)
		case .int:
			if given.isAbsent {
				return mixIntoValue(.int(0), type)
			}
			guard heap.isInteger(given) else {
				throw wrongForm(given, type)
			}
			return mixIntoValue(given, type)
		case .num:
			let number = given.isAbsent ? Value.num(0) : plainNum(given)
			guard number.isNum else {
				throw wrongForm(given, type)
			}
			let made = heap.allocate(type: type, fieldCount: instanceFieldCount(of: type, atLeast: NumBoxLayout.fieldCount))
			heap.setField(made, NumBoxLayout.value, number)
			return .object(made)
		case .pair:
			if given.isAbsent {
				// Key and value both `Any`, until the construction is
				// given them by name.
				let made = heap.allocate(
					type: type, fieldCount: instanceFieldCount(of: type, atLeast: PairLayout.fieldCount), payloadKind: .pair)
				heap.setField(made, PairLayout.key, .object(core.anyObject))
				heap.setField(made, PairLayout.value, .object(core.anyObject))
				return .object(made)
			}
			guard heap.isPair(given) else {
				throw wrongForm(given, type)
			}
			return adoptFields(of: given.ref, as: type, kind: .pair, aux: heap.aux(of: given.ref) & ~AttributeMark.unassigned)
		case .range:
			if given.isAbsent {
				// The range without elements.
				let made = heap.allocate(type: type, fieldCount: instanceFieldCount(of: type, atLeast: RangeLayout.fieldCount))
				heap.setField(made, RangeLayout.min, .int(0))
				heap.setField(made, RangeLayout.max, .int(-1))
				return .object(made)
			}
			guard isRange(given) else {
				throw wrongForm(given, type)
			}
			// The flags of the ends lie in the header and come along.
			return adoptFields(of: given.ref, as: type, kind: .null, aux: heap.aux(of: given.ref) & ~AttributeMark.unassigned)
		}
	}

	// The refusal of `makeInstance(of:holding:)` for a value of another
	// form than that of the class.
	mutating func wrongForm(_ value: Value, _ type: TypeID) -> Raise {
		fail(.invalidOperand, "An object of type \(types.name(of: type)) cannot be made of a value of type \(typeName(of: value))")
	}

	// A new object of a class with the fields of an object of the same
	// form, and room for the attributes of the class behind them. The
	// source is rooted by the caller.
	mutating func adoptFields(of source: ObjRef, as type: TypeID, kind: PayloadKind, aux: UInt16) -> Value {
		let own = Int(heap.header(of: source).fieldCount)
		// The fields of the form, not the attributes of a class the
		// source may be an instance of itself.
		var carried = own
		if let info = types.classInfo(heap.header(of: source).typeID) {
			carried = min(own, info.pointee.firstSlot)
		}
		let made = heap.allocate(type: type, fieldCount: instanceFieldCount(of: type, atLeast: carried), payloadKind: kind, aux: aux)
		var field = 0
		while field < carried {
			heap.setField(made, field, heap.field(source, field))
			field += 1
		}
		return .object(made)
	}

	/// Tells whether a value is the box around a `Num`: an instance of a
	/// class derived from `Num`, or a `Num` that a role was mixed into.
	/// A container reference is not; read its content first.
	// Always inlined: a value that is no object, and an object of a type
	// of the first numbers, is told apart where the question is asked.
	// Only a row of slots whose first field holds a `Num` gets as far as
	// the question about its type.
	@inlinable @inline(__always)
	public mutating func isNumBox(_ value: Value) -> Bool {
		guard value.isObject else {
			return false
		}
		let header = heap.header(of: value.ref)
		guard header.typeID.raw > TypeID.failure.raw, header.payloadKind.raw == PayloadKind.null.raw, !header.isTypeObject,
			Int(header.fieldCount) >= NumBoxLayout.fieldCount
		else {
			return false
		}
		return heap.field(value.ref, NumBoxLayout.value).isNum && types.isSubtype(header.typeID, of: .num)
	}

	/// A `Num` as the plain value: the number in the box for an instance
	/// of a class derived from `Num`, `value` itself for everything else.
	/// What `Heap.plainInt(_:)` is for integers.
	///
	/// - Parameter value: Any value, without a container.
	@inlinable @inline(__always)
	public mutating func plainNum(_ value: Value) -> Value {
		isNumBox(value) ? heap.field(value.ref, NumBoxLayout.value) : value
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
			// The common attribute, told by one look: it holds one value
			// and says nothing of how it is built. Everything else, an
			// array, a hash and every form of `is built`, goes the longer
			// way, kept out of this loop.
			let isPlain = declaration.build == .byAccessor && (declaration.sigil == .scalar || declaration.sigil == .code)
			guard isPlain ? declaration.isPublic : declaration.isBuilt else {
				continue
			}
			// The argument stays in the hash, and the hash in the
			// constructor's register, for as long as it is used here.
			let found = hashFind(named.ref, declaration.name)
			if found.isAbsent {
				continue
			}
			if !isPlain {
				try initializeUncommonAttribute(of: object, declaredBy: owner, index: index - 1, from: found)
				continue
			}
			let target = try attribute(of: object, declaredBy: owner, index: index - 1)
			try assign(heap.decont(found), to: target)
		}
	}

	// `initializeAttributes` for an attribute that is an array or a hash,
	// or says how it is built: the named argument `found` goes to it the
	// way its declaration asks. The object and the hash that holds
	// `found` lie in the registers of the constructor.
	@inline(never)
	mutating func initializeUncommonAttribute(of object: Value, declaredBy owner: TypeID, index: Int, from found: Value) throws(Raise) {
		guard let info = types.classInfo(owner) else {
			return
		}
		if info.pointee.attributes[index].declaration.bindsArgument {
			// Declared `is built(:bind)`: the attribute is what was
			// passed, as it came.
			try bindBuiltAttribute(of: object, declaredBy: owner, index: index, to: found)
			return
		}
		let container = info.pointee.attributes[index].containerType
		if !container.isNull {
			// Declared with `is Type`: the object is made of the value.
			try makeAttributeContainer(of: object, declaredBy: owner, index: index, type: .object(container), from: heap.decont(found))
			return
		}
		let sigil = info.pointee.attributes[index].declaration.sigil
		let target = try attribute(of: object, declaredBy: owner, index: index)
		if sigil == .array || sigil == .hash {
			// An argument passed in a container is one item to an
			// array or a hash, as it is to an assignment: the hash of
			// the arguments holds it as it was passed.
			try assign(found, to: target)
		} else {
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

	/// What the constructor of a built-in type gives when a class reached
	/// it through a parent that does not decide what the instances of the
	/// class are made of. Of two parents whose values have a form of their
	/// own the first decides, and the constructor of the second has
	/// nothing it could make: the constructor every class has makes the
	/// object then, from the same arguments.
	///
	/// - Parameters:
	///   - arguments: The arguments the constructor was called with, the
	///     invocant first; what its call passed by name comes along.
	///   - base: The built-in type the constructor belongs to.
	/// - Returns: The object, not rooted; `nil` when the invocant is no
	///   class, or a class whose instances have the form of `base`, so
	///   that the constructor has to go on itself.
	/// - Throws: ``Raise`` when the construction fails.
	public mutating func constructInOwnForm(_ arguments: Arguments, insteadOf base: TypeID) throws(Raise) -> Value? {
		let type = heap.typeID(of: heap.decont(arguments[0]))
		guard types.isClass(type), instanceForm(of: type).kind != instanceForm(of: base).kind else {
			return nil
		}
		let entry = types.findMethod(classSupport.new, in: .mu)
		guard entry.kind == .code else {
			return nil
		}
		// The arguments lie in the registers of the caller for as long as
		// this runs, and the call below roots its own copies.
		var positional: [Value] = []
		var index = 0
		while index < arguments.count {
			positional.append(arguments[index])
			index += 1
		}
		var named: [(name: String, value: Value)] = []
		index = 0
		while index < namedArgumentCount(of: arguments) {
			named.append((name: namedArgumentName(at: index, of: arguments), value: namedArgumentValue(at: index, of: arguments)))
			index += 1
		}
		return try call(.object(entry.code), positional, named: named)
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
			guard let info = types.classInfo(header.typeID), Int(header.fieldCount) > info.pointee.firstSlot else {
				return source
			}
			// An instance of a class with attributes: the same number or
			// text, and attributes of its own.
			let scope = heap.openScope()
			defer { heap.closeScope(scope) }
			heap.protect(source)
			heap.protect(replacements)
			let copy = heap.keep(try makeInstance(of: header.typeID, holding: source))
			try cloneAttributes(of: source, into: copy, replacing: replacements)
			return copy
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
		// An object whose slots lie beside it keeps the fields of its
		// form itself.
		var own = 0
		if header.aux & AttributeMark.extended != 0 && holder.index != source.ref.index {
			own = min(Int(header.fieldCount), types.classInfo(header.typeID)?.pointee.firstSlot ?? 0)
		}
		let copy = heap.keep(.object(heap.allocate(
			type: header.typeID,
			fieldCount: count,
			aux: header.aux & ~(AttributeMark.relocated | AttributeMark.extended)
		)))
		var slot = 0
		while slot < count {
			let content = slot < own ? heap.field(source.ref, slot) : heap.field(holder, slot)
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

	/// Gives the copy of an instance of a class derived from a built-in
	/// type the attributes of the original, as `clone` copies them: every
	/// `Scalar` gets a copy of its own, arrays and hashes are shared. The
	/// code that copies what the built-in type holds (the elements of a
	/// list, the keys of a hash) calls this for the rest.
	///
	/// - Parameters:
	///   - source: The original, in rooted memory.
	///   - copy: A new object of the same type, in rooted memory.
	///   - replacements: A hash of new values for public attributes, by
	///     name, or absent; in rooted memory.
	/// - Throws: ``Raise`` when a replacement fails the type check of its
	///   attribute.
	public mutating func cloneAttributes(of source: Value, into copy: Value, replacing replacements: Value = .absent) throws(Raise) {
		let original = heap.decont(source)
		let made = heap.decont(copy)
		guard original.isObject, made.isObject, let info = types.classInfo(heap.typeID(of: made)) else {
			return
		}
		// The attributes of the original lie in the object or beside it.
		let holder = slotHolder(of: original.ref)
		let count = min(Int(heap.header(of: holder).fieldCount), Int(heap.header(of: made.ref).fieldCount))
		var slot = info.pointee.firstSlot
		while slot < count {
			let content = heap.field(holder, slot)
			if content.isContainer && heap.typeID(of: content) == .scalar {
				let container = heap.allocate(type: .scalar, fieldCount: ScalarLayout.fieldCount)
				heap.setField(container, ScalarLayout.value, heap.field(content.ref, ScalarLayout.value))
				heap.setField(container, ScalarLayout.descriptor, heap.field(content.ref, ScalarLayout.descriptor))
				heap.setField(made.ref, slot, .container(container))
			} else {
				heap.setField(made.ref, slot, content)
			}
			slot += 1
		}
		let named = heap.decont(replacements)
		if heap.isHash(named) && heap.hashCount(named.ref) > 0 {
			try replaceAttributes(of: made, from: named)
		}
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
				let container = info.pointee.attributes[index - 1].containerType
				if !container.isNull {
					// Declared with `is Type` or with a shape: a new object
					// of that kind is made of the value, as the constructor
					// makes it.
					try makeAttributeContainer(
						of: copy, declaredBy: member, index: index - 1, type: .object(container), from: heap.decont(found),
						isFirstAssignment: false)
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
		let metaType = metaClass(describing: type)
		// The class of the metaobject may bring attributes, when a role
		// was mixed into the metaobject it is inherited from: they get
		// their slots behind the fields, empty.
		// The kind of an enumeration has fields of its own, which `Bool`,
		// with no keys on record, leaves empty.
		let described = describingFieldCount(of: metaType) ?? MetaObjectLayout.fieldCount
		let object = heap.allocate(type: metaType, fieldCount: max(described, types.slotCount(of: metaType)))
		heap.setField(object, MetaObjectLayout.type, .object(types.typeObject(of: type)))
		types.setMetaObject(object, of: type)
		return .object(object)
	}

	// MARK: Refused constructor calls

	// Whether the method `bless` a type answers with is one a class
	// declares, not the one of `Mu`.
	@inline(never)
	mutating func hasOwnBless(_ type: TypeID) -> Bool {
		let entry = types.findMethod(symbols.intern(CoreClasses.blessName), in: type)
		return entry.isPresent && entry.owner != .mu
	}

	// The failure of a positional argument passed to the constructor
	// every class inherits. `invocant` is the first argument of the call.
	@inline(never)
	mutating func constructorTakesNoPositionals(_ invocant: Value) -> Raise {
		let name = typeName(of: heap.decont(invocant))
		let positional = ExceptionName("X::Constructor::Positional")
		defineExceptionType(positional)
		return raise(
			positional,
			"Default constructor for '\(name)' only takes named arguments",
			fields: [FaultField("type", .type(name))]
		)
	}

	// The failure of a positional argument passed to the `clone` every
	// class inherits: no candidate takes one. `arguments` is the call,
	// the invocant first.
	@inline(never)
	mutating func cloneTakesNoPositionals(_ arguments: CallArguments) -> Raise {
		var shown: [String] = []
		var position = 0
		while position < arguments.positionalCount {
			let value = heap.decont(arguments.positional[position])
			let isTypeObject = value.isObject && heap.header(of: value.ref).isTypeObject
			shown.append(typeName(of: value) + (isTypeObject ? ":U" : ":D"))
			position += 1
		}
		shown += describeNamedArguments(arguments)
		let passed = Runtime.joinArguments(shown, invocantFirst: true)
		return raise(
			.multiNoMatch,
			"Cannot resolve caller clone(\(passed)); none of these signatures matches:\n    (Mu:U $:: *%_)\n    (Mu:D $:: *%twiddles)"
		)
	}

	// MARK: Installation

	// The code of `new` and `bless`: makes the object and walks the plan
	// of its class. The steps that run code of the program are calls of
	// this code, so that they run in frames of their own like any call.
	//
	// `bless` names the method `new` hands the construction to when the
	// class of the invocant has one of its own: `create` then answers
	// with no value, and the method is called with the named arguments.
	// Left out, the code is that of `bless` itself.
	//
	// `existing` makes the code that of `BUILDALL`: the invocant is the
	// object, `create` only checks it, and the named arguments come as
	// a hash in the last of two positional parameters.
	static func assembleConstructor(
		create: NativeID, planLength: NativeID, step: NativeID, callee: NativeID, store: NativeID, bless: Symbol? = nil,
		existing: Bool = false
	) -> CodeBuilder {
		var builder = CodeBuilder(name: existing ? "BUILDALL" : bless == nil ? "bless" : "new", parameterCount: existing ? 3 : 2)
		builder.closureType = .method
		builder.bindsSignature = true
		builder.declareParameter(0, ParameterInfo(name: "self", type: .mu))
		if existing {
			builder.declareParameter(1, ParameterInfo(name: "@autovivs", type: .mu))
			builder.declareParameter(2, ParameterInfo(name: "%attrinit", type: .mu))
		} else {
			var rest = ParameterInfo(name: "%_", type: .mu)
			rest.kind = .slurpyNamed
			rest.sigil = .hash
			builder.declareParameter(1, rest)
		}
		let invocant = builder.parameter(0)
		let initializers = builder.parameter(existing ? 2 : 1)
		let object = builder.newRegister()
		let count = builder.newRegister()
		let number = builder.newRegister()
		let kind = builder.newRegister()
		let zero = builder.newRegister()
		let one = builder.newRegister()
		// What `BUILD` or `TWEAK` returned.
		let outcome = builder.newRegister()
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
		if let bless {
			let made = builder.newLabel()
			let methodSite = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
			builder.emitJumpIfPresent(window, to: made)
			builder.emitLoadInt(window, Int64(bless.id))
			builder.emit(.move, second, invocant)
			builder.emit(.move, third, initializers)
			builder.emitCallWith(window, argumentCount: 2, callSite: methodSite)
			builder.emit(.ret, window)
			builder.bind(made)
		}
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
		// A `Failure` either of them returns ends the construction and
		// is what the constructor gives; any other value is dropped.
		builder.emit(.move, outcome, window)
		// An instance of `Failure` reads as undefined, so a defined value
		// is none and is dropped here, without a call; only a type
		// object, a `Nil` and a `Failure` go on to be told apart.
		builder.emitJump(.jumpIfDefined, outcome, to: next)
		// The value is still where the call left it, and goes alone:
		// that tells the native function which kind of step this is.
		builder.emitCallNative(store, window, argumentCount: 1)
		builder.emitJump(.jumpIfEq, window, zero, to: next)
		// The `Failure` itself is the result, also when it came in a
		// container.
		builder.emit(.decont, outcome, outcome)
		builder.emit(.ret, outcome)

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
	// `marking` is added to the flags of the code's signature.
	mutating func installAssembledMethod(
		_ builder: CodeBuilder, as names: [String], to type: TypeID = .mu, marking: SignatureFlags = []
	) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let code: ObjRef
		do {
			code = try builder.finish(&self)
		} catch {
			fatalError("RakuKit: a built-in method cannot be assembled: \(error)")
		}
		if !marking.isEmpty {
			heap.codePayload(code).pointee.signatureFlags |= marking.rawValue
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
		// `bless`; the `new` every class inherits is put in the place of
		// this one by `installCoreConstruction`.
		let constructor = Runtime.assembleConstructor(create: create, planLength: planLength, step: step, callee: callee, store: store)
		installAssembledMethod(constructor, as: ["new", "bless"])
		let cloneWith = natives.register(name: "clone-with", CoreClasses.cloneWith)
		installAssembledMethod(Runtime.assembleClone(cloneWith), as: ["clone"], marking: .defaultClone)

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

	/// Installs the `new` every class inherits, `BUILDALL` and
	/// `Attribute.required`. Called once, when the runtime is created,
	/// behind everything else, so that the numbers of the native functions
	/// before it stay as they are.
	///
	/// `new` and `bless` are the same walk of the plan; `new` first asks
	/// whether the class has a `bless` of its own to call.
	mutating func installCoreConstruction() {
		guard let planLength = natives.id(named: "construct-plan-length"), let step = natives.id(named: "construct-step"),
			let callee = natives.id(named: "construct-callee"), let store = natives.id(named: "construct-store-default")
		else {
			fatalError("RakuKit: the steps of the constructor are not registered")
		}
		let createUnlessBlessed = natives.register(name: "construct-create-unless-blessed", CoreClasses.createUnlessBlessed)
		let constructor = Runtime.assembleConstructor(
			create: createUnlessBlessed, planLength: planLength, step: step, callee: callee, store: store,
			bless: symbols.intern(CoreClasses.blessName))
		installAssembledMethod(constructor, as: ["new"], marking: .defaultConstructor)
		// `BUILDALL`: the walk of the plan on an object that exists.
		let existing = natives.register(name: "construct-existing", CoreClasses.existingInstance)
		let buildAll = Runtime.assembleConstructor(
			create: existing, planLength: planLength, step: step, callee: callee, store: store, existing: true)
		installAssembledMethod(buildAll, as: ["BUILDALL"])
		addMethod("required", to: classSupport.attributeType, CoreClasses.attributeRequired)
	}
}
