// Compiling text while a program runs.
//
// The runtime cannot compile anything: the compiler is built on top of it.
// Whoever sets a runtime up with a compiler has the compiler register its
// routines under the names below, and code of the runtime that needs text
// compiled asks for the routine by name. A runtime set up without a
// compiler has neither routine, and the constructs that need one fail with
// an exception.

extension Runtime {
	/// The name of the routine that compiles a text as a unit of its own
	/// and runs it: `EVAL`. One argument, the text; the result is the value
	/// of the last statement of the text.
	public static let evalRoutineName = "EVAL"

	/// The name of the routine that makes a `Regex` from the text of a
	/// pattern, as it is written between the delimiters of a regex. One
	/// argument, the text; the result is the `Regex`.
	///
	/// No program can write this name. Code generated for a regex that
	/// interpolates a pattern calls the routine as a native function
	/// (``findRoutine(_:)`` gives its identifier); native code calls
	/// ``compileRegex(source:)``.
	public static let regexFromSourceRoutineName = "RakuKit regex-from-source"

	/// Makes a `Regex` from the text of a pattern.
	///
	/// The pattern is compiled on its own: it sees the types and built-in
	/// routines of the runtime and none of the variables of the code that
	/// asks. The same text asked for again usually gives the same object.
	///
	/// - Parameter source: The text of the pattern: a `Str`, or a value
	///   with a `.Str` method. It does not have to be rooted.
	/// - Returns: The `Regex`. It is not rooted.
	/// - Throws: ``Raise`` of the class of the syntax error when the text
	///   is no pattern, and of class `X::NYI` in a runtime that was set up
	///   without a compiler.
	public mutating func compileRegex(source: Value) throws(Raise) -> Value {
		guard let native = findRoutine(Runtime.regexFromSourceRoutineName) else {
			throw raise(.notYetImplemented, "Compiling a regex from a string is not available in this interpreter")
		}
		return try callNative(native, [source])
	}
}
