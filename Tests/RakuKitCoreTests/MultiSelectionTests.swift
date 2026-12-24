// Tests of the plan of a `multi` call: which candidates a call tries and in
// what order, when it ends in an ambiguity, and what the dispatcher may
// remember. Candidates are built from descriptions of their signatures:
// types, definiteness, conditions beyond the type (`where`, a literal, a
// subset), native and `is rw` parameters, named, slurpy and optional
// parameters, and `is default`.
//
// The expectations are the rules of the language written out by hand
// (a candidate with a condition is narrower than the same type without one;
// definiteness plays no part in the order; a named parameter filters and
// does not sort), not computed by the code under test. A candidate is
// named by its index in the order of declaration.

import RakuKitCore
import Testing

// MARK: Descriptions

/// One parameter of a candidate.
struct ParamSpec: Sendable {
	var type: TypeID = .any
	var kind: ParameterInfo.Kind = .positional
	var sigil: ParameterInfo.Sigil = .scalar
	var definedness: ParameterInfo.Definedness = .any
	var isOptional = false
	var isConstrained = false
	var isRW = false
	var native: ParameterInfo.Native = .none
	/// The name a named parameter is passed under.
	var name = ""

	/// A plain positional parameter.
	static func p(_ type: TypeID = .any) -> ParamSpec {
		ParamSpec(type: type)
	}

	/// `Type:D`.
	static func d(_ type: TypeID) -> ParamSpec {
		ParamSpec(type: type, definedness: .defined)
	}

	/// `Type:U`.
	static func u(_ type: TypeID) -> ParamSpec {
		ParamSpec(type: type, definedness: .undefined)
	}

	/// A parameter with a condition beyond its type.
	static func c(_ type: TypeID = .any) -> ParamSpec {
		ParamSpec(type: type, isConstrained: true)
	}

	/// An optional positional parameter.
	static func opt(_ type: TypeID = .any) -> ParamSpec {
		ParamSpec(type: type, isOptional: true)
	}

	/// A native parameter.
	static func native(_ native: ParameterInfo.Native, _ type: TypeID) -> ParamSpec {
		ParamSpec(type: type, native: native)
	}

	/// A parameter declared `is rw`.
	static func rw(_ type: TypeID = .any) -> ParamSpec {
		ParamSpec(type: type, isRW: true)
	}

	/// An `@` parameter.
	static func array() -> ParamSpec {
		ParamSpec(sigil: .array)
	}

	/// A `%` parameter.
	static func hash() -> ParamSpec {
		ParamSpec(sigil: .hash)
	}

	/// A `&` parameter.
	static func code() -> ParamSpec {
		ParamSpec(sigil: .code)
	}

	/// A named parameter, required or optional.
	static func named(_ name: String, required: Bool = false, _ type: TypeID = .any) -> ParamSpec {
		ParamSpec(type: type, kind: .named, isOptional: !required, name: name)
	}

	/// `*@a`.
	static func slurpy() -> ParamSpec {
		ParamSpec(kind: .slurpyPositional, sigil: .array)
	}

	/// `*%h`.
	static func slurpyHash() -> ParamSpec {
		ParamSpec(kind: .slurpyNamed, sigil: .hash)
	}
}

/// A candidate: its parameters and whether it is declared `is default`.
struct CandidateDefinition: Sendable {
	let parameters: [ParamSpec]
	let isDefault: Bool

	init(_ parameters: [ParamSpec], isDefault: Bool = false) {
		self.parameters = parameters
		self.isDefault = isDefault
	}
}

/// What an argument of a call is.
enum PlanArgument: Sendable, CustomTestStringConvertible {
	case int
	case num
	case string
	case typeObject(TypeID)
	/// A variable of the native type `int`.
	case nativeInt
	/// A variable that holds an `Int`.
	case variable
	/// An empty list.
	case list
	/// `True`.
	case bool
	/// An empty hash.
	case hash
	/// A piece of code.
	case code

	var testDescription: String {
		switch self {
		case .int: return "Int"
		case .num: return "Num"
		case .string: return "Str"
		case .typeObject(let type): return "type object \(type.raw)"
		case .nativeInt: return "int variable"
		case .variable: return "variable"
		case .list: return "List"
		case .bool: return "Bool"
		case .hash: return "Hash"
		case .code: return "Code"
		}
	}
}

struct NamedPlanArgument: Sendable {
	let name: String
	let value: PlanArgument

	init(_ name: String, _ value: PlanArgument) {
		self.name = name
		self.value = value
	}
}

struct PlanCase: Sendable, CustomTestStringConvertible {
	let name: String
	let candidates: [CandidateDefinition]
	let arguments: [PlanArgument]
	let named: [NamedPlanArgument]
	let expectedCandidates: [Int]
	let expectedAmbiguous: [Int]
	let expectedCacheable: Bool

