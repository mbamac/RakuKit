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
///
/// Two errors are equal when their type name, message, line and kind are.
public struct RakuError: Error, Sendable, Equatable, CustomStringConvertible {
	/// When a failure happened: while the source given to the call was
	/// compiled, or while the program ran.
	public enum Kind: Sendable, Equatable {
		/// The source did not compile; none of its statements ran.
		case compilation
		/// The program was running. Every failure that is not one of the
		/// source handed to the call is of this kind too: a text the
		/// running program compiled itself (`EVAL`), a call or a method
		/// call made by the host, a misuse of the API, and an interpreter
		/// that could not be set up.
		case execution
	}

	// The type name reported for a failure that is not a Raku exception.
	static let internalErrorTypeName = "RakuKit::InternalError"
	// The type name reported for a misuse of the API.
	static let invalidArgumentTypeName = "RakuKit::InvalidArgument"
	// The type name reported to a host procedure whose call into the
	// program ended with the program calling `exit`.
	static let exitTypeName = "RakuKit::Exit"

	/// The name of the Raku exception type, for example `X::Syntax::Confused`
	/// or `X::AdHoc`. Three names are no exception types of Raku:
	/// `RakuKit::InternalError`, a failure of the interpreter itself or a
	/// limit of it the program ran into, for example calls nested too deep
	/// (a `CATCH` of the program takes it like any other error);
	/// `RakuKit::InvalidArgument`, a use of the API that cannot work, for
	/// example a call on a value that belongs to no interpreter; and
	/// `RakuKit::Exit`, which tells a host procedure that the program it
	/// called into has ended itself with `exit`.
	public let typeName: String

	/// The message of the exception, in English, as Raku words it.
	public let message: String

	/// The line of the source, counted from 1, where the error was reported;
	/// `nil` when the error has no position.
	public let line: Int?

	/// Whether the source failed to compile or the program failed while
	/// running.
	public let kind: Kind

	init(typeName: String, message: String, line: Int?, kind: Kind = .execution) {
		self.typeName = typeName
		self.message = message
		self.line = line
		self.kind = kind
	}

	// A use of the API that cannot work.
	static func invalidArgument(_ message: String) -> RakuError {
		RakuError(typeName: invalidArgumentTypeName, message: message, line: nil)
	}

	/// The message of the error.
	public var description: String {
		message
	}
}
