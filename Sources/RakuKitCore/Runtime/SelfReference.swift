// Structures that hold themselves, for the code that writes a structure
// out as text (`.gist`, `.raku`, `.Str` of a list, an array, a hash).
//
// Such code calls itself for every element, and would never end for
// `%h<a> = %h`. The runtime keeps the row of the objects that are being
// written out right now, the outermost first. Code that writes an object
// with elements enters it into the row first; when the object is already
// there, it is its own element at some depth, and a name is written in its
// place instead (`Hash_4711`). The object that was named is told so when
// its own text is complete, and puts the name in front of it once:
// `(\Hash_4711 = {a => Hash_4711})`.
//
// The row holds no references that have to be kept alive: every object in
// it is an argument of a call that has not returned.

extension Runtime {
	/// Says that an object with elements is about to be written out, and
	/// tells whether that is safe.
	///
	/// ```swift
	/// guard runtime.beginWriting(hash) else {
	/// 	return runtime.heap.makeStr(runtime.selfReferenceName(of: hash))
	/// }
	/// let body: String
	/// do {
	/// 	body = try gistBody(&runtime, hash)
	/// } catch {
	/// 	_ = runtime.endWriting(hash)
	/// 	throw error
	/// }
	/// let named = runtime.endWriting(hash)
	/// ```
	///
	/// Every `true` is followed by one ``endWriting(_:)`` of the same
	/// object, also when writing the elements fails.
	///
	/// - Parameter object: The object; a container is asked about its
	///   content. A value that is no object is always safe.
	/// - Returns: `false` when the object is being written out already:
	///   it holds itself. Nothing is entered then, and the caller writes
	///   ``selfReferenceName(of:)`` in the place of the object.
	public mutating func beginWriting(_ object: Value) -> Bool {
		let value = heap.decont(object)
		guard value.isObject else {
			return true
		}
		let place = Int64(value.ref.index)
		var index = writingObjects.count - 1
		while index >= 0 {
			if writingObjects[index].place == place {
				writingObjects[index].isNamed = true
				return false
			}
			index -= 1
		}
		writingObjects.append((place: place, isNamed: false))
		return true
	}

	/// Says that the text of an object entered with
	/// ``beginWriting(_:)`` is complete, or will not be.
	///
	/// - Returns: Whether the name of the object was written in the place
	///   of one of its elements, at any depth: the text of the object then
	///   gets the name in front, the way the form asked for writes it.
	public mutating func endWriting(_ object: Value) -> Bool {
		let value = heap.decont(object)
		guard value.isObject else {
			return false
		}
		let place = Int64(value.ref.index)
		// What a failure left behind above the object goes with it.
		while let last = writingObjects.popLast() {
			if last.place == place {
				return last.isNamed
			}
		}
		return false
	}

	/// The name that stands for an object where it is its own element:
	/// the name of its type and a number that tells it from every other
	/// object alive, as in `Hash_4711`.
	public func selfReferenceName(of object: Value) -> String {
		let value = heap.decont(object)
		let place = value.isObject ? Int64(value.ref.index) << 4 : 0
		return "\(typeName(of: value))_\(place)"
	}
}