	init(
		_ name: String,
		_ candidates: [CandidateDefinition],
		_ arguments: [PlanArgument],
		named: [NamedPlanArgument] = [],
		candidates expectedCandidates: [Int],
		ambiguous expectedAmbiguous: [Int] = [],
		cacheable expectedCacheable: Bool = false
	) {
		self.name = name
		self.candidates = candidates
		self.arguments = arguments
		self.named = named
		self.expectedCandidates = expectedCandidates
		self.expectedAmbiguous = expectedAmbiguous
		self.expectedCacheable = expectedCacheable
	}

	var testDescription: String { name }
}

// MARK: Building

// The description of a parameter as the code object keeps it.
private func makeParameterInfo(_ runtime: inout Runtime, _ spec: ParamSpec, _ index: Int) -> ParameterInfo {
	var info = ParameterInfo(name: spec.kind == .named ? "$" + spec.name : "$p\(index)", type: spec.type)
	info.kind = spec.kind
	info.sigil = spec.sigil
	info.definedness = spec.definedness
	info.isOptional = spec.isOptional
	info.absentType = spec.type
	info.isConstrained = spec.isConstrained
	info.isRW = spec.isRW
	info.native = spec.native
	if spec.kind == .named {
		info.names = [runtime.symbols.intern(spec.name)]
		info.shown = spec.isOptional ? ":$\(spec.name)" : ":$\(spec.name)!"
	}
	return info
}

// A candidate that returns its tag. One with a condition has the hidden
// parameter a constrained candidate asks the record of its call in; it
// is the last parameter.
private func makeSpecCandidate(
	_ runtime: inout Runtime,
	_ definition: CandidateDefinition,
	tag: Int64,
	returningRecord: Bool = false
) throws -> Value {
	var parameters = definition.parameters.enumerated().map { makeParameterInfo(&runtime, $1, $0) }
	let constrained = parameters.contains { $0.isConstrained }
	if constrained {
		var record = ParameterInfo(name: "", type: .any)
		record.kind = .arguments
		record.isOptional = true
		parameters.append(record)
	}
	var builder = CodeBuilder(name: "candidate \(tag)", parameterCount: parameters.count)
	builder.bindsSignature = true
	builder.isDefaultCandidate = definition.isDefault
	for (index, info) in parameters.enumerated() {
		builder.declareParameter(index, info)
	}
	if returningRecord && constrained {
		builder.emit(.ret, builder.parameter(parameters.count - 1))
	} else {
		let result = builder.newRegister()
		builder.emitLoadInt(result, tag)
		builder.emit(.ret, result)
	}
	return try assembleCode(&runtime, builder)
}

// A dispatcher with the candidates in the order given, rooted. The tag of
// a candidate is its index.
private func makeSpecDispatcher(
	_ runtime: inout Runtime,
	_ definitions: [CandidateDefinition],
	recordingFrom recording: Set<Int> = []
) throws -> Value {
	let dispatcher = runtime.makeDispatcher(name: "foo")
	keepAlive(&runtime.heap, dispatcher.ref)
	for (index, definition) in definitions.enumerated() {
		let candidate = try makeSpecCandidate(&runtime, definition, tag: Int64(index), returningRecord: recording.contains(index))
		try runtime.addCandidate(candidate, to: dispatcher)
	}
	return dispatcher
}

private func makeArgument(_ runtime: inout Runtime, _ argument: PlanArgument) throws -> Value {
	switch argument {
	case .int: return .int(1)
	case .num: return .num(1.5)
	case .string: return rootedString(&runtime, "text")
	case .typeObject(let type): return .object(runtime.types.typeObject(of: type))
	case .nativeInt:
		let descriptor = runtime.makeNativeDescriptor(.int, name: "$n")
		keepAlive(&runtime.heap, descriptor)
		let scalar = runtime.makeScalar(descriptor: descriptor)
		_ = runtime.heap.addPermanentRoot(scalar)
		return scalar
	case .variable:
		return try makeContainer(&runtime, holding: .int(5))
	case .list:
		let list = runtime.makeEmptyList(type: .list)
		_ = runtime.heap.addPermanentRoot(list)
		return list
	case .bool:
		return .bool(true)
	case .hash:
		let hash = runtime.makeHash()
		_ = runtime.heap.addPermanentRoot(hash)
		return hash
	case .code:
		return try makeSpecCandidate(&runtime, CandidateDefinition([.p()]), tag: 0)
	}
}

// What a step that may fail ends in: the value, or the failure.
private func attempt<T>(_ runtime: inout Runtime, _ body: (inout Runtime) throws(Raise) -> T) -> (value: T?, fault: InternalFault?) {
	do throws(Raise) {
		let value = try body(&runtime)
		return (value, nil)
	} catch {
		return (nil, runtime.takeFault() ?? InternalFault(code: .unsupported, message: "no failure was recorded"))
	}
}

// MARK: The table

private let wide = TypeID.any
private let int = TypeID.int
private let str = TypeID.str

