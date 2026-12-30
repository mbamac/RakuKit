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
	/// A label wraps what it stands in front of: `(labeled NAME …)`.
	public var treeDescription: String {
		var text = unlabeledDescription
		for label in labels.reversed() {
			text = "(labeled \(label.name) \(text))"
		}
		return text
	}

	/// The statement without its labels.
	private var unlabeledDescription: String {
		switch kind {
		case .expression(let expression):
			return expression.treeDescription
		case .block(let block):
			return block.treeDescription
		case .conditional(let conditional):
			var parts: [String] = []
			for branch in conditional.branches {
				let body = TreeText.pointyBlock(branch.signature, branch.body)
				parts.append("(\(branch.keyword.rawValue) \(branch.condition.treeDescription) \(body))")
			}
			if let elseBlock = conditional.elseBlock {
				parts.append("(else \(TreeText.pointyBlock(conditional.elseSignature, elseBlock)))")
			}
			return TreeText.list("cond", parts)
		case .whileLoop(let loop):
			// `repeat` in front of the keyword marks the loop that runs its body first.
			let head = (loop.testsAfterBody ? "repeat " : "") + loop.keyword.rawValue
			return "(\(head) \(loop.condition.treeDescription) \(TreeText.pointyBlock(loop.signature, loop.body)))"
		case .forLoop(let loop):
			return "(for \(loop.source.treeDescription) \(TreeText.pointyBlock(loop.signature, loop.body)))"
		case .loop(let loop):
			// The three expressions in their places, `_` for one left out;
			// none of them for the loop written without parentheses.
			var parts: [String] = []
			if loop.initializer != nil || loop.condition != nil || loop.step != nil {
				parts = [loop.initializer, loop.condition, loop.step].map { $0?.treeDescription ?? "_" }
			}
			parts.append(loop.body.treeDescription)
			return TreeText.list("loop", parts)
		case .modified(let modified):
			// The body first, then the modifiers in the order they are written.
			var parts = [modified.body.treeDescription]
			for modifier in [modified.condition, modified.loop] {
				if let modifier {
					parts.append("(\(modifier.keyword.rawValue) \(modifier.expression.treeDescription))")
				}
			}
			return TreeText.list("mod", parts)
		case .use(let statement):
			// The keyword, the name with its adverbs, then every tag after
			// a colon and at last the other values.
			let keyword = statement.keyword.rawValue
			switch statement.target {
			case .module(let name):
				var parts = TreeText.adverbs(statement.adverbs)
				parts += statement.tags.map { ":" + $0.name }
				if let arguments = statement.arguments {
					parts.append(arguments.treeDescription)
				}
				if let computed = statement.computedName {
					// `(require (name expr) …)`: the module is named by an expression.
					return TreeText.list(keyword, ["(name \(computed.treeDescription))"] + parts)
				}
				return TreeText.list("\(keyword) \(name.text)", parts)
			case .version(let version):
				return "(\(keyword) v\(version))"
			}
		case .unit(let declaration):
			return TreeText.list(
				"unit \(declaration.keyword.rawValue) \(declaration.name.text)",
				TreeText.adverbs(declaration.adverbs) + TreeText.export(declaration.export))
		case .handler(let handler):
			return "(\(handler.kind.rawValue) \(handler.body.treeDescription))"
		case .when(let statement):
			guard let condition = statement.condition else {
				return "(default \(statement.body.treeDescription))"
			}
			return "(when \(condition.treeDescription) \(statement.body.treeDescription))"
		case .given(let statement):
			return "(given \(statement.topic.treeDescription) \(TreeText.pointyBlock(statement.signature, statement.body)))"
		}
	}
}

