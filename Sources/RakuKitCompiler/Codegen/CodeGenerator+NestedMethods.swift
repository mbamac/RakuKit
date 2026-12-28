// The code generator: methods declared inside another method, or in a block
// of the body of a class.
//
// `method foo { my $a; method bar { $a } }` declares two methods of the class.
// `bar` is there as soon as the class is, whether or not `foo` has run, and the
// variables it shares with `foo` are those of the last run of `foo`. So there is
// one closure of `bar`, made while the program is compiled with variables of its
// own in place of the ones it shares; the class gets it with its other methods,
// and the declaration, where it stands in `foo`, gives the closure the variables
// of the run it is reached in.
//
// In a block of the body the closure is added where the block runs.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	/// The methods found inside the methods of a class while those are
	/// being generated.
	struct NestedMethods {
		/// The class.
		var owner: TypeID
		/// The closure of each, rooted for the rest of the generation.
		var members: [(name: String, keyword: MethodKeyword, closure: Value, position: Int)] = []
	}

	// A named method where it stands inside another method or a block.
	// Returns false, with nothing emitted, for a method of the body itself
	// and outside of a class.
	@inline(never)
	mutating func emitNestedMethod(
		_ declaration: MethodDeclaration, named name: String, at position: Int, into target: Register, _ runtime: inout Runtime
	) throws -> Bool {
		guard let type = currentClass, runtime.types.isClass(type), !isEvaluatedText, declaration.multiplicity == .single,
			!declaration.isPrivate, !directMethodPlaces.contains(declaration.body.range.lowerBound)
		else {
			return false
		}
		if let handled = declaration.handles.first {
			throw notYetImplemented("The trait 'handles' on a method inside another one", at: handled.range.lowerBound)
		}
		let function = try compileMethod(declaration, &runtime)
		let standIns = makeStandIns(for: function.captureNames, &runtime)
		let closure = runtime.makeClosure(of: function.code, capturing: standIns)
		runtime.heap.protect(closure)

		let mark = nextRegister
		let holder = try allocate(at: position)
		builder.emit(.loadConst, holder, builder.constant(rooted: closure))
		for (index, captured) in function.captureNames.enumerated() {
			guard let location = locate(captured) else {
				continue
			}
			try emitSetCapture(.register(holder), index, from: location, at: position, &runtime)
		}
		if nestedMethods?.owner == type {
			nestedMethods?.members.append((name: name, keyword: declaration.keyword, closure: closure, position: position))
		} else {
			let routine = declaration.keyword == .submethod ? Runtime.augmentSubmethodRoutineName : Runtime.augmentMethodRoutineName
			guard let native = runtime.findRoutine(routine) else {
				throw internalError("The runtime cannot add to a type that is complete", at: position)
			}
			try emitClassMember(native, type, name: name, closure: closure, at: position)
		}
		builder.emit(.move, target, holder)
		release(to: mark)
		return true
	}

	// Gives a class the methods found inside its methods.
	@inline(never)
	mutating func emitNestedMethods(of type: TypeID, _ runtime: inout Runtime) throws {
		guard let nested = nestedMethods, nested.owner == type, !nested.members.isEmpty else {
			return
		}
		// The closures belong to the scope they are given their variables
		// in.
		spoilEarlyBuild()
		for member in nested.members {
			let native = try memberNative(member.keyword == .submethod ? .submethod : .method, at: member.position, runtime)
			try emitClassMember(native, type, name: member.name, closure: member.closure, at: member.position)
		}
	}

	private mutating func emitClassMember(_ native: NativeID, _ type: TypeID, name: String, closure: Value, at position: Int) throws {
		let mark = nextRegister
		let window = try allocate(3, at: position)
		try emitClassObject(type, into: window, at: position)
		builder.emit(.loadConst, window.advanced(by: 1), builder.constant(string: name))
		builder.emit(.loadConst, window.advanced(by: 2), builder.constant(rooted: closure))
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 3)
		release(to: mark)
	}
}
