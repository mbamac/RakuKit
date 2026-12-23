// The code generator: subscripts with several dimensions (`@a[1;2]`,
// `%h{'a';'b'}`) and declarations with a shape (`my @a[2;3]`).
//
// A subscript with dimensions that are each one index by the way they are
// written (a whole number, a variable with `$`, arithmetic on those) goes
// to a routine of the runtime, which looks at what is subscripted when the
// program runs: an array with a fixed shape, an object whose class answers
// the subscript itself, or anything else, gone down into one dimension
// after the other.
//
// Every other subscript with dimensions (a dimension that may pick several
// elements, an adverb, braces) is a call of the routine of the library
// that walks such dimensions, as it was before there was a node for them.
// Only an array with a fixed shape and an object whose class answers `[ ]`
// are asked first, where the runtime has a routine for what is written.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// The name of the routine of the library that walks the dimensions of
	// `[ ]`, and the one for `{ }`.
	static let dimensionedElementRoutineName = "ELEMENT-AT-DIMENSIONS"
	static let dimensionedKeyRoutineName = "ELEMENT-AT-KEYS"

	// The name the register of what is subscripted goes by while the call
	// of the library is compiled around it.
	static let dimensionBaseName = " dimension base"

	// Tells whether a dimension is one index whatever the program does: a
	// whole number written out, a variable with `$` (a list in a container
	// is one index), or arithmetic on such.
	static func isSingleDimension(_ index: Expr) -> Bool {
		switch index.kind {
		case .integer:
			return true
		case .variable(let variable):
			return variable.sigil == .scalar
		case .infix(let reference, let left, let right):
			return ["+", "-", "*", "div", "%", "mod"].contains(reference.symbol) && isSingleDimension(left) && isSingleDimension(right)
		default:
			return false
		}
	}

	// A subscript with dimensions, read for `access`: for its value, as it
	// is, or as the target of an assignment written straight to it.
	@inline(never)
	mutating func emitDimensionSubscript(
		_ expression: Expr, _ access: DimensionAccess, into target: Register, _ runtime: inout Runtime
	) throws {
		guard case .dimensionSubscript(let node) = expression.kind else {
			throw misplacedExpression(at: expression.range.lowerBound)
		}
		let position = expression.range.lowerBound
		if node.kind == .positional, node.adverbs.isEmpty, node.dimensions.allSatisfy(CodeGenerator.isSingleDimension) {
			let name: String
			switch access {
			case .value:
				name = Runtime.dimensionValueRoutineName
			case .element:
				name = Runtime.dimensionElementRoutineName
			case .store:
				name = Runtime.dimensionStoreRoutineName
			}
			if let native = runtime.findRoutine(name) {
				let mark = nextRegister
				let window = try allocate(node.dimensions.count + 1, at: position)
				try emitExpression(node.base, into: window, &runtime)
				for (index, dimension) in node.dimensions.enumerated() {
					try emitValue(dimension, into: window.advanced(by: index + 1), &runtime)
				}
				setLine(node.bracketRange.lowerBound)
				builder.emitCallNative(native, window, argumentCount: node.dimensions.count + 1)
				builder.emit(.move, target, window)
				release(to: mark)
				if access == .value {
					builder.emit(.decont, target, target)
				}
				return
			}
		}
		try emitWalkedDimensions(node, access, at: position, into: target, &runtime)
		if access == .value {
			builder.emit(.decont, target, target)
		}
	}

	// A subscript with dimensions that goes to the routine of the library,
	// unless what is subscripted turns out to answer the dimensions as a
	// whole and the runtime has a routine for what is written: the element
	// without an adverb, `:exists` and `:delete`.
	@inline(never)
	mutating func emitWalkedDimensions(
		_ node: DimensionSubscript, _ access: DimensionAccess, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		var owned: NativeID? = nil
		if node.kind == .positional {
			if node.adverbs.isEmpty {
				owned = runtime.findRoutine(access == .store ? Runtime.dimensionStoreRoutineName : Runtime.dimensionElementRoutineName)
			} else if node.adverbs.count == 1, node.adverbs[0].key == "exists" {
				owned = runtime.findRoutine(Runtime.dimensionExistsRoutineName)
			} else if node.adverbs.count == 1, node.adverbs[0].key == "delete" {
				owned = runtime.findRoutine(Runtime.dimensionDeleteRoutineName)
			}
		}
		guard let owned, let asker = runtime.findRoutine(Runtime.dimensionOwnerRoutineName) else {
			try emitNamedCall(dimensionCall(node, base: node.base), at: position, into: target, &runtime)
			return
		}
		// What is subscripted is computed once, and asked.
		let mark = nextRegister
		let base = try allocate(at: position)
		try emitExpression(node.base, into: base, &runtime)
		let answer = try allocate(at: position)
		builder.emit(.move, answer, base)
		setLine(node.bracketRange.lowerBound)
		builder.emitCallNative(asker, answer, argumentCount: 1)
		let walked = builder.newLabel()
		let done = builder.newLabel()
		builder.emitJump(.jumpIfFalse, answer, to: walked)
		// It answers the dimensions itself: all of them at once.
		let inner = nextRegister
		let count = node.dimensions.count + 1 + node.adverbs.count
		let window = try allocate(count, at: position)
		builder.emit(.move, window, base)
		for (index, dimension) in node.dimensions.enumerated() {
			try emitExpression(dimension, into: window.advanced(by: index + 1), &runtime)
		}
		if let adverb = node.adverbs.first {
			try emitValue(adverb.value, into: window.advanced(by: node.dimensions.count + 1), &runtime)
		}
		setLine(node.bracketRange.lowerBound)
		builder.emitCallNative(owned, window, argumentCount: count)
		builder.emit(.move, target, window)
		release(to: inner)
		builder.emitJump(to: done)
		builder.bind(walked)
		// Anything else: the routine of the library, with the register of
		// what is subscripted under a name.
		let alias = Variable(sigil: .scalar, name: CodeGenerator.dimensionBaseName, range: node.base.range)
		pushName(alias.text, base)
		try emitNamedCall(
			dimensionCall(node, base: Expr(kind: .variable(alias), range: node.base.range)), at: position, into: target, &runtime)
		popTopic()
		builder.bind(done)
		release(to: mark)
	}

	// The call of the routine of the library for a subscript with
	// dimensions: what is subscripted, the dimensions, and every adverb as
	// an argument passed by name. Indices listed with commas in one
	// dimension stay together as one list.
	func dimensionCall(_ node: DimensionSubscript, base: Expr) -> Call {
		var arguments: [Argument] = [.positional(base)]
		for dimension in node.dimensions {
			if case .listInfix(let reference, _) = dimension.kind, reference.symbol == "," {
				let statement = Statement(kind: .expression(dimension), range: dimension.range)
				arguments.append(.positional(Expr(kind: .parentheses([statement]), range: dimension.range)))
			} else {
				arguments.append(.positional(dimension))
			}
		}
		for adverb in node.adverbs {
			arguments.append(.named(NamedArgument(name: adverb.key, nameRange: adverb.keyRange, value: adverb.value)))
		}
		let name = node.kind == .positional ? CodeGenerator.dimensionedElementRoutineName : CodeGenerator.dimensionedKeyRoutineName
		let start = node.bracketRange.lowerBound
		let range = base.range.union(node.bracketRange)
		return Call(
			name: Name(parts: [name]), nameRange: SourceRange(start, start),
			arguments: ArgumentList(arguments: arguments, range: range), hasInvocantArgument: true)
	}

	// `target[a;b] := value`: the routine of the runtime takes what is
	// subscripted, the dimensions and the value as they are. Braces with
	// several keys pick a list of elements, which takes no binding: that
	// is refused when the program runs, as for a slice.
	@inline(never)
	mutating func emitDimensionBinding(
		_ node: DimensionSubscript, _ value: Expr, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws {
		guard node.kind == .positional, node.adverbs.isEmpty, let native = runtime.findRoutine(Runtime.dimensionBindRoutineName) else {
			// A list of elements: bound like a slice taken with the star.
			let star = Expr(kind: .term("*"), range: node.bracketRange)
			let slice = Subscript(base: node.base, kind: node.kind, index: star, bracketRange: node.bracketRange)
			try emitSubscriptBinding(slice, value, at: position, into: target, &runtime)
			return
		}
		let mark = nextRegister
		let count = node.dimensions.count + 2
		let window = try allocate(count, at: position)
		try emitExpression(node.base, into: window, &runtime)
		for (index, dimension) in node.dimensions.enumerated() {
			try emitExpression(dimension, into: window.advanced(by: index + 1), &runtime)
		}
		try emitExpression(value, into: window.advanced(by: count - 1), &runtime)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// MARK: Declarations with a shape

	// A new array of the declared kind with the shape written, in
	// `target`: the sizes are computed now, and the routine of the runtime
	// makes the array. The star alone gives an array without a shape.
	//
	// `asModel` asks for the model of the arrays of an attribute instead:
	// the sizes are handed over as they are and read when an object is
	// made.
	@inline(never)
	mutating func emitShapedArray(
		type: TypeConstraint?, name: String, _ shape: ShapeDeclaration, asModel: Bool = false, into target: Register,
		at position: Int, _ runtime: inout Runtime
	) throws {
		guard let maker = runtime.findRoutine(asModel ? Runtime.shapeModelRoutineName : Runtime.shapedArrayRoutineName) else {
			throw notYetImplemented("Shapes in variable declarations", at: position)
		}
		let mark = nextRegister
		let count = shape.dimensions.count + 1
		let window = try allocate(count, at: position)
		if let type, type.native != nil {
			// An array of a native type: one like the array made now.
			let model = try makeNativeArray(type, name: name, &runtime)
			builder.emit(.loadConst, window, builder.constant(rooted: model))
		} else {
			// The descriptor of the elements, as for a variable without
			// a shape.
			var descriptor = builder.constant(descriptorWithConstraint: .mu, defaultType: .any, name: name)
			if let type {
				let types = try declaredVariableTypes(type, &runtime)
				descriptor = builder.constant(
					descriptorWithConstraint: types.constraint, defaultType: types.initial, name: name,
					definedness: CodeGenerator.descriptorDefinedness(of: type))
			}
			builder.emit(.loadConst, window, descriptor)
		}
		for (index, dimension) in shape.dimensions.enumerated() {
			if asModel {
				// The size as code, run when an object is made: a variable
				// or a constant in it has its value by then, which it need
				// not have while the body of the class runs.
				let function = try compileWhateverCode(
					WhateverCode(body: dimension, parameterCount: 0), at: dimension.range.lowerBound, &runtime)
				setLine(dimension.range.lowerBound)
				emitClosure(function, into: window.advanced(by: index + 1))
			} else {
				try emitExpression(dimension, into: window.advanced(by: index + 1), &runtime)
			}
		}
		setLine(shape.range.lowerBound)
		builder.emitCallNative(maker, window, argumentCount: count)
		builder.emit(.move, target, window)
		release(to: mark)
	}

	// `has @.a[2;3]`: tells the class or the role, when its body runs,
	// the model of the arrays of the attribute. `key` holds the key of
	// the attribute.
	@inline(never)
	mutating func emitAttributeShape(
		_ attribute: RakuKitSyntax.AttributeDeclaration, _ shape: ShapeDeclaration, key: Register, at position: Int,
		_ runtime: inout Runtime
	) throws {
		guard attribute.variable.sigil == .array, let native = runtime.findRoutine(Runtime.attributeContainerRoutineName) else {
			throw notYetImplemented("Shapes in attribute declarations", at: position)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitShapedArray(
			type: attribute.type, name: attribute.variable.text, shape, asModel: true, into: window.advanced(by: 1), at: position,
			&runtime)
		builder.emit(.move, window, key)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 2)
		release(to: mark)
	}

	// `my @a[2;3]`, with or without a type and an initializer: the
	// variable is bound to an array with the shape, made when the
	// declaration runs, and the initializer is assigned to that array. A
	// `state` variable is given its array the first time the declaration
	// is reached.
	@inline(never)
	mutating func emitShapedDeclaration(
		_ declaration: VariableDeclaration, _ shape: ShapeDeclaration, at position: Int, into target: Register,
		_ runtime: inout Runtime
	) throws {
		let name = declaration.variable.text
		if declaration.scope == .state, locate(CodeGenerator.stateHomeName(name, in: lexicalScope)) != nil {
			// The array with the shape was made with the storage of the
			// block's `state` variables: what is left is the plain
			// declaration, whose initializer runs once.
			var plain = declaration
			var traits = declaration.traits
			traits.shape = nil
			plain.traits = traits
			try emitExpression(Expr(kind: .declaration(plain), range: declaration.variable.range), into: target, &runtime)
			return
		}
		if case .bind(_)? = declaration.initializer {
			throw SyntaxError(
				.custom(typeName: "X::Bind", fields: [], message: "Cannot use bind operator with this left-hand side"),
				at: position, in: source)
		}
		guard declaration.traits.defaultValue == nil, declaration.traits.containerType == nil, isBoxed(name),
			let location = locate(name)
		else {
			throw notYetImplemented("A shape on the variable '\(name)' declared this way", at: position)
		}
		var skip: Label?
		if declaration.scope == .state {
			skip = try emitStateOnceGuard(at: position, &runtime)
		}
		let mark = nextRegister
		let window = try allocate(2, at: position)
		try emitShapedArray(type: declaration.type, name: name, shape, into: window.advanced(by: 1), at: position, &runtime)
		// The cell itself, from the register or from the captures: a
		// closure sees the array with the shape too.
		emitLoad(location, into: window)
		setLine(position)
		builder.emitCallNative(runtime.intrinsics.bindVariable, window, argumentCount: 2)
		if case .assign(let initial)? = declaration.initializer {
			// As in a list assignment: the right side as it is.
			let value = try allocate(at: position)
			try emitExpression(initial, into: value, &runtime)
			setLine(position)
			emitLoadVariable(name, location, into: window)
			builder.emit(.assign, window, value)
		}
		release(to: mark)
		if let skip {
			builder.bind(skip)
		}
		emitLoadVariable(name, location, into: target)
	}
}
