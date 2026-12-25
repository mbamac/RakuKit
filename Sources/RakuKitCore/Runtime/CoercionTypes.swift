// Types that narrow or coerce: `Int:D`, `Int()`, `Int(Str)`, `Int:D(Str)`.
//
// Such a type is a type of its own in the type table, with a name the way
// it is written and a record here that says what it is made of: the type a
// value ends up with (the target), what is asked about that value being
// defined, and, for a coercion, the type a value may have instead (the
// source). No value has such a type; a place typed with one asks the
// functions of this file.
//
// A value is taken as it is when it is of the target and defined the way
// the type asks. Otherwise, for a coercion, the value has to be taken by the
// source, itself perhaps a coercion, which is carried out first; then the
// method of the value named like the target is called, or, without one, the
// method `COERCE` of the target. What comes back has to be of the target; a
// `Failure` passes as it is.
//
// A parameter is coerced by the code of its routine, at the start, and a
// variable by the slow path of an assignment: neither the binding of a
// call nor the instruction that assigns runs a method.

/// What a type that narrows or coerces is made of.
struct CoercionRecord: Hashable {
	// The type a value has once it is taken.
	var target: TypeID
	// The type a value may have instead, to be turned into the target; the
	// null type for a type that only narrows (`Int:D`).
	var source: TypeID
	// What is asked about the value of the target type being defined.
	var definedness: ParameterInfo.Definedness
}

extension Runtime {
	// MARK: The types

	/// The name of the routine that turns an argument into what a
	/// parameter typed with a coercion holds: the value, then the type
	/// object. It returns the value to bind, or nothing when the type does
	/// not take the value.
	public static let coerceArgumentRoutineName = "coerce argument"

	/// The name of the routine that gives a variable a condition on top of
	/// its type: the variable as it is (the container of a scalar, an array
	/// or a hash), then the type object of a subset. Every value assigned
	/// from then on has to belong to the subset; for an array or a hash,
	/// every element.
	public static let constrainVariableRoutineName = "constrain variable"

	/// The type that narrows or coerces, if it was made before.
	public func existingCoercionType(target: TypeID, definedness: ParameterInfo.Definedness, source: TypeID) -> TypeID? {
		coercionIndex[CoercionRecord(target: target, source: source, definedness: definedness)]
	}

	/// The type that takes a value of `target`, defined the way
	/// `definedness` says, or a value `source` takes and turns it into
	/// such a value. Made once for each combination.
	///
	/// - Parameters:
	///   - target: The type of the value in the end; it may be a subset.
	///   - definedness: What is asked about that value being defined.
	///   - source: The type a value may have instead, itself perhaps a type
	///     made here; `TypeID.null` for a type that only narrows.
	/// - Returns: The type. Its name is the way the type is written:
	///   `Int:D`, `Int(Any)`, `Int:D(Str)`.
	public mutating func coercionType(target: TypeID, definedness: ParameterInfo.Definedness, source: TypeID) -> TypeID {
		let record = CoercionRecord(target: target, source: source, definedness: definedness)
		if let made = coercionIndex[record] {
			return made
		}
		var name = types.name(of: target)
		switch definedness {
		case .any:
			break
		case .defined:
			name += ":D"
		case .undefined:
			name += ":U"
		}
		if source != .null {
			name += "(" + types.name(of: source) + ")"
		}
		// A name written the same way may stand for a type already (two
		// classes of one name in two scopes); the name then answers for
		// the type made last, like any other name.
		guard let type = try? defineType(name: name, parents: [.any]) else {
			fatalError("RakuKit: the type \(name) cannot be defined")
		}
		coercionRecords[type.raw] = record
		coercionIndex[record] = type
		// Matched against, the type takes what a place typed with it
		// takes. The function was registered when the runtime was set
		// up; only the entry of the type is new.
		if let native = findRoutine(Runtime.coercionTypeAcceptsRoutineName) {
			types.addMethod(.nativeFunction(native), named: symbols.intern("ACCEPTS"), to: type)
		}
		return type
	}

	/// Tells whether a type is one that narrows or coerces.
	public func isCoercionType(_ type: TypeID) -> Bool {
		!coercionRecords.isEmpty && coercionRecords[type.raw] != nil
	}

