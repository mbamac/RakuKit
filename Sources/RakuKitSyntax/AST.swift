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
	/// The source covered by the statement, labels included, without its terminator.
	public var range: SourceRange
	/// The labels written in front of the statement, in source order. Each
	/// one is declared in the scope the statement stands in. Only the last
	/// one stands directly in front of the statement, and only in front of
	/// a loop statement (``StatementKind/whileLoop(_:)``,
	/// ``StatementKind/forLoop(_:)``) does it name a loop; any other label
	/// is a symbol that names nothing a jump could reach.
	public var labels: [StatementLabel]

	/// Creates a statement node.
	public init(kind: StatementKind, range: SourceRange, labels: [StatementLabel] = []) {
		self.kind = kind
		self.range = range
		self.labels = labels
	}
}

/// A label in front of a statement, as in `OUTER-LOOP: while … { … }`.
public struct StatementLabel: Equatable, Sendable {
	/// The name.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The source covered by the name and the colon after it.
	public var range: SourceRange

	/// Creates a label.
	public init(name: String, nameRange: SourceRange, range: SourceRange) {
		self.name = name
		self.nameRange = nameRange
		self.range = range
	}
}

/// The forms of a statement.
public indirect enum StatementKind: Equatable, Sendable {
	/// An expression evaluated for its value or effect.
	case expression(Expr)
	/// A bare block, run once where it stands.
	case block(Block)
	/// An `if` or `unless` statement with its branches.
	case conditional(Conditional)
	/// A `while`, `until` or `repeat` loop.
	case whileLoop(WhileLoop)
	/// A `for` loop.
	case forLoop(ForLoop)
	/// An expression or a bare block governed by statement modifiers.
	case modified(ModifiedStatement)
	/// A `use` statement.
	case use(UseStatement)
	/// A `CATCH` or `CONTROL` block. It handles what is thrown while the
	/// innermost enclosing scope runs, wherever in that scope it stands.
	case handler(HandlerBlock)
	/// A `when` or `default` statement.
	case when(WhenStatement)
	/// A `given` statement.
	case given(GivenStatement)
}

