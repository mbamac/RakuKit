// The Whatever star as an operand: `* + 1`, `*.so`, `* === True`.
//
// An operator applied to a star is not applied at all: the expression is a
// routine that takes one argument for every star and applies the operator
// to them when it is called. An operand that is such a routine already is
// taken in the same way, so `*.abs + *.abs` is one routine of two
// arguments. A few operators keep the star as the value it is (`1 .. *`,
// `'a' xx *`), or keep a routine as a value (`a => *.so`).
//
// The expression parser builds its tree without regard to stars; when an
// expression is complete, the tree is rewritten here, bottom-up.

extension Parser {
	/// What an operator takes over from its operands instead of applying itself.
	struct WhateverPolicy {
		/// A star among the operands becomes a parameter.
		var takesStar: Bool
		/// A routine made from stars among the operands is merged.
		var takesCode: Bool

		static let both = WhateverPolicy(takesStar: true, takesCode: true)
		static let neither = WhateverPolicy(takesStar: false, takesCode: false)
		static let starOnly = WhateverPolicy(takesStar: true, takesCode: false)
		static let codeOnly = WhateverPolicy(takesStar: false, takesCode: true)
	}

	/// Infix operators for which a star and a routine are plain values:
	/// those that do not compute all their operands, those that build
	/// lists, sequences and pairs, and assignment.
	static let whateverOpaqueInfixes: Set<String> = [
		",", "=", ":=", "::=", "=>", "...", "...^", "^...", "^...^", "&&", "||", "//", "^^", "and", "or", "xor",
		"andthen", "notandthen", "orelse", "minmax", "==>", "<==", "==>>", "<<==", "ff", "^ff", "ff^",
		"^ff^", "fff", "^fff", "fff^", "^fff^", "⚛=", "⚛+=", "⚛-=", "⚛−=",
	]

	/// Infix operators for which a star is a value (the end of a range, a
	/// count without limit) but a routine among the operands is merged.
	static let whateverStarKeepingInfixes: Set<String> = ["..", "^..", "..^", "^..^", "xx"]

	/// Infix operators that turn a star into a parameter but take a
	/// routine as the value it is.
	static let whateverCodeKeepingInfixes: Set<String> = ["~~", "o"]

	/// Prefix operators that apply to a container, not to a value.
	static let whateverOpaquePrefixes: Set<String> = ["temp", "let"]

	/// What the rewriting of one expression found that only the parser
	/// can report. A reference, so that the rewriting hands it down
	/// without handing it back.
	final class WhateverIssues {
		/// Where an operator stands that has two stars written together
		/// (`**`) among its operands next to another star or routine.
		var mixedHyperAt: Int? = nil

		/// Whether two stars written together are taken over by the
		/// operators around them; otherwise they stay the value they are.
		let takesHyper: Bool

		/// Tells when the stack is nearly used up. The rewriting goes down
		/// a row of operators one call per operator and cannot throw: it
		/// then leaves the rest as it is, and the parser reports.
		let watch: NestingWatch?

		init(takesHyper: Bool, watch: NestingWatch?) {
			self.takesHyper = takesHyper
			self.watch = watch
		}
	}

	/// The routine of the library that makes the routine an operator
	/// applied to two stars written together stands for: called with code
	/// of one argument, it gives a routine that takes any number of
	/// arguments and applies the code to each of them.
	static let hyperWhateverRoutineName = "HYPERWHATEVER-CODE"

	/// Rewrites a complete expression in which two stars written together
	/// stand, and reports them mixed with other stars under one operator.
	@inline(never)
	mutating func curryingHyperWhatever(_ expression: Expr) throws -> Expr {
		sawHyperWhatever = false
		let issues = WhateverIssues(takesHyper: true, watch: nesting)
		let rewritten = Parser.curryingWhatever(expression, issues)
		if let position = issues.mixedHyperAt {
			throw makeError(
				.custom(
					typeName: "X::HyperWhatever::Multiple", fields: [],
					message: "Multiple HyperWhatevers and Whatevers may not be used together"),
				at: position)
		}
		return rewritten
	}

	static func whateverPolicy(ofInfix reference: OperatorReference) -> WhateverPolicy {
		return whateverPolicy(ofInfixSymbol: reference.canonicalSymbol)
	}

	static func whateverPolicy(ofInfixSymbol symbol: String) -> WhateverPolicy {
		if whateverOpaqueInfixes.contains(symbol) {
			return .neither
		}
		if whateverStarKeepingInfixes.contains(symbol) {
			return .codeOnly
		}
		if whateverCodeKeepingInfixes.contains(symbol) {
			return .starOnly
		}
		return .both
	}

