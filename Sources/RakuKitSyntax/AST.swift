// The syntax tree handed to the compiler.
//
// Every node carries the range of source it was parsed from. Nodes are plain
// values; the tree is used at compile time only. Payloads of the larger nodes
// are structures, so that a field can be added without touching the
// code that matches on the node.

// MARK: - Program and statements

/// A parsed compilation unit.
public struct Program: Equatable, Sendable {
	/// The statements of the unit, in source order.
	public var statements: [Statement]
	/// The source covered by the unit.
	public var range: SourceRange

	/// Creates a program node.
	public init(statements: [Statement], range: SourceRange) {
		self.statements = statements
		self.range = range
	}
}

/// One statement.
public struct Statement: Equatable, Sendable {
	/// What the statement is.
	public var kind: StatementKind
	/// The source covered by the statement, without its terminator.
	public var range: SourceRange

	/// Creates a statement node.
	public init(kind: StatementKind, range: SourceRange) {
		self.kind = kind
		self.range = range
	}
}

/// The forms of a statement.
public enum StatementKind: Equatable, Sendable {
	/// An expression evaluated for its value or effect.
	case expression(Expr)
	/// A bare block, run once where it stands.
	case block(Block)
	/// An `if` or `unless` statement with its branches.
	case conditional(Conditional)
}

/// A block: statements in a lexical scope of their own.
public struct Block: Equatable, Sendable {
	/// The statements of the block.
	public var statements: [Statement]
	/// The scope the compilation environment opened for the block.
	public var scope: ScopeID
	/// The source covered by the block, braces included.
	public var range: SourceRange

	/// Creates a block node.
	public init(statements: [Statement], scope: ScopeID, range: SourceRange) {
		self.statements = statements
		self.scope = scope
		self.range = range
	}
}

/// An `if` or `unless` statement.
public struct Conditional: Equatable, Sendable {
	/// The branches with a condition, in source order; the first one is the `if` or `unless` itself.
	public var branches: [ConditionalBranch]
	/// The block of the `else` branch, if there is one.
	public var elseBlock: Block?

	/// Creates a conditional node.
	public init(branches: [ConditionalBranch], elseBlock: Block?) {
		self.branches = branches
		self.elseBlock = elseBlock
	}
}

/// The keyword that introduces a conditional branch.
public enum ConditionalKeyword: String, Equatable, Sendable {
	/// The branch runs when its condition is true.
	case `if`
	/// The branch runs when its condition is false.
	case unless
	/// Like `if`, tried when no earlier branch ran.
	case elsif
}

/// One branch of a conditional statement.
public struct ConditionalBranch: Equatable, Sendable {
	/// The keyword of the branch.
	public var keyword: ConditionalKeyword
	/// The condition.
	public var condition: Expr
	/// The block run when the branch is chosen.
	public var body: Block
	/// The source covered by the branch, keyword included.
	public var range: SourceRange

	/// Creates a branch node.
	public init(keyword: ConditionalKeyword, condition: Expr, body: Block, range: SourceRange) {
		self.keyword = keyword
		self.condition = condition
		self.body = body
		self.range = range
	}
}

// MARK: - Expressions

/// One expression.
public struct Expr: Equatable, Sendable {
	/// What the expression is.
	public var kind: ExprKind
	/// The source covered by the expression.
	public var range: SourceRange

	/// Creates an expression node.
	public init(kind: ExprKind, range: SourceRange) {
		self.kind = kind
		self.range = range
	}
}

/// The forms of an expression.
public indirect enum ExprKind: Equatable, Sendable {
	/// An integer literal.
	case integer(IntegerLiteral)
	/// A literal with a decimal point and no exponent: an exact rational.
	case decimal(DecimalLiteral)
	/// A literal with an exponent: a floating-point number.
	case floating(FloatingLiteral)
	/// A string literal without interpolation.
	case string(String)
	/// A string literal with interpolated parts.
	case interpolated([StringSegment])
	/// A variable.
	case variable(Variable)
	/// The name of a type, standing for its type object.
	case typeName(Name)
	/// A name known to stand for a value, such as an enumeration value or a constant.
	case termName(Name)
	/// A term from the operator table, such as `now`; the payload is its symbol.
	case term(String)
	/// Parentheses around a list of statements.
	case parentheses([Statement])
	/// A prefix operator applied to an operand.
	case prefix(OperatorReference, Expr)
	/// A postfix operator applied to an operand.
	case postfix(OperatorReference, Expr)
	/// An infix operator applied to a left and a right operand.
	case infix(OperatorReference, Expr, Expr)
	/// A list-associative operator applied to all its operands at once.
	case listInfix(OperatorReference, [Expr])
	/// One or more chained comparisons.
	case chain(Chain)
	/// The conditional operator `?? !!`.
	case ternary(Ternary)
	/// An assignment with `=`.
	case assignment(Assignment)
	/// An assignment operator made from an infix operator, such as `+=`.
	case compoundAssignment(CompoundAssignment)
	/// A call of a routine by name.
	case call(Call)
	/// A method call.
	case methodCall(MethodCall)
	/// A variable declaration, optionally with an initializer.
	case declaration(VariableDeclaration)
}