	/// The type a value has once a type that narrows or coerces has taken
	/// it; the type itself for any other type.
	public func coercionTarget(of type: TypeID) -> TypeID {
		coercionRecords[type.raw]?.target ?? type
	}

	/// The type a coercion takes values of to turn them into its target;
	/// `TypeID.null` for every type that is no coercion.
	public func coercionSource(of type: TypeID) -> TypeID {
		coercionRecords[type.raw]?.source ?? .null
	}

	/// What a type that narrows or coerces asks about the value it ends
	/// up with being defined.
	public func coercionDefinedness(of type: TypeID) -> ParameterInfo.Definedness {
		coercionRecords[type.raw]?.definedness ?? .any
	}

	/// The one type of the hierarchy whose values a type takes, for the
	/// places that compare types by name: the binding of a call and the
	/// order of `multi` candidates.
	///
	/// A subset stands for the type it refines. A coercion stands for its
	/// source when the target is a kind of the source (`Int(Cool)`,
	/// `Int()`), since a value of either is then a value of the source.
	///
	/// - Returns: The type, or `nil` for a coercion whose target and
	///   source are not related (`Int(Str)`): no single type covers both,
	///   and the code of the callee checks the argument.
	public func bindingType(of type: TypeID) -> TypeID? {
		let base = types.subsetBase(of: type)
		guard let record = coercionRecords[base.raw] else {
			return base
		}
		guard let target = bindingType(of: record.target) else {
			return nil
		}
		if record.source == .null {
			return target
		}
		guard let source = bindingType(of: record.source) else {
			return nil
		}
		if source == .mu || types.isSubtype(target, of: source) {
			return source
		}
		if types.isSubtype(source, of: target) {
			return target
		}
		return nil
	}

	// MARK: Asking and coercing

	// Whether a value is defined the way a type asks.
	func fitsDefinedness(_ value: Value, _ definedness: ParameterInfo.Definedness) -> Bool {
		switch definedness {
		case .any:
			return true
		case .defined:
			return heap.isInstance(value)
		case .undefined:
			return !heap.isInstance(value)
		}
	}

	/// Tells whether a type that narrows or coerces takes a value: the
	/// value is of the target and defined as asked, or the source takes
	/// it. Nothing is coerced. For any other type the answer is that of
	/// ``belongs(_:to:)``.
	///
	/// - Parameters:
	///   - value: The value; a container is replaced by its content. The
	///     caller roots it.
	///   - type: The type.
	/// - Throws: ``Raise`` for what the condition of a subset on the way
	///   throws.
	public mutating func coercionAccepts(_ value: Value, _ type: TypeID) throws(Raise) -> Bool {
		let given = heap.decont(value)
		guard let record = coercionRecords[type.raw] else {
			return try belongs(given, to: type)
		}
		if heap.typeID(of: given) == .null {
			return false
		}
		if try belongs(given, to: record.target), fitsDefinedness(given, record.definedness) {
			return true
		}
		if record.source == .null {
			return false
		}
		return try coercionAccepts(given, record.source)
	}

