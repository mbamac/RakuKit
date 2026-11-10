// What the host application catches when a Raku program fails.

/// A failure of a Raku program, or of the interpreter while running it.
///
/// Every error the API throws has this type. A Raku exception arrives with
/// the name of its type, so the host can tell failures apart without parsing
/// messages:
///
/// ```swift
/// do {
/// 	try raku.evaluate(source)
/// } catch let error as RakuError {
/// 	print(error.typeName, error.message)
/// }
/// ```
public struct RakuError: Error, Sendable, Equatable, CustomStringConvertible {
	// The type name reported for a failure that is not a Raku exception.
	static let internalErrorTypeName = "RakuKit::InternalError"

	/// The name of the Raku exception type, for example `X::Syntax::Confused`
	/// or `X::AdHoc`. A failure of the interpreter itself, which the program
	/// could not have caught, is reported as `RakuKit::InternalError`.
	public let typeName: String

	/// The message of the exception, in English, as Raku words it.
	public let message: String

	/// The line of the source, counted from 1, where the error was reported;
	/// `nil` when the error has no position.
	public let line: Int?

	init(typeName: String, message: String, line: Int?) {
		self.typeName = typeName
		self.message = message
		self.line = line
	}

	/// The message of the error.
	public var description: String {
		message
	}
}
