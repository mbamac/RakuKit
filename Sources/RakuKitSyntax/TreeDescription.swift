// A compact text form of the syntax tree, for tests and debugging.
//
// The form shows structure only: source ranges are left out, so the text for
// a piece of code does not depend on where the code stands.

extension Program {
	/// The statements of the program, one per line, in parenthesized prefix form.
	public var treeDescription: String {
		return statements.map { $0.treeDescription }.joined(separator: "\n")
	}
}

extension Statement {
	/// The statement in parenthesized prefix form, for example `(call say (int 1))`.
	public var treeDescription: String {
		switch kind {
		case .expression(let expression):
			return expression.treeDescription
		case .block(let block):
			return block.treeDescription
		case .conditional(let conditional):
			var parts: [String] = []
			for branch in conditional.branches {
				parts.append(
					"(\(branch.keyword.rawValue) \(branch.condition.treeDescription) \(branch.body.treeDescription))")
			}
			if let elseBlock = conditional.elseBlock {
				parts.append("(else \(elseBlock.treeDescription))")
			}
			return TreeText.list("cond", parts)
		}
	}
}

extension Block {
	/// The block in parenthesized prefix form: `(block …)`.
	public var treeDescription: String {
		return TreeText.list("block", statements.map { $0.treeDescription })
	}
}

extension Expr {
	/// The expression in parenthesized prefix form, for example `(infix + (int 1) (int 2))`.
	public var treeDescription: String {
		switch kind {
		case .integer(let literal):
			if literal.radix == 10 {
				return "(int \(literal.digits))"
			}
			return "(int \(literal.radix):\(literal.digits))"
		case .decimal(let literal):
			return "(rat \(literal.integerDigits).\(literal.fractionDigits))"
		case .floating(let literal):
			return "(num \(literal.text))"
		case .string(let text):
			return "(str \(TreeText.quoted(text)))"
		case .interpolated(let segments):
			var parts: [String] = []
			for segment in segments {
				switch segment {
				case .literal(let text):
					parts.append(TreeText.quoted(text))
				case .expression(let expression):
					parts.append(expression.treeDescription)
				}
			}
			return TreeText.list("interp", parts)
		case .variable(let variable):
			return "(var \(variable.text))"
		case .typeName(let name):
			return "(type \(name.text))"
		case .termName(let name):
			return "(name \(name.text))"
		case .term(let symbol):
			return "(term \(symbol))"
		case .parentheses(let statements):
			return TreeText.list("group", statements.map { $0.treeDescription })
		case .prefix(let reference, let operand):
			return "(prefix \(reference.symbol) \(operand.treeDescription))"
		case .postfix(let reference, let operand):
			return "(postfix \(reference.symbol) \(operand.treeDescription))"
		case .infix(let reference, let left, let right):
			return "(infix \(reference.symbol) \(left.treeDescription) \(right.treeDescription))"
		case .listInfix(let reference, let operands):
			return TreeText.list("list \(reference.symbol)", operands.map { $0.treeDescription })
		case .chain(let chain):
			var parts: [String] = []
			for (index, operand) in chain.operands.enumerated() {
				if index > 0 && index <= chain.operators.count {
					parts.append(chain.operators[index - 1].symbol)
				}
				parts.append(operand.treeDescription)
			}
			return TreeText.list("chain", parts)
		case .ternary(let ternary):
			return TreeText.list(
				"ternary",
				[ternary.condition.treeDescription, ternary.whenTrue.treeDescription, ternary.whenFalse.treeDescription])
		case .assignment(let assignment):
			return "(assign \(assignment.kind.rawValue) \(assignment.target.treeDescription) \(assignment.value.treeDescription))"
		case .compoundAssignment(let assignment):
			// The head is fixed and the operator follows without its `=`, as it is written.
			return "(op= \(assignment.baseOperator.symbol) \(assignment.target.treeDescription) \(assignment.value.treeDescription))"
		case .call(let call):
			return TreeText.list("call \(call.name.text)", TreeText.arguments(call.arguments))
		case .methodCall(let call):
			return TreeText.list(
				"method \(call.name)", [call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .declaration(let declaration):
			var parts: [String] = []
			if let initializer = declaration.initializer {
				switch initializer {
				case .assign(let value):
					parts.append("(= \(value.treeDescription))")
				}
			}
			return TreeText.list("\(declaration.scope.rawValue) \(declaration.variable.text)", parts)
		}
	}
}

/// Helpers for the text form of the tree.
enum TreeText {
	/// `(head part part …)`, or `(head)` without parts.
	static func list(_ head: String, _ parts: [String]) -> String {
		if parts.isEmpty {
			return "(\(head))"
		}
		return "(\(head) \(parts.joined(separator: " ")))"
	}

	/// The text in double quotes, with quotes, backslashes and control characters escaped.
	static func quoted(_ text: String) -> String {
		var result = "\""
		for scalar in text.unicodeScalars {
			switch scalar {
			case "\"": result += "\\\""
			case "\\": result += "\\\\"
			case "\n": result += "\\n"
			case "\t": result += "\\t"
			case "\r": result += "\\r"
			default:
				if scalar.value < 0x20 {
					result += "\\x[" + String(scalar.value, radix: 16) + "]"
				} else {
					result.unicodeScalars.append(scalar)
				}
			}
		}
		return result + "\""
	}

	static func arguments(_ list: ArgumentList) -> [String] {
		var parts: [String] = []
		for argument in list.arguments {
			switch argument {
			case .positional(let expression):
				parts.append(expression.treeDescription)
			}
		}
		return parts
	}
}