	/// Turns a value into what a place typed with a type that narrows or
	/// coerces holds.
	///
	/// - Parameters:
	///   - value: The value; a container is replaced by its content. The
	///     caller roots it.
	///   - type: The type; for one that neither narrows nor coerces the
	///     value comes back when it belongs to the type.
	/// - Returns: The value to hold, not rooted: the value itself when it
	///   is of the target, what the coercion gave otherwise, which may be
	///   a `Failure`. ``Value/absent`` when the type does not take the
	///   value.
	/// - Throws: ``Raise`` of class `X::Coerce::Impossible` when no method
	///   coerces or the answer is not of the target, and whatever the
	///   method throws.
	public mutating func coerced(_ value: Value, through type: TypeID) throws(Raise) -> Value {
		let given = heap.decont(value)
		guard let record = coercionRecords[type.raw] else {
			return try belongs(given, to: type) ? given : .absent
		}
		let actual = heap.typeID(of: given)
		if actual == .null {
			return .absent
		}
		if try belongs(given, to: record.target), fitsDefinedness(given, record.definedness) {
			return given
		}
		if record.source == .null {
			return .absent
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		// The source first: a coercion nested in this one makes the value
		// the method below is called on.
		let subject = heap.keep(try coerced(given, through: record.source))
		if subject.isAbsent {
			return .absent
		}
		// The class at the bottom of the target: a subset stands for the
		// type it refines, and a type that narrows (`subset B of Str:D`)
		// for the type it narrows. The method called is named like that
		// class.
		var nominal = types.subsetBase(of: record.target)
		var bottomDefinedness = ParameterInfo.Definedness.any
		while let inner = coercionRecords[nominal.raw] {
			if bottomDefinedness == .any {
				bottomDefinedness = inner.definedness
			}
			nominal = types.subsetBase(of: inner.target)
		}
		let targetName = types.name(of: nominal)
		if !heap.isInstance(subject) {
			// A type object. One of the target itself comes back from the
			// conversion as it went in, which is not what a type that
			// asks for an instance takes; `Nil` is no argument such a
			// type could make anything of. `Any` and `Nil` otherwise go
			// on to the method, which makes the empty value of the
			// target of them; any other type object makes nothing.
			if try belongs(subject, to: record.target) {
				let shown = targetName + (record.definedness == .defined ? ":D" : record.definedness == .undefined ? ":U" : "")
				let hint = "method \(targetName) returned a type object \(typeName(of: subject))"
				let sourceName = types.name(of: actual)
				throw raise(
					.impossibleCoercion,
					"Impossible coercion from '\(sourceName)' into '\(shown)': \(hint)",
					fields: [
						FaultField("target-type", .type(targetName)),
						FaultField("from-type", .type(sourceName)),
						FaultField("hint", .string(hint)),
					]
				)
			}
			if subject == nilValue, record.definedness == .defined {
				throw raise(
					.invalidConcreteness,
					Runtime.wrapWords(
						"Parameter must be an object instance of type '\(targetName)', not a type object of type 'Nil'. Did you forget a '.new'?"))
			}
			// A class of the program that says itself how it becomes the
			// target is asked, type object or not.
			let asksClass = types.classInfo(heap.typeID(of: subject)) != nil
				&& findMethod(symbols.intern(targetName), on: subject).kind == .code
			if subject != nilValue, actual != .any, !asksClass {
				// One whole sentence for each article.
				let first = targetName.unicodeScalars.first.map { String($0) } ?? ""
				if ["A", "E", "I", "O", "U"].contains(first) {
					throw raise(.adHoc, "Cannot create an \(targetName) from a '\(types.name(of: actual))' type object")
				}
				throw raise(.adHoc, "Cannot create a \(targetName) from a '\(types.name(of: actual))' type object")
			}
		}
		let own = symbols.intern(targetName)
		var method = targetName
		let answer: Value
		// What the conversion is asked of: a role is stood in for by its
		// class.
		var wantedType = nominal
		if types.isRole(nominal), let pun = try? punType(of: nominal) {
			wantedType = pun
		}
		let wanted = Value.object(types.typeObject(of: wantedType))
		let general = symbols.intern("COERCE")
		let numeric = symbols.intern("Numeric")
		if findMethod(own, on: subject).isPresent {
			answer = heap.keep(try callMethod(own, on: subject))
		} else if !heap.isInstance(subject), nominal == .int || nominal == .num || nominal == .rat,
			findMethod(numeric, on: subject).isPresent
		{
			// `Any` or `Nil` into a number: the number such a value
			// stands for, which is zero, said with the warning of a
			// value used without ever being set; then into the target.
			let number = heap.keep(try callMethod(numeric, on: subject))
			answer = findMethod(own, on: number).isPresent ? heap.keep(try callMethod(own, on: number)) : number
		} else if findMethod(general, on: wanted).isPresent {
			answer = heap.keep(try callMethod(general, on: wanted, [subject]))
			method = "COERCE"
		} else if types.classInfo(wantedType) != nil {
			// A class of the program without either: its `new`, when it
			// takes the one value. A `new` that does not is no way to
			// convert.
			do {
				answer = heap.keep(try callMethod(symbols.intern("new"), on: wanted, [subject]))
			} catch {
				throw impossibleCoercion(from: actual, to: nominal, "no acceptable coercion method found")
			}
			method = "new"
		} else {
			throw impossibleCoercion(from: actual, to: nominal, "no acceptable coercion method found")
		}
		let result = try checkCoerced(answer, from: actual, to: wantedType, by: method)
		if !isFailure(result), types.isSubset(record.target) {
			// Of the type the subset refines; the conditions of the
			// subset are asked of what the conversion made.
			let kept = heap.keep(result)
			if !fitsDefinedness(kept, bottomDefinedness) {
				// The type the subset refines asks for an instance, or
				// for a type object, and the conversion made the other.
				let what = heap.isDefined(kept) ? "an instance of" : "a type object"
				throw impossibleCoercion(from: actual, to: record.target, "method \(method) returned \(what) \(typeName(of: kept))")
			}
			if try !meetsConditions(kept, of: record.target) {
				let what = "an instance of \(typeName(of: kept))"
				throw impossibleCoercion(from: actual, to: record.target, "method \(method) returned \(what)")
			}
		}
		if isFailure(result) || fitsDefinedness(result, record.definedness) {
			return result
		}
		// Of the type, but not defined the way the target asks.
		let got = typeName(of: result)
		let what = heap.isDefined(result) ? "an instance of \(got)" : "a type object \(got)"
		let hint = "method \(method) returned \(what)"
		let sourceName = types.name(of: actual)
		let shown = targetName + (record.definedness == .defined ? ":D" : ":U")
		throw raise(
			.impossibleCoercion,
			"Impossible coercion from '\(sourceName)' into '\(shown)': \(hint)",
			fields: [
				FaultField("target-type", .type(targetName)),
				FaultField("from-type", .type(sourceName)),
				FaultField("hint", .string(hint)),
			]
		)
	}

	// Whether a value meets the conditions of a subset and of the subsets
	// it refines, the innermost first, without asking about the type at
	// the bottom: for a value a coercion has just made of that type. The
	// caller roots the value.
	mutating func meetsConditions(_ value: Value, of type: TypeID) throws(Raise) -> Bool {
		guard types.isSubset(type) else {
			return true
		}
		// The type object of the subset is asked nothing.
		if isTypeObject(value, ofSubset: type) {
			return true
		}
		if !(try meetsConditions(value, of: types.directSubsetBase(of: type))) {
			return false
		}
		let condition = subsetRefinement(of: type)
		if condition.isAbsent {
			return true
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let verdict = heap.keep(try call(condition, [value]))
		return try truth(of: verdict)
	}

	// The assignment of a value to a container whose constraint narrows or
	// coerces, or is a subset of such a type: what is stored in the end.
	// ``Value/absent`` for every other constraint. The methods and the
	// conditions are code of the program, so everything the assignment
	// still needs is protected for the calls; `settled` is null when the
	// container keeps its descriptor. The result is not rooted.
	@inline(never)
	mutating func assignedThroughCoercion(
		_ value: Value,
		_ constraint: TypeID,
		to container: ObjRef,
		_ descriptor: ObjRef,
		_ settled: ObjRef
	) throws(Raise) -> Value {
		let base = types.subsetBase(of: constraint)
		guard coercionRecords[base.raw] != nil else {
			return .absent
		}
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(value)
		heap.protect(.object(container))
		heap.protect(.object(descriptor))
		if !settled.isNull {
			heap.protect(.object(settled))
		}
		let made = heap.keep(try coerced(value, through: base))
		if made.isAbsent {
			throw assignmentTypeFailure(value, descriptor, constraint)
		}
		if base != constraint, try !meetsConditions(made, of: constraint) {
			throw assignmentTypeFailure(value, descriptor, constraint)
		}
		return made
	}

	// MARK: A condition on a variable

	// A descriptor with the default, the name and the flags of another,
	// and a constraint of its own. Both arguments are kept alive by the
	// caller.
	mutating func makeDescriptor(like old: ObjRef, constraint: TypeID) -> ObjRef {
		var flags = DescriptorFlags(rawValue: heap.aux(of: old))
		flags.remove(.unconstrained)
		let descriptor = heap.allocate(type: .containerDescriptor, fieldCount: DescriptorLayout.fieldCount, aux: flags.rawValue)
		heap.setField(descriptor, DescriptorLayout.constraint, .object(types.typeObject(of: constraint)))
		heap.setField(descriptor, DescriptorLayout.defaultValue, heap.field(old, DescriptorLayout.defaultValue))
		heap.setField(descriptor, DescriptorLayout.name, heap.field(old, DescriptorLayout.name))
		return descriptor
	}

	/// Gives a variable a constraint in the place of the one it was
	/// declared with: `my $x where * > 0`, for which the compiler makes a
	/// subset of the declared type.
	///
	/// A scalar variable gets a descriptor of its own with that constraint;
	/// what it holds now stays, unchecked. An array or a hash gets the
	/// constraint for its elements; the elements it already has keep
	/// theirs.
	///
	/// - Parameters:
	///   - target: The variable as it is: the container of a scalar
	///     variable, an array or a hash. The caller roots it.
	///   - type: The constraint.
	/// - Throws: ``Raise`` when the target is none of the three, or a
	///   variable of a native type.
	public mutating func constrain(_ target: Value, to type: TypeID) throws(Raise) {
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		heap.protect(target)
		if target.isContainer {
			let old = heap.field(target.ref, ScalarLayout.descriptor).ref
			let flags = DescriptorFlags(rawValue: heap.aux(of: old))
			guard flags.isDisjoint(with: .native), flags.isDisjoint(with: [.vivifying, .uninitialized, .coercing]) else {
				throw raise(.notYetImplemented, "A condition on a variable of this kind not yet implemented. Sorry.")
			}
			let descriptor = makeDescriptor(like: old, constraint: type)
			heap.setField(target.ref, ScalarLayout.descriptor, .object(descriptor))
			return
		}
		if heap.isArray(target) && heap.isDefined(target) {
			let descriptor = makeDescriptor(like: elementDescriptor(target.ref), constraint: type)
			heap.setField(target.ref, ListLayout.descriptor, .object(descriptor))
			return
		}
		if heap.isHash(target) && heap.isDefined(target) {
			let descriptor = makeDescriptor(like: hashElementDescriptor(target.ref), constraint: type)
			heap.setField(target.ref, HashLayout.descriptor, .object(descriptor))
			return
		}
		throw raise(.adHoc, "Cannot give a condition to \(describeForMessage(target))")
	}

	/// Installs the native functions of this file. Called once, when the
	/// runtime is created, behind everything else, so that the numbers of
	/// the native functions before it stay as they are.
	mutating func installCoreCoercionTypes() {
		registerRoutine(Runtime.coerceArgumentRoutineName, CoreCoercionTypes.coerceArgument)
		registerRoutine(Runtime.constrainVariableRoutineName, CoreCoercionTypes.constrainVariable)
		registerRoutine(Runtime.writableArgumentRoutineName, CoreCoercionTypes.writableArgument)
	}

	/// The name of the routine that fails a call whose argument a
	/// parameter typed with a coercion does not take. Four arguments: the
	/// record of the call of a `multi` candidate, or `Nil`; the name of
	/// the parameter; the argument; the type object of the coercion. A
	/// candidate with candidates left gets `True` back and dispatches on;
	/// a junction is handed back to be taken apart; anything else fails
	/// as an argument of the wrong type does. Registered behind every
	/// other routine (`installCoreParameterSupport`).
	public static let coercionRefusedRoutineName = "coercion refused"

	/// The name of the routine that fails a call whose argument does not
	/// meet a condition of its parameter. Five arguments: the record of
	/// the call of a `multi` candidate, or `Nil`; the name of the
	/// parameter; the argument; what was expected as a text, or `Nil` for
	/// a condition without a name; a number: 0, 1 for an optional
	/// parameter that got no argument, 2 for a parameter written as a
	/// value, whose text is the fourth argument. A candidate with
	/// candidates left gets `True` back and dispatches on. Registered
	/// behind every other routine (`installCoreParameterSupport`).
	public static let conditionRefusedRoutineName = "condition refused"

	/// The name of the routine a scalar parameter declared `is rw` checks
	/// its argument with: the argument as it came, then the name of the
	/// parameter. An argument that is no container fails the call with
	/// `X::Parameter::RW`; a container comes back as it is.
	public static let writableArgumentRoutineName = "writable argument"
}

extension ExceptionName {
	/// `X::Parameter::RW`.
	public static let parameterRW = ExceptionName("X::Parameter::RW")
}

extension Runtime {
	/// The name of the routine that is the method `ACCEPTS` of every type
	/// that narrows or coerces: the type, then the value matched against
	/// it. Registered behind every other routine.
	public static let coercionTypeAcceptsRoutineName = "coercion type accepts"
}

enum CoreCoercionTypes {
	// See `Runtime.coercionTypeAcceptsRoutineName`: a value of the target
	// defined as asked, or one the source takes. Nothing is coerced.
	static func typeAccepts(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, "ACCEPTS", &runtime)
		let type = runtime.heap.typeID(of: runtime.heap.decont(arguments[0]))
		guard runtime.isCoercionType(type) else {
			return .bool(false)
		}
		return .bool(try runtime.coercionAccepts(arguments[1], type))
	}

	// See `Runtime.writableArgumentRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func writableArgument(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.writableArgumentRoutineName, &runtime)
		let argument = arguments[0]
		// An array or a hash is its own container. The container made
		// around a value that is taken as one item (`$[1, 2]`, an array
		// handed to a scalar parameter) is no variable.
		var isItem = false
		if argument.isContainer {
			let descriptor = runtime.heap.field(argument.ref, ScalarLayout.descriptor)
			isItem = descriptor.isObject && descriptor.ref == runtime.core.itemDescriptor
		}
		if !isItem && (argument.isContainer || argument.isAbsent || runtime.heap.isList(argument) || runtime.heap.isHash(argument)) {
			return argument
		}
		let name = runtime.heap.isStr(arguments[1]) ? runtime.heap.string(of: arguments[1]) : ""
		let given = runtime.heap.decont(argument)
		let type = runtime.typeName(of: given)
		let shown = runtime.writtenForm(of: given)
		throw runtime.raise(
			.parameterRW,
			// One whole sentence, broken into lines at its spaces.
			Runtime.wrapWords(
				"Parameter '\(name)' expects a writable container (variable) as an argument, but got '\(shown)' (\(type)) as a value without a container."),
			fields: [
				FaultField("symbol", .string(name))
			]
		)
	}

