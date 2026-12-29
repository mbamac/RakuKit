// The code generator: the trait `handles`.
//
// What it names is of two kinds. A name (`<a b>`, `"a"`, `:new<old>`, and
// lists of these) makes one more method of the class: on a method (`method
// inner handles <a b> { … }`) one that calls `inner` by its name on `self`,
// on an attribute one that reads the attribute from its slot, and then the
// method of the name on what that gives, with the arguments it was called
// with. Such a method is one like any other: it is inherited, it can be
// overridden, and it cannot share its name with another method of the class.
// In a role it goes to the class the role is composed into.
//
// Everything else says which names an attribute answers for once the class
// turns out to have no method of that name: `*` those its value has, `**`
// every one, a type those the type has, a hash its keys, and any other
// value (a regex, a block) the names it accepts. The attribute is marked,
// and the runtime does the rest (`Runtime.delegateAll(toAttribute:of:)`).
// For anything but a single `*` the class also gets a private method that
// judges a name, which the runtime finds by the name of the attribute
// (`Runtime.delegationJudge(for:)`).
//
// A variable or a constant of the class (`handles @names`) may hold both
// kinds: its value is read once, when the class gets its members, and sorted
// then. Every other form is refused by name.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	/// What the terms behind `handles` name.
	struct Delegations {
		/// The methods to make, in source order: the name each has in the
		/// class, the name of the method it calls, and where the term
		/// stands.
		var named: [(name: String, target: String, position: Int)] = []
		/// The terms that are asked about a name, `*` and `**` among them.
		var judges: [Expr] = []
		/// The terms whose value is not known here, a list declared in the
		/// class among them: computed once, when the class gets its
		/// members, and sorted into names and the rest then.
		var computed: [Expr] = []
	}

	/// Where a delegate gets the object whose method it calls.
	enum DelegateSource {
		/// From a method of the class, called by its name.
		case method(String)
		/// From an attribute the body with this scope declares.
		case attribute(RakuKitSyntax.AttributeDeclaration, ScopeID)
	}

	// MARK: What the trait names

	// What a method hands on to what it returns. A private method and one
	// declared with `my` or `our` hand on nothing: the trait has no effect
	// there.
	func delegations(of method: MethodDeclaration) throws -> Delegations {
		var found = Delegations()
		guard !method.handles.isEmpty, method.scope == nil, !method.isPrivate else {
			return found
		}
		for term in method.handles {
			try collectDelegations(by: term, from: method.body.scope, into: &found)
		}
		if let judge = found.judges.first ?? found.computed.first {
			throw notYetImplemented("The trait 'handles' on a method with anything but names", at: judge.range.lowerBound)
		}
		return found
	}

	// The names of the methods a method makes that way, in source order.
	func delegatedNames(of method: MethodDeclaration) throws -> [String] {
		try delegations(of: method).named.map { $0.name }
	}

	// What an attribute answers for. `scope` is that of the body around it.
	func delegations(of attribute: RakuKitSyntax.AttributeDeclaration, from scope: ScopeID) throws -> Delegations {
		var found = Delegations()
		for term in attribute.handles {
			try collectDelegations(by: term, from: scope, into: &found)
		}
		return found
	}

	// The names of the methods an attribute makes that way, in source
	// order.
	func delegatedNames(of attribute: RakuKitSyntax.AttributeDeclaration, from scope: ScopeID) throws -> [String] {
		guard !attribute.handles.isEmpty else {
			return []
		}
		return try delegations(of: attribute, from: scope).named.map { $0.name }
	}

	// Sorts one term behind `handles`, or an element of a list there. Names
	// written out are methods of the class while it is compiled, where two
	// of one name are an error. A constant or a variable is computed when
	// the class gets its members, if it has its value by then; any other
	// term that would have to be computed is refused.
	func collectDelegations(by term: Expr, from scope: ScopeID, into found: inout Delegations) throws {
		let position = term.range.lowerBound
		if let names = writtenNames(term, from: scope) {
			found.named += names.map { (name: $0, target: $0, position: position) }
			return
		}
		switch term.kind {
		case .listInfix(let separator, let items) where separator.symbol == ",":
			for item in items {
				try collectDelegations(by: item, from: scope, into: &found)
			}
			return
		case .parentheses(let statements), .arrayComposer(let statements):
			guard let first = statements.first else {
				return
			}
			if statements.count == 1, case .expression(let inner) = first.kind {
				try collectDelegations(by: inner, from: scope, into: &found)
				return
			}
		case .pair(let pair):
			if let target = writtenName(pair.value, from: scope) {
				found.named.append((name: pair.key, target: target, position: position))
				return
			}
		case .infix(let arrow, let left, let right) where arrow.canonicalSymbol == "=>":
			if let name = writtenName(left, from: scope), let target = writtenName(right, from: scope) {
				found.named.append((name: name, target: target, position: position))
				return
			}
		case .term("*"), .term("**"), .typeName, .parameterizedType, .definiteType, .regex, .block, .arrowBlock, .integer,
			.hashComposer, .objectHashComposer, .contextualizer:
			found.judges.append(term)
			return
		case .variable, .termName, .term:
			if hasValueForMembers(term, in: scope) {
				found.computed.append(term)
				return
			}
		default:
			break
		}
		throw notYetImplemented("The trait 'handles' with a value that is computed", at: position)
	}

	// Whether a constant or a variable stands for its value by the time the
	// class with the body `scope` gets its members. The constants of the
	// body do; a variable, wherever it was declared, holds what it does
	// before any statement has run. A constant of the code around the class
	// gets its value only after the class was built.
	private func hasValueForMembers(_ term: Expr, in scope: ScopeID) -> Bool {
		let name: String
		switch term.kind {
		case .variable(let variable):
			guard variable.twigil == nil, !variable.isQualified else {
				return false
			}
			name = variable.text
		case .termName(let written):
			name = written.text
		case .term(let written):
			name = written
		default:
			return false
		}
		if environment.declarations(in: scope).contains(where: { $0.name == name }) {
			return true
		}
		if case .variable = term.kind {
			return !environment.isUncomputedConstant(name)
		}
		return false
	}

	// The names a text, words or a constant declared with a text stand for;
	// nil for any other term.
	private func writtenNames(_ term: Expr, from scope: ScopeID) -> [String]? {
		switch term.kind {
		case .string(let text):
			return [text]
		case .wordList(let list) where list.number == nil:
			return list.words
		case .variable(let variable):
			return constantName(variable.text, from: scope).map { [$0] }
		case .termName(let name):
			return constantName(name.text, from: scope).map { [$0] }
		case .term(let name):
			return constantName(name, from: scope).map { [$0] }
		default:
			return nil
		}
	}

	// The one name a side of a pair stands for, in parentheses or not.
	private func writtenName(_ term: Expr, from scope: ScopeID) -> String? {
		if case .parentheses(let statements) = term.kind, statements.count == 1, case .expression(let inner) = statements[0].kind {
			return writtenName(inner, from: scope)
		}
		guard let names = writtenNames(term, from: scope), names.count == 1 else {
			return nil
		}
		return names[0]
	}

	private func constantName(_ name: String, from scope: ScopeID) -> String? {
		guard let literal = environment.constantLiteral(named: name, from: scope), literal.kind == .string else {
			return nil
		}
		return literal.shown
	}

	static func isWhateverTerm(_ term: Expr) -> Bool {
		if case .term("*") = term.kind {
			return true
		}
		return false
	}

	// MARK: Methods

	// Gives a class, or the class a role is being composed into (`type` is
	// nil then), the methods the trait on a method asks for. `singles` are
	// the names of the methods the class has got so far and `taken` the
	// ones no accessor may have; both get the new names. `statements` is
	// the body around the method.
	@inline(never)
	mutating func emitDelegates(
		of method: MethodDeclaration,
		in statements: [Statement],
		_ type: TypeID?,
		packageName: String,
		singles: inout Set<String>,
		taken: inout Set<String>,
		_ runtime: inout Runtime
	) throws {
		guard let inner = method.name else {
			return
		}
		let position = method.nameRange?.lowerBound ?? method.body.range.lowerBound
		for delegate in try delegations(of: method).named {
			let name = delegate.name
			if hasCandidates(name, in: statements) {
				throw candidatesBeside(name, packageName: packageName, at: position)
			}
			// An accessor written in front of the method has taken the
			// name; one behind it gives way.
			let hasAccessor = TreeSurvey.attributes(in: statements).contains {
				$0.hasAccessor && $0.variable.name == name && $0.variable.range.lowerBound < position
			}
			if hasAccessor || !singles.insert(name).inserted {
				throw duplicateMethod(name, keyword: "method", packageName: packageName, at: position)
			}
			taken.insert(name)
			try emitDelegate(name, calling: delegate.target, on: .method(inner), type, at: position, &runtime)
		}
	}

	// Compiles one such method and gives it to the class.
	private mutating func emitDelegate(
		_ name: String, calling target: String, on origin: DelegateSource, _ type: TypeID?, at position: Int, _ runtime: inout Runtime
	) throws {
		let native = try memberNative(.method, at: position, runtime)
		let function = try compileDelegate(name, calling: target, on: origin, type, at: position, &runtime)
		setLine(position)
		try emitClassCall(native, type, name: name, function: function, at: position)
		noteEarlyMember(native, type, name: name, function, at: position, runtime)
	}

	// Whether a body declares `multi` candidates of a name.
	private func hasCandidates(_ name: String, in statements: [Statement]) -> Bool {
		TreeSurvey.methods(in: statements).contains {
			$0.scope == nil && !$0.isPrivate && $0.multiplicity != .single && $0.name == name
		}
	}

	private func candidatesBeside(_ name: String, packageName: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.adHoc(payload: "Cannot have a multi candidate for '\(name)' when an only method is also in the package '\(packageName)'"),
			at: position, in: source)
	}

	// The error for a second method of one name in a class or a role.
	func duplicateMethod(_ name: String, keyword: String, packageName: String, at position: Int) -> SyntaxError {
		SyntaxError(
			.custom(
				typeName: "X::Method::Duplicate",
				fields: [
					SyntaxError.Field("method-type", .string(keyword)),
					SyntaxError.Field("method", .string(name)),
					SyntaxError.Field("typename", .string(packageName)),
				],
				message: "Package '\(packageName)' already has a \(keyword) '\(name)' (did you mean to declare a multi method?)"
			),
			at: position,
			in: source
		)
	}

	// The code of such a method, `method name(|c) { ORIGIN.target(|c) }`.
	// What the last call gives is handed on as it is, with its container.
	private mutating func compileDelegate(
		_ name: String,
		calling method: String,
		on origin: DelegateSource,
		_ type: TypeID?,
		at position: Int,
		_ runtime: inout Runtime
	) throws -> CompiledFunction {
		beginFunction(kind: .routine, name: name, parameterCount: 2, closureType: .method, at: position)
		defer { endFunction() }
		var invocant = ParameterInfo(name: "", type: type ?? .mu)
		invocant.isInvocant = true
		invocant.absentType = invocant.type
		builder.declareParameter(0, invocant)
		var rest = ParameterInfo(name: "c", type: .any)
		rest.kind = .capture
		rest.shown = "|c"
		builder.declareParameter(1, rest)
		builder.bindsSignature = true
		// The number of the name, the object that has the method, the
		// arguments.
		let window = try allocate(3, at: position)
		let target = window.advanced(by: 1)
		builder.emit(.decont, target, Register(0))
		setLine(position)
		switch origin {
		case .method(let inner):
			builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern(inner)), target, argumentCount: 1)
		case .attribute(let attribute, let scope):
			try emitDelegateAttribute(attribute, from: scope, into: target, at: position, &runtime)
		}
		builder.emit(.decont, target, target)
		builder.emitLoadInt(window, Int64(runtime.symbols.intern(method).id))
		builder.emit(.move, target.advanced(by: 1), Register(1))
		let site = builder.constant(callSite: [.positional, .flattened], callee: .methodName)
		builder.emitCallWith(window, argumentCount: 2, callSite: site)
		builder.emit(.ret, window)
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// Replaces the invocant in `target` with the value of an attribute of
	// it, read from the slot at every call. A type object has no slots:
	// there the attribute is what one is that nothing was stored in, an
	// empty array or hash, or the type it was declared with. The register
	// behind `target` is used.
	private mutating func emitDelegateAttribute(
		_ attribute: RakuKitSyntax.AttributeDeclaration, from scope: ScopeID, into target: Register, at position: Int, _ runtime: inout Runtime
	) throws {
		let isInstance = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfDefined, target, to: isInstance)
		switch attribute.variable.sigil {
		case .array, .hash:
			let container = builder.constant(typeObject: attribute.variable.sigil == .array ? .array : .hash)
			builder.emit(.loadConst, target, container)
			builder.emitCallMethod(builder.constant(symbol: runtime.symbols.intern("new")), target, argumentCount: 1)
		default:
			var unset = TypeID.any
			if let constraint = attribute.type, let declared = typeID(named: constraint.name.text, from: scope, runtime) {
				unset = declared
			}
			let typeObject = builder.constant(typeObject: unset)
			builder.emit(.loadConst, target, typeObject)
		}
		builder.emitJump(to: done)
		builder.bind(isInstance)
		try emitAttributeKey(attribute.variable, into: target.advanced(by: 1), runtime)
		builder.emitCallNative(runtime.classIntrinsics.attributeValue, target, argumentCount: 2)
		builder.bind(done)
	}

	// MARK: Attributes

	// Gives a class, or the class a role is being composed into (`type` is
	// nil then), what the trait on its attributes asks for: the methods
	// that go by a name, and for the rest the mark on the attribute and the
	// method that judges a name. Called when the methods of the body have
	// been given to the class and no accessor has: `taken` are the names
	// of the methods, and gets those made here, so that an accessor written
	// behind such an attribute gives way. `statements` is the body with the
	// scope `scope`.
	@inline(never)
	mutating func emitAttributeDelegates(
		of attributes: [RakuKitSyntax.AttributeDeclaration],
		in statements: [Statement],
		scope: ScopeID,
		_ type: TypeID?,
		packageName: String,
		taken: inout Set<String>,
		_ runtime: inout Runtime
	) throws {
		for attribute in attributes where !attribute.handles.isEmpty {
			let found = try delegations(of: attribute, from: scope)
			for delegate in found.named {
				let name = delegate.name
				if hasCandidates(name, in: statements) {
					throw candidatesBeside(name, packageName: packageName, at: delegate.position)
				}
				// The attribute itself stands in front of its trait: an
				// accessor of its own name is the method there is.
				let hasAccessor = attributes.contains {
					$0.hasAccessor && $0.variable.name == name && $0.variable.range.lowerBound < delegate.position
				}
				if hasAccessor || !taken.insert(name).inserted {
					throw duplicateMethod(name, keyword: "method", packageName: packageName, at: delegate.position)
				}
				try emitDelegate(name, calling: delegate.target, on: .attribute(attribute, scope), type, at: delegate.position, &runtime)
			}
			var held: [String] = []
			for term in found.computed {
				held.append(try emitComputedDelegation(term, of: attribute, scope: scope, &runtime))
			}
			if !found.judges.isEmpty || !held.isEmpty {
				try emitJudgedDelegation(of: attribute, by: found.judges, and: held, type, &runtime)
			}
		}
	}

	// Computes a term behind `handles`, once: the runtime gives the class a
	// method for every name in the value and hands back the list of what is
	// no name. The list stays in a register of the body under a name no
	// program can write, which is returned: the method that judges a name
	// captures it.
	private mutating func emitComputedDelegation(
		_ term: Expr, of attribute: RakuKitSyntax.AttributeDeclaration, scope: ScopeID, _ runtime: inout Runtime
	) throws -> String {
		let position = term.range.lowerBound
		guard let native = runtime.findRoutine(Runtime.delegateNamesRoutineName) else {
			throw notYetImplemented("The trait 'handles' with a value that is computed", at: position)
		}
		// Which methods the class has shows only when its body runs.
		spoilEarlyBuild()
		let home = try allocate(at: position)
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitAttributeKey(attribute.variable, into: window, runtime)
		try emitValue(term, into: window.advanced(by: 1), &runtime)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		builder.emit(.move, home, window)
		release(to: mark)
		let name = "handles value \(position)"
		variableRegisters[scope, default: [:]][name] = home
		return name
	}

	// Marks an attribute as one that answers for missing methods, and gives
	// the class the method that says for which, unless that is every method
	// the value has. `held` are the names of the registers with the values
	// that were computed.
	private mutating func emitJudgedDelegation(
		of attribute: RakuKitSyntax.AttributeDeclaration, by judges: [Expr], and held: [String], _ type: TypeID?, _ runtime: inout Runtime
	) throws {
		let position = attribute.variable.range.lowerBound
		if !held.isEmpty || !judges.allSatisfy({ CodeGenerator.isWhateverTerm($0) }) {
			let native = try memberNative(.privateMethod, at: position, runtime)
			let function = try compileJudge(judges, and: held, type, at: position, &runtime)
			let name = Runtime.delegationJudge(for: attribute.storageName)
			setLine(position)
			try emitClassCall(native, type, name: name, function: function, at: position)
			if runtime.heap.captureCount(of: function.code) == 0 {
				noteEarlyMember(native, type, name: name, function, at: position, runtime)
			} else {
				// Built ahead without its judge, the class would answer
				// for every method the value has.
				spoilEarlyBuild()
			}
		}
		if let type {
			// A fact about the attribute, known before anything runs.
			let sigil = coreSigil(attribute.variable.sigil)
			guard let index = runtime.types.attributeIndex(named: attribute.variable.name, sigil: sigil, in: type) else {
				throw internalError("The class has no attribute '\(attribute.storageName)'", at: position)
			}
			runtime.delegateAll(toAttribute: index, of: type)
			return
		}
		let mark = nextRegister
		let key = try allocate(at: position)
		try emitAttributeKey(attribute.variable, into: key, runtime)
		try emitAttributeDelegation(key: key, at: position, runtime)
		release(to: mark)
	}

	// The method that judges a name: the invocant, the name, a `Str`, and
	// whether the value of the attribute has a method of it. True when one
	// of the terms, or of the values in the registers called `held` of the
	// body around it, takes the name.
	private mutating func compileJudge(
		_ judges: [Expr], and held: [String], _ type: TypeID?, at position: Int, _ runtime: inout Runtime
	) throws -> CompiledFunction {
		beginFunction(kind: .routine, name: "!handles", parameterCount: 3, closureType: .method, at: position)
		defer { endFunction() }
		var invocant = ParameterInfo(name: "", type: type ?? .mu)
		invocant.isInvocant = true
		invocant.absentType = invocant.type
		builder.declareParameter(0, invocant)
		builder.declareParameter(1, ParameterInfo(name: "name", type: .any))
		builder.declareParameter(2, ParameterInfo(name: "has", type: .any))
		// The name is the topic of this code. A block among the terms has a
		// topic of its own, but only where the code around it has one: else
		// it would read the one of the program.
		pushTopic(Register(1))
		let window = try allocate(3, at: position)
		let isTaken = builder.newLabel()
		for name in held {
			guard let location = locate(name), let native = runtime.findRoutine(Runtime.delegationSelectorRoutineName) else {
				throw internalError("The value behind 'handles' has no storage", at: position)
			}
			emitLoad(location, into: window)
			emitSelection(native, window, at: position)
			builder.emitJump(.jumpIfTrue, window, to: isTaken)
		}
		for judge in judges {
			if CodeGenerator.isWhateverTerm(judge) {
				builder.emit(.move, window, Register(2))
			} else if case .term("**") = judge.kind {
				builder.emitLoadBool(window, true)
			} else {
				let place = judge.range.lowerBound
				guard let native = runtime.findRoutine(Runtime.delegationSelectorRoutineName) else {
					throw notYetImplemented("The trait 'handles' on an attribute with anything but names and '*'", at: place)
				}
				try emitValue(judge, into: window, &runtime)
				// A role has its methods in the class that stands in for it.
				try emitPunIfRole(window, at: place, &runtime)
				emitSelection(native, window, at: place)
			}
			builder.emitJump(.jumpIfTrue, window, to: isTaken)
		}
		builder.emitLoadBool(window, false)
		builder.bind(isTaken)
		builder.emit(.ret, window)
		popTopic()
		let code = try builder.finish(&runtime)
		runtime.heap.protect(.object(code))
		return CompiledFunction(code: code, captureNames: captureNames)
	}

	// Asks whether the value in the first of three registers takes the name
	// the code around was called with.
	private mutating func emitSelection(_ native: NativeID, _ window: Register, at position: Int) {
		builder.emit(.move, window.advanced(by: 1), Register(1))
		builder.emit(.move, window.advanced(by: 2), Register(2))
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
	}

	// Marks an attribute of a role when the body of the role runs for a
	// class. `key` holds the key of the attribute.
	@inline(never)
	mutating func emitAttributeDelegation(key: Register, at position: Int, _ runtime: borrowing Runtime) throws {
		guard let native = runtime.findRoutine(Runtime.delegateAllRoutineName) else {
			throw internalError("The runtime cannot make an attribute answer for other methods", at: position)
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		builder.emit(.move, window, key)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 1)
		release(to: mark)
	}
}