/// An integer literal: digits in a radix, of any length.
public struct IntegerLiteral: Equatable, Sendable {
	/// The digits without separators and leading zeros, lowercase for digits above nine.
	public var digits: String
	/// The radix the digits are written in: 2, 8, 10 or 16.
	public var radix: Int

	/// Creates an integer literal.
	public init(digits: String, radix: Int) {
		self.digits = digits
		self.radix = radix
	}

	/// The value, or nil when it does not fit a machine integer.
	public var value: Int? {
		return Int(digits, radix: radix)
	}
}

/// A decimal literal such as `1.5`: the rational with numerator
/// `integerDigits` followed by `fractionDigits` and a power of ten as denominator.
public struct DecimalLiteral: Equatable, Sendable {
	/// The decimal digits before the point; `0` when the literal starts with the point.
	public var integerDigits: String
	/// The decimal digits after the point, exactly as written.
	public var fractionDigits: String

	/// Creates a decimal literal.
	public init(integerDigits: String, fractionDigits: String) {
		self.integerDigits = integerDigits
		self.fractionDigits = fractionDigits
	}
}

/// A floating-point literal such as `1e3`.
public struct FloatingLiteral: Equatable, Sendable {
	/// The literal in ASCII digits without separators.
	public var text: String
	/// The nearest double.
	public var value: Double

	/// Creates a floating-point literal.
	public init(text: String, value: Double) {
		self.text = text
		self.value = value
	}
}

/// A part of an interpolating string.
public enum StringSegment: Equatable, Sendable {
	/// Text taken as written, with escape sequences already replaced.
	case literal(String)
	/// An expression whose value is converted to a string.
	case expression(Expr)
}

/// The sigil of a variable.
public enum Sigil: String, Equatable, Sendable {
	/// `$`: a single item.
	case scalar = "$"
	/// `@`: positional.
	case array = "@"
	/// `%`: associative.
	case hash = "%"
	/// `&`: callable.
	case code = "&"

	/// The sigil a scalar spells, or nil when it is none.
	public init?(scalar: Unicode.Scalar) {
		self.init(rawValue: String(scalar))
	}
}

/// The twigil of a variable: the second character that tells how it is scoped.
public enum Twigil: String, Equatable, Sendable {
	/// `*`: dynamically scoped.
	case dynamic = "*"
	/// `?`: a compile-time value.
	case compileTime = "?"
	/// `!`: an attribute.
	case attribute = "!"
	/// `.`: an attribute read through its accessor.
	case accessor = "."
	/// `^`: a positional placeholder parameter.
	case positionalPlaceholder = "^"
	/// `:`: a named placeholder parameter.
	case namedPlaceholder = ":"
	/// `=`: documentation data.
	case pod = "="
	/// `~`: a sublanguage.
	case sublanguage = "~"

	/// The twigil a scalar spells, or nil when it is none.
	public init?(scalar: Unicode.Scalar) {
		self.init(rawValue: String(scalar))
	}
}

/// A variable as written.
public struct Variable: Equatable, Sendable {
	/// The sigil.
	public var sigil: Sigil
	/// The twigil, if any.
	public var twigil: Twigil?
	/// The name without sigil and twigil.
	public var name: String
	/// The source covered by the variable.
	public var range: SourceRange

	/// Creates a variable node.
	public init(sigil: Sigil, twigil: Twigil? = nil, name: String, range: SourceRange) {
		self.sigil = sigil
		self.twigil = twigil
		self.name = name
		self.range = range
	}

	/// The variable with sigil and twigil, as it is written and looked up.
	public var text: String {
		return sigil.rawValue + (twigil?.rawValue ?? "") + name
	}
}

/// The name of a routine, type or other symbol.
public struct Name: Hashable, Sendable {
	/// The parts of the name; more than one when the name is package-qualified.
	public var parts: [String]

	/// Creates a name of one part.
	public init(_ identifier: String) {
		parts = [identifier]
	}

	/// Creates a name from its parts.
	public init(parts: [String]) {
		self.parts = parts
	}

	/// The name as written, parts joined with `::`.
	public var text: String {
		return parts.joined(separator: "::")
	}
}

/// An operator as used in an expression.
public struct OperatorReference: Equatable, Sendable {
	/// The grammatical category.
	public var category: OperatorCategory
	/// The symbol as written.
	public var symbol: String
	/// The symbol with alternative spellings resolved; the one to select an implementation by.
	public var canonicalSymbol: String
	/// The source covered by the symbol.
	public var range: SourceRange

	/// Creates an operator reference.
	public init(category: OperatorCategory, symbol: String, canonicalSymbol: String, range: SourceRange) {
		self.category = category
		self.symbol = symbol
		self.canonicalSymbol = canonicalSymbol
		self.range = range
	}

