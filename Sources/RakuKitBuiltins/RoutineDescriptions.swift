// What the built-in routines written in Swift take. A native function binds
// no signature, so the parameters are described beside it, with the few
// shapes the built-in routines have. From one description come the check of
// a call while a program is compiled, `.arity` and `.count` of the routine as
// a value, and its `.signature`.
//
// A routine nobody describes takes whatever it is called with, as far as
// these three can tell. A description is only for a routine that refuses
// every call the description does not cover: such a call does not compile.

import RakuKitCore

/// A parameter of a built-in routine.
enum RoutineParameter {
	/// `$`: one value.
	case value
	/// `$?`: one value that may be left out.
	case optional
	/// `Mu $`: one value of any type at all, a junction as it is included.
	case anything
	/// `Mu $?`: the same, and it may be left out.
	case optionalAnything
	/// `*%`: arguments passed by name.
	case named
	/// `|`: whatever is left.
	case rest

	/// The parameter as the compiler words one: without the type `Mu`,
	/// which the description says and a signature adds where it names it.
	var written: String {
		switch self {
		case .value, .anything:
			return "$"
		case .optional, .optionalAnything:
			return "$?"
		case .named:
			return "*%"
		case .rest:
			return "|"
		}
	}

	/// The parameter as the failure of a call shows it, where a type alone
	/// stands for a parameter without a name.
	var shown: String {
		switch self {
		case .anything:
			return "Mu"
		case .optionalAnything:
			return "Mu $?"
		case .value, .optional, .named, .rest:
			return written
		}
	}

	/// The parameter as the core describes it.
	var info: ParameterInfo {
		let takesAnything = self == .anything || self == .optionalAnything
		var info = ParameterInfo(type: takesAnything ? .mu : .any)
		info.absentType = info.type
		info.shown = written
		switch self {
		case .value, .anything:
			break
		case .optional, .optionalAnything:
			info.isOptional = true
		case .named:
			info.kind = .slurpyNamed
			info.sigil = .hash
		case .rest:
			info.kind = .capture
			info.isRaw = true
		}
		return info
	}
}

extension RoutineSignature {
	/// Describes a routine by its parameters, in the order of the
	/// signature: `RoutineSignature(.value, .optional, .named)`.
	init(_ parameters: RoutineParameter...) {
		var required = 0
		var most = 0
		var hasRest = false
		for parameter in parameters {
			switch parameter {
			case .value, .anything:
				required += 1
				most += 1
			case .optional, .optionalAnything:
				most += 1
			case .named:
				break
			case .rest:
				hasRest = true
			}
		}
		let shown = "(" + parameters.map { $0.shown }.joined(separator: ", ") + ")"
		self.init(shown, required: required, most: hasRest ? nil : most, parameters: parameters.map { $0.info })
	}
}

enum RoutineDescriptions {
	/// The routines of one value.
	static let ofOneValue = [
		"uc", "lc", "chars", "keys", "values", "abs", "sign", "floor", "ceiling", "truncate",
	]

	/// The infix operators that say themselves what they mean with one
	/// operand and with none.
	static let ofTwoOperands = [
		"infix:<+>", "infix:<->", "infix:<*>", "infix:</>", "infix:<%>", "infix:<%%>", "infix:<**>",
		"infix:<gcd>", "infix:<lcm>", "infix:<==>", "infix:«<»", "infix:«<=»", "infix:«>»", "infix:«>=»",
		"infix:<eq>", "infix:<lt>", "infix:<le>", "infix:<gt>", "infix:<ge>", "infix:<===>", "infix:<x>",
		"infix:<+&>", "infix:<+|>", "infix:<+^>", "infix:<~&>", "infix:<~|>", "infix:<~^>",
	]

	/// Describes the routines whose descriptions are not given where they
	/// are registered. Called last, when every routine has the native
	/// function it is called by.
	static func install(into runtime: inout Runtime) {
		for name in ofOneValue {
			runtime.declareSignature(of: name, RoutineSignature(.value, .named))
		}
		for name in ofTwoOperands {
			runtime.declareSignature(of: name, RoutineSignature(.optional, .optional, .named))
		}
		runtime.declareSignature(of: "round", RoutineSignature(.value, .optional, .named))
		runtime.declareSignature(of: "substr", RoutineSignature(.value, .optional, .optional, .named))
		// The core describes `exit` for the check of its calls alone.
		runtime.declareSignature(of: "exit", RoutineSignature(.optional, .named))
		// The label of the loop, when one is given.
		for name in ["next", "last", "redo"] {
			runtime.declareSignature(of: name, RoutineSignature(.optional, .named))
		}
		runtime.declareSignature(of: "sprintf", RoutineSignature(.value, .rest))
		runtime.declareSignature(of: "flip", RoutineSignature(.value, .named))
		installCandidates(into: &runtime)
	}

	// MARK: Candidates

