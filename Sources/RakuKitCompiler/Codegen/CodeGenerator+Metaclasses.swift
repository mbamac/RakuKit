// The code generator: classes declared with a word a module brought.
//
// Such a word names a metaclass, a class of the module derived from
// `Metamodel::ClassHOW`. The class is declared through it while the unit is
// read: the metaclass is asked for the type and told its name, and the
// attributes of the declaration. The code generated for the body is the
// code of every class: the functions it calls to add a method and to end
// the body hand the step to the metaobject of a class that has one of a
// class of the program, so nothing here differs after the declaration.

import RakuKitCore
import RakuKitSyntax

extension CodeGenerator {
	// Declares a class through the metaclass of the word it is written
	// with, in the place of `Runtime.declareClass(name:parents:isFoundByName:)`.
	@inline(never)
	func declareClass(
		_ declaration: ClassDeclaration, through declarator: PackageDeclarator, named fullName: String, parents: [TypeID],
		isFoundByName: Bool, _ runtime: inout Runtime
	) throws -> TypeID {
		let position = declaration.nameRange.lowerBound
		guard let metaclass = environment.compileTimeValue(declarator.metaclass) else {
			throw internalError("The word '\(declarator.word)' names no metaclass", at: position)
		}
		do {
			return try runtime.declareClass(through: metaclass, name: fullName, parents: parents, isFoundByName: isFoundByName)
		} catch {
			let fault = runtime.takeFault()
			throw internalError(fault?.message ?? "The metaclass of '\(declarator.word)' did not make the type", at: position)
		}
	}

	// Tells the metaclass of a class declared through one what the header
	// of the declaration says: each parent, then each role, in the order
	// written. A role written with arguments, or held by a type
	// parameter, is known only when the body runs, and is not told.
	@inline(never)
	func handHeaderToMetaclass(
		of type: TypeID, _ declaration: ClassDeclaration, parents: [TypeID], from outer: ScopeID, _ runtime: inout Runtime
	) throws {
		var roles: [TypeID] = []
		for role in declaration.roles where role.arguments == nil && !environment.isTypeCapture(named: role.name.text, from: outer) {
			if let found = typeID(named: role.name.text, from: outer, runtime) {
				roles.append(found)
			}
		}
		do {
			try runtime.handHeaderToMetaclass(of: type, parents: parents, roles: roles)
		} catch {
			let fault = runtime.takeFault()
			throw internalError(fault?.message ?? "The metaclass did not take a parent or a role", at: declaration.nameRange.lowerBound)
		}
	}

	// Tells the metaclass of a class declared through one about the
	// attributes of the declaration, which the runtime knows by now.
	@inline(never)
	func handAttributesToMetaclass(of type: TypeID, at position: Int, _ runtime: inout Runtime) throws {
		do {
			try runtime.handAttributesToMetaclass(of: type)
		} catch {
			let fault = runtime.takeFault()
			throw internalError(fault?.message ?? "The metaclass did not take an attribute", at: position)
		}
	}

	// The package a module keeps its declarators in, written as a value:
	// the table of the package, which the module stores metaclasses in.
	// Returns false, having emitted nothing, when the routine that gives
	// the table is not there.
	@inline(never)
	mutating func emitDeclaratorPackage(at position: Int, into target: Register, _ runtime: inout Runtime) throws -> Bool {
		guard let native = runtime.findRoutine(Runtime.declaratorStashRoutineName) else {
			return false
		}
		let mark = nextRegister
		let window = try allocate(at: position)
		setLine(position)
		builder.emitCallNative(native, window, argumentCount: 0)
		builder.emit(.move, target, window)
		release(to: mark)
		return true
	}
}
