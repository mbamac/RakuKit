// The types every interpreter starts with, and the layout of their objects.

extension TypeID {
	// The core types are defined in this order by `Runtime.init`, which
	// checks that every one got the number declared here. Fixed numbers let
	// the hot path compare against constants instead of loading from a table.

	/// `Mu`, the root of the hierarchy.
	@inlinable @inline(__always)
	public static var mu: TypeID { TypeID(raw: 1) }

	/// `Any`.
	@inlinable @inline(__always)
	public static var any: TypeID { TypeID(raw: 2) }

	/// `Cool`.
	@inlinable @inline(__always)
	public static var cool: TypeID { TypeID(raw: 3) }

	/// `Int`.
	@inlinable @inline(__always)
	public static var int: TypeID { TypeID(raw: 4) }

	/// `Num`.
	@inlinable @inline(__always)
	public static var num: TypeID { TypeID(raw: 5) }

	/// `Str`.
	@inlinable @inline(__always)
	public static var str: TypeID { TypeID(raw: 6) }

	/// `Bool`.
	@inlinable @inline(__always)
	public static var bool: TypeID { TypeID(raw: 7) }

	/// `Nil`.
	@inlinable @inline(__always)
	public static var nilType: TypeID { TypeID(raw: 8) }

	/// `Scalar`, the container of an item variable.
	@inlinable @inline(__always)
	public static var scalar: TypeID { TypeID(raw: 9) }

	/// The descriptor shared by the containers of one declaration.
	@inlinable @inline(__always)
	public static var containerDescriptor: TypeID { TypeID(raw: 10) }

	/// `Code`: the root of everything callable. It is also the type of a
	/// bare code object, a block of bytecode with its constants, which a
	/// program never sees: what a program holds is a closure, an object of
	/// one of the types derived from `Code`.
	@inlinable @inline(__always)
	public static var code: TypeID { TypeID(raw: 11) }

	// 12 and 13 are `Rat` and `FatRat`, declared with the rationals.

	/// `Block`: a closure made from a bare block.
	@inlinable @inline(__always)
	public static var block: TypeID { TypeID(raw: 14) }

	/// `Routine`: a closure that `return` returns from.
	@inlinable @inline(__always)
	public static var routine: TypeID { TypeID(raw: 15) }

	/// `Sub`: a routine declared with `sub`, and the dispatcher of `multi`
	/// candidates declared under one name.
	@inlinable @inline(__always)
	public static var sub: TypeID { TypeID(raw: 16) }

	/// `List`: an immutable sequence of values.
	@inlinable @inline(__always)
	public static var list: TypeID { TypeID(raw: 17) }

	/// `Array`: a sequence whose elements are containers.
	@inlinable @inline(__always)
	public static var array: TypeID { TypeID(raw: 18) }

	/// `Slip`: a list that dissolves into the list it is put in.
	@inlinable @inline(__always)
	public static var slip: TypeID { TypeID(raw: 19) }

	/// The type of the cells the runtime keeps its own data in: the element
	/// storage of a list, the tables of a dispatcher. No program sees one.
	@inlinable @inline(__always)
	public static var storage: TypeID { TypeID(raw: 20) }

	/// `Exception`: the root of everything a program can throw and catch.
	@inlinable @inline(__always)
	public static var exception: TypeID { TypeID(raw: 21) }

	/// `X::AdHoc`: the exception `die` makes out of a value that is not an
	/// exception.
	@inlinable @inline(__always)
	public static var adHoc: TypeID { TypeID(raw: 22) }

	/// `Method`: a routine called on an invocant.
	@inlinable @inline(__always)
	public static var method: TypeID { TypeID(raw: 23) }

	/// `Regex`: the closure type of compiled regexes.
	@inlinable @inline(__always)
	public static var regex: TypeID { TypeID(raw: 24) }

	/// `Match`: the result of a successful match.
	@inlinable @inline(__always)
	public static var match: TypeID { TypeID(raw: 25) }
}

extension PayloadKind {
	/// The payload of a code object; registered by every runtime at
	/// creation, right after the string payload of the heap.
	@inlinable @inline(__always)
	public static var code: PayloadKind { PayloadKind(raw: 2) }

	// 3 and 4 are the big integer and the rational.