private let planCases: [PlanCase] = [
	// A condition beyond the type makes a candidate narrower than the same type without one,
	// whatever the order of declaration; it may decline, so the plan goes on.
	PlanCase("Int, then Int with a condition", [.init([.p(int)]), .init([.c(int)])], [.int], candidates: [1, 0]),
	PlanCase("Int with a condition, then Int", [.init([.c(int)]), .init([.p(int)])], [.int], candidates: [0, 1]),
	PlanCase("a condition on a wider type loses to the narrower type", [.init([.c(wide)]), .init([.p(int)])], [.int], candidates: [1], cacheable: true),
	PlanCase("the narrower type does not take the argument, so the condition does", [.init([.c(wide)]), .init([.p(int)])], [.num], candidates: [0]),
	PlanCase("two conditions on one type are tried in the order of declaration", [.init([.c(int)]), .init([.c(int)])], [.int], candidates: [0, 1]),
	PlanCase("a condition alone", [.init([.c(int)])], [.int], candidates: [0]),
	PlanCase("a condition alone, the type does not fit", [.init([.c(int)])], [.string], candidates: []),
	PlanCase("a literal narrows like a condition", [.init([.p(int)]), .init([.c(int)]), .init([.p(wide)])], [.int], candidates: [1, 0]),

	// In a group of equals a candidate with a condition switches the ambiguity off: the
	// first that takes the call wins.
	PlanCase("a condition in a tied group, the condition first", [.init([.p(int), .c(wide)]), .init([.p(wide), .p(int)])], [.int, .int], candidates: [0, 1]),
	PlanCase("a condition in a tied group, the condition last", [.init([.p(wide), .p(int)]), .init([.p(int), .c(wide)])], [.int, .int], candidates: [0], cacheable: true),
	PlanCase("the same tie without a condition is an ambiguity", [.init([.p(int), .p(wide)]), .init([.p(wide), .p(int)])], [.int, .int], candidates: [], ambiguous: [0, 1]),
	PlanCase("an ambiguity lists the candidates of later groups too", [.init([.p(int), .p(wide)]), .init([.p(wide), .p(int)]), .init([.p(wide), .p(wide)])], [.int, .int], candidates: [], ambiguous: [0, 1, 2]),

	// Definiteness plays no part in the order.
	PlanCase("Int and Int:D are tied and the instance fits both", [.init([.p(int)]), .init([.d(int)])], [.int], candidates: [], ambiguous: [0, 1]),
	PlanCase("Int and Int:D, the type object fits only the first", [.init([.p(int)]), .init([.d(int)])], [.typeObject(int)], candidates: [0], cacheable: true),
	PlanCase("Int:D and Int:U take an instance by the first", [.init([.d(int)]), .init([.u(int)])], [.int], candidates: [0], cacheable: true),
	PlanCase("Int:D and Int:U take a type object by the second", [.init([.d(int)]), .init([.u(int)])], [.typeObject(int)], candidates: [1], cacheable: true),
	PlanCase("Int:D is narrower than Any for an instance", [.init([.p(wide)]), .init([.d(int)])], [.int], candidates: [1], cacheable: true),
	PlanCase("Int:D leaves the type object to Any", [.init([.p(wide)]), .init([.d(int)])], [.typeObject(int)], candidates: [0], cacheable: true),
	PlanCase("Any:D loses to the narrower Int", [.init([.d(wide)]), .init([.p(int)])], [.int], candidates: [1], cacheable: true),
	PlanCase("Any:D takes what Int does not", [.init([.d(wide)]), .init([.p(int)])], [.string], candidates: [0], cacheable: true),
	PlanCase("Any:D does not take a type object, Int does", [.init([.d(wide)]), .init([.p(int)])], [.typeObject(int)], candidates: [1], cacheable: true),
	PlanCase("three of Int: the instance fits two", [.init([.d(int)]), .init([.u(int)]), .init([.p(int)])], [.int], candidates: [], ambiguous: [0, 2]),

	// A native parameter is narrower than the type its values have, and takes a native variable only.
	PlanCase("int variable: the native candidate", [.init([.native(.int, int)]), .init([.p(int)])], [.nativeInt], candidates: [0], cacheable: true),
	PlanCase("Int value: not the native candidate", [.init([.native(.int, int)]), .init([.p(int)])], [.int], candidates: [1], cacheable: true),
	PlanCase("an ordinary variable: not the native candidate", [.init([.native(.int, int)]), .init([.p(int)])], [.variable], candidates: [1], cacheable: true),
	PlanCase("only a native candidate, an Int value", [.init([.native(.int, int)])], [.int], candidates: []),
	PlanCase("only a native candidate, an ordinary variable", [.init([.native(.int, int)])], [.variable], candidates: []),
	PlanCase("only a native candidate, an int variable", [.init([.native(.int, int)])], [.nativeInt], candidates: [0], cacheable: true),

	// `is rw` takes a container only and is narrower than the same without.
	PlanCase("is rw takes a variable", [.init([.rw()]), .init([.p()])], [.variable], candidates: [0], cacheable: true),
	PlanCase("is rw does not take a value", [.init([.rw()]), .init([.p()])], [.int], candidates: [1], cacheable: true),
	PlanCase("only is rw, a value", [.init([.rw()])], [.int], candidates: []),

	// `is default` settles a tie and nothing else.
	PlanCase("is default settles a tie", [.init([.p(int)]), .init([.p(int)], isDefault: true)], [.int], candidates: [1], cacheable: true),
	PlanCase("two defaults are an ambiguity", [.init([.p(int)], isDefault: true), .init([.p(int)], isDefault: true)], [.int], candidates: [], ambiguous: [0, 1]),
	PlanCase("is default does not beat a narrower candidate", [.init([.p(int)]), .init([.p(wide)], isDefault: true)], [.int], candidates: [0], cacheable: true),
	PlanCase("is default is used when the narrower candidate does not take the call", [.init([.p(int)]), .init([.p(wide)], isDefault: true)], [.string], candidates: [1], cacheable: true),
	PlanCase("is default comes before the exact arity", [.init([.p(), .opt()], isDefault: true), .init([.p()])], [.int], candidates: [0], cacheable: true),
	PlanCase("is default, the other candidate does not take the call", [.init([.p(int)], isDefault: true), .init([.p(str)])], [.string], candidates: [1], cacheable: true),
	PlanCase("two defaults, the exact arity decides", [.init([.p()], isDefault: true), .init([.p(), .opt()], isDefault: true)], [.int], candidates: [0], cacheable: true),
	PlanCase("a default that a required named parameter turns down does not count", [.init([.p(), .named("n", required: true)], isDefault: true), .init([.p()])], [.int], candidates: [1], cacheable: true),

	// The number of arguments: slurpy, optional, exact arity.
	PlanCase("no arguments", [.init([]), .init([.p()]), .init([.p(), .p()])], [], candidates: [0], cacheable: true),
	PlanCase("one argument", [.init([]), .init([.p()]), .init([.p(), .p()])], [.int], candidates: [1], cacheable: true),
	PlanCase("two arguments", [.init([]), .init([.p()]), .init([.p(), .p()])], [.int, .int], candidates: [2], cacheable: true),
	PlanCase("three arguments fit none", [.init([]), .init([.p()]), .init([.p(), .p()])], [.int, .int, .int], candidates: []),
	PlanCase("one parameter is narrower than a slurpy one: one argument", [.init([.slurpy()]), .init([.p()])], [.int], candidates: [1], cacheable: true),
	PlanCase("one parameter is narrower than a slurpy one: two arguments", [.init([.slurpy()]), .init([.p()])], [.int, .int], candidates: [0], cacheable: true),
	PlanCase("one parameter is narrower than a slurpy one: no argument", [.init([.slurpy()]), .init([.p()])], [], candidates: [0], cacheable: true),
	PlanCase("the same required parameters, the one without the rest wins", [.init([.p(), .slurpy()]), .init([.p()])], [.int], candidates: [1], cacheable: true),
	PlanCase("a typed first parameter wins over the slurpy rest", [.init([.p(int), .slurpy()]), .init([.p(wide)])], [.int], candidates: [0], cacheable: true),
	PlanCase("the exact arity wins over an optional parameter", [.init([.p(), .opt()]), .init([.p()])], [.int], candidates: [1], cacheable: true),
	PlanCase("the optional parameter takes two arguments", [.init([.p(), .opt()]), .init([.p()])], [.int, .int], candidates: [0], cacheable: true),
	PlanCase("two optional candidates are an ambiguity", [.init([.p(), .opt()]), .init([.p(), .opt()])], [.int], candidates: [], ambiguous: [0, 1]),
	PlanCase("two optional candidates are an ambiguity for two arguments as well", [.init([.p(), .opt()]), .init([.p(), .opt()])], [.int, .int], candidates: [], ambiguous: [0, 1]),
	PlanCase("two slurpy candidates are an ambiguity", [.init([.slurpy()]), .init([.slurpy()])], [.int], candidates: [], ambiguous: [0, 1]),
	PlanCase("a slurpy array and a slurpy hash: no arguments go to the hash", [.init([.slurpy()]), .init([.slurpyHash()])], [], candidates: [1], cacheable: true),
	PlanCase("a slurpy array and a slurpy hash: an argument goes to the array", [.init([.slurpy()]), .init([.slurpyHash()])], [.int], candidates: [0], cacheable: true),

	// Named parameters filter; they do not sort.
	PlanCase("required names: the first", [.init([.named("n", required: true)]), .init([.named("m", required: true)])], [], named: [.init("n", .int)], candidates: [0]),
	PlanCase("required names: the second", [.init([.named("n", required: true)]), .init([.named("m", required: true)])], [], named: [.init("m", .int)], candidates: [1]),
	PlanCase("required names: both passed, neither takes the call", [.init([.named("n", required: true)]), .init([.named("m", required: true)])], [], named: [.init("n", .int), .init("m", .int)], candidates: []),
	PlanCase("a required name is missing", [.init([.p(), .named("n", required: true)])], [.int], candidates: []),
	PlanCase("a positional alone and one with a required name", [.init([.p()]), .init([.p(), .named("n", required: true)])], [.int], candidates: [0], cacheable: true),
	PlanCase("a positional with a required name when it is passed", [.init([.p()]), .init([.p(), .named("n", required: true)])], [.int], named: [.init("n", .int)], candidates: [1]),
	PlanCase("an optional name makes the candidate narrower, passed or not", [.init([.p()]), .init([.p(), .named("n")])], [.int], candidates: [1], cacheable: true),
	PlanCase("an optional name that is passed", [.init([.p()]), .init([.p(), .named("n")])], [.int], named: [.init("n", .int)], candidates: [1]),
	PlanCase("a name nobody has", [.init([.p()])], [.int], named: [.init("z", .int)], candidates: []),
	PlanCase("a required name does not make a candidate narrower than a typed positional", [.init([.p(int)]), .init([.p(), .named("n", required: true)])], [.int], named: [.init("n", .int)], candidates: [1]),
	PlanCase("the typed positional takes the call without the name", [.init([.p(int)]), .init([.p(), .named("n", required: true)])], [.int], candidates: [0], cacheable: true),
	PlanCase("a typed positional decides before the names", [.init([.p(int), .named("n", required: true)]), .init([.p(), .named("n", required: true)])], [.int], named: [.init("n", .int)], candidates: [0]),
	PlanCase("a typed positional decides before the names, other type", [.init([.p(int), .named("n", required: true)]), .init([.p(), .named("n", required: true)])], [.string], named: [.init("n", .int)], candidates: [1]),
	PlanCase("a required name against a slurpy hash: the name", [.init([.named("a", required: true)]), .init([.slurpyHash()])], [], named: [.init("a", .int)], candidates: [0]),
	PlanCase("a required name against a slurpy hash: another name", [.init([.named("a", required: true)]), .init([.slurpyHash()])], [], named: [.init("b", .int)], candidates: [1]),
	PlanCase("a required name against a slurpy hash: both names", [.init([.named("a", required: true)]), .init([.slurpyHash()])], [], named: [.init("a", .int), .init("b", .int)], candidates: [1]),
	PlanCase("a required name against a slurpy hash: no name", [.init([.named("a", required: true)]), .init([.slurpyHash()])], [], candidates: [1], cacheable: true),
	PlanCase("typed names tell candidates apart by the value: Int", [.init([.named("n", required: true, int)]), .init([.named("n", required: true, str)])], [], named: [.init("n", .int)], candidates: [0]),
	PlanCase("typed names tell candidates apart by the value: Str", [.init([.named("n", required: true, int)]), .init([.named("n", required: true, str)])], [], named: [.init("n", .string)], candidates: [1]),
	PlanCase("typed names tell candidates apart by the value: neither", [.init([.named("n", required: true, int)]), .init([.named("n", required: true, str)])], [], named: [.init("n", .num)], candidates: []),
	PlanCase("two optional names that are not passed: the first declared", [.init([.p(), .named("n")]), .init([.p(), .named("m")])], [.int], candidates: [0], cacheable: true),
	PlanCase("two optional names, the second is passed", [.init([.p(), .named("n")]), .init([.p(), .named("m")])], [.int], named: [.init("m", .int)], candidates: [1]),

	// Sigils.
	PlanCase("@ takes a list, narrower than a scalar parameter", [.init([.p()]), .init([.array()])], [.list], candidates: [1], cacheable: true),
	PlanCase("@ does not take an Int", [.init([.p()]), .init([.array()])], [.int], candidates: [0], cacheable: true),
	PlanCase("only @, an Int", [.init([.array()])], [.int], candidates: []),
	PlanCase("% takes a hash, narrower than a scalar parameter", [.init([.p()]), .init([.hash()])], [.hash], candidates: [1], cacheable: true),
	PlanCase("% does not take an Int", [.init([.p()]), .init([.hash()])], [.int], candidates: [0], cacheable: true),
	PlanCase("% does not take a list", [.init([.p()]), .init([.hash()])], [.list], candidates: [0], cacheable: true),
	PlanCase("only %, an Int", [.init([.hash()])], [.int], candidates: []),
	PlanCase("& takes code, narrower than a scalar parameter", [.init([.p()]), .init([.code()])], [.code], candidates: [1], cacheable: true),
	PlanCase("& does not take an Int", [.init([.p()]), .init([.code()])], [.int], candidates: [0], cacheable: true),
	PlanCase("only &, an Int", [.init([.code()])], [.int], candidates: []),
	PlanCase("@, % and & and a scalar: each argument its own", [.init([.p()]), .init([.array()]), .init([.hash()]), .init([.code()])], [.hash], candidates: [2], cacheable: true),
	PlanCase("@ and % tell a list from a hash: the list", [.init([.array()]), .init([.hash()])], [.list], candidates: [0], cacheable: true),
	PlanCase("@ and % tell a list from a hash: the hash", [.init([.array()]), .init([.hash()])], [.hash], candidates: [1], cacheable: true),

	// Bool is an Int; Mu is above Any.
	PlanCase("Bool is narrower than Int: a Bool", [.init([.p(int)]), .init([.p(.bool)])], [.bool], candidates: [1], cacheable: true),
	PlanCase("Bool is narrower than Int: an Int", [.init([.p(int)]), .init([.p(.bool)])], [.int], candidates: [0], cacheable: true),
	PlanCase("Bool is narrower than Int, whatever the order", [.init([.p(.bool)]), .init([.p(int)])], [.bool], candidates: [0], cacheable: true),
	PlanCase("only Int takes a Bool", [.init([.p(int)])], [.bool], candidates: [0], cacheable: true),
	PlanCase("only Bool does not take an Int", [.init([.p(.bool)])], [.int], candidates: []),
	PlanCase("Bool beats Int and Cool", [.init([.p(.cool)]), .init([.p(int)]), .init([.p(.bool)])], [.bool], candidates: [2], cacheable: true),
	PlanCase("the type object Bool takes the Bool candidate", [.init([.p(int)]), .init([.p(.bool)])], [.typeObject(.bool)], candidates: [1], cacheable: true),
	PlanCase("Any is narrower than Mu for an instance", [.init([.p(.mu)]), .init([.p(wide)])], [.int], candidates: [1], cacheable: true),
	PlanCase("Any is narrower than Mu, whatever the order", [.init([.p(wide)]), .init([.p(.mu)])], [.int], candidates: [0], cacheable: true),
	PlanCase("Mu alone takes an instance", [.init([.p(.mu)])], [.int], candidates: [0], cacheable: true),
	PlanCase("Mu alone takes the type object Mu", [.init([.p(.mu)])], [.typeObject(.mu)], candidates: [0], cacheable: true),
	PlanCase("Mu leaves the type object Mu to Mu when Any is there", [.init([.p(.mu)]), .init([.p(wide)])], [.typeObject(.mu)], candidates: [0], cacheable: true),
	PlanCase("Any alone does not take the type object Mu", [.init([.p(wide)])], [.typeObject(.mu)], candidates: []),

	// Types.
	PlanCase("the narrowest type first", [.init([.p(wide)]), .init([.p(int)])], [.int], candidates: [1], cacheable: true),
	PlanCase("a type object passes as its type", [.init([.p(int)]), .init([.p(str)])], [.typeObject(str)], candidates: [1], cacheable: true),
	PlanCase("unrelated types are tied, one fits", [.init([.p(int)]), .init([.p(str)])], [.string], candidates: [1], cacheable: true),
	PlanCase("no candidate fits", [.init([.p(int)]), .init([.p(str)])], [.num], candidates: []),
]