	/// Creates a reference to an operator of the table.
	public init(entry: OperatorEntry, range: SourceRange) {
		self.init(category: entry.category, symbol: entry.symbol, canonicalSymbol: entry.canonicalSymbol, range: range)
	}

	/// The name of the routine that implements the operator, for example `infix:<+>`.
	public var routineName: String {
		return OperatorEntry.routineName(category: category, symbol: canonicalSymbol, closing: nil)
	}
}

/// Chained comparisons: `operands[i] operators[i] operands[i + 1]` for every
/// operator, all of which must hold; each operand is evaluated at most once.
/// A single comparison is a chain of one operator.
public struct Chain: Equatable, Sendable {
	/// The operands; one more than there are operators.
	public var operands: [Expr]
	/// The operators between the operands.
	public var operators: [OperatorReference]

	/// Creates a chain node.
	public init(operands: [Expr], operators: [OperatorReference]) {
		self.operands = operands
		self.operators = operators
	}
}

/// The conditional operator.
public struct Ternary: Equatable, Sendable {
	/// The condition.
	public var condition: Expr
	/// The value when the condition is true.
	public var whenTrue: Expr
	/// The value when the condition is false.
	public var whenFalse: Expr

	/// Creates a conditional operator node.
	public init(condition: Expr, whenTrue: Expr, whenFalse: Expr) {
		self.condition = condition
		self.whenTrue = whenTrue
		self.whenFalse = whenFalse
	}
}

/// How the right side of an assignment is taken.
public enum AssignmentKind: String, Equatable, Sendable {
	/// One value is assigned; a comma after it ends the assignment.
	case item
	/// The whole list to the right is assigned.
	case list
}

/// An assignment with `=`.
public struct Assignment: Equatable, Sendable {
	/// Item or list assignment, decided by the form of the target.
	public var kind: AssignmentKind
	/// The left side.
	public var target: Expr
	/// The right side.
	public var value: Expr
	/// The source covered by the `=`.
	public var operatorRange: SourceRange

	/// Creates an assignment node.
	public init(kind: AssignmentKind, target: Expr, value: Expr, operatorRange: SourceRange) {
		self.kind = kind
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// An assignment operator made from an infix operator: `target op= value`
/// applies the operator to the target and the value and assigns the result
/// to the target.
///
/// The target stands in the tree once although it is both read and assigned
/// to; it is meant to be evaluated once. This is a node of its own and not
/// an ``Assignment`` with an operator attached, because it reads the target,
/// may leave it alone when the operator does not evaluate its right side,
/// and takes its right side by the precedence of the operator, not by the
/// form of the target.
public struct CompoundAssignment: Equatable, Sendable {
	/// The operator in front of the `=`, the one to select an implementation
	/// by; its range covers the symbol without the `=`.
	public var baseOperator: OperatorReference
	/// The left side: read as the left operand, then assigned to.
	public var target: Expr
	/// The right side: the right operand of the operator.
	public var value: Expr
	/// The source covered by the whole operator, the `=` included.
	public var operatorRange: SourceRange

	/// Creates a compound assignment node.
	public init(baseOperator: OperatorReference, target: Expr, value: Expr, operatorRange: SourceRange) {
		self.baseOperator = baseOperator
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// One argument of a call.
public enum Argument: Equatable, Sendable {
	/// An argument passed by position.
	case positional(Expr)
}

/// The arguments of a call.
public struct ArgumentList: Equatable, Sendable {
	/// The arguments in source order.
	public var arguments: [Argument]
	/// The source covered by the arguments, parentheses included when present.
	public var range: SourceRange

	/// Creates an argument list.
	public init(arguments: [Argument], range: SourceRange) {
		self.arguments = arguments
		self.range = range
	}
}

/// A call of a routine by name.
public struct Call: Equatable, Sendable {
	/// The name of the routine.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The arguments.
	public var arguments: ArgumentList

	/// Creates a call node.
	public init(name: Name, nameRange: SourceRange, arguments: ArgumentList) {
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
	}
}

/// A method call.
public struct MethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The name of the method.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The arguments.
	public var arguments: ArgumentList

	/// Creates a method call node.
	public init(invocant: Expr, name: String, nameRange: SourceRange, arguments: ArgumentList) {
		self.invocant = invocant
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
	}
}

/// The scope a declarator gives a variable.
public enum DeclarationScope: String, Equatable, Sendable {
	/// `my`: visible in the enclosing block.
	case my
	/// `our`: an alias, visible in the enclosing block, of a variable of the current package.
	case our
}

/// The initial value of a declared variable.
public enum Initializer: Equatable, Sendable {
	/// `= value`: the value is assigned.
	case assign(Expr)
}

/// A variable declaration.
public struct VariableDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The declared variable.
	public var variable: Variable
	/// The initializer, if any.
	public var initializer: Initializer?

	/// Creates a declaration node.
	public init(scope: DeclarationScope, variable: Variable, initializer: Initializer?) {
		self.scope = scope
		self.variable = variable
		self.initializer = initializer
	}
}