	/// A closure: a code object together with the variables it captured.
	/// The untraced bytes of the cell hold a copy of what a call needs to
	/// know about the code.
	@inlinable @inline(__always)
	public static var closure: PayloadKind { PayloadKind(raw: 5) }

	/// The dispatcher of `multi` candidates. The kind names the
	/// representation; the untraced bytes of the cell are a stand-in for
	/// the entry of code that says "not to be entered as it is".
	@inlinable @inline(__always)
	public static var dispatcher: PayloadKind { PayloadKind(raw: 6) }

	/// A positional object: `List`, `Array`, `Slip` and everything derived
	/// from them. The kind only names the representation.
	@inlinable @inline(__always)
	public static var list: PayloadKind { PayloadKind(raw: 7) }

	/// A cell of plain bytes with their count in front: a constant of a
	/// code object that an instruction reads as data.
	@inlinable @inline(__always)
	public static var bytes: PayloadKind { PayloadKind(raw: 8) }

	/// The text a regex is matched against, in the form the regex
	/// instructions read. Plain data, laid out by the regex engine.
	@inlinable @inline(__always)
	public static var matchTarget: PayloadKind { PayloadKind(raw: 9) }
}

/// Names the runtime itself looks up, interned once per runtime so that
/// native code does not pay for a dictionary lookup on every call.
///
/// A built-in that needs another name at run time adds a field here and a
/// line in the initializer.
public struct CoreSymbols: BitwiseCopyable, Sendable {
	/// `gist`.
	public var gist: Symbol
	/// `Str`.
	public var str: Symbol
	/// `Numeric`.
	public var numeric: Symbol
	/// `Bool`.
	public var bool: Symbol
	/// `succ`.
	public var succ: Symbol
	/// `pred`.
	public var pred: Symbol
	/// `throw`.
	public var throwMethod: Symbol

	/// Interns the names.
	public init(interningIn symbols: inout SymbolTable) {
		gist = symbols.intern("gist")
		str = symbols.intern("Str")
		numeric = symbols.intern("Numeric")
		bool = symbols.intern("Bool")
		succ = symbols.intern("succ")
		pred = symbols.intern("pred")
		throwMethod = symbols.intern("throw")
	}
}

/// The payload of a string object.
///
/// A string is recognized by this payload, not by its type, so an object of
/// a type derived from `Str` is still a string to the runtime.
public struct StrPayload {
	/// The text.
	public var string: String
	/// Number of graphemes in the text, or -1 while nobody has asked.
	public var graphemeCount: Int

	/// Creates a payload whose graphemes have not been counted yet.
	public init(string: String) {
		self.string = string
		graphemeCount = -1
	}
}

/// Field indices of a `Scalar` object.
public enum ScalarLayout {
	/// The content. Field 0, as in every container, so that reading a
	/// container needs no knowledge of its kind.
	@inlinable @inline(__always)
	public static var value: Int { 0 }

	/// The descriptor of the declaration the container belongs to.
	@inlinable @inline(__always)
	public static var descriptor: Int { 1 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 2 }
}

/// Field indices of a container descriptor.
public enum DescriptorLayout {
	/// The type object of the type constraint.
	@inlinable @inline(__always)
	public static var constraint: Int { 0 }

	/// The value a container starts with and returns to when `Nil` is
	/// assigned.
	@inlinable @inline(__always)
	public static var defaultValue: Int { 1 }

	/// The name of the variable, a string object, for messages.
	@inlinable @inline(__always)
	public static var name: Int { 2 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 3 }
}

/// Properties of a container descriptor, kept in the free bits of its header
/// so that an assignment reads them without touching the descriptor's fields.
public struct DescriptorFlags: OptionSet, BitwiseCopyable, Sendable {
	/// The raw bits.
	public var rawValue: UInt16

	/// Creates a set from raw bits.
	@inlinable @inline(__always)
	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// The container can be assigned to.
	public static let rw = DescriptorFlags(rawValue: 1 << 0)
	/// The constraint is `Mu`: every value passes, so assignment skips the
	/// type check.
	public static let unconstrained = DescriptorFlags(rawValue: 1 << 1)
	/// The descriptor of a container that stands for an array element that
	/// does not exist yet (see ``VivifierLayout``). Such a descriptor is
	/// never `unconstrained`, so the inline path of an assignment leaves the
	/// container to the full one, which puts it into its array first.
	public static let vivifying = DescriptorFlags(rawValue: 1 << 2)
	/// The container takes only an instance (`my Int:D $x`). Such a
	/// descriptor is never `unconstrained`, whatever its constraint, so
	/// the inline path of an assignment leaves the container to the full
	/// one, which looks at what is about to be stored.
	public static let definite = DescriptorFlags(rawValue: 1 << 8)
	/// The container takes only a type object (`my Int:U $x`). Never
	/// `unconstrained` either.
	public static let undefinite = DescriptorFlags(rawValue: 1 << 9)