/// A `given` statement: a block run once with a value as its topic.
///
/// The value of the statement is the value of the block, which a `when` or
/// `default` statement in it may end early. The block gets the topic the
/// way the body of a `for` loop gets its element: ``signature`` is nil when
/// the block has no arrow and the value is `$_`; with an arrow the value is
/// bound to the parameter, which is declared in the scope of the block.
public struct GivenStatement: Equatable, Sendable {
	/// The value the block is given.
	public var topic: Expr
	/// The parameters written after an arrow, or nil when there is no arrow.
	public var signature: Signature?
	/// The block.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a `given` node.
	public init(topic: Expr, signature: Signature?, body: Block, keywordRange: SourceRange) {
		self.topic = topic
		self.signature = signature
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// The two kinds of blocks that handle what a scope throws.
public enum HandlerKind: String, Hashable, Sendable {
	/// Handles exceptions.
	case `catch` = "CATCH"
	/// Handles control exceptions: loop control, `return`, warnings.
	case control = "CONTROL"
}

/// A `CATCH` or `CONTROL` block.
///
/// The node stays where it was written in the statement list, but it belongs
/// to the whole innermost scope around it: the block, routine or unit whose
/// statements hold it, also when parentheses or brackets stand in between.
/// A scope has at most one handler of each kind; the parser rejects a second.
///
/// The scope of ``body`` is opened with ``ScopeKind/handler``: the handler
/// has a topic, an exception variable and a match variable of its own, and
/// the topic is what was thrown.
public struct HandlerBlock: Equatable, Sendable {
	/// Which handler this is.
	public var kind: HandlerKind
	/// The block that runs when something is thrown.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a handler node.
	public init(kind: HandlerKind, body: Block, keywordRange: SourceRange) {
		self.kind = kind
		self.body = body
		self.keywordRange = keywordRange
	}
}

/// A `when` or `default` statement.
///
/// When the topic matches the condition, the block runs and its value
/// becomes the value of the enclosing block, which is left at once; a
/// `default` block always runs. The topic is the one in effect where the
/// statement stands; the block opens an ordinary scope.
public struct WhenStatement: Equatable, Sendable {
	/// What the topic is matched against; nil for `default`.
	public var condition: Expr?
	/// The block.
	public var body: Block
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a `when` or `default` node.
	public init(condition: Expr?, body: Block, keywordRange: SourceRange) {
		self.condition = condition
		self.body = body
		self.keywordRange = keywordRange
	}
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
	/// The parameters written after `else ->`, or nil without an arrow. They
	/// are declared in the scope of ``elseBlock`` and receive the value of
	/// the condition tested last.
	public var elseSignature: Signature?

	/// Creates a conditional node.
	public init(branches: [ConditionalBranch], elseBlock: Block?, elseSignature: Signature? = nil) {
		self.branches = branches
		self.elseBlock = elseBlock
		self.elseSignature = elseSignature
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
	/// The parameters written after `->` in front of the block, or nil
	/// without an arrow. They are declared in the scope of ``body`` and
	/// receive the value of the condition.
	public var signature: Signature?
	/// The block run when the branch is chosen.
	public var body: Block
	/// The source covered by the branch, keyword included.
	public var range: SourceRange

	/// Creates a branch node.
	public init(
		keyword: ConditionalKeyword,
		condition: Expr,
		signature: Signature? = nil,
		body: Block,
		range: SourceRange
	) {
		self.keyword = keyword
		self.condition = condition
		self.signature = signature
		self.body = body
		self.range = range
	}
}

/// The keyword of a loop that runs while a condition allows it.
public enum LoopKeyword: String, Equatable, Sendable {
	/// The loop goes on as long as the condition is true.
	case `while`
	/// The loop goes on as long as the condition is false.
	case until
}

/// A `while` or `until` loop, also in its `repeat` forms.
public struct WhileLoop: Equatable, Sendable {
	/// The keyword in front of the condition.
	public var keyword: LoopKeyword
	/// The condition.
	public var condition: Expr
	/// True for a loop written with `repeat`: the body runs once before the
	/// condition is tested for the first time. Where the condition stands,
	/// in front of the body or after it, makes no difference.
	public var testsAfterBody: Bool
	/// The parameters written after `->` in front of the body, or nil
	/// without an arrow. They are declared in the scope of ``body`` and
	/// receive the value the condition had when it was last tested, which in
	/// the first turn of a `repeat` loop is no value at all.
	public var signature: Signature?
	/// The body.
	public var body: Block

	/// Creates a loop node.
	public init(keyword: LoopKeyword, condition: Expr, testsAfterBody: Bool, signature: Signature?, body: Block) {
		self.keyword = keyword
		self.condition = condition
		self.testsAfterBody = testsAfterBody
		self.signature = signature
		self.body = body
	}
}

/// A `for` loop.
public struct ForLoop: Equatable, Sendable {
	/// The expression whose values the loop goes through.
	public var source: Expr
	/// The parameters written after `->` in front of the body; each turn
	/// takes as many values as there are parameters. Nil without an arrow:
	/// the body then gets each value as its topic.
	public var signature: Signature?
	/// The body. Its scope holds the parameters.
	public var body: Block

	/// Creates a loop node.
	public init(source: Expr, signature: Signature?, body: Block) {
		self.source = source
		self.signature = signature
		self.body = body
	}
}

/// The keywords that can follow a statement as its modifier.
public enum StatementModifierKeyword: String, Equatable, Sendable {
	/// The statement runs when the expression is true.
	case `if`
	/// The statement runs when the expression is false.
	case unless
	/// The statement runs again and again while the expression is true.
	case `while`
	/// The statement runs again and again while the expression is false.
	case until
	/// The statement runs once for every value of the expression, with the value as the topic.
	case `for`
	/// The statement runs once, with the value of the expression as the topic.
	case given

	/// True for the modifiers that stand where a loop does: those that run
	/// the statement repeatedly, and `given`, which may follow a condition
	/// the same way (`say $_ if $_ > 1 given $x`).
	public var isLoop: Bool {
		switch self {
		case .if, .unless: return false
		case .while, .until, .for, .given: return true
		}
	}
}

/// One modifier after a statement.
public struct StatementModifier: Equatable, Sendable {
	/// The keyword.
	public var keyword: StatementModifierKeyword
	/// The expression after the keyword.
	public var expression: Expr
	/// The source covered by the keyword.
	public var keywordRange: SourceRange

	/// Creates a modifier node.
	public init(keyword: StatementModifierKeyword, expression: Expr, keywordRange: SourceRange) {
		self.keyword = keyword
		self.expression = expression
		self.keywordRange = keywordRange
	}
}

/// A statement with modifiers after it, as in `say $_ if $_ > 1 for @a`.
///
/// The only chain the language allows is a condition followed by a loop, so
/// the node has one place for each instead of a list. At least one of the
/// two is present. With both, the loop is the outer one: the condition is
/// tested anew in every turn. No modifier opens a scope.
public struct ModifiedStatement: Equatable, Sendable {
	/// What the modifiers govern: an expression statement, or a bare block,
	/// which is run (not taken as a value) each time.
	public var body: Statement
	/// The `if` or `unless` modifier, if there is one.
	public var condition: StatementModifier?
	/// The `while`, `until`, `for` or `given` modifier, if there is one.
	public var loop: StatementModifier?

	/// Creates a modified statement node.
	public init(body: Statement, condition: StatementModifier?, loop: StatementModifier?) {
		self.body = body
		self.condition = condition
		self.loop = loop
	}
}

/// What a `use` statement names.
public enum UseTarget: Equatable, Sendable {
	/// A module, by name.
	case module(Name)
	/// A language version, as written after the `v`: `6`, `6.d`.
	case version(String)
}

/// A `use` statement. Whether the module exists and what it brings into
/// scope is for the compiler to say.
public struct UseStatement: Equatable, Sendable {
	/// The module or the language version.
	public var target: UseTarget
	/// The source covered by the name or the version.
	public var targetRange: SourceRange
	/// The expression after the name, or nil when the statement ends with
	/// the name. The parser accepts one only after `lib`, where it gives
	/// the directories to look for modules in; it is not evaluated by the
	/// parser, and names in it are looked up like anywhere else.
	public var arguments: Expr?

	/// Creates a `use` node.
	public init(target: UseTarget, targetRange: SourceRange, arguments: Expr? = nil) {
		self.target = target
		self.targetRange = targetRange
		self.arguments = arguments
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
	/// A list of words in angle brackets, such as `<a b c>`.
	case wordList(WordList)
	/// An array composer: square brackets around a list of statements.
	case arrayComposer([Statement])
	/// A block in braces used as a value.
	case block(Block)
	/// A subscript after an expression, such as `@a[0]`.
	case subscripted(Subscript)
	/// A call of the value of an expression, such as `$code(1)`.
	case invocation(Invocation)
	/// A routine declaration; its value is the routine.
	case routine(RoutineDeclaration)
	/// A statement prefix such as `try` with the block or statement it governs.
	case statementPrefix(StatementPrefix)
	/// A regex literal.
	case regex(RegexLiteral)
	/// A binding with `:=`.
	case binding(Binding)
	/// A pair whose key is a bare word, as in `a => 1`.
	case pair(PairLiteral)
	/// A hash composer: braces that hold nothing, or a list that starts with a pair or a hash.
	case hashComposer(HashComposer)
	/// A block with its parameters written after an arrow, used as a value: `-> $a, $b { … }`.
	case arrowBlock(ArrowBlock)
	/// `{*}`: in the body of a `proto` routine, the call of the candidate
	/// chosen by the arguments the routine was called with. The term may
	/// stand anywhere; outside of a dispatch it fails when it runs.
	case protoDispatch
	/// A call of a method whose name is the value of a quoted string, as in `$x."$name"(1)`.
	case indirectMethodCall(IndirectMethodCall)
	/// A package declared with its block, such as `module M { … }`.
	case package(PackageDeclaration)
	/// The name of a label that is in scope, standing for the label: the
	/// argument of `next`, `last` and `redo`, which are ordinary calls, and
	/// a value like any other elsewhere.
	case label(Name)
	/// A class declared with its block, such as `class A is B { … }`.
	case classDeclaration(ClassDeclaration)
	/// An attribute declared with `has`.
	case attributeDeclaration(AttributeDeclaration)
	/// A method declared with `method` or `submethod`; its value is the method.
	case method(MethodDeclaration)
	/// A regex declared as a method in the body of a grammar, a class or a
	/// role: `token name { … }`, `proto token name {*}`.
	case regexMethod(RegexMethodDeclaration)
	/// `self`: the object the enclosing method was called on.
	case selfReference
	/// An attribute of the object the enclosing method was called on, read
	/// or written directly: `$!x`, `@!x`, `%!x`. The twigil of the variable
	/// is ``Twigil/attribute``. The attribute belongs to the innermost class
	/// around the use, also when a parent has one of the same name.
	case attributeVariable(Variable)
	/// `$?CLASS` or `::?CLASS`: the type object of the innermost class
	/// around the term; the payload is the name of that class as declared.
	case currentClass(Name)
	/// A call of a method of the metaobject, as in `$x.^name`: the method is
	/// looked up on what `.HOW` gives for the invocant, and the invocant is
	/// passed in front of the arguments written.
	case metaMethodCall(MethodCall)
	/// A sigil directly in front of parentheses, as in `@( … )`.
	case contextualizer(Contextualizer)
	/// A role declared with its block, such as `role R[::T] does Q { … }`.
	case roleDeclaration(RoleDeclaration)
	/// A type declared as another type narrowed by a condition, such as
	/// `subset Positive of Int where { $_ > 0 }`.
	case subsetDeclaration(SubsetDeclaration)
	/// The name of a type with arguments in square brackets directly after
	/// it, as in `R[Int, 'a']`: the type the arguments select. The payload
	/// always has ``TypeConstraint/arguments`` and never says anything
	/// about definedness. Whether the type takes arguments at all is not
	/// known to the parser.
	case parameterizedType(TypeConstraint)
	/// `$?ROLE` or `::?ROLE`: the type object of the innermost role around
	/// the term; the payload is the name of that role as declared. When the
	/// role takes arguments, this is the role as the arguments in effect
	/// selected it.
	case currentRole(Name)
	/// `$?CLASS` or `::?CLASS` written in a role: the type object of the
	/// class the role is being added to, which differs from one use of the
	/// role to the next. The payload is the name of the innermost role
	/// around the term, as declared. In a class the same text is
	/// ``currentClass(_:)``.
	case composingClass(Name)
	/// `$?PACKAGE` or `::?PACKAGE`: the innermost package, module, class or
	/// role around the term, or the package of the whole program when there
	/// is none. In a role this is the role, not the class it is added to.
	case currentPackage
	/// A call of a method named together with the type to take it from, as
	/// in `$x.Foo::bar(1)`.
	case qualifiedMethodCall(QualifiedMethodCall)
	/// `CALLER::` with nothing looked up in it: what the code that called
	/// the routine around the term can see, as a value that can be handed
	/// on, for example to compile a text as if it stood at that call. The
	/// routine or method that the term belongs to says so in
	/// ``RoutineDeclaration/usesCallerContext``.
	case callerContext
}

/// A method call that names the type the method is taken from:
/// `$x.Foo::bar(1)`, `self.R::TWEAK()`.
///
/// The method is looked for in that type alone, not in the type of the
/// invocant, and is then called on the invocant. The parser checks neither
/// that the name stands for a type nor that the invocant inherits from it
/// or does it; both are found out when the call runs.
public struct QualifiedMethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The type written in front of the method name; it has no arguments
	/// and says nothing about definedness. Its range covers the name of
	/// the type alone.
	public var qualifier: TypeConstraint
	/// The name of the method, without the type.
	public var name: String
	/// The source covered by the name of the method.
	public var nameRange: SourceRange
	/// The arguments; the list is empty when none are written.
	public var arguments: ArgumentList

	/// Creates a qualified method call node.
	public init(invocant: Expr, qualifier: TypeConstraint, name: String, nameRange: SourceRange, arguments: ArgumentList) {
		self.invocant = invocant
		self.qualifier = qualifier
		self.name = name
		self.nameRange = nameRange
		self.arguments = arguments
	}
}

/// A sigil applied to an expression: what the expression gives is taken as
/// a single item (`$`), as something positional (`@`) or as something
/// associative (`%`).
public struct Contextualizer: Equatable, Sendable {
	/// The sigil; never ``Sigil/code``.
	public var sigil: Sigil
	/// What the sigil is applied to. For `@( … )` this is the
	/// ``ExprKind/parentheses(_:)`` node; for `@.x` and `%.x` it is the call
	/// of the method `x` on ``ExprKind/selfReference``.
	public var content: Expr

	/// Creates a contextualizer node.
	public init(sigil: Sigil, content: Expr) {
		self.sigil = sigil
		self.content = content
	}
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
	/// A block in braces: it is run where the string is built, and the value
	/// of its last statement is converted to a string. The block has a scope
	/// of its own like any other block.
	case block(Block)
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

	/// True when the name says which package the variable belongs to, as in
	/// `$GLOBAL::x`. Such a variable is not looked up lexically and needs no
	/// declaration: it is the variable of that package, made when first used.
	public var isQualified: Bool {
		return !isOperatorName && name.unicodeScalars.contains(":")
	}

	/// True when the name is that of the routine behind an operator, as in
	/// `&infix:<+>`: a category, a colon and the symbol in angle brackets,
	/// spelled the way ``OperatorEntry/routineName`` spells it. Such a
	/// variable is looked up like any routine named with its sigil; the
	/// colons in its name say nothing about packages.
	public var isOperatorName: Bool {
		return name.unicodeScalars.contains { $0 == "<" || $0 == "«" }
	}

	/// The parts of the name in front of the last `::`; empty for a name that is not qualified.
	public var packageParts: [String] {
		if isOperatorName {
			return []
		}
		var parts = Name.split(name)
		parts.removeLast()
		return parts
	}

	/// The name without the packages in front of it.
	public var baseName: String {
		if isOperatorName {
			return name
		}
		return Name.split(name).last ?? name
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

	/// Cuts a name at every `::`. A single colon, as in the name of a routine
	/// written `term:sym<x>`, does not separate parts.
	static func split(_ text: String) -> [String] {
		var parts: [String] = []
		var part = String.UnicodeScalarView()
		let scalars = Array(text.unicodeScalars)
		var index = 0
		while index < scalars.count {
			if scalars[index] == ":" && index + 1 < scalars.count && scalars[index + 1] == ":" {
				parts.append(String(part))
				part = String.UnicodeScalarView()
				index += 2
			} else {
				part.append(scalars[index])
				index += 1
			}
		}
		parts.append(String(part))
		return parts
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

/// A binding with `:=`: the target becomes another name for what the right
/// side gives, container included, instead of receiving a copy of the value.
///
/// This is a node of its own and not an ``Assignment`` of another kind: a
/// compiler that knew nothing of it would store a value where the program
/// asked for an alias. The right side is always a single value, whatever the
/// sigil of the target.
public struct Binding: Equatable, Sendable {
	/// The left side.
	public var target: Expr
	/// The right side.
	public var value: Expr
	/// The source covered by the `:=`.
	public var operatorRange: SourceRange

	/// Creates a binding node.
	public init(target: Expr, value: Expr, operatorRange: SourceRange) {
		self.target = target
		self.value = value
		self.operatorRange = operatorRange
	}
}

/// A pair whose key is a word of the source: `a => 1`, or one of the forms
/// that start with a colon.
///
/// The colon forms all come down to a key and a value: `:a(1)`, `:a<x>`,
/// `:a[1]` and `:a{…}` take the value from the brackets, `:a` has the value
/// `True` and `:!a` the value `False` (both as the named values of those
/// names), and `:$a` has the variable as its value and the name of the
/// variable as its key.
///
/// A pair with any other key (`'a' => 1`, `$k => 1`) is an infix `=>`. The
/// two are kept apart because only this form is a named argument when it
/// stands in an argument list.
public struct PairLiteral: Equatable, Sendable {
	/// The key: the word in front of the `=>` or after the colon.
	public var key: String
	/// The source covered by the key.
	public var keyRange: SourceRange
	/// The value.
	public var value: Expr

	/// Creates a pair node.
	public init(key: String, keyRange: SourceRange, value: Expr) {
		self.key = key
		self.keyRange = keyRange
		self.value = value
	}
}

/// Braces that compose a hash.
///
/// Braces are read as a block before what they hold decides that they are a
/// hash, so the compilation environment has opened and closed a scope for
/// them. That scope declares nothing.
public struct HashComposer: Equatable, Sendable {
	/// The list of pairs, keys and values; nil for empty braces.
	public var content: Expr?
	/// The scope the environment opened for the braces.
	public var scope: ScopeID

	/// Creates a hash composer node.
	public init(content: Expr?, scope: ScopeID) {
		self.content = content
		self.scope = scope
	}
}

/// One argument of a call.
///
/// Which of the three an argument is, is decided by how it is written, never
/// by its value: a pair held in a variable is passed by position.
public enum Argument: Equatable, Sendable {
	/// An argument passed by position.
	case positional(Expr)
	/// An argument passed by name: a pair with a word as its key that stands
	/// directly in the argument list.
	case named(NamedArgument)
	/// An argument written with `|` in front: what the value holds is passed
	/// in its place, the elements of something positional by position and
	/// the pairs of something associative by name.
	case flattened(Expr)
}

/// An argument passed by name.
public struct NamedArgument: Equatable, Sendable {
	/// The name.
	public var name: String
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The value.
	public var value: Expr

	/// Creates a named argument.
	public init(name: String, nameRange: SourceRange, value: Expr) {
		self.name = name
		self.nameRange = nameRange
		self.value = value
	}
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

/// A call of a method whose name is only known when the program runs: the
/// name is written as a quoted string, which may interpolate.
///
/// This is a node of its own and not a ``MethodCall`` with another kind of
/// name: a compiler that looked up the name while compiling has nothing to
/// look up here.
public struct IndirectMethodCall: Equatable, Sendable {
	/// The object the method is called on.
	public var invocant: Expr
	/// The quoted string that gives the name.
	public var name: Expr
	/// The arguments; this form always has parentheses.
	public var arguments: ArgumentList

	/// Creates an indirect method call node.
	public init(invocant: Expr, name: Expr, arguments: ArgumentList) {
		self.invocant = invocant
		self.name = name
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
	/// `:= value`: the variable is bound to what the expression gives.
	case bind(Expr)
}

/// A variable declaration.
public struct VariableDeclaration: Equatable, Sendable {
	/// The declarator.
	public var scope: DeclarationScope
	/// The type written between the declarator and the variable, if any, as in `my int $x`.
	public var type: TypeConstraint?
	/// The declared variable.
	public var variable: Variable
	/// The initializer, if any.
	public var initializer: Initializer?

	/// Creates a declaration node.
	public init(scope: DeclarationScope, type: TypeConstraint? = nil, variable: Variable, initializer: Initializer?) {
		self.scope = scope
		self.type = type
		self.variable = variable
		self.initializer = initializer
	}
}

/// The keywords that declare a package together with its block.
public enum PackageKeyword: String, Equatable, Sendable {
	/// A package that holds routines and variables.
	case module
	/// A package without anything of its own.
	case package
}

/// A package declared with the block that is its body.
///
/// The block runs once, where the declaration stands. Its scope is opened
/// with ``ScopeKind/package(_:)``, so the compilation environment knows which
/// package the `our` declarations inside belong to.
public struct PackageDeclaration: Equatable, Sendable {
	/// The keyword.
	public var keyword: PackageKeyword
	/// The declarator written in front of the keyword, or nil when there is
	/// none; the package is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The body.
	public var body: Block

	/// Creates a package declaration node.
	public init(keyword: PackageKeyword, scope: DeclarationScope?, name: Name, nameRange: SourceRange, body: Block) {
		self.keyword = keyword
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.body = body
	}
}

// MARK: - Classes

/// A class declared with the block that is its body.
///
/// The name is declared in the scope around the class as soon as it has
/// been read (``Declaration/type(_:)``), so the parents and the body can
/// name the class. The body is a block that runs once, where the
/// declaration stands; its scope is opened with ``ScopeKind/classBody(_:)``.
/// Among its statements, ``ExprKind/attributeDeclaration(_:)`` and
/// ``ExprKind/method(_:)`` without a declarator add to the class; every
/// other statement is ordinary code of the block (`my`, `my sub`, `our`).
/// The value of the term is the type object.
public struct ClassDeclaration: Equatable, Sendable {
	/// The declarator written in front of `class`, or nil when there is
	/// none; the class is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The parents written with `is`, in source order. Each names a type
	/// known where the class is declared, never the class itself, and none
	/// is listed twice. Empty for a class without `is`.
	public var parents: [TypeConstraint]
	/// The roles written with `does`, in source order, each with the
	/// arguments written after it, if any (`does R[Int]`). Each names a
	/// type known where the class is declared; whether that type is a role
	/// is not checked by the parser, and a role may be listed twice. Empty
	/// for a class without `does`.
	public var roles: [TypeConstraint]
	/// The body.
	public var body: Block
	/// True for a class declared with `grammar`: without a parent written
	/// with `is` it inherits from `Grammar`, not from `Any`.
	public var isGrammar: Bool

	/// Creates a class declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		parents: [TypeConstraint],
		roles: [TypeConstraint] = [],
		body: Block,
		isGrammar: Bool = false
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.parents = parents
		self.roles = roles
		self.body = body
		self.isGrammar = isGrammar
	}
}

// MARK: - Roles and subsets

/// A role declared with the block that is its body.
///
/// The name is declared in the scope around the role as soon as it has been
/// read (``Declaration/role(_:)``). Several roles may share a name as long
/// as they differ in their parameters: the arguments written after the name
/// where the role is used (`R[Int]`) choose among them the way the
/// arguments of a call choose among `multi` routines.
///
/// The parameters, the roles after `does` and the body share one lexical
/// scope, the one stored in ``body``, opened with ``ScopeKind/roleBody(_:)``
/// in front of the parameters. A parameter written `::T` makes `T` the name
/// of a type in that scope (``Declaration/typeCapture(_:)``).
///
/// The statements of the body mean what they mean in a class
/// (``ClassDeclaration``), with the role in the place of the class:
/// attributes and methods are added to the role, and from there to every
/// class the role is added to. The body runs once for every such class and
/// every set of arguments, with the parameters bound to the arguments and
/// ``ExprKind/composingClass(_:)`` standing for the class. The value of the
/// term is the type object of the role.
public struct RoleDeclaration: Equatable, Sendable {
	/// The declarator written in front of `role`, or nil when there is
	/// none; the role is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The parameters in square brackets after the name, or nil when none
	/// are written. `role R[] { … }` has a signature without parameters and
	/// means the same as no signature.
	public var signature: Signature?
	/// The roles written with `does`, in source order, each with the
	/// arguments written after it, if any. The arguments may name the
	/// parameters of this role (`role R[::T] does Q[T]`). Never the role
	/// itself.
	public var roles: [TypeConstraint]
	/// The body. Its scope was opened in front of the parameters and holds them as well.
	public var body: Block

	/// Creates a role declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		signature: Signature?,
		roles: [TypeConstraint],
		body: Block
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.roles = roles
		self.body = body
	}
}

/// A condition a value has to meet, written after `where`.
///
/// The expression runs with the value as its topic, and what it gives is
/// then matched against the value the way the right side of `~~` is: a
/// block or another routine is called with the value and has to give
/// something true, a type has to be the type of the value, a plain value
/// has to equal it, and `True` or `False` are the answer themselves.
/// So `where { $_ > 0 }`, `where $_ > 0`, `where Int` and `where 5` all
/// mean what they look like.
///
/// The expression has a scope of its own, opened with
/// ``ScopeKind/constraint``, whose topic is the value being checked. It
/// sees what is declared around it: for a parameter, the parameters in
/// front of it and the parameter itself, which is already bound when the
/// condition runs.
public struct WhereClause: Equatable, Sendable {
	/// The expression after `where`.
	public var expression: Expr
	/// The scope the environment opened for the expression.
	public var scope: ScopeID

	/// Creates a condition node.
	public init(expression: Expr, scope: ScopeID) {
		self.expression = expression
		self.scope = scope
	}
}

/// A type declared with `subset`: the values of another type that meet a condition.
///
/// The name is declared (``Declaration/type(_:)``) in the scope around the
/// declaration once all of it has been read, so the condition cannot name
/// the type it defines. The value of the term is the type object.
public struct SubsetDeclaration: Equatable, Sendable {
	/// The declarator written in front of `subset`, or nil when there is
	/// none; the type is then visible like an `our` declaration.
	public var scope: DeclarationScope?
	/// The name.
	public var name: Name
	/// The source covered by the name.
	public var nameRange: SourceRange
	/// The type written after `of`, whose values the new type narrows; nil
	/// when none is written, which means every value qualifies.
	public var baseType: TypeConstraint?
	/// The condition written after `where`; nil when none is written, which
	/// means every value of the base type qualifies.
	public var constraint: WhereClause?

	/// Creates a subset declaration node.
	public init(
		scope: DeclarationScope?,
		name: Name,
		nameRange: SourceRange,
		baseType: TypeConstraint?,
		constraint: WhereClause?
	) {
		self.scope = scope
		self.name = name
		self.nameRange = nameRange
		self.baseType = baseType
		self.constraint = constraint
	}
}

/// The value an attribute starts with, written after `=` in its declaration.
///
/// The expression runs once for every object that is built without a value
/// for the attribute, with that object as `self`; it sees the attributes
/// declared in front of it. It has a scope of its own, opened with
/// ``ScopeKind/attributeDefault``.
public struct AttributeDefault: Equatable, Sendable {
	/// The expression.
	public var expression: Expr
	/// The scope the environment opened for the expression.
	public var scope: ScopeID

	/// Creates a default value node.
	public init(expression: Expr, scope: ScopeID) {
		self.expression = expression
		self.scope = scope
	}
}

/// An attribute declared with `has` in the body of a class.
///
/// The attribute is reported to the environment (``Declaration/attribute(_:)``)
/// in the scope of the class body, before the default value is read.
public struct AttributeDeclaration: Equatable, Sendable {
	/// The type written between `has` and the variable, if any, as in `has int $!x`.
	public var type: TypeConstraint?
	/// The variable as written. Its twigil is ``Twigil/attribute`` for
	/// `$!x` and ``Twigil/accessor`` for `$.x`; either way the attribute
	/// itself is `$!x` (see ``storageName``).
	public var variable: Variable
	/// The default value, if one is written.
	public var defaultValue: AttributeDefault?

	/// Creates an attribute declaration node.
	public init(type: TypeConstraint?, variable: Variable, defaultValue: AttributeDefault?) {
		self.type = type
		self.variable = variable
		self.defaultValue = defaultValue
	}

	/// True for an attribute declared with a dot: the class gets a method
	/// of the attribute's name that gives its value.
	public var hasAccessor: Bool {
		return variable.twigil == .accessor
	}

	/// The attribute as methods of the class name it: sigil, `!` and name,
	/// whichever twigil the declaration used.
	public var storageName: String {
		return variable.sigil.rawValue + Twigil.attribute.rawValue + variable.name
	}
}

/// The keywords that declare a method.
public enum MethodKeyword: String, Equatable, Sendable {
	/// A method that the children of the class inherit.
	case method
	/// A method of this class alone: children do not inherit it.
	case submethod
}

/// A method declared with `method` or `submethod`, also after `multi` or `proto`.
///
/// The invocant, the parameters and the statements of the body share one
/// lexical scope, the one stored in ``body``, opened with
/// ``ScopeKind/method``. Inside it ``ExprKind/selfReference`` is the object
/// the method was called on. The body of a `proto` method written as `{*}`
/// is a block whose only statement is ``ExprKind/protoDispatch``.
public struct MethodDeclaration: Equatable, Sendable {
	/// `method` or `submethod`.
	public var keyword: MethodKeyword
	/// The declarator written in front, or nil when there is none. Without
	/// one, a named method is added to the class whose body it stands in.
	/// With `my` or `our` it is not added to any class: its name is declared
	/// like that of a routine (``Declaration/routine(_:)``) and it is called
	/// like one, with the invocant as the first argument.
	public var scope: DeclarationScope?
	/// Whether the method was declared with `multi` or `proto`.
	public var multiplicity: RoutineMultiplicity
	/// The name, or nil for an anonymous method. A long name such as
	/// `foo:bar<baz>` is one name, kept as written.
	public var name: String?
	/// The source covered by the name.
	public var nameRange: SourceRange?
	/// The signature, or nil when none is written. An invocant written in
	/// it is in ``Signature/invocant``, not among the parameters.
	public var signature: Signature?
	/// The body. Its scope was opened in front of the signature and holds
	/// the invocant and the parameters as well.
	public var body: Block
	/// The traits written between the signature and the body.
	public var traits: RoutineTraits
	/// True when `CALLER::` stands in the method: see
	/// ``RoutineDeclaration/usesCallerContext``.
	public var usesCallerContext: Bool

	/// True when `is default` is written after the signature: among `multi`
	/// candidates that fit a call equally well, this one is chosen.
	public var isDefault: Bool {
		get { return traits.contains(.default) }
		set {
			if newValue {
				traits.insert(.default)
			} else {
				traits.remove(.default)
			}
		}
	}

	/// Creates a method declaration node.
	public init(
		keyword: MethodKeyword,
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		name: String?,
		nameRange: SourceRange?,
		signature: Signature?,
		body: Block,
		traits: RoutineTraits = [],
		usesCallerContext: Bool = false
	) {
		self.keyword = keyword
		self.scope = scope
		self.multiplicity = multiplicity
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.body = body
		self.traits = traits
		self.usesCallerContext = usesCallerContext
	}
}

// MARK: - Lists, subscripts and invocations

/// A list of words in angle brackets.
///
/// The node carries the words as text. What a word stands for is decided by
/// the compiler: a word that reads as a number is both that number and its
/// text, any other word is a string, and a list of exactly one word is that
/// one value instead of a list.
public struct WordList: Equatable, Sendable {
	/// The words in source order, with `\\`, `\<` and `\>` already replaced.
	public var words: [String]

	/// Creates a word list node.
	public init(words: [String]) {
		self.words = words
	}
}

/// The brackets of a subscript.
public enum SubscriptKind: String, Equatable, Sendable {
	/// `[ ]`: elements by position.
	case positional
	/// `{ }` and `< >`: elements by key. With angle brackets the index is a
	/// ``WordList``, which stands for one key when it holds one word and for
	/// a list of keys otherwise.
	case associative
}

/// A subscript after an expression.
public struct Subscript: Equatable, Sendable {
	/// The expression that is subscripted.
	public var base: Expr
	/// The brackets used.
	public var kind: SubscriptKind
	/// What stands between the brackets; nil for empty brackets, which stand for all elements.
	public var index: Expr?
	/// The source covered by the brackets and what they hold.
	public var bracketRange: SourceRange
	/// The adverbs written directly after the brackets, in source order, as
	/// in `%h<a>:exists`. With an adverb the subscript does something other
	/// than give the element, so a compiler must not overlook them.
	public var adverbs: [PairLiteral]

	/// Creates a subscript node.
	public init(base: Expr, kind: SubscriptKind, index: Expr?, bracketRange: SourceRange, adverbs: [PairLiteral] = []) {
		self.base = base
		self.kind = kind
		self.index = index
		self.bracketRange = bracketRange
		self.adverbs = adverbs
	}
}

/// A block with parameters written after an arrow, used as a value.
///
/// The parameters are declared in the scope of the body, like those of the
/// block of a `for` loop. Unlike a block in bare braces, this one has no
/// topic of its own and takes exactly what its signature says.
public struct ArrowBlock: Equatable, Sendable {
	/// The parameters; empty for `-> { … }`, which takes no arguments.
	public var signature: Signature
	/// The body. Its scope holds the parameters.
	public var body: Block

	/// Creates an arrow block node.
	public init(signature: Signature, body: Block) {
		self.signature = signature
		self.body = body
	}
}

/// A call of the value of an expression: the callee is evaluated, then called.
public struct Invocation: Equatable, Sendable {
	/// The expression whose value is called.
	public var callee: Expr
	/// The arguments.
	public var arguments: ArgumentList

	/// Creates an invocation node.
	public init(callee: Expr, arguments: ArgumentList) {
		self.callee = callee
		self.arguments = arguments
	}
}

// MARK: - Routines

/// Whether a routine stands alone under its name or is one of several candidates.
public enum RoutineMultiplicity: String, Equatable, Sendable {
	/// The only routine of its name in its scope.
	case single
	/// One candidate of a name; the arguments of a call choose among the candidates.
	case multi
	/// The routine every call of a name with candidates goes through; where
	/// its body says ``ExprKind/protoDispatch``, the candidate is chosen and called.
	case proto
}

/// A routine declared with `sub`, or with `multi` or `proto` alone.
///
/// The parameters and the statements of the body share one lexical scope,
/// the one stored in ``body``. The body of a `proto` routine written as
/// `{*}`, with or without space around the star, is a block whose only
/// statement is ``ExprKind/protoDispatch``.
public struct RoutineDeclaration: Equatable, Sendable {
	/// The declarator written in front of `sub` or `multi`, or nil when there is
	/// none; a named routine is then visible in the enclosing block like a `my` variable.
	public var scope: DeclarationScope?
	/// Whether the routine was declared with `multi`.
	public var multiplicity: RoutineMultiplicity
	/// The name, or nil for an anonymous routine.
	public var name: Name?
	/// The source covered by the name.
	public var nameRange: SourceRange?
	/// The signature, or nil when none is written.
	public var signature: Signature?
	/// The body. Its scope was opened in front of the signature and holds the parameters as well.
	public var body: Block
	/// The traits written between the signature and the body.
	public var traits: RoutineTraits
	/// True when `CALLER::` (``ExprKind/callerContext``) stands in the
	/// routine: in its signature or its body, blocks nested in them
	/// included, but not in a routine or a method declared inside. A call
	/// of such a routine has to let it know what the calling code can see.
	public var usesCallerContext: Bool

	/// True when `is default` is written after the signature: among `multi`
	/// candidates that fit a call equally well, this one is chosen.
	public var isDefault: Bool {
		get { return traits.contains(.default) }
		set {
			if newValue {
				traits.insert(.default)
			} else {
				traits.remove(.default)
			}
		}
	}

	/// Creates a routine declaration node.
	public init(
		scope: DeclarationScope?,
		multiplicity: RoutineMultiplicity,
		name: Name?,
		nameRange: SourceRange?,
		signature: Signature?,
		body: Block,
		traits: RoutineTraits = [],
		usesCallerContext: Bool = false
	) {
		self.scope = scope
		self.multiplicity = multiplicity
		self.name = name
		self.nameRange = nameRange
		self.signature = signature
		self.body = body
		self.traits = traits
		self.usesCallerContext = usesCallerContext
	}
}

/// The traits of a routine or a method that the parser knows: each is
/// written as `is` and a word between the signature and the body, in any
/// order.
public struct RoutineTraits: OptionSet, Hashable, Sendable {
	/// The bits of the set.
	public let rawValue: UInt8

	/// Creates a set from its bits.
	public init(rawValue: UInt8) {
		self.rawValue = rawValue
	}

	/// `is default`: among `multi` candidates that fit a call equally
	/// well, this one is chosen.
	public static let `default` = RoutineTraits(rawValue: 1 << 0)
	/// `is export`: a program that loads the module the routine stands in
	/// gets the routine under its name.
	public static let export = RoutineTraits(rawValue: 1 << 1)
	/// `is test-assertion`: a test that fails inside the routine is
	/// reported at the line the routine was called from.
	public static let testAssertion = RoutineTraits(rawValue: 1 << 2)
	/// `is hidden-from-backtrace`: the routine is left out of the list of
	/// calls shown with an error.
	public static let hiddenFromBacktrace = RoutineTraits(rawValue: 1 << 3)

	/// The traits with the word each is written with, in the order they are described in.
	public static let words: [(trait: RoutineTraits, word: String)] = [
		(.default, "default"), (.export, "export"), (.testAssertion, "test-assertion"),
		(.hiddenFromBacktrace, "hidden-from-backtrace"),
	]
}

/// The parameters of a routine.
public struct Signature: Equatable, Sendable {
	/// The parameters in source order, without the invocant.
	public var parameters: [Parameter]
	/// The parameter written in front of a colon at the start of the
	/// signature of a method, as in `(Foo:D $self: $x)`: it receives the
	/// object the method is called on, and its type has to accept that
	/// object. It may lack a variable (`(Foo:D: $x)`). Nil when no invocant
	/// is written, and always nil outside of a method.
	public var invocant: Parameter? {
		get {
			return invocantStorage.first
		}
		set {
			invocantStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``invocant``: empty or one element. A parameter is a large
	/// value and a signature is part of many nodes that are copied by
	/// value, so the invocant is kept out of line.
	private var invocantStorage: [Parameter]
	/// The source covered by the signature, parentheses included; for the
	/// parameters after an arrow, which have none, the parameters alone.
	public var range: SourceRange

	/// Creates a signature node.
	public init(parameters: [Parameter], invocant: Parameter? = nil, range: SourceRange) {
		self.parameters = parameters
		self.invocantStorage = invocant.map { [$0] } ?? []
		self.range = range
	}
}

/// How a parameter receives its argument.
public enum ParameterKind: Equatable, Sendable {
	/// By position.
	case positional
	/// By name; the payload lists the names the argument may be passed
	/// under, in source order: one for `:$y` and `:y($z)`, more for `:a(:b($z))`.
	case named([String])
	/// All remaining positional arguments, or, with a hash variable, all
	/// remaining named arguments; ``Parameter/collectsNamed`` tells which.
	case slurpy(SlurpyKind)
	/// The whole remaining argument list as one value.
	case capture
}

/// The mark written directly after a parameter.
public enum ParameterMark: String, Equatable, Sendable {
	/// `?`: a call may leave the argument out.
	case optional = "?"
	/// `!`: a call has to pass the argument.
	case required = "!"
}

/// The types whose values are stored without an object around them.
public enum NativeType: String, Equatable, Sendable {
	/// A machine integer.
	case int
	/// A floating-point number.
	case num
	/// A string.
	case str
}

/// How a slurpy parameter treats the arguments it collects.
public enum SlurpyKind: String, Equatable, Sendable {
	/// `*`: lists among the arguments are flattened.
	case flattening = "*"
	/// `**`: the arguments are kept as they are.
	case unflattening = "**"
	/// `+`: a single argument is treated as the list of arguments.
	case singleArgument = "+"
}

/// A trait that changes how a parameter is bound.
public enum ParameterTrait: String, Equatable, Sendable {
	/// `is copy`: the routine gets a container of its own.
	case copy
	/// `is rw`: the routine gets the caller's container.
	case rw
	/// `is raw`: the argument is bound as it is.
	case raw
	/// `is readonly`: the default.
	case readonly
}

/// What a type constraint says about the value being defined, written
/// after the name of the type and a colon.
public enum TypeDefinedness: String, Equatable, Sendable {
	/// `:D`: only an instance, never a type object.
	case defined = "D"
	/// `:U`: only a type object.
	case undefined = "U"
	/// `:_`: either; the same as writing nothing.
	case any = "_"
}

/// The arguments written in square brackets directly after the name of a
/// type, as in `R[Int, 'a']`.
public struct TypeArguments: Equatable, Sendable {
	/// The arguments. They are ordinary expressions: the name of a type, a
	/// value, or a pair passed by name.
	public var list: ArgumentList
	/// The arguments as written, brackets included.
	public var text: String

	/// Creates a type arguments node.
	public init(list: ArgumentList, text: String) {
		self.list = list
		self.text = text
	}
}

/// A type a value has to be of.
public struct TypeConstraint: Equatable, Sendable {
	/// The name of the type.
	public var name: Name
	/// Holds ``arguments``: empty or one element. The node is copied by
	/// value all over the compiler, mostly without arguments, so they are
	/// kept out of line.
	private var argumentStorage: [TypeArguments]
	/// The source covered by the name and what is written after it.
	public var range: SourceRange
	/// What is written after the name about the value being defined, as in
	/// `Foo:D`; nil when nothing is written.
	public var definedness: TypeDefinedness?

	/// The arguments written in square brackets directly after the name, as
	/// in `R[Int]`; nil when none are written. With arguments the constraint
	/// stands for the type they select, not for the type the name alone
	/// stands for.
	public var arguments: TypeArguments? {
		get {
			return argumentStorage.first
		}
		set {
			argumentStorage = newValue.map { [$0] } ?? []
		}
	}

	/// Creates a type constraint node.
	public init(
		name: Name,
		arguments: TypeArguments? = nil,
		definedness: TypeDefinedness? = nil,
		range: SourceRange
	) {
		self.name = name
		self.argumentStorage = arguments.map { [$0] } ?? []
		self.definedness = definedness
		self.range = range
	}

	/// The constraint as written: the name, the arguments in their
	/// brackets when there are any, then a colon and the letter when one
	/// is written.
	public var text: String {
		return name.text + (arguments?.text ?? "") + (definedness.map { ":" + $0.rawValue } ?? "")
	}

	/// The native type the name stands for, or nil for a type of objects.
	public var native: NativeType? {
		return name.parts.count == 1 ? NativeType(rawValue: name.parts[0]) : nil
	}
}

/// The name a parameter gives to the type of its argument, written after `::`.
public struct TypeCapture: Equatable, Sendable {
	/// The name, without the colons.
	public var name: Name
	/// The source covered by the colons and the name.
	public var range: SourceRange

	/// Creates a type capture node.
	public init(name: Name, range: SourceRange) {
		self.name = name
		self.range = range
	}
}

/// One parameter of a signature.
///
/// The node says everything about the parameter that a call has to know.
/// The variable carries the rest: its sigil tells what the argument has to
/// be, and the twigil `*` makes the parameter a dynamic variable of the
/// routine, which the routines it calls can see.
public struct Parameter: Equatable, Sendable {
	/// How the parameter receives its argument.
	public var kind: ParameterKind
	/// The type written in front of the variable, if any.
	public var type: TypeConstraint?
	/// The variable the argument is bound to, or nil for a parameter without a name.
	public var variable: Variable?
	/// The mark written after the parameter, or nil when there is none.
	/// ``isOptional`` already takes it into account.
	public var mark: ParameterMark?
	/// True when a call may leave the argument out: a positional parameter
	/// with `?` or a default value, and a named parameter without `!`.
	/// False for a parameter that collects arguments, which is never missing.
	public var isOptional: Bool
	/// True for a parameter written as a literal value; see ``constraints``.
	public var isLiteral: Bool
	/// The value used when the argument is left out. The expression belongs
	/// to the scope of the routine; it sees the parameters in front of it and
	/// its own, which has no value yet, and it runs only when it is needed.
	public var defaultValue: Expr?
	/// The traits, in source order.
	public var traits: [ParameterTrait]
	/// The conditions written after `where`, in source order; the argument
	/// has to meet all of them, after it has passed the type. Each sees the
	/// parameters in front of this one and this one itself.
	///
	/// A parameter written as a literal value, as in `multi f(0)`, is a
	/// parameter without a variable whose ``type`` is the type of the
	/// literal (`Int`, `Rat`, `Num` or `Str`) and whose first condition is
	/// the literal itself; ``isLiteral`` tells it apart.
	public var constraints: [WhereClause]
	/// The name written after `::` in front of the variable or in place of
	/// it, as in `::T` and `::T $x`: from here to the end of the scope the
	/// name stands for the type of the argument, or for the argument itself
	/// when that is a type object. Only the parameters of a role have one.
	public var typeCapture: TypeCapture? {
		get {
			return typeCaptureStorage.first
		}
		set {
			typeCaptureStorage = newValue.map { [$0] } ?? []
		}
	}
	/// Holds ``typeCapture``: empty or one element; kept out of line
	/// because few parameters have one.
	private var typeCaptureStorage: [TypeCapture]
	/// The source covered by the parameter.
	public var range: SourceRange

	/// Creates a parameter node.
	public init(
		kind: ParameterKind,
		type: TypeConstraint?,
		variable: Variable?,
		mark: ParameterMark? = nil,
		isOptional: Bool = false,
		defaultValue: Expr? = nil,
		traits: [ParameterTrait] = [],
		constraints: [WhereClause] = [],
		isLiteral: Bool = false,
		typeCapture: TypeCapture? = nil,
		range: SourceRange
	) {
		self.kind = kind
		self.type = type
		self.variable = variable
		self.mark = mark
		self.isOptional = isOptional
		self.defaultValue = defaultValue
		self.traits = traits
		self.constraints = constraints
		self.isLiteral = isLiteral
		self.typeCaptureStorage = typeCapture.map { [$0] } ?? []
		self.range = range
	}

	/// True for a parameter that takes all the named arguments no other
	/// parameter asked for: a slurpy one with a hash variable.
	public var collectsNamed: Bool {
		if case .slurpy = kind {
			return variable?.sigil == .hash
		}
		return false
	}

	/// True for a parameter that takes all the positional arguments that
	/// are left: a slurpy one with any other variable.
	public var collectsPositional: Bool {
		if case .slurpy = kind {
			return variable?.sigil != .hash
		}
		return false
	}
}

// MARK: - Statement prefixes

/// The keywords that govern the block or statement after them.
public enum StatementPrefixKeyword: String, Equatable, Sendable {
	/// Runs what follows and catches an exception it throws.
	case `try`
	/// Runs the block when the program ends.
	case end = "END"
	/// Runs what follows while the program is being compiled, as soon as
	/// it has been parsed; the value it gave then is the value of the term.
	case begin = "BEGIN"
	/// Runs what follows once, before the first statement of the program;
	/// the value it gave then is the value of the term.
	case initial = "INIT"
	/// The value of the term is the sequence of the values that what
	/// follows hands over with `take`, each computed only when it is asked
	/// for. `take` is an ordinary routine call (``ExprKind/call(_:)``): it
	/// may stand in the block or statement itself or in any routine called
	/// from there.
	case gather
}

/// What a statement prefix governs.
public enum StatementPrefixBody: Equatable, Sendable {
	/// A block.
	case block(Block)
	/// A statement without a block of its own; it runs to the end of the enclosing statement.
	case statement(Statement)
}

/// A statement prefix with what it governs. The construct is a term: it has a value.
public struct StatementPrefix: Equatable, Sendable {
	/// The keyword.
	public var keyword: StatementPrefixKeyword
	/// The block or statement after the keyword.
	public var body: StatementPrefixBody
	/// The source covered by the keyword.
	public var keywordRange: SourceRange
	/// For `BEGIN`: what the compilation environment answered when the
	/// parser handed it the construct to run. It names the value the term
	/// stands for. Nil for every other keyword, and for `BEGIN` when the
	/// environment runs no code.
	public var compileTimeValue: CompileTimeValueID?

	/// Creates a statement prefix node.
	public init(
		keyword: StatementPrefixKeyword,
		body: StatementPrefixBody,
		keywordRange: SourceRange,
		compileTimeValue: CompileTimeValueID? = nil
	) {
		self.keyword = keyword
		self.body = body
		self.keywordRange = keywordRange
		self.compileTimeValue = compileTimeValue
	}
}
