// `Proxy`: a container whose reads and writes are code of the program.
//
// A `Proxy` is an object of the class `Proxy`, or of a class a program
// derives from it, with four fields in front of the attributes of such a
// class (`ProxyLayout`). The first two are laid out like those of a
// `Scalar`: what the proxy held the last time it was asked, and a
// descriptor that lets every value in. So everything that reads a
// container reads a proxy too, and reads what its code said last.
//
// A reference to a proxy as a container has a tag of its own
// (`Value.isProxy`), which is a container to every test for one. The tag
// is what tells, without looking at the object, that reading the content
// anew means running code:
//
// - the instruction that takes a value out of its container asks the
//   proxy (`Runtime.fetchProxy`): every read of a value in compiled code is
//   a read of what the proxy says now;
// - a proxy that comes out of an element, or out of a variable bound to
//   it, on its way to code that reads containers by itself, is asked on
//   the way (`Runtime.handOut`);
// - an assignment hands the value to the code of the proxy
//   (`Runtime.storeProxy`), through the one place every assignment that is
//   not the plain one comes through.
//
// A proxy is asked once when it is made and once after every store, so
// that what it holds is never something nobody said. Native code that is
// handed a proxy as it is, or reads one out of a list by itself, reads
// what the proxy said the last time it was asked.
//
// `.VAR` of a proxy is the same object, referred to as an object: its
// methods and the attributes of its class are those of the object, and
// nothing is asked.

/// Field indices of a `Proxy`. The first two are those of a `Scalar`.
public enum ProxyLayout {
	/// What the code behind `FETCH` gave the last time it was asked.
	@inlinable @inline(__always)
	public static var value: Int { 0 }

	/// A descriptor that lets every value in, where a `Scalar` keeps its
	/// own.
	@inlinable @inline(__always)
	public static var descriptor: Int { 1 }

	/// The code that is asked for the content: one argument, the proxy.
	@inlinable @inline(__always)
	public static var fetch: Int { 2 }

	/// The code that is given a value to store: the proxy and the value.
	@inlinable @inline(__always)
	public static var store: Int { 3 }

	/// Number of fields in front of the attributes of a derived class.
	@inlinable @inline(__always)
	public static var fieldCount: Int { 4 }
}

extension Heap {
	/// Tells whether a value refers to a `Proxy` as the container it is.
	/// Asked of the value as it is, without reading a container first.
	/// The object `.VAR` gives of a proxy is no container; see
	/// ``Runtime/isProxyObject(_:)``.
	@inlinable @inline(__always)
	public func isProxy(_ value: Value) -> Bool {
		value.isProxy
	}
}

extension Runtime {
	/// The name of the routine that asks a proxy on its way out of a
	/// variable: one argument, whatever the variable stands for; the
	/// result is the argument. No program can write the name.
	public static let handOutRoutineName = "hand out a container"

	/// Tells whether a value is a `Proxy` as an object or as a container:
	/// an instance of the class `Proxy` or of a class derived from it.
	public mutating func isProxyObject(_ value: Value) -> Bool {
		if value.isProxy {
			return true
		}
		guard value.isObject, deferralSupport.proxyType != .null, !heap.header(of: value.ref).isTypeObject else {
			return false
		}
		return types.isSubtype(heap.typeID(of: value), of: deferralSupport.proxyType)
	}

	/// Asks a proxy for its content: runs the code behind `FETCH` and
	/// keeps what it gave as what the proxy holds.
	///
	/// - Parameter proxy: The proxy, in rooted memory.
	/// - Returns: The content, without a container; kept alive by the
	///   proxy.
	/// - Throws: ``Raise`` when the code fails.
	@inline(never)
	public mutating func fetchProxy(_ proxy: ObjRef) throws(Raise) -> Value {
		let fetch = heap.field(proxy, ProxyLayout.fetch)
		try enterProxyCode()
		defer { deferralSupport.proxyDepth -= 1 }
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let given = heap.keep(try call(fetch, [.object(proxy)]))
		var content = heap.decont(given)
		if content.isAbsent {
			content = nilValue
		}
		heap.setField(proxy, ProxyLayout.value, content)
		return content
	}

	/// Stores a value into a proxy: runs the code behind `STORE` with the
	/// value, without its container, and asks the proxy what it holds
	/// from then on.
	///
	/// - Parameters:
	///   - proxy: The proxy, in rooted memory.
	///   - value: The value; protected here.
	/// - Throws: ``Raise`` when the code fails.
	@inline(never)
	public mutating func storeProxy(_ proxy: ObjRef, _ value: Value) throws(Raise) {
		let store = heap.field(proxy, ProxyLayout.store)
		try enterProxyCode()
		defer { deferralSupport.proxyDepth -= 1 }
		let scope = heap.openScope()
		defer { heap.closeScope(scope) }
		let content = heap.keep(heap.decont(value))
		_ = try call(store, [.object(proxy), content])
		_ = try fetchProxy(proxy)
	}

	/// How deep the code of proxies may call itself through reads and
	/// stores (a `FETCH` that reads its own proxy). Each such call runs
	/// on the stack of the host, which the frames of the machine do not
	/// measure; beyond this depth the call fails as calls nested too
	/// deep do.
	public static var maximumProxyDepth: Int { 100 }