	// Either of the two.
	static let asksDefinedness: DescriptorFlags = [.definite, .undefinite]
}

/// Field indices of a closure: an object of a type derived from `Code` with
/// the representation ``PayloadKind/closure``.
///
/// The captured values follow the code object. A captured variable is the
/// container (or the array) itself, so the closure and the scope it was made
/// in share it; two closures made by two passes through the same scope have
/// nothing in common.
public enum ClosureLayout {
	/// The code object the closure runs.
	@inlinable @inline(__always)
	public static var code: Int { 0 }

	/// The first captured value.
	@inlinable @inline(__always)
	public static var firstCapture: Int { 1 }
}

/// Field indices of a positional object: an object with the representation
/// ``PayloadKind/list``.
///
/// The elements live in a separate storage cell, so that an array can grow
/// without moving. A slot of the storage holds a value (in a `List`), a
/// container (in an `Array`, and in a `List` built from variables), or
/// ``Value/absent`` for an element of an array that was never assigned.
public enum ListLayout {
	/// The storage cell, whose fields are the element slots; absent while
	/// the object has never held an element.
	@inlinable @inline(__always)
	public static var storage: Int { 0 }

	/// For an array, the descriptor of its element containers; absent for
	/// the default one and in a list.
	@inlinable @inline(__always)
	public static var descriptor: Int { 1 }

	/// Number of elements, an `Int`.
	@inlinable @inline(__always)
	public static var count: Int { 2 }

	/// Reserved for the part of a list that is not computed yet.
	@inlinable @inline(__always)
	public static var pending: Int { 3 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 4 }
}

/// Properties of a positional object, kept in the free bits of its header.
public struct ListFlags: OptionSet, BitwiseCopyable, Sendable {
	/// The raw bits.
	public var rawValue: UInt16

	/// Creates a set from raw bits.
	@inlinable @inline(__always)
	public init(rawValue: UInt16) {
		self.rawValue = rawValue
	}

	/// The object is an array: every element is a container of its own, an
	/// element can be assigned to, and reading one that does not exist
	/// gives a container that creates it when assigned.
	public static let array = ListFlags(rawValue: 1 << 0)
	/// The object is a `Slip`: put into a list being built, it gives the
	/// list its elements instead of itself.
	public static let slip = ListFlags(rawValue: 1 << 1)
	/// The object keeps its number of elements away from the instruction
	/// loop: ``ListLayout/count`` reads zero, so the inline path of a
	/// subscript never serves it, and the number is in
	/// ``ExtendedListLayout/count``. Such an object has the fields of
	/// ``ExtendedListLayout``; ``Heap/listCount(_:)`` and
	/// ``Heap/listSlot(_:_:)`` know of it.
	public static let guarded = ListFlags(rawValue: 1 << 2)
	/// The elements have no containers: they lie as plain numbers in a
	/// cell of bytes, or as values in the fields of the storage cell.
	/// Always together with ``guarded``.
	public static let packed = ListFlags(rawValue: 1 << 3)
	/// The object has a fixed shape, in ``ExtendedListLayout/shape``.
	public static let shaped = ListFlags(rawValue: 1 << 4)
	/// The object is no array a program sees but the model of the arrays
	/// of an attribute declared with a shape: an empty array of the
	/// declared kind that keeps, in ``ExtendedListLayout/shape``, the
	/// sizes as they were written. Every object gets an array made from
	/// it, with the shape the sizes give then.
	public static let shapeModel = ListFlags(rawValue: 1 << 5)
}

/// The fields a positional object has behind those of ``ListLayout`` when
/// its header says ``ListFlags/guarded`` or ``ListFlags/shaped``.
public enum ExtendedListLayout {
	/// Number of elements, an `Int`: the one readers outside of the
	/// instruction loop go by.
	@inlinable @inline(__always)
	public static var count: Int { 4 }