	// The candidates, with their types, of the routines a `multi` of a
	// program may join, in the order a failure lists them. Every routine
	// here has its description as a whole already.
	//
	// A list is marked complete only when no call the routine takes is
	// left out and no two candidates take the same arguments without one
	// being the narrower: a tie is left to the routine only while the list
	// is not complete, so `Numeric` beside `Cool` keeps a list open.
	private static func installCandidates(into runtime: inout Runtime) {
		guard let numeric = runtime.findType(named: "Numeric"), let real = runtime.findType(named: "Real") else {
			return
		}
		let number = typed(numeric, "x", isRaw: true)
		let cool = typed(.cool, "x", isRaw: true)
		let ofCoolNumber = [[number], [cool]]
		for function in TrigonometricFunction.allCases {
			describe(function.rawValue, ofCoolNumber, into: &runtime)
		}
		for name in ["sqrt", "sign"] {
			describe(name, ofCoolNumber, into: &runtime)
		}
		let ofNumeric = typed(numeric, "$x")
		let ofCool = typed(.cool, "$x")
		describe("exp", [[ofNumeric], [ofNumeric, typed(numeric, "$base")]], isComplete: true, into: &runtime)
		describe(
			"log",
			[[ofNumeric], [ofNumeric, typed(numeric, "$base")], [ofCool], [ofCool, typed(.cool, "$base")]],
			into: &runtime)
		for name in ["log2", "log10"] {
			describe(name, [[ofNumeric], [ofCool]], into: &runtime)
		}
		describe(
			"atan2",
			[
				[
					typed(real, "$a", definedness: .defined),
					typed(real, "$b", definedness: .defined, optional: "Real:D $b = 1e0"),
				],
				[typed(.any, "a", isRaw: true), typed(.any, "b", isRaw: true, optional: "\\b = 1e0")],
			],
			isComplete: true, into: &runtime)
		describe("cis", [[typed(real, "$a")]], isComplete: true, into: &runtime)
		describe(
			"roots",
			[[typed(.any, "$x"), typed(.cool, "$n")], [typed(.any, "$x"), typed(numeric, "$n")]],
			into: &runtime)
		describe("abs", [[typed(.any, "a", isRaw: true)], [typed(real, "$a", definedness: .defined)]], into: &runtime)
		let value = typed(.any, "$a")
		for name in ["floor", "ceiling"] {
			describe(name, [[value], [typed(numeric, "$a")]], into: &runtime)
		}
		describe("round", [[value], [value, typed(.any, "$scale")]], into: &runtime)
		describe("truncate", [[typed(real, "$x")], [typed(.cool, "$x")]], into: &runtime)

		let what = typed(.any, "what", isRaw: true)
		let from = typed(.any, "from", isRaw: true)
		describe("substr", [[what], [what, from], [what, from, typed(.any, "chars", isRaw: true)]], into: &runtime)
		let text = typed(.any, "$s")
		for name in ["uc", "lc", "flip"] {
			describe(name, [[text]], into: &runtime)
		}
		describe("chars", [[typed(.str, "$x", definedness: .defined)], [typed(.any, "$x")]], into: &runtime)
		let needle = typed(.cool, "$needle", definedness: .defined)
		describe(
			"index",
			[
				[text, needle, RoutineParameter.named.info],
				[text, needle, typed(.cool, "$pos", definedness: .defined), RoutineParameter.named.info],
			],
			into: &runtime)
		var values = typed(.any, "@args")
		values.kind = .slurpyPositional
		values.sigil = .array
		values.shown = "*@args"
		describe("sprintf", [[typed(.cool, "$format"), values]], into: &runtime)
		describe("join", [[typed(.any, "$sep", optional: "$sep = \"\""), values]], into: &runtime)
	}

	/// A positional parameter of a candidate.
	///
	/// - Parameters:
	///   - name: The name, with its sigil; without one when `isRaw`.
	///   - optional: For a parameter a call may leave out, the text of it
	///     with its default value; empty for a required one.
	private static func typed(
		_ type: TypeID, _ name: String, definedness: ParameterInfo.Definedness = .any, isRaw: Bool = false,
		optional: String = ""
	) -> ParameterInfo {
		var info = ParameterInfo(name: name, type: type)
		info.absentType = type
		info.definedness = definedness
		info.isRaw = isRaw
		info.isOptional = !optional.isEmpty
		info.shown = optional
		return info
	}

	// Gives a routine its candidates. What the routine takes as a whole,
	// which its signature as a value shows and `.arity` and `.count` count,
	// was described before and stays.
	private static func describe(
		_ name: String, _ candidates: [[ParameterInfo]], isComplete: Bool = false, into runtime: inout Runtime
	) {
		var signatures: [RoutineSignature] = []
		for parameters in candidates {
			signatures.append(signature(of: parameters, runtime))
		}
		runtime.describeRoutine(name, candidates: signatures, isComplete: isComplete)
	}

	private static func signature(of parameters: [ParameterInfo], _ runtime: borrowing Runtime) -> RoutineSignature {
		var required = 0
		var most = 0
		var isLimited = true
		var texts: [String] = []
		for parameter in parameters {
			switch parameter.kind {
			case .positional:
				most += 1
				if !parameter.isOptional {
					required += 1
				}
			case .slurpyPositional, .capture:
				isLimited = false
			case .named, .slurpyNamed, .arguments:
				break
			}
			if !parameter.shown.isEmpty {
				texts.append(parameter.shown)
				continue
			}
			var written = parameter.type == .any ? "" : runtime.types.name(of: parameter.type)
			if parameter.definedness == .defined {
				written += ":D"
			}
			if !written.isEmpty {
				written += " "
			}
			texts.append(written + (parameter.isRaw ? "\\" : "") + parameter.name)
		}
		return RoutineSignature(
			"(" + texts.joined(separator: ", ") + ")", required: required, most: isLimited ? most : nil, parameters: parameters)
	}
}