// MARK: The tests

@Suite("Multi dispatch plans")
struct MultiSelectionTests {
	@Test(arguments: HeapMode.allCases, planCases)
	func aCallFollowsTheRulesOfThePlan(mode: HeapMode, testCase: PlanCase) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, testCase.candidates)
		var arguments: [Value] = []
		for argument in testCase.arguments {
			arguments.append(try makeArgument(&runtime, argument))
		}
		var named: [(name: String, value: Value)] = []
		for argument in testCase.named {
			named.append((name: argument.name, value: try makeArgument(&runtime, argument.value)))
		}
		let plan = try runtime.dispatchPlan(dispatcher, arguments, named: named)
		#expect(plan.candidates == testCase.expectedCandidates)
		#expect(plan.ambiguous == testCase.expectedAmbiguous)
		#expect(plan.isCacheable == testCase.expectedCacheable)
	}

	@Test func anAmbiguousPlanHasNoCandidatesToTry() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int), .p()]), .init([.p(), .p(int)])])
		let plan = try runtime.dispatchPlan(dispatcher, [.int(1), .int(2)])
		#expect(plan.candidates.isEmpty)
		#expect(plan.ambiguous == [0, 1])
	}

	@Test func aValueThatIsNoDispatcherHasNoPlan() throws {
		var runtime = try makeVMRuntime(.plain)
		let result = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> MultiPlan in
			try runtime.dispatchPlan(.int(1), [])
		}
		#expect(result.value == nil)
		#expect(result.fault != nil)
	}

	// MARK: Choosing and running

	@Test(arguments: HeapMode.allCases)
	func resolveMultiNamesTheFirstCandidateOfThePlan(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.c(int)]), .init([.p(wide)])])
		let candidates = runtime.candidates(of: dispatcher)
		let ofInt = try runtime.resolveMulti(dispatcher, [.int(1)])
		let ofText = try runtime.resolveMulti(dispatcher, [rootedString(&runtime, "text")])
		#expect(ofInt == candidates[1])
		#expect(ofText == candidates[2])
	}

	@Test(arguments: HeapMode.allCases)
	func resolveMultiFailsAsThePlanEnds(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let tied = try makeSpecDispatcher(&runtime, [.init([.p(int), .p()]), .init([.p(), .p(int)])])
		let narrow = try makeSpecDispatcher(&runtime, [.init([.p(int)])])
		let ambiguous = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.resolveMulti(tied, [.int(1), .int(2)])
		}
		let missing = attempt(&runtime) { (runtime: inout Runtime) throws(Raise) -> Value in
			try runtime.resolveMulti(narrow, [.num(1.5)])
		}
		#expect(ambiguous.fault?.typeName == "X::Multi::Ambiguous")
		#expect(missing.fault?.typeName == "X::Multi::NoMatch")
	}

	@Test(arguments: HeapMode.allCases)
	func aCallRunsTheFirstCandidateOfThePlan(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.c(int)]), .init([.p(wide)])])
		let text = rootedString(&runtime, "text")
		let ofInt = runCode(&runtime, dispatcher, [.int(1)])
		let ofText = runCode(&runtime, dispatcher, [text])
		#expect(ofInt == .value(.int(1)))
		#expect(ofText == .value(.int(2)))
	}

	@Test(arguments: HeapMode.allCases)
	func theCandidateOfAnIsDefaultTieIsRun(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.p(int)], isDefault: true)])
		let outcome = runCode(&runtime, dispatcher, [.int(1)])
		#expect(outcome == .value(.int(1)))
	}

	@Test(arguments: HeapMode.allCases)
	func anAmbiguityOfDefinitenessIsReportedWhenCalled(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.d(int)])])
		let intObject = Value.object(runtime.types.typeObject(of: int))
		let ofInstance = runCode(&runtime, dispatcher, [.int(1)])
		let ofTypeObject = runCode(&runtime, dispatcher, [intObject])
		#expect(ofInstance.failure?.typeName == "X::Multi::Ambiguous")
		#expect(ofTypeObject == .value(.int(0)))
	}

	// MARK: Order

	@Test func conditionsDecideTheGroupsNotTheOrderOfDeclaration() throws {
		var runtime = try makeVMRuntime(.plain)
		let plain = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.c(int)])])
		let reversed = try makeSpecDispatcher(&runtime, [.init([.c(int)]), .init([.p(int)])])
		let twice = try makeSpecDispatcher(&runtime, [.init([.c(int)]), .init([.c(int)]), .init([.p(int)])])
		let definiteness = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.d(int)]), .init([.u(int)])])
		let byPlain = runtime.candidateGroups(of: plain)
		let byReversed = runtime.candidateGroups(of: reversed)
		let byTwice = runtime.candidateGroups(of: twice)
		let byDefiniteness = runtime.candidateGroups(of: definiteness)
		#expect(byPlain == [[1], [0]])
		#expect(byReversed == [[0], [1]])
		#expect(byTwice == [[0, 1], [2]])
		#expect(byDefiniteness == [[0, 1, 2]])
	}

	@Test func nativeAndRWCandidatesAreNarrower() throws {
		var runtime = try makeVMRuntime(.plain)
		let native = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.native(.int, int)])])
		let writable = try makeSpecDispatcher(&runtime, [.init([.p()]), .init([.rw()])])
		let byNative = runtime.candidateGroups(of: native)
		let byWritable = runtime.candidateGroups(of: writable)
		#expect(byNative == [[1], [0]])
		#expect(byWritable == [[1], [0]])
	}

	@Test func aNamedParameterDoesNotSortButOneThatHasToBeBoundIsNarrowerAtATie() throws {
		var runtime = try makeVMRuntime(.plain)
		let optional = try makeSpecDispatcher(&runtime, [.init([.p()]), .init([.p(), .named("n")])])
		let typed = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.p(), .named("n", required: true)])])
		let byOptional = runtime.candidateGroups(of: optional)
		let byTyped = runtime.candidateGroups(of: typed)
		#expect(byOptional == [[1], [0]])
		#expect(byTyped == [[0], [1]])
	}

	@Test func theGroupsOfAnAddedCandidateAreComputedAgain() throws {
		var runtime = try makeVMRuntime(.plain)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)])])
		let before = runtime.candidateGroups(of: dispatcher)
		let extra = try makeSpecCandidate(&runtime, .init([.c(int)]), tag: 1)
		try runtime.addCandidate(extra, to: dispatcher)
		let after = runtime.candidateGroups(of: dispatcher)
		#expect(before == [[0]])
		#expect(after == [[1], [0]])
	}

	// MARK: The memory of choices

	@Test(arguments: HeapMode.allCases)
	func aPlanWithAConditionIsNotRemembered(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.c(int)])])
		let start = runtime.vmStatistics
		let first = runCode(&runtime, dispatcher, [.int(1)])
		let second = runCode(&runtime, dispatcher, [.int(1)])
		let third = runCode(&runtime, dispatcher, [.int(1)])
		let end = runtime.vmStatistics
		#expect(first == .value(.int(1)))
		#expect(second == .value(.int(1)))
		#expect(third == .value(.int(1)))
		#expect(end.multiCacheHits == start.multiCacheHits)
	}

	@Test(arguments: HeapMode.allCases)
	func aPlanWithoutConditionsIsRememberedForTheSameTypes(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(wide)]), .init([.p(int)])])
		let start = runtime.vmStatistics
		let first = runCode(&runtime, dispatcher, [.int(1)])
		let second = runCode(&runtime, dispatcher, [.int(1)])
		let end = runtime.vmStatistics
		#expect(first == .value(.int(1)))
		#expect(second == .value(.int(1)))
		#expect(end.multiCacheHits - start.multiCacheHits == 1)
	}

	@Test(arguments: HeapMode.allCases)
	func aPlanWithAConditionIsMadeAgainForEveryCall(mode: HeapMode) throws {
		// Whether a candidate with a condition takes a call is known only
		// to its own code, so a second call with the same types goes
		// through the plan again.
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.c(int)]), .init([.p(wide)])])
		let first = runCode(&runtime, dispatcher, [.int(1)])
		let hits = runtime.vmStatistics.multiCacheHits
		let second = runCode(&runtime, dispatcher, [.int(2)])
		#expect(first == .value(.int(0)))
		#expect(second == .value(.int(0)))
		let hitsAfter = runtime.vmStatistics.multiCacheHits
		#expect(hitsAfter == hits)
	}

	@Test(arguments: HeapMode.allCases)
	func aCallWithNamedArgumentsIsNotRemembered(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(), .named("n", required: true)]), .init([.p(), .named("m", required: true)])])
		let plan = try runtime.dispatchPlan(dispatcher, [.int(1)], named: [(name: "m", value: .int(2))])
		#expect(plan.candidates == [1])
		#expect(!plan.isCacheable)
	}

	// MARK: The rest of a plan

	@Test(arguments: HeapMode.allCases)
	func aCandidateWithAConditionGetsTheRecordOfItsCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.c(int)]), .init([.c(int)]), .init([.p(wide)])], recordingFrom: [0])
		let candidates = runtime.candidates(of: dispatcher)
		let outcome = runCodeKeepingResult(&runtime, dispatcher, [.int(1)])
		let record = try #require(outcome.returned)
		let remaining = runtime.remainingCandidates(ofCallRecord: record)
		#expect(remaining == [candidates[1], candidates[2]])
	}

	@Test(arguments: HeapMode.allCases)
	func theRestOfAPlanHoldsEveryCandidateBehind(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		// Narrowest first: the condition, then Int, then Any. All of those
		// behind the running one take the call, so all of them are left.
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(wide)]), .init([.p(int)]), .init([.c(int)])], recordingFrom: [2])
		let candidates = runtime.candidates(of: dispatcher)
		let outcome = runCodeKeepingResult(&runtime, dispatcher, [.int(1)])
		let record = try #require(outcome.returned)
		let remaining = runtime.remainingCandidates(ofCallRecord: record)
		#expect(remaining == [candidates[1], candidates[0]])
	}

	@Test(arguments: HeapMode.allCases)
	func theRestOfAPlanLeavesOutWhatDoesNotTakeTheCall(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.c(int)]), .init([.p(str)]), .init([.p(wide)])], recordingFrom: [0])
		let candidates = runtime.candidates(of: dispatcher)
		let outcome = runCodeKeepingResult(&runtime, dispatcher, [.int(1)])
		let record = try #require(outcome.returned)
		let remaining = runtime.remainingCandidates(ofCallRecord: record)
		#expect(remaining == [candidates[2]])
	}

	@Test func somethingThatIsNoRecordHasNoRemainder() throws {
		var runtime = try makeVMRuntime(.plain)
		let text = rootedString(&runtime, "text")
		let ofInt = runtime.remainingCandidates(ofCallRecord: .int(1))
		let ofText = runtime.remainingCandidates(ofCallRecord: text)
		#expect(ofInt.isEmpty)
		#expect(ofText.isEmpty)
	}

	@Test(arguments: HeapMode.allCases)
	func aCandidateWithoutAConditionGetsNoRecord(mode: HeapMode) throws {
		var runtime = try makeVMRuntime(mode)
		let dispatcher = try makeSpecDispatcher(&runtime, [.init([.p(int)]), .init([.p(wide)])], recordingFrom: [0])
		let outcome = runCode(&runtime, dispatcher, [.int(1)])
		// The candidate has no hidden parameter, so it returns its tag.
		#expect(outcome == .value(.int(0)))
	}
}