	/// The place in the storage cell of the first element, an `Int`:
	/// taking an element off the front moves it instead of the elements.
	@inlinable @inline(__always)
	public static var start: Int { 5 }

	/// The sizes of the dimensions, a `List` of `Int`; absent for an
	/// object without a shape.
	@inlinable @inline(__always)
	public static var shape: Int { 6 }

	/// For an array whose elements have no containers: the container
	/// that stood for an element in the last assignment whose result
	/// nobody read, kept to stand for the element of the next one;
	/// absent until there was such an assignment.
	@inlinable @inline(__always)
	public static var reference: Int { 7 }

	/// Number of fields, those of ``ListLayout`` included.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 8 }
}

/// The extra fields of a `Scalar` that stands for an element of an array or
/// of a hash that does not exist yet.
///
/// Reading `@a[7]` of a shorter array, or `%h<k>` of a hash without that
/// key, does not change the array or the hash; it gives such a container.
/// The first assignment to it makes it the real element: it takes the
/// element descriptor of its owner, is stored into the owner at its index
/// or under its key, and is an ordinary `Scalar` from then on. Whoever kept
/// a reference to it (a binding, an argument) holds the element itself.
///
/// The owner can also be a container whose content is undefined
/// (`my $h; $h<a> = 1`, and every step but the last of `%h<a><b> = 1`). The
/// assignment then first gives that container something to hold the
/// element: an `Array` for an index, a `Hash` for a key.
public enum VivifierLayout {
	/// What the element belongs to: an array, a hash, or a container that
	/// gets one of them when the element is assigned. Absent once the
	/// container is in place.
	@inlinable @inline(__always)
	public static var array: Int { 2 }

	/// The place of the element: an `Int` index, or a `Str` key.
	@inlinable @inline(__always)
	public static var index: Int { 3 }

	/// Number of fields, the two of every `Scalar` included.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 4 }
}

/// Field indices of an exception object.
///
/// Every exception starts with these fields, whatever its class: they are
/// what the machine itself reads and writes. Attributes of a class follow
/// them.
public enum ExceptionLayout {
	/// What the exception carries: the message, a string, for an exception
	/// the runtime makes; any value for `X::AdHoc`.
	@inlinable @inline(__always)
	public static var payload: Int { 0 }

	/// What the frame the exception was thrown in was running: a closure
	/// or a code object, from which the name and the source of the code
	/// are read. Absent until the exception has been thrown and a handler
	/// of the program has seen it. `die` with an exception and `.throw`
	/// clear it, so that it tells of the latest throw; `.rethrow` keeps it.
	@inlinable @inline(__always)
	public static var frame: Int { 1 }

	/// The source line of the throw, an `Int`; absent when unknown.
	@inlinable @inline(__always)
	public static var line: Int { 2 }

	/// Reserved for the backtrace.
	@inlinable @inline(__always)
	public static var backtrace: Int { 3 }

	/// What a control exception carries besides its message: the `Label`
	/// a `next`, `last` or `redo` was written with, absent without one;
	/// for a `return`, a cell of the runtime's own. Absent in every other
	/// exception.
	@inlinable @inline(__always)
	public static var label: Int { 4 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 5 }
}

/// Field indices of the dispatcher of `multi` candidates: an object of type
/// `Sub` with the representation ``PayloadKind/dispatcher``.
public enum DispatcherLayout {
	/// The candidates in declaration order: a list of closures.
	@inlinable @inline(__always)
	public static var candidates: Int { 0 }

	/// The candidates sorted from the narrowest signatures to the widest, in
	/// groups; a storage cell, absent until the first call after a
	/// candidate was added.
	@inlinable @inline(__always)
	public static var order: Int { 1 }

	/// Earlier choices by the types of the arguments; a storage cell,
	/// absent until the first call after a candidate was added.
	@inlinable @inline(__always)
	public static var cache: Int { 2 }

	/// The closure of an explicit `proto`; absent when the candidates were
	/// declared without one.
	@inlinable @inline(__always)
	public static var proto: Int { 3 }

	/// The name the candidates were declared under, a string.
	@inlinable @inline(__always)
	public static var name: Int { 4 }

