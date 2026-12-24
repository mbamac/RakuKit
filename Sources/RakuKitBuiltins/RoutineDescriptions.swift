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
	}
}