	// Counts one more call of the code of a proxy; whoever calls this
	// counts it off again when the code has ended, also by a failure.
	mutating func enterProxyCode() throws(Raise) {
		guard deferralSupport.proxyDepth < Runtime.maximumProxyDepth else {
			throw stackExhausted()
		}
		deferralSupport.proxyDepth += 1
	}

	/// A container on its way out of where it was kept, to code that
	/// reads containers by itself: a proxy is asked for what it holds
	/// now; anything else goes as it is.
	///
	/// ```swift
	/// return try runtime.handOut(runtime.heap.field(pair, PairLayout.value))
	/// ```
	///
	/// - Parameter value: The value or container; in rooted memory when
	///   it is a proxy.
	/// - Returns: `value`.
	@inline(__always)
	public mutating func handOut(_ value: Value) throws(Raise) -> Value {
		if value.isProxy {
			_ = try fetchProxy(value.ref)
		}
		return value
	}

	/// The method that gives the pairs of an associative object to code
	/// that only reads them: `pairs`, or, for a class whose `pairs` hands
	/// out containers that run code when they are read or stored into (the
	/// sets that can change), the method of the class that gives plain
	/// pairs.
	///
	/// - Parameter object: The object, outside of a container.
	public mutating func pairsReader(of object: Value) -> Symbol {
		let plain = symbols.intern("qh-plain-pairs")
		if findMethod(plain, on: object).isPresent {
			return plain
		}
		return symbols.intern("pairs")
	}

	/// Installs the class `Proxy`, its constructor and the routine that
	/// asks a proxy on its way out of a variable. Called once, when the
	/// runtime is created, behind everything else.
	mutating func installCoreProxies() {
		guard let type = try? defineType(name: "Proxy", parents: [.any]) else {
			fatalError("RakuKit: the type Proxy cannot be defined")
		}
		deferralSupport.proxyType = type
		// A class, so that a program can derive from it; its instances
		// keep the fields of a proxy in front of their attributes.
		makeClass(of: type)
		addMethod("new", to: type, CoreProxies.new)
		registerRoutine(Runtime.handOutRoutineName, CoreProxies.handOut)
		// Registered here, behind every native function there was before:
		// what a `CallFrame` says about the code and the variables of its
		// frame, and the `callframe` of a call that knows its own line.
		addMethod("code", to: .callFrame, CoreProgram.callFrameCode)
		addMethod("my", to: .callFrame, CoreProgram.callFrameMy)
		registerRoutine(Runtime.callFrameRoutineName, CoreProgram.callframeAt)
		// And the routine that mixes in a value that is no role.
		registerRoutine(Runtime.valueMixinRoutineName, CoreRoles.mixInValue)
		// And `.VAR` of a variable written with `$`.
		registerRoutine(Runtime.scalarVariableObjectRoutineName, CoreItemForms.scalarVariableObject)
	}
}

enum CoreProxies {
	// `Proxy.new(FETCH => …, STORE => …)`, also of a class derived from
	// `Proxy`: the proxy, as the container it is.
	static func new(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count == 1 else {
			throw runtime.raise(.adHoc, "Too many positionals passed; expected 1 argument but got \(arguments.count)")
		}
		let invocant = runtime.heap.decont(arguments[0])
		let type = runtime.heap.typeID(of: invocant)
		let fetch = runtime.namedArgument("FETCH", of: arguments)
		let store = runtime.namedArgument("STORE", of: arguments)
		guard !fetch.isAbsent else {
			throw runtime.raise(.adHoc, "Required named parameter 'FETCH' not passed")
		}
		guard !store.isAbsent else {
			throw runtime.raise(.adHoc, "Required named parameter 'STORE' not passed")
		}
		var index = 0
		while index < runtime.namedArgumentCount(of: arguments) {
			let name = runtime.namedArgumentName(at: index, of: arguments)
			if name != "FETCH" && name != "STORE" {
				throw runtime.raise(.adHoc, "Unexpected named argument '\(name)' passed")
			}
			index += 1
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		// The arguments lie in registers of the caller.
		let object = runtime.heap.keep(try runtime.makeInstance(of: type))
		runtime.heap.setField(object.ref, ProxyLayout.value, .object(runtime.core.anyObject))
		runtime.heap.setField(object.ref, ProxyLayout.descriptor, .object(runtime.core.defaultDescriptor))
		runtime.heap.setField(object.ref, ProxyLayout.fetch, runtime.heap.decont(fetch))
		runtime.heap.setField(object.ref, ProxyLayout.store, runtime.heap.decont(store))
		// What it holds is what its code says, from the start, for
		// whoever reads it without asking. The code may name the variable
		// the proxy is about to be bound to, and fail until then: that
		// says nothing yet, and the next read asks again.
		do {
			_ = try runtime.fetchProxy(object.ref)
		} catch {
			runtime.clearPendingFailure()
		}
		return .proxy(object.ref)
	}

	// See `Runtime.handOutRoutineName`.
	static func handOut(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard arguments.count > 0 else {
			return runtime.nilValue
		}
		return try runtime.handOut(arguments[0])
	}
}