	/// How many of the first candidates were taken over from the
	/// dispatcher of an enclosing scope, an `Int`; absent for none. A
	/// candidate declared with the signature of one of those takes its
	/// place.
	@inlinable @inline(__always)
	public static var inherited: Int { 5 }

	/// The candidate of last resort: one of the candidates, tried behind
	/// every other and left out of their order; absent when there is
	/// none. It is the routine of the library the candidates of a program
	/// were added to.
	@inlinable @inline(__always)
	public static var fallback: Int { 6 }

	/// The dispatcher made of the description of a built-in routine, in
	/// a dispatcher that started from it and in that dispatcher itself: a
	/// tie among its candidates alone is left to the candidate of last
	/// resort. Absent otherwise.
	@inlinable @inline(__always)
	public static var described: Int { 7 }

	/// Number of fields.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 8 }
}

/// References to the objects the runtime needs at hand.
public struct CoreObjects: BitwiseCopyable, Sendable {
	/// `Nil`: the type object of the type `Nil`.
	public var nilObject: ObjRef
	/// The type object `Any`, the default content of an untyped variable.
	public var anyObject: ObjRef
	/// The one instance of `Whatever`: what `*` is as a value.
	public var whateverInstance: ObjRef
	/// The one instance of `HyperWhatever`: what `**` is as a value. Null
	/// until the first one is asked for (``Runtime/hyperWhatever()``).
	public var hyperWhateverInstance: ObjRef
	/// The descriptor of an untyped, unnamed, writable container.
	public var defaultDescriptor: ObjRef
	/// The descriptor of a container that stands for an array element that
	/// does not exist yet.
	public var vivifyDescriptor: ObjRef
	/// The descriptor of a read-only container that keeps a positional
	/// value one item: what a parameter holds when it was passed a list.
	public var itemDescriptor: ObjRef
	/// The descriptor of the read-only container an element of an array
	/// or a hash is when it was bound to a value: assigning to it fails
	/// as an assignment to a value does.
	public var boundValueDescriptor: ObjRef
	/// `Empty`: the `Slip` without elements.
	public var emptySlip: ObjRef
	/// The permanent root that holds the exception on its way to a handler,
	/// once it exists as an object.
	public var pendingException: RootIndex
	/// The permanent root that holds what a control exception on its way
	/// carries: the label of a `next`, `last` or `redo`, the cell of a
	/// `return` a `CONTROL` block gets to see. Absent otherwise.
	public var pendingLabel: RootIndex
	/// The permanent root that holds what the frame was running in which
	/// the failure on its way was thrown.
	public var pendingOrigin: RootIndex

	/// Creates a set of null references; `Runtime.init` fills them in.
	public init() {
		nilObject = .null
		anyObject = .null
		whateverInstance = .null
		hyperWhateverInstance = .null
		defaultDescriptor = .null
		vivifyDescriptor = .null
		itemDescriptor = .null
		boundValueDescriptor = .null
		emptySlip = .null
		pendingException = RootIndex(raw: 0)
		pendingLabel = RootIndex(raw: 0)
		pendingOrigin = RootIndex(raw: 0)
	}
}