	/// Rewrites a complete expression so that every operator applied to a
	/// star, or to a routine made from stars, is part of such a routine.
	///
	/// Only the nodes the expression parser builds from operators are
	/// looked into. A term is left as it is: what stands in parentheses,
	/// in an argument list or in a block was rewritten when it was parsed.
	/// - Parameter issues: Takes what only the parser can report, and says
	///   whether two stars written together are taken over; without it
	///   they stay the value they are, and nothing watches the stack.
	static func curryingWhatever(_ expression: Expr, _ issues: WhateverIssues? = nil) -> Expr {
		if let watch = issues?.watch, watch.refusesWalk() {
			return expression
		}
		let range = expression.range
		switch expression.kind {
		case .prefix(let reference, let operand):
			let policy: WhateverPolicy = whateverOpaquePrefixes.contains(reference.canonicalSymbol) ? .neither : .both
			return curried([operand], policy, range: range, issues: issues) {
				Expr(kind: .prefix(reference, $0[0]), range: range)
			}
		case .postfix(let reference, let operand):
			return curried([operand], .both, range: range, issues: issues) {
				Expr(kind: .postfix(reference, $0[0]), range: range)
			}
		case .infix(let reference, let left, let right):
			// `(* > 1) xx 3` repeats the routine in the parentheses as the
			// value it is; without them (`*.abs xx 2`) the routine is merged.
			let keepsGroupedCode = reference.canonicalSymbol == "xx"
			return curried(
				[left, right], whateverPolicy(ofInfix: reference), range: range, keepsGroupedCode: keepsGroupedCode,
				issues: issues
			) {
				Expr(kind: .infix(reference, $0[0], $0[1]), range: range)
			}
		case .listInfix(let reference, let operands):
			return curried(operands, whateverPolicy(ofInfix: reference), range: range, issues: issues) {
				Expr(kind: .listInfix(reference, $0), range: range)
			}
		case .chain(let chain):
			// One smartmatch in the chain keeps routines as values for all of it.
			let matches = chain.operators.contains { $0.canonicalSymbol == "~~" || $0.canonicalSymbol == "!~~" }
			if matches, chain.operators.count > 1, let split = splitAfterCodeMatch(chain, range: range, issues: issues) {
				return curryingWhatever(split, issues)
			}
			return curried(chain.operands, matches ? .starOnly : .both, range: range, issues: issues) {
				Expr(kind: .chain(Chain(operands: $0, operators: chain.operators)), range: range)
			}
		case .methodCall(let call) where call.arguments.arguments.isEmpty && whateverOpaqueMethods.contains(call.name):
			return askingAboutWhatever(call, range: range, issues: issues)
		case .methodCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .methodCall(call), range: range)
			}
		case .metaMethodCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .metaMethodCall(call), range: range)
			}
		case .indirectMethodCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .indirectMethodCall(call), range: range)
			}
		case .qualifiedMethodCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .qualifiedMethodCall(call), range: range)
			}
		case .subscripted(var node):
			return curried([node.base], .both, range: range, issues: issues) {
				node.base = $0[0]
				return Expr(kind: .subscripted(node), range: range)
			}
		case .dimensionSubscript(var node):
			// Only what is subscripted is taken over; a star that is a
			// dimension stays the value it is.
			return curried([node.base], .both, range: range, issues: issues) {
				node.base = $0[0]
				return Expr(kind: .dimensionSubscript(node), range: range)
			}
		case .pair(var pair):
			pair.value = curryingWhatever(pair.value, issues)
			return Expr(kind: .pair(pair), range: range)
		case .ternary(var ternary):
			ternary.condition = curryingWhatever(ternary.condition, issues)
			ternary.whenTrue = curryingWhatever(ternary.whenTrue, issues)
			ternary.whenFalse = curryingWhatever(ternary.whenFalse, issues)
			return Expr(kind: .ternary(ternary), range: range)
		case .assignment(var assignment):
			assignment.target = curryingWhatever(assignment.target, issues)
			assignment.value = curryingWhatever(assignment.value, issues)
			return Expr(kind: .assignment(assignment), range: range)
		case .compoundAssignment(let assignment):
			return curryingCompoundAssignment(assignment, range: range, issues: issues)
		case .binding(var binding):
			binding.target = curryingWhatever(binding.target, issues)
			binding.value = curryingWhatever(binding.value, issues)
			return Expr(kind: .binding(binding), range: range)
		case .invocation(let invocation) where invocation.hasInvocantArgument:
			return curryingInvocantInvocation(invocation, range: range, issues: issues)
		case .invocation(var invocation):
			if let applied = curryingMetaoperator(invocation, range: range, issues: issues) {
				return applied
			}
			invocation.callee = curryingWhatever(invocation.callee, issues)
			return Expr(kind: .invocation(invocation), range: range)
		case .call(let call) where call.name.text == chainRoutineName:
			return curryingMetaChain(call, range: range, issues: issues)
		case .call(let call) where call.hasInvocantArgument:
			return curryingInvocantCall(call, range: range, issues: issues)
		case .methodCallAssignment(var call):
			call.invocant = curryingWhatever(call.invocant, issues)
			return Expr(kind: .methodCallAssignment(call), range: range)
		case .dispatchCall, .privateMethodCall:
			return curryingMarkedMethodCall(expression, issues)
		default:
			return expression
		}
	}

	/// A method call with a mark (`*.?m`, `*!m`): what it is called on is
	/// taken over, like the invocant of any other method call.
	///
	/// A function of its own, so that the closures do not lie in the
	/// frame of the walk above.
	@inline(never)
	private static func curryingMarkedMethodCall(_ expression: Expr, _ issues: WhateverIssues?) -> Expr {
		let range = expression.range
		switch expression.kind {
		case .dispatchCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .dispatchCall(call), range: range)
			}
		case .privateMethodCall(var call):
			return curried([call.invocant], .both, range: range, issues: issues) {
				call.invocant = $0[0]
				return Expr(kind: .privateMethodCall(call), range: range)
			}
		default:
			return expression
		}
	}

	/// Methods that ask about the object itself and not about its value:
	/// called without arguments, they see a star and a routine made from
	/// stars as the objects they are, so `*.WHAT` is the type of the star
	/// and `(* + 1).WHAT` the type of the routine.
	static let whateverOpaqueMethods: Set<String> = ["WHAT", "HOW", "WHO", "VAR", "WHERE", "DEFINITE", "REPR"]

	/// A method that asks about the object itself: only what stands in
	/// front of it is rewritten, and the call is applied to the result.
	@inline(never)
	private static func askingAboutWhatever(_ call: MethodCall, range: SourceRange, issues: WhateverIssues?) -> Expr {
		var applied = call
		applied.invocant = curryingWhatever(call.invocant, issues)
		return Expr(kind: .methodCall(applied), range: range)
	}

	/// An operator joined with `=` (`* *= 2`, `$x += *`): it takes over
	/// from both sides what the operator in front of the `=` takes over,
	/// so a star on the left is a parameter that the routine assigns to,
	/// and the argument has to be a container. An operator that keeps a
	/// star as a value keeps it here too (`* //= 2`, `* ||= 2`). The comma
	/// is the exception: alone it builds a list of the values as they
	/// are, joined with `=` it makes a routine.
	@inline(never)
	private static func curryingCompoundAssignment(
		_ assignment: CompoundAssignment, range: SourceRange, issues: WhateverIssues?
	) -> Expr {
		let symbol = assignment.baseOperator.canonicalSymbol
		let policy: WhateverPolicy = symbol == "," ? .both : whateverPolicy(ofInfixSymbol: symbol)
		return curried([assignment.target, assignment.value], policy, range: range, issues: issues) {
			var applied = assignment
			applied.target = $0[0]
			applied.value = $0[1]
			return Expr(kind: .compoundAssignment(applied), range: range)
		}
	}

	/// A routine called like a method (`*.&f(1)`): the term in front of
	/// the name is taken over like the invocant of a method. The
	/// arguments in the parentheses stay the values they are.
	@inline(never)
	private static func curryingInvocantCall(_ call: Call, range: SourceRange, issues: WhateverIssues?) -> Expr {
		guard case .positional(let invocant)? = call.arguments.arguments.first else {
			return Expr(kind: .call(call), range: range)
		}
		return curried([invocant], .both, range: range, issues: issues) {
			var applied = call
			applied.arguments.arguments[0] = .positional($0[0])
			return Expr(kind: .call(applied), range: range)
		}
	}

	/// Code called like a method (`*.&{ … }(1)`, `*.&(&f)`): the term in
	/// front of the code is taken over like the invocant of a method.
	/// The code itself and the arguments in the parentheses stay the
	/// values they are, so `*.&(*.tc)` has one parameter.
	@inline(never)
	private static func curryingInvocantInvocation(
		_ invocation: Invocation, range: SourceRange, issues: WhateverIssues?
	) -> Expr {
		guard case .positional(let invocant)? = invocation.arguments.arguments.first else {
			return Expr(kind: .invocation(invocation), range: range)
		}
		return curried([invocant], .both, range: range, issues: issues) {
			var applied = invocation
			applied.arguments.arguments[0] = .positional($0[0])
			return Expr(kind: .invocation(applied), range: range)
		}
	}

	/// The routines of the library whose result, called with operands,
	/// is an operator applied to them like any other: a star among the
	/// operands becomes a parameter.
	static let curriedMetaoperatorMakers: Set<String> = [negatingRoutineName, reversingRoutineName, hyperRoutineName]

	/// What a metaoperator takes over from its operands, told from the
	/// call of the library routine that makes its routine.
	///
	/// A cross and a zip take over what the operator underneath takes
	/// over in full, and nothing when that operator keeps a star or a
	/// routine as a value: `1 X+ *` is a routine, `1 Xxx *` and `1 X~~ *`
	/// are lists. A comma and a pair arrow underneath build one element
	/// of the list from a value each, so there a star is a parameter.
	/// - Returns: Nil when the call makes no metaoperator.
	@inline(never)
	private static func whateverPolicy(ofMetaoperatorFrom maker: Call) -> WhateverPolicy? {
		if curriedMetaoperatorMakers.contains(maker.name.text) {
			return .both
		}
		if maker.name.text == assigningRoutineName {
			// An operator joined with `=` that is written as a call of the
			// library (`* ,= 1`, `* R-= 3`) takes over what the node of
			// such an operator does: what the operator underneath takes
			// over, and everything when that is the comma or is itself
			// made by a metaoperator.
			let prefix = "infix:"
			guard case .positional(let inner)? = maker.arguments.arguments.first,
				case .variable(let variable) = inner.kind, variable.sigil == .code,
				variable.name.hasPrefix(prefix), variable.name.count > prefix.count + 2
			else {
				return .both
			}
			let symbol = String(variable.name.dropFirst(prefix.count + 1).dropLast())
			return symbol == "," ? .both : whateverPolicy(ofInfixSymbol: symbol)
		}
		guard maker.name.text == crossRoutineName || maker.name.text == zipRoutineName else {
			return nil
		}
		var layer = maker
		while true {
			guard case .positional(let inner)? = layer.arguments.arguments.first else {
				return .neither
			}
			switch inner.kind {
			case .variable(let variable) where variable.sigil == .code:
				let prefix = "infix:"
				guard variable.name.hasPrefix(prefix), variable.name.count > prefix.count + 2 else {
					// A routine of the program used as an operator.
					return .both
				}
				// The symbol stands in one pair of brackets after the category.
				let symbol = String(variable.name.dropFirst(prefix.count + 1).dropLast())
				if symbol == "," || symbol == "=>" {
					return .both
				}
				let policy = whateverPolicy(ofInfixSymbol: symbol)
				return policy.takesStar && policy.takesCode ? .both : .neither
			case .call(let call):
				// The next layer; the routine named by a symbol for operands
				// written out as code has no routine for a first argument.
				layer = call
			default:
				return .neither
			}
		}
	}

	/// Rewrites a metaoperator applied to operands, as in `* !eq 'a'`.
	///
	/// The routine of a metaoperator called by its name, as in
	/// `&infix:<R+>(*, 42)`, is a call like any other: its arguments are
	/// values. Such a call has its callee in front of the arguments; an
	/// operator stands behind its first operand.
	/// - Returns: The rewritten call, or nil when the node is the call
	///   of anything else.
	@inline(never)
	private static func curryingMetaoperator(_ invocation: Invocation, range: SourceRange, issues: WhateverIssues?) -> Expr? {
		guard case .call(let maker) = invocation.callee.kind, let policy = whateverPolicy(ofMetaoperatorFrom: maker) else {
			return nil
		}
		var operands: [Expr] = []
		for argument in invocation.arguments.arguments {
			guard case .positional(let operand) = argument else {
				return nil
			}
			operands.append(operand)
		}
		// A reversing metaoperator has its operands the other way round here.
		guard let leftmost = operands.map({ $0.range.lowerBound }).min(), invocation.callee.range.lowerBound > leftmost
		else {
			return nil
		}
		return curried(operands, policy, range: range, issues: issues) { rewritten in
			var node = invocation
			node.arguments.arguments = rewritten.map { Argument.positional($0) }
			return Expr(kind: .invocation(node), range: range)
		}
	}

	/// Rewrites a comparison written out as a call of the library routine
	/// that compares neighbours: its operands are every other argument,
	/// with the routines of the operators between them.
	@inline(never)
	private static func curryingMetaChain(_ call: Call, range: SourceRange, issues: WhateverIssues?) -> Expr {
		var operands: [Expr] = []
		for (index, argument) in call.arguments.arguments.enumerated() where index % 2 == 0 {
			guard case .positional(let operand) = argument else {
				return Expr(kind: .call(call), range: range)
			}
			operands.append(operand)
		}
		return curried(operands, .both, range: range, issues: issues) { rewritten in
			var node = call
			for (index, operand) in rewritten.enumerated() {
				node.arguments.arguments[index * 2] = .positional(operand)
			}
			return Expr(kind: .call(node), range: range)
		}
	}

	/// Splits a comparison chain behind a smartmatch against a routine
	/// made from stars, as in `"foo" ~~ *.chars == 3`: such a match is
	/// complete where it stands, and what follows it compares the truth
	/// value it gave, so the chain reads `("foo" ~~ *.chars) == 3`. A
	/// routine in a variable is no such case: the chain stays one chain.
	/// - Returns: The chain that starts with the match in parentheses, or
	///   nil when no smartmatch of the chain but the last has such a
	///   routine on its right.
	@inline(never)
	private static func splitAfterCodeMatch(_ chain: Chain, range: SourceRange, issues: WhateverIssues?) -> Expr? {
		for index in 0..<(chain.operators.count - 1) {
			let symbol = chain.operators[index].canonicalSymbol
			guard symbol == "~~" || symbol == "!~~", index + 1 < chain.operands.count,
				whateverCode(in: curryingWhatever(chain.operands[index + 1], issues)) != nil
			else {
				continue
			}
			let headOperands = Array(chain.operands[0...(index + 1)])
			var headRange = headOperands[0].range
			for operand in headOperands {
				headRange = headRange.union(operand.range)
			}
			let headChain = Chain(operands: headOperands, operators: Array(chain.operators[0...index]))
			let head = curryingWhatever(Expr(kind: .chain(headChain), range: headRange), issues)
			let group = Expr(kind: .parentheses([Statement(kind: .expression(head), range: headRange)]), range: headRange)
			let tail = Chain(
				operands: [group] + Array(chain.operands[(index + 2)...]),
				operators: Array(chain.operators[(index + 1)...]))
			return Expr(kind: .chain(tail), range: range)
		}
		return nil
	}

	/// Rewrites the operands of one operator and, when the operator takes
	/// any of them over, wraps the application in a routine.
	/// - Parameters:
	///   - operands: The operands in source order.
	///   - keepsGroupedCode: A routine made from stars that stands in
	///     parentheses is a plain value for the operator; only one written
	///     without them is merged.
	///   - issues: Takes what only the parser can report. Without it two
	///     stars written together are a plain value for every operator.
	///   - rebuild: Builds the application from the operands it is given.
	private static func curried(
		_ operands: [Expr],
		_ policy: WhateverPolicy,
		range: SourceRange,
		keepsGroupedCode: Bool = false,
		issues: WhateverIssues?,
		rebuild: ([Expr]) -> Expr
	) -> Expr {
		var parameterCount = 0
		var hyperCount = 0
		var rewritten: [Expr] = []
		for operand in operands {
			let inner = curryingWhatever(operand, issues)
			var isGrouped = false
			if keepsGroupedCode, case .parentheses = inner.kind {
				isGrouped = true
			}
			if policy.takesStar, case .term("*") = inner.kind {
				rewritten.append(Expr(kind: .whateverParameter(parameterCount), range: inner.range))
				parameterCount += 1
			} else if policy.takesStar, issues?.takesHyper == true, case .term("**") = inner.kind {
				// Two stars written together stand for every argument in
				// turn: the operator is applied to one argument at a time.
				rewritten.append(Expr(kind: .whateverParameter(parameterCount), range: inner.range))
				parameterCount += 1
				hyperCount += 1
			} else if policy.takesCode, !isGrouped, let code = whateverCode(in: inner), code.parameterCount > 0 {
				// Code without parameters is an operand written out to be
				// computed later, not a routine made from stars.
				rewritten.append(renumbered(code.body, by: parameterCount))
				parameterCount += code.parameterCount
			} else {
				rewritten.append(inner)
			}
		}
		let application = rebuild(rewritten)
		guard parameterCount > 0 else {
			return application
		}
		let code = Expr(kind: .whateverCode(WhateverCode(body: application, parameterCount: parameterCount)), range: range)
		guard hyperCount > 0 else {
			return code
		}
		if parameterCount > 1, let issues, issues.mixedHyperAt == nil {
			issues.mixedHyperAt = range.lowerBound
		}
		// The routine the library makes is a plain value: no operator
		// around it takes it over.
		return libraryCall(hyperWhateverRoutineName, [.positional(code)], range: range)
	}

	/// The routine an operand is, when it is one made from stars: as it
	/// stands, or alone in parentheses.
	private static func whateverCode(in operand: Expr) -> WhateverCode? {
		switch operand.kind {
		case .whateverCode(let code):
			return code
		case .parentheses(let statements):
			guard statements.count == 1, statements[0].labels.isEmpty, case .expression(let inner) = statements[0].kind,
				case .whateverCode(let code) = inner.kind
			else {
				return nil
			}
			return code
		default:
			return nil
		}
	}

	/// The body of a routine with its parameters numbered from `offset` on.
	/// Parameters stand only where an operator took them over, so only
	/// those places are looked into.
	private static func renumbered(_ expression: Expr, by offset: Int) -> Expr {
		guard offset > 0 else {
			return expression
		}
		let range = expression.range
		switch expression.kind {
		case .whateverParameter(let index):
			return Expr(kind: .whateverParameter(index + offset), range: range)
		case .prefix(let reference, let operand):
			return Expr(kind: .prefix(reference, renumbered(operand, by: offset)), range: range)
		case .postfix(let reference, let operand):
			return Expr(kind: .postfix(reference, renumbered(operand, by: offset)), range: range)
		case .infix(let reference, let left, let right):
			return Expr(
				kind: .infix(reference, renumbered(left, by: offset), renumbered(right, by: offset)), range: range)
		case .listInfix(let reference, let operands):
			return Expr(kind: .listInfix(reference, operands.map { renumbered($0, by: offset) }), range: range)
		case .chain(var chain):
			chain.operands = chain.operands.map { renumbered($0, by: offset) }
			return Expr(kind: .chain(chain), range: range)
		case .methodCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .methodCall(call), range: range)
		case .metaMethodCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .metaMethodCall(call), range: range)
		case .indirectMethodCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .indirectMethodCall(call), range: range)
		case .qualifiedMethodCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .qualifiedMethodCall(call), range: range)
		case .dispatchCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .dispatchCall(call), range: range)
		case .privateMethodCall(var call):
			call.invocant = renumbered(call.invocant, by: offset)
			return Expr(kind: .privateMethodCall(call), range: range)
		case .subscripted(var node):
			node.base = renumbered(node.base, by: offset)
			return Expr(kind: .subscripted(node), range: range)
		case .dimensionSubscript(var node):
			node.base = renumbered(node.base, by: offset)
			return Expr(kind: .dimensionSubscript(node), range: range)
		case .compoundAssignment(var assignment):
			assignment.target = renumbered(assignment.target, by: offset)
			assignment.value = renumbered(assignment.value, by: offset)
			return Expr(kind: .compoundAssignment(assignment), range: range)
		case .invocation(var invocation):
			// A metaoperator applied to operands, or a routine that was called.
			invocation.callee = renumbered(invocation.callee, by: offset)
			invocation.arguments.arguments = renumbered(invocation.arguments.arguments, by: offset)
			return Expr(kind: .invocation(invocation), range: range)
		case .call(var call) where call.name.text == chainRoutineName:
			call.arguments.arguments = renumbered(call.arguments.arguments, by: offset)
			return Expr(kind: .call(call), range: range)
		case .call(var call) where call.hasInvocantArgument:
			// Only the term in front of the name can hold a parameter.
			if case .positional(let invocant)? = call.arguments.arguments.first {
				call.arguments.arguments[0] = .positional(renumbered(invocant, by: offset))
			}
			return Expr(kind: .call(call), range: range)
		default:
			return expression
		}
	}

	/// Arguments with the parameters among the positional ones numbered from `offset` on.
	private static func renumbered(_ arguments: [Argument], by offset: Int) -> [Argument] {
		return arguments.map { argument in
			if case .positional(let value) = argument {
				return .positional(renumbered(value, by: offset))
			}
			return argument
		}
	}
}