extension Block {
	/// The block in parenthesized prefix form: `(block …)`. Placeholder
	/// variables come first, in the order of the parameters they are:
	/// `(block (placeholders $^a $^b) …)`, then the phases of the phasers
	/// that belong to the block: `(block (phases ENTER LEAVE) …)`.
	public var treeDescription: String {
		var parts: [String] = []
		if !placeholders.isEmpty {
			parts.append(TreeText.list("placeholders", placeholders.map { $0.written.text }))
		}
		if !phases.isEmpty {
			parts.append(TreeText.list("phases", phases.members.map { $0.rawValue }))
		}
		return TreeText.list("block", parts + statements.map { $0.treeDescription })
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
				case .block(let block):
					parts.append(block.treeDescription)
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
			// `(my Int:D $x (is default 0) (will leave (arrow …)) (= 1))`.
			var parts = TreeText.export(declaration.export)
			parts += TreeText.variableTraits(declaration.traits)
			parts += TreeText.initializer(declaration.initializer)
			var head = [declaration.scope.rawValue]
			if let type = declaration.type {
				head.append(type.text)
			}
			head.append(declaration.variable.text)
			return TreeText.list(head.joined(separator: " "), parts)
		case .wordList(let list):
			// A word that is a number alone is told apart by its head.
			let head = list.number == nil ? "words" : "number-word"
			return TreeText.list(head, list.words.map { TreeText.quoted($0) })
		case .arrayComposer(let statements):
			return TreeText.list("array", statements.map { $0.treeDescription })
		case .block(let block):
			return block.treeDescription
		case .subscripted(let node):
			var parts = [node.base.treeDescription]
			if let index = node.index {
				parts.append(index.treeDescription)
			}
			for adverb in node.adverbs {
				parts.append("(adverb \(adverb.key) \(adverb.value.treeDescription))")
			}
			return TreeText.list(node.kind == .positional ? "index" : "key", parts)
		case .dimensionSubscript(let node):
			// `(index-dimensions @a 1 2 (adverb exists True))`.
			var parts = [node.base.treeDescription]
			parts += node.dimensions.map { $0.treeDescription }
			for adverb in node.adverbs {
				parts.append("(adverb \(adverb.key) \(adverb.value.treeDescription))")
			}
			return TreeText.list(node.kind == .positional ? "index-dimensions" : "key-dimensions", parts)
		case .invocation(let invocation):
			return TreeText.list(
				"invoke", [invocation.callee.treeDescription] + TreeText.arguments(invocation.arguments))
		case .routine(let routine):
			// The head lists what was written: a declarator, `multi`, `sub` and the name.
			var head: [String] = []
			if let scope = routine.scope {
				head.append(scope.rawValue)
			}
			if routine.detachedName != nil {
				head.append("anon")
			}
			if routine.multiplicity != .single {
				head.append(routine.multiplicity.rawValue)
			}
			head.append("sub")
			if let name = routine.name ?? routine.detachedName {
				head.append(name.text)
			}
			var parts: [String] = []
			if let signature = routine.signature {
				parts.append(signature.treeDescription)
			}
			parts += TreeText.traits(routine.traits)
			if let associativity = routine.associativity {
				parts.append("(is assoc \(associativity.rawValue))")
			}
			parts += TreeText.exportTags(routine.export)
			parts += TreeText.deprecation(routine.deprecation)
			parts += TreeText.customTraits(routine.customTraits)
			parts.append(routine.body.treeDescription)
			return TreeText.list(head.joined(separator: " "), parts)
		case .statementPrefix(let prefix):
			switch prefix.body {
			case .block(let block):
				return "(\(prefix.keyword.rawValue) \(block.treeDescription))"
			case .statement(let statement):
				return "(\(prefix.keyword.rawValue) \(statement.treeDescription))"
			}
		case .phaser(let phaser):
			var parts: [String]
			switch phaser.body {
			case .block(let block):
				parts = [block.treeDescription]
			case .statement(let statement):
				parts = [statement.treeDescription]
			case .topicBlock(let block):
				parts = ["(arrow \(block.signature.treeDescription) \(block.body.treeDescription))"]
			}
			if let text = phaser.conditionText {
				parts.append(TreeText.quoted(text))
			}
			return TreeText.list("phaser \(phaser.phase.rawValue)", parts)
		case .regex(let literal):
			return "(regex \(literal.pattern.treeDescription))"
		case .binding(let binding):
			return "(bind \(binding.target.treeDescription) \(binding.value.treeDescription))"
		case .pair(let pair):
			return "(pair \(pair.key) \(pair.value.treeDescription))"
		case .hashComposer(let composer):
			return TreeText.list("hash", composer.content.map { [$0.treeDescription] } ?? [])
		case .objectHashComposer(let composer):
			return TreeText.list("object-hash", composer.content.map { [$0.treeDescription] } ?? [])
		case .arrowBlock(let block):
			return "(arrow \(block.signature.treeDescription) \(block.body.treeDescription))"
		case .protoDispatch:
			return "(dispatch)"
		case .label(let name):
			return "(label \(name.text))"
		case .indirectMethodCall(let call):
			return TreeText.list(
				"method-named",
				[call.name.treeDescription, call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .package(let package):
			var head: [String] = []
			if let scope = package.scope {
				head.append(scope.rawValue)
			}
			head.append(package.keyword.rawValue)
			head.append(package.name.text)
			let parts = TreeText.adverbs(package.adverbs) + TreeText.export(package.export)
				+ TreeText.customTraits(package.customTraits) + [package.body.treeDescription]
			return TreeText.list(head.joined(separator: " "), parts)
		case .classDeclaration(let declaration), .anonymousClass(let declaration):
			// The head lists what was written: a declarator, `class`, the
			// name, every parent after `is` and then every role after `does`.
			// A class without a name shows the name its node has: `<anon>`.
			var head: [String] = []
			if let scope = declaration.scope {
				head.append(scope.rawValue)
			}
			// A word a module added shows as written.
			head.append(declaration.declarator?.word ?? (declaration.isGrammar ? "grammar" : "class"))
			head.append(declaration.name.text)
			for parent in declaration.parents {
				head.append("is \(parent.text)")
			}
			for role in declaration.roles {
				head.append("does \(role.text)")
			}
			for parent in declaration.hiddenParents {
				head.append("hides \(parent.text)")
			}
			if declaration.isRW {
				head.append("is rw")
			}
			if declaration.isHidden {
				head.append("is hidden")
			}
			let parts = TreeText.adverbs(declaration.adverbs) + TreeText.export(declaration.export)
				+ TreeText.deprecation(declaration.deprecation)
				+ TreeText.customTraits(declaration.customTraits) + [declaration.body.treeDescription]
			return TreeText.list(head.joined(separator: " "), parts)
		case .typeAugmentation(let augmentation):
			// `(augment class Name does Role (block …))`.
			var head = ["augment", augmentation.isGrammar ? "grammar" : "class", augmentation.name.text]
			for role in augmentation.roles {
				head.append("does \(role.text)")
			}
			return TreeText.list(head.joined(separator: " "), [augmentation.body.treeDescription])
		case .alsoTrait(let trait):
			return "(also \(trait))"
		case .attributeGroup(let attributes):
			return TreeText.list(
				"has-group", attributes.map { Expr(kind: .attributeDeclaration($0), range: $0.variable.range).treeDescription })
		case .attributeDeclaration(let attribute):
			// An attribute declared without a twigil shows the way it is
			// written: `(has $x)`.
			var head = ["has"]
			if let type = attribute.type {
				head.append(type.text)
			}
			head.append(
				attribute.hasLexicalAlias ? attribute.variable.sigil.rawValue + attribute.variable.name : attribute.variable.text)
			var parts = TreeText.variableTraits(attribute.traits)
			parts += TreeText.deprecation(attribute.deprecation)
			if let requirement = attribute.requirement {
				if let reason = requirement.reason {
					parts.append("(is required \(reason.treeDescription))")
				} else {
					parts.append("(is required)")
				}
			}
			if attribute.isReadonly {
				parts.append("(is readonly)")
			}
			if let buildMode = attribute.buildMode {
				// `(is built)`, `(is built notBuilt)`, `(is built bound)`.
				parts.append(buildMode == .built ? "(is built)" : "(is built \(buildMode.rawValue))")
			}
			for handled in attribute.handles {
				parts.append("(handles \(handled.treeDescription))")
			}
			for role in attribute.roles {
				parts.append("(does \(role.text))")
			}
			if let defaultValue = attribute.defaultValue {
				parts.append("(= \(defaultValue.expression.treeDescription))")
			}
			return TreeText.list(head.joined(separator: " "), parts)
		case .regexMethod(let declaration):
			// The head lists what was written: `proto`, the declarator
			// and the name.
			let head = (declaration.isProto ? "proto " : "") + "\(declaration.declarator.rawValue) \(declaration.name)"
			let traits = TreeText.customTraits(declaration.customTraits).map { " " + $0 }.joined()
			guard let literal = declaration.regex else {
				return "(\(head)\(traits))"
			}
			return "(\(head)\(traits) \(literal.pattern.treeDescription))"
		case .method(let method):
			// The head lists what was written: a declarator, `multi` or
			// `proto`, the keyword and the name.
			var head: [String] = []
			if let scope = method.scope {
				head.append(scope.rawValue)
			}
			if method.detachedName != nil {
				head.append("anon")
			}
			if method.multiplicity != .single {
				head.append(method.multiplicity.rawValue)
			}
			head.append(method.keyword.rawValue)
			if let name = method.name ?? method.detachedName {
				// A private method shows its mark, `(method !name …)`,
				// and so does one of what describes the type, `^name`.
				head.append(method.isPrivate ? "!" + name : method.isMeta ? "^" + name : name)
			}
			var parts: [String] = []
			if let signature = method.signature {
				parts.append(signature.treeDescription)
			}
			parts += TreeText.traits(method.traits)
			parts += TreeText.deprecation(method.deprecation)
			parts += TreeText.customTraits(method.customTraits)
			for handled in method.handles {
				parts.append("(handles \(handled.treeDescription))")
			}
			parts.append(method.body.treeDescription)
			return TreeText.list(head.joined(separator: " "), parts)
		case .selfReference:
			return "(self)"
		case .attributeVariable(let variable):
			return "(attr \(variable.text))"
		case .currentClass(let name):
			return "(current-class \(name.text))"
		case .metaMethodCall(let call):
			return TreeText.list(
				"meta-method \(call.name)", [call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .contextualizer(let node):
			return "(context \(node.sigil.rawValue) \(node.content.treeDescription))"
		case .roleDeclaration(let declaration):
			// The head lists what was written: a declarator, `role`, the
			// name and every role after `does`; the parameters in square
			// brackets come first among the parts.
			var head: [String] = []
			if let scope = declaration.scope {
				head.append(scope.rawValue)
			}
			head.append("role")
			head.append(declaration.name.text)
			for role in declaration.roles {
				head.append("does \(role.text)")
			}
			for parent in declaration.parents {
				head.append("is \(parent.text)")
			}
			if declaration.isRW {
				head.append("is rw")
			}
			if declaration.isHidden {
				head.append("is hidden")
			}
			var parts = TreeText.adverbs(declaration.adverbs) + TreeText.export(declaration.export)
				+ TreeText.customTraits(declaration.customTraits)
			if let signature = declaration.signature {
				parts.append(signature.treeDescription)
			}
			parts.append(declaration.body.treeDescription)
			return TreeText.list(head.joined(separator: " "), parts)
		case .subsetDeclaration(let declaration):
			// `(subset Positive of Int (where …))`, with a declarator in front when one is written.
			var head: [String] = []
			if let scope = declaration.scope {
				head.append(scope.rawValue)
			}
			head.append("subset")
			head.append(declaration.name.text)
			if let baseType = declaration.baseType {
				head.append("of \(baseType.text)")
			}
			var parts = TreeText.export(declaration.export) + TreeText.customTraits(declaration.customTraits)
			if let constraint = declaration.constraint {
				parts.append("(where \(constraint.expression.treeDescription))")
			}
			return TreeText.list(head.joined(separator: " "), parts)
		case .coercionType(let type):
			// `(coercion Int(Str))`, with the arguments after it when there are any.
			return TreeText.list("coercion \(type.text)", type.arguments.map { TreeText.arguments($0.list) } ?? [])
		case .parameterizedType(let type):
			// `(type-of R (type Int) "a")`: the name, then the arguments.
			return TreeText.list("type-of \(type.name.text)", type.arguments.map { TreeText.arguments($0.list) } ?? [])
		case .currentRole(let name):
			return "(current-role \(name.text))"
		case .composingClass(let name):
			return "(composing-class \(name.text))"
		case .currentPackage:
			return "(current-package)"
		case .currentModule:
			return "(current-module)"
		case .qualifiedMethodCall(let call):
			// `(method-of Foo bar invocant arguments…)`.
			return TreeText.list(
				"method-of \(call.qualifier.text) \(call.name)",
				[call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .termDeclaration(let declaration):
			// The head lists what was written: the declarator, a type
			// and the name after its backslash.
			var head = [declaration.scope.rawValue]
			if let type = declaration.type {
				head.append(type.text)
			}
			head.append("\\" + declaration.name)
			return TreeText.list(head.joined(separator: " "), TreeText.initializer(declaration.initializer))
		case .constantDeclaration(let declaration):
			// `(my constant Int \x (= 5))`: a declarator, the word, a
			// type and what is declared; a name without a sigil is shown
			// with a backslash, a sigil alone as it is.
			var head: [String] = []
			if let scope = declaration.scope {
				head.append(scope.rawValue)
			}
			head.append("constant")
			if let type = declaration.type {
				head.append(type.text)
			}
			switch declaration.target {
			case .term(let name, _):
				head.append("\\" + name)
			case .variable(let variable):
				head.append(variable.text)
			case .anonymous(let sigil):
				head.append(sigil.rawValue)
			}
			let parts = TreeText.export(declaration.export) + TreeText.initializer(declaration.initializer)
			return TreeText.list(head.joined(separator: " "), parts)
		case .localized(let localized):
			return "(\(localized.keyword.rawValue) \(localized.target.treeDescription))"
		case .methodCallAssignment(let call):
			// `(method= sort invocant arguments…)`.
			return TreeText.list(
				"method= \(call.name)", [call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .declarationList(let declaration):
			// `(my (vars $a Int $b @ (= $c 5)) (= …))`: a sigil alone
			// has no name; a default value wraps its variable.
			var names: [String] = []
			for element in declaration.elements {
				if let type = element.type {
					names.append(type.text)
				}
				let name = element.variable?.text ?? element.sigil.rawValue
				if let defaultValue = element.defaultValue {
					names.append("(= \(name) \(defaultValue.treeDescription))")
				} else {
					names.append(name)
				}
				names += TreeText.customTraits(element.customTraits)
			}
			var parts = [TreeText.list("vars", names)]
			parts += TreeText.variableTraits(declaration.traits)
			if let initializer = declaration.initializer {
				parts.append("(= \(initializer.treeDescription))")
			}
			return TreeText.list(declaration.scope.rawValue, parts)
		case .anonymousVariable(let declaration):
			// Like a declaration, with the sigil alone in the place of the variable.
			var head = [declaration.scope.rawValue]
			if let type = declaration.type {
				head.append(type.text)
			}
			head.append(declaration.sigil.rawValue)
			var parts: [String] = []
			if let shape = declaration.shape {
				parts.append(TreeText.list("shape", shape.dimensions.map { $0.treeDescription }))
			}
			if let keyType = declaration.keyType {
				parts.append("(keys \(keyType.text))")
			}
			parts += TreeText.initializer(declaration.initializer)
			return TreeText.list(head.joined(separator: " "), parts)
		case .capture(let arguments):
			return TreeText.list("capture", TreeText.arguments(arguments))
		case .definiteType(let type):
			// `(definite Int:D)`, with the arguments after it when there are any.
			return TreeText.list("definite \(type.text)", type.arguments.map { TreeText.arguments($0.list) } ?? [])
		case .pseudoPackage(let term):
			// `(name $ (step MY) (step-computed expr) (key "$x") (adverb exists True))`.
			var head = "name"
			if let sigil = term.sigil {
				head += " " + sigil.rawValue + (term.twigil?.rawValue ?? "")
			}
			var parts: [String] = []
			for step in term.steps {
				switch step {
				case .name(let name, _):
					parts.append("(step \(name))")
				case .computed(let expression):
					parts.append("(step-computed \(expression.treeDescription))")
				}
			}
			switch term.key {
			case .name(let name, let isWritten)?:
				parts.append("(\(isWritten ? "key-written" : "key") \(TreeText.quoted(name)))")
			case .computed(let expression)?:
				parts.append("(key-computed \(expression.treeDescription))")
			case .words(let words)?:
				parts.append(TreeText.list("keys", words.map { TreeText.quoted($0) }))
			case nil:
				// `(name (step Foo) (package))` for `Foo::`, against
				// `(name (step Foo))` for `::Foo`.
				if term.namesPackage {
					parts.append("(package)")
				}
			}
			return TreeText.list(head, parts + TreeText.adverbs(term.adverbs))
		case .enumDeclaration(let declaration):
			// `(my enum A (keys a b c) values)`.
			var head: [String] = []
			if let scope = declaration.scope {
				head.append(scope.rawValue)
			}
			if declaration.isDetached {
				head.append("anon")
			}
			head.append("enum")
			head.append(declaration.name.text)
			if let baseType = declaration.baseType {
				head.append("of \(baseType.text)")
			}
			for role in declaration.roles {
				head.append("does \(role.text)")
			}
			return TreeText.list(
				head.joined(separator: " "),
				TreeText.export(declaration.export) + TreeText.customTraits(declaration.customTraits)
					+ [TreeText.list("keys", declaration.keys), declaration.values.treeDescription])
		case .match(let literal):
			return "(match \(literal.pattern.treeDescription))"
		case .whateverCode(let code):
			// `(whatever-code 2 body)`: the number of arguments, then the body.
			return "(whatever-code \(code.parameterCount) \(code.body.treeDescription))"
		case .whateverParameter(let index):
			return "(whatever-param \(index))"
		case .signatureBinding(let binding):
			// `(my (sig …) (:= value))`, with `=` where that was written.
			return TreeText.list(
				binding.scope.rawValue,
				[binding.signature.treeDescription, "(\(binding.isAssignment ? "=" : ":=") \(binding.value.treeDescription))"])
		case .signatureLiteral(let literal):
			return "(signature \(literal.signature.treeDescription))"
		case .stubWithMessage(let stub, let message):
			// `(!!! "text")`: the term and what it is told to say.
			return "(\(stub.rawValue) \(message.treeDescription))"
		case .stub(let stub):
			return "(stub \(stub.rawValue))"
		case .imaginary(let literal):
			// `(imaginary (int 2))`: the literal in front of the `i`.
			let part: ExprKind
			switch literal {
			case .integer(let integer): part = .integer(integer)
			case .decimal(let decimal): part = .decimal(decimal)
			case .floating(let floating): part = .floating(floating)
			}
			return "(imaginary \(Expr(kind: part, range: range).treeDescription))"
		case .dispatchCall(let call):
			// `(method? name invocant arguments…)`; the type in front of
			// the name as `Foo::name`.
			let qualifier = call.qualifier.map { $0.text + "::" } ?? ""
			return TreeText.list(
				"method\(call.mode.rawValue) \(qualifier)\(TreeText.calledMethod(call.method))",
				[call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .privateMethodCall(let call):
			// `(method! name invocant arguments…)`.
			let qualifier = call.qualifier.map { $0.text + "::" } ?? ""
			return TreeText.list(
				"method! \(qualifier)\(TreeText.calledMethod(call.method))",
				[call.invocant.treeDescription] + TreeText.arguments(call.arguments))
		case .trustDeclaration(let declaration):
			return "(trusts \(declaration.trusted.text))"
		}
	}
}

extension TreeText {
	/// What names the method of a call: the name as written, or the
	/// expression that gives it.
	static func calledMethod(_ method: CalledMethod) -> String {
		switch method {
		case .name(let name): return name
		case .text(let text): return text.treeDescription
		case .code(let code): return code.treeDescription
		}
	}
}

extension Signature {
	/// The signature in parenthesized prefix form: `(sig (param $a) (param Int $b))`.
	///
	/// A parameter lists, in this order: its type; the names it is passed
	/// under, each after a colon; the variable, with `*`, `**`, `+` or `|`
	/// in front for a parameter that collects arguments and `?` or `!` after
	/// it when that mark is written; its traits, each after `is`; its
	/// conditions, each as `(where expression)`; and its default value as
	/// `(= value)`. A parameter without a variable shows as `anonymous`.
	/// Example: `(param Int :y $z! is copy)`. A type shows with the
	/// arguments written after it (`R[Int]`) and with what is written
	/// about definedness (`Foo:D`). A name given to the type of the
	/// argument shows as `::T` in front of the variable. A parameter
	/// written as a literal shows as `literal` with the type of the literal
	/// and the literal as its first condition: `(param Int literal (where 0))`.
	/// The invocant comes first, with the head `invocant` instead of `param`.
	public var treeDescription: String {
		var parts: [String] = []
		var listed: [(head: String, parameter: Parameter)] = []
		if let invocant {
			listed.append(("invocant", invocant))
		}
		for parameter in parameters {
			listed.append(("param", parameter))
		}
		if multiInvocantCount == 0 {
			// `;;` in front of every parameter.
			parts.append(";;")
		}
		// How many parameters, the invocant not counted, are shown so far.
		var shown = 0
		for (head, parameter) in listed {
			var words = [head]
			if let type = parameter.type {
				words.append(type.text)
			}
			var prefix = ""
			switch parameter.kind {
			case .positional:
				break
			case .named(let names):
				words += names.map { ":" + $0 }
			case .slurpy(let slurpy):
				prefix = slurpy.rawValue
			case .capture:
				prefix = "|"
			}
			if let capture = parameter.typeCapture {
				words.append("::" + capture.name.text)
			}
			if case .named(let names) = parameter.kind, names.isEmpty {
				// A sigil alone after the colon: passed by name, under no name.
				words.append(":")
			}
			let unnamed = parameter.isLiteral ? "literal" : "anonymous"
			var name = parameter.variable?.text ?? parameter.sigilless.map { "\\" + $0.name } ?? unnamed
			if let sigil = parameter.anonymousSigil, sigil != .scalar {
				// A sigil alone that says more than "one value" is shown.
				name = sigil.rawValue
			}
			words.append(prefix + name + (parameter.mark?.rawValue ?? ""))
			if !parameter.shape.isEmpty {
				// The sizes directly after the variable: `(shape (int 4) (term *))`.
				words.append(TreeText.list("shape", parameter.shape.map { $0.treeDescription }))
			}
			if let nested = parameter.subSignature {
				// A signature in square brackets shows as `(unpack-list (sig …))`.
				words.append(parameter.subSignatureInBrackets ? "(unpack-list \(nested.treeDescription))" : nested.treeDescription)
			}
			if let code = parameter.codeSignature {
				words.append("(accepts \(code.signature.treeDescription))")
			}
			for trait in parameter.traits {
				words.append("is \(trait.rawValue)")
			}
			words += TreeText.customTraits(parameter.customTraits)
			for constraint in parameter.constraints {
				words.append("(where \(constraint.expression.treeDescription))")
			}
			if let defaultValue = parameter.defaultValue {
				words.append("(= \(defaultValue.treeDescription))")
			}
			parts.append("(\(words.joined(separator: " ")))")
			if head == "param", let count = multiInvocantCount, count == shown + 1 {
				// `;;` shows where it stands, between the parameters.
				parts.append(";;")
			}
			if head == "param" {
				shown += 1
			}
		}
		// The type after the arrow comes last: `(returns Int:D)`; a value
		// in its place shows as `(returns-value (int 2))`.
		if let returnType {
			parts.append("(returns \(returnType.text))")
		}
		if let returnValue {
			parts.append("(returns-value \(returnValue.expression.treeDescription))")
		}
		return TreeText.list("sig", parts)
	}
}

extension RegexNode {
	/// The node in parenthesized prefix form, for example `(seq (anchor ^) (quant + (class digit)))`.
	public var treeDescription: String {
		switch kind {
		case .sequence(let nodes):
			return TreeText.list("seq", nodes.map { $0.treeDescription })
		case .alternation(let order, let branches):
			return TreeText.list("alt \(order.rawValue)", branches.map { $0.treeDescription })
		case .conjunction(let order, let branches):
			let symbol = order == .longestToken ? "&" : "&&"
			return TreeText.list("conj \(symbol)", branches.map { $0.treeDescription })
		case .literal(let text):
			return "(lit \(TreeText.quoted(text)))"
		case .builtinClass(let builtin, let negated):
			return "(class \(negated ? "!" : "")\(builtin.rawValue))"
		case .characterClass(let characterClass):
			return TreeText.list("cclass", characterClass.terms.map { TreeText.classTerm($0) })
		case .anchor(let anchor):
			return "(anchor \(anchor.rawValue))"
		case .quantified(let quantifier):
			var parts = [quantifier.atom.treeDescription]
			if let separator = quantifier.separator {
				parts.append("(\(separator.allowsTrailing ? "%%" : "%") \(separator.pattern.treeDescription))")
			}
			if let bounds = quantifier.bounds {
				parts.append("(bounds \(bounds.treeDescription))")
			}
			return TreeText.list("quant \(TreeText.quantifierSymbol(quantifier))", parts)
		case .subrule(let subrule):
			let aliases = subrule.aliases.map { "\($0)=" }.joined()
			// The arguments of a call are shown as the block that makes it.
			let call = subrule.call.map { " \($0.treeDescription)" } ?? ""
			switch subrule.binding {
			case .capture(let name):
				let alias = name == subrule.name ? "" : "\(name)="
				return "(rule \(aliases)\(alias)\(subrule.name)\(call))"
			case .nonCapturing:
				return "(rule \(aliases).\(subrule.name)\(call))"
			case .lookahead(let negated):
				return "(rule \(negated ? "!" : "?")\(subrule.name)\(call))"
			}
		case .group(let node):
			return "(group \(node.treeDescription))"
		case .capture(let capture):
			let head = capture.holdsCaptures ? "capture" : "alias"
			if let name = capture.name {
				return "(\(head) \(name) \(capture.pattern.treeDescription))"
			}
			if let index = capture.index {
				return "(\(head) \(index) \(capture.pattern.treeDescription))"
			}
			return "(\(head) \(capture.pattern.treeDescription))"
		case .cut(let node):
			return "(cut \(node.treeDescription))"
		case .modified(let modifiers, let node):
			let letters = (modifiers.ignoresCase ? "i" : "") + (modifiers.ignoresMarks ? "m" : "")
			return "(mod \(letters) \(node.treeDescription))"
		case .lookaround(let lookaround):
			let name = lookaround.isBehind ? "after" : "before"
			return "(\(lookaround.isNegated ? "!" : "?")\(name) \(lookaround.pattern.treeDescription))"
		case .captureMarker(let isStart):
			return isStart ? "(from)" : "(to)"
		case .backreference(let name):
			switch name {
			case .positional(let index):
				return "(backref \(index))"
			case .named(let word):
				return "(backref \(word))"
			}
		case .interpolation(let interpolation):
			let head = interpolation.isPattern ? "interpolate-regex" : "interpolate"
			switch interpolation.source {
			case .variable(let expression):
				return "(\(head) \(expression.treeDescription))"
			case .block(let block):
				return "(\(head) \(block.treeDescription))"
			}
		case .fail:
			return "(fail)"
		case .codeBlock(let block):
			return "(code \(block.treeDescription))"
		case .codeAssertion(let block, let negated):
			return "(assert \(negated ? "!" : "?") \(block.treeDescription))"
		case .goal(let goal):
			return "(goal \(goal.goal.treeDescription) \(goal.pattern.treeDescription))"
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

	/// The adverbs after the name of a module or a package, one part each: `(adverb ver (words "1.0"))`.
	static func adverbs(_ adverbs: [PairLiteral]) -> [String] {
		return adverbs.map { "(adverb \($0.key) \($0.value.treeDescription))" }
	}

	/// `is export` on a declaration that is no routine: `(is export)`,
	/// followed by `(tags a b)` when tags are written; nothing without the trait.
	static func export(_ export: ExportTrait?) -> [String] {
		guard let export else {
			return []
		}
		return ["(is export)"] + exportTags(export)
	}

	/// The traits the language does not define, each as `(is name)` or
	/// `(is name argument)`, in source order.
	static func customTraits(_ traits: [CustomTrait]) -> [String] {
		return traits.map { trait in
			let argument = trait.argument.map { " " + $0.treeDescription } ?? ""
			return "(is \(trait.name.text)\(argument))"
		}
	}

	/// `is DEPRECATED` on a declaration: `(is DEPRECATED)`, with what to
	/// use instead after the word when it is written; nothing without the trait.
	static func deprecation(_ deprecation: DeprecationTrait?) -> [String] {
		guard let deprecation else {
			return []
		}
		guard let replacement = deprecation.replacement else {
			return ["(is DEPRECATED)"]
		}
		return ["(is DEPRECATED \(replacement.treeDescription))"]
	}

	/// The initializer of a declaration, when there is one: `(= value)` or `(:= value)`.
	static func initializer(_ initializer: Initializer?) -> [String] {
		switch initializer {
		case .assign(let value)?:
			return ["(= \(value.treeDescription))"]
		case .bind(let value)?:
			return ["(:= \(value.treeDescription))"]
		case nil:
			return []
		}
	}

	/// The tags of `is export` when any are written: `(tags a b)`.
	static func exportTags(_ export: ExportTrait?) -> [String] {
		guard let export, export.tags != [ExportTrait.defaultTag] else {
			return []
		}
		return ["(tags \(export.tags.joined(separator: " ")))"]
	}

	/// A block with the parameters written in front of it, if any: `(sig …) (block …)`.
	/// The traits of a routine, one part each: `(is default)`, `(is export)`.
	static func traits(_ traits: RoutineTraits) -> [String] {
		var parts: [String] = []
		for known in RoutineTraits.words where traits.contains(known.trait) {
			parts.append("(is \(known.word))")
		}
		return parts
	}

	/// `(is default …)` and one `(will leave (arrow …))` for each block, in source order.
	static func variableTraits(_ traits: VariableTraits) -> [String] {
		var parts: [String] = []
		if traits.hasClassAccessor {
			parts.append("(accessor)")
		}
		if let shape = traits.shape {
			// `(shape 2 3)`; empty brackets give `(shape)`.
			parts.append(TreeText.list("shape", shape.dimensions.map { $0.treeDescription }))
		}
		if let keyType = traits.keyType {
			parts.append("(keys \(keyType.text))")
		}
		if let containerType = traits.containerType {
			parts.append("(is \(containerType.text))")
		}
		if traits.isDynamic {
			parts.append("(is dynamic)")
		}
		if let defaultValue = traits.defaultValue {
			parts.append("(is default \(defaultValue.treeDescription))")
		}
		parts += customTraits(traits.customTraits)
		for phaser in traits.phasers {
			let block = "(arrow \(phaser.block.signature.treeDescription) \(phaser.block.body.treeDescription))"
			parts.append("(will \(phaser.phase.rawValue) \(block))")
		}
		if let constraint = traits.constraint {
			parts.append("(where \(constraint.expression.treeDescription))")
		}
		return parts
	}

	static func pointyBlock(_ signature: Signature?, _ block: Block) -> String {
		if let signature {
			return "\(signature.treeDescription) \(block.treeDescription)"
		}
		return block.treeDescription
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

	/// The quantifier as it is written: `+`, `*`, `?` or `**` with its bounds,
	/// then `?` for a frugal one and `:` for one that does not backtrack.
	static func quantifierSymbol(_ quantifier: RegexQuantifier) -> String {
		var symbol: String
		switch (quantifier.minimum, quantifier.maximum) {
		case _ where quantifier.bounds != nil: symbol = "**"
		case (0, nil): symbol = "*"
		case (1, nil): symbol = "+"
		case (0, 1?): symbol = "?"
		case (let minimum, nil): symbol = "**\(minimum)..*"
		case (let minimum, let maximum?): symbol = "**\(minimum)..\(maximum)"
		}
		switch quantifier.mode {
		case .greedy: break
		case .frugal: symbol += "?"
		case .ratchet: symbol += ":"
		}
		return symbol
	}

	/// One set of a character class, with `-` in front when it is taken away.
	static func classTerm(_ term: RegexClassTerm) -> String {
		let sign = term.isSubtracted ? "-" : "+"
		switch term.set {
		case .items(let items):
			var parts: [String] = []
			for item in items {
				switch item {
				case .character(let character):
					parts.append(quoted(character))
				case .range(let lower, let upper):
					parts.append("\(quoted(lower))..\(quoted(upper))")
				case .builtin(let builtin, let negated):
					parts.append((negated ? "!" : "") + builtin.rawValue)
				}
			}
			return list(sign, parts)
		case .property(let property):
			var text = (property.isNegated ? "!" : "") + property.name
			if let value = property.value {
				text += "=" + value
			}
			return "(\(sign) :\(text))"
		case .named(let name):
			return "(\(sign) \(name))"
		}
	}

	static func arguments(_ list: ArgumentList) -> [String] {
		var parts: [String] = []
		for argument in list.arguments {
			switch argument {
			case .positional(let expression):
				parts.append(expression.treeDescription)
			case .named(let named):
				parts.append("(named \(named.name) \(named.value.treeDescription))")
			case .flattened(let expression):
				parts.append("(flat \(expression.treeDescription))")
			}
		}
		return parts
	}
}