/// Native functions compiled code calls for the rare steps that need no
/// instruction of their own. None of them is a routine: no name in a program
/// reaches them.
public struct CoreIntrinsics: BitwiseCopyable, Sendable {
	/// Makes the dispatcher of `multi` candidates. One argument: the name
	/// the candidates are declared under, a string.
	public var newDispatcher: NativeID
	/// Adds a candidate. Two arguments: the dispatcher and a closure.
	/// Returns the dispatcher.
	public var addCandidate: NativeID
	/// Replaces a captured value of a closure, for a closure made before
	/// what it captures: two routines of one scope that call each other,
	/// and a closure the compiler made itself (an `END` block), which gets
	/// the variables of a scope when that scope is entered. Three
	/// arguments: the closure, the capture index, the value. Returns the
	/// closure.
	public var setCapture: NativeID
	/// Makes an `Array` from the value of the expression between square
	/// brackets; without an argument, an empty one.
	public var arrayLiteral: NativeID
	/// Makes the `List` of the variables a declaration of several
	/// variables names: the arguments as they are, containers included,
	/// with no `Slip` taken apart.
	public var variableList: NativeID
	/// `die` written without arguments. One argument: the `$!` of the
	/// routine, whose exception is thrown again; when it holds none, the
	/// exception is `X::AdHoc` with the message `Died`.
	public var dieAgain: NativeID
	/// Chooses the topic of a block. Two arguments: the register of the
	/// block's one parameter, absent when the block was called without an
	/// argument, and the `$_` of the code around the block. Returns the
	/// first unless it is absent, as it is: the block's `$_` is the
	/// argument itself, not a copy.
	public var blockTopic: NativeID
	/// What compiled code calls where a program assigns to a variable that
	/// cannot be assigned to, such as a parameter: it takes no arguments
	/// and always fails, with the error of an assignment to something
	/// read-only.
	public var readonlyAssignment: NativeID
	/// Makes the `Hash` of a variable. Without arguments, or with one: the
	/// descriptor of its value containers.
	public var newHash: NativeID
	/// Makes a `Hash` from the value of the expression between braces;
	/// without an argument, an empty one.
	public var hashLiteral: NativeID
	/// The element under a key. Two arguments: what is indexed, as it is,
	/// and the key. Returns the container of the element, or one that
	/// creates the element when it is assigned to.
	public var atKey: NativeID
	/// Makes a `Pair`. Two arguments: the key and the value. It is the
	/// routine of the operator `=>`.
	public var pair: NativeID
	/// Binds a variable that the program binds somewhere. Two arguments:
	/// the cell of the variable and what the variable stands for from now
	/// on, as it is. Returns the second.
	public var bindVariable: NativeID
	/// Makes what a `for` loop walks out of the value after `for`, given as
	/// it is: a positional object whose slots are the values of the turns.
	public var forSource: NativeID
	/// Number of turns of a `for` loop. One argument: what ``forSource``
	/// returned.
	public var forCount: NativeID
	/// The operator `=:=` written between two operands, which are passed
	/// as they are. Unlike the routine `infix:<=:=>`, which only compares,
	/// it answers with a `Failure` when neither operand is a container and
	/// one of them is a value without an identity of its own.
	public var sameContainer: NativeID
	/// What an assignment operator (`+=`) calls with the content of its
	/// target when that is undefined, before it starts from the operator's
	/// neutral element. One argument. A `Failure` nobody has handled is
	/// thrown; anything else is returned.
	public var undefinedOperand: NativeID
	/// Adds a routine to what a module exports; the unit of a module calls
	/// it at its entry. Three arguments: the name of the module, the name
	/// of the routine, the routine.
	public var exportRoutine: NativeID
	/// Assigns to a variable that may stand for a value instead of a
	/// container (a variable bound with `:=`, the topic of a loop). Two
	/// arguments: what the variable stands for, and the value. Assigning
	/// to a value fails as an assignment to a name does. Returns the first.
	public var assignVariable: NativeID
	/// Gives a dispatcher its `proto`. Two arguments: the dispatcher and
	/// the closure of the `proto`. Returns the dispatcher.
	public var setProto: NativeID
	/// What compiled code calls for a `{*}` that stands where no `proto`
	/// is being dispatched. One argument: the name the failure mentions, a
	/// string. Always fails.
	public var noDispatcher: NativeID
	/// What compiled code calls for a `return` that has no routine around
	/// it. No arguments. Always fails.
	public var returnOutside: NativeID
	/// The failure of a loop that cannot give its block as many elements
	/// as the block takes. Three arguments: the fewest and the most the
	/// block takes, and the number there is. Always fails.
	public var wrongElementCount: NativeID
	/// Makes the array a parameter of a loop's block that collects
	/// arguments holds in one turn. One or two arguments: the raw value
	/// of ``ParameterInfo/Slurp``, and the element of the turn when the
	/// parameter takes it. Returns the array.
	public var loopSlurpy: NativeID
	/// Checks the type of a parameter that compiled code binds itself.
	/// Three arguments: the value, the type object of the parameter's
	/// type, the name of the parameter. Returns the value.
	public var checkParameterType: NativeID
	/// Finds a dynamic variable the running code does not declare itself,
	/// among the frames of its callers and then in the package `GLOBAL`.
	/// One argument: the symbol of the name with sigil and twigil, as an
	/// `Int`. Fails when there is no such variable.
	public var dynamicVariable: NativeID
	/// `target[index] := value`. Three arguments, as they are. Returns the
	/// value.
	public var bindPosition: NativeID
	/// `target{key} := value`. Three arguments, as they are. Returns the
	/// value.
	public var bindKey: NativeID
	/// `target[index]:exists`. Two arguments. Returns a `Bool`.
	public var existsPosition: NativeID
	/// `target{key}:exists`. Two arguments. Returns a `Bool`.
	public var existsKey: NativeID
	/// Calls a method by a name computed at run time. The arguments: the
	/// name, the invocant, then the arguments of the method.
	public var callMethodNamed: NativeID
	/// Gives a variable that holds nothing yet an array, before a method
	/// that adds elements is called on it. One argument: the invocant as
	/// it is. Returns it.
	public var vivifyArray: NativeID
	/// Brings the result of arithmetic on native integers back into 64
	/// bits. One argument: the exact result. Returns it cut off above bit
	/// 63; a value that is not a long `Int` comes back as it is.
	public var wrapInt: NativeID
	/// Gives the list a scope keeps of what it has localized. One
	/// argument: the register of the list as the scope holds it. Returns
	/// the list that is there, or a new, empty one when the register holds
	/// anything else; the code stores the result back.
	public var restoreList: NativeID
	/// Notes what a variable holds, to be put back when its scope is left
	/// (`temp`, `let`). Three arguments: the list of the scope
	/// (``restoreList``), the target as it is, and `True` for a target
	/// that is put back only when the scope fails. The target is a
	/// container, an array or a hash; an array or a hash goes on with a
	/// copy of its elements and gets the elements it had back. Returns the
	/// target.
	public var localize: NativeID
	/// ``localize`` for an element named by one index. Four arguments: the
	/// list of the scope, what is indexed, as it is, the index, and the
	/// word of ``localize``. An element that does not exist is gone again
	/// once the scope is left. Returns the container of the element.
	public var localizeAtPosition: NativeID
	/// ``localizeAtPosition`` for an element named by one key.
	public var localizeAtKey: NativeID
	/// What the code of a unit calls before the first of its `INIT`
	/// blocks. No arguments. While the blocks run, the end of the program
	/// runs no `END` block; see ``Runtime/runEndPhasers()``.
	public var beginInitPhasers: NativeID
	/// What the code of a unit calls after the last of its `INIT` blocks.
	/// No arguments.
	public var endInitPhasers: NativeID