	// See `Runtime.coerceArgumentRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func coerceArgument(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.coerceArgumentRoutineName, &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[1], Runtime.coerceArgumentRoutineName)
		let made = try runtime.coerced(arguments[0], through: type)
		// An argument the type takes as it is comes back as it was
		// passed: a parameter that keeps what it is handed (`is rw`, a
		// name without a sigil) keeps the variable of the caller.
		if !made.isAbsent, made == runtime.heap.decont(arguments[0]) {
			return arguments[0]
		}
		return made
	}

	// See `Runtime.coercionRefusedRoutineName`. The arguments lie in the
	// registers of the caller, which roots them.
	static func coercionRefused(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(4, arguments, Runtime.coercionRefusedRoutineName, &runtime)
		if CoreLateTypes.isOpenRecord(&runtime, arguments[0]) {
			// Fails when the plan has nothing left; otherwise the code
			// that called dispatches on.
			_ = try runtime.nextCandidate(ofRecord: arguments[0].ref)
			return .bool(true)
		}
		let value = runtime.heap.decont(arguments[2])
		if runtime.isJunction(value) {
			// Not of the type, but its values may be: the call is made
			// with each of them.
			throw runtime.junctionRefused(arguments[2])
		}
		let name = runtime.heap.isStr(arguments[1]) ? runtime.heap.string(of: arguments[1]) : ""
		let type = try CoreClasses.typeArgument(&runtime, arguments[3], Runtime.coercionRefusedRoutineName)
		throw runtime.bindingTypeFailure(name, expected: runtime.types.name(of: type), type: type, value)
	}

	// See `Runtime.constrainVariableRoutineName`.
	static func constrainVariable(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try CoreOperators.expect(2, arguments, Runtime.constrainVariableRoutineName, &runtime)
		let type = try CoreClasses.typeArgument(&runtime, arguments[1], Runtime.constrainVariableRoutineName)
		try runtime.constrain(arguments[0], to: type)
		return arguments[0]
	}
}