	/// Creates a set of zero identifiers; `Runtime.init` fills them in.
	public init() {
		beginInitPhasers = NativeID(raw: 0)
		endInitPhasers = NativeID(raw: 0)
		wrapInt = NativeID(raw: 0)
		restoreList = NativeID(raw: 0)
		localize = NativeID(raw: 0)
		localizeAtPosition = NativeID(raw: 0)
		localizeAtKey = NativeID(raw: 0)
		vivifyArray = NativeID(raw: 0)
		dynamicVariable = NativeID(raw: 0)
		bindPosition = NativeID(raw: 0)
		bindKey = NativeID(raw: 0)
		existsPosition = NativeID(raw: 0)
		existsKey = NativeID(raw: 0)
		callMethodNamed = NativeID(raw: 0)
		setProto = NativeID(raw: 0)
		noDispatcher = NativeID(raw: 0)
		returnOutside = NativeID(raw: 0)
		wrongElementCount = NativeID(raw: 0)
		loopSlurpy = NativeID(raw: 0)
		checkParameterType = NativeID(raw: 0)
		assignVariable = NativeID(raw: 0)
		exportRoutine = NativeID(raw: 0)
		newHash = NativeID(raw: 0)
		hashLiteral = NativeID(raw: 0)
		atKey = NativeID(raw: 0)
		pair = NativeID(raw: 0)
		bindVariable = NativeID(raw: 0)
		forSource = NativeID(raw: 0)
		forCount = NativeID(raw: 0)
		sameContainer = NativeID(raw: 0)
		undefinedOperand = NativeID(raw: 0)
		readonlyAssignment = NativeID(raw: 0)
		newDispatcher = NativeID(raw: 0)
		addCandidate = NativeID(raw: 0)
		setCapture = NativeID(raw: 0)
		arrayLiteral = NativeID(raw: 0)
		variableList = NativeID(raw: 0)
		dieAgain = NativeID(raw: 0)
		blockTopic = NativeID(raw: 0)
	}
}
