// The words after `is` that the language defines, by kind of declaration.

/// The traits the language itself has for one kind of declaration: the
/// words a report about an unknown trait lists, and the words that are
/// traits although no report lists them.
///
/// This is the one place the words are written down. The parser asks it
/// whether a word after `is` is a trait of the language, and whoever
/// reports an unknown trait, while the text is read or while the program
/// runs, takes the list to show from here.
public struct LanguageTraits: Equatable, Sendable {
	/// The kinds of declaration that take traits of the program.
	public enum Target: CaseIterable, Sendable {
		/// A `sub`, with or without a name.
		case routine
		/// A `method` or a `submethod`; a regex, token or rule as well.
		case method
		/// A parameter of a signature.
		case parameter
		/// An attribute of a class or a role.
		case attribute
		/// A variable declared with `my`, `our` or `state`.
		case variable
	}

	/// The list a report about an unknown trait shows, laid out as the
	/// report has it: words separated by one space or by a line break.
	public let listed: String
	/// The words that are traits of the language for the declaration
	/// although ``listed`` leaves them out.
	public let unlisted: Set<String>
	/// The entries of ``listed`` that are no words to write after `is` but
	/// stand for something else, such as any name of a type.
	public let placeholders: Set<String>
	/// How a report names what is being declared when the kind has one
	/// name for it; nil for routines and methods, which are named by the
	/// keyword they are declared with.
	public let declaring: String?

	/// The entries of ``listed`` in order, placeholders included.
	public var listedWords: [String] {
		return listed.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
	}

	/// Tells whether a word after `is` is a trait the language has for the
	/// declaration, listed or not. A placeholder is no such word.
	/// - Parameter word: The word as written.
	public func knows(_ word: String) -> Bool {
		if unlisted.contains(word) {
			return true
		}
		return !placeholders.contains(word) && listedWords.contains(word)
	}

	/// The traits of the language for a kind of declaration.
	/// - Parameter target: What is being declared.
	public static func of(_ target: Target) -> LanguageTraits {
		switch target {
		case .routine, .method:
			return routines
		case .parameter:
			return parameters
		case .attribute:
			return attributes
		case .variable:
			return variables
		}
	}

	// Routines and methods share one list; the lines break where a
	// report of at most 72 columns breaks them.
	private static let routines = LanguageTraits(
		listed: "rw raw default DEPRECATED inlinable onlystar export leading_docs\n"
			+ "trailing_docs revision-gated implementation-detail hidden-from-backtrace\n"
			+ "hidden-from-USAGE pure nodal equiv tighter looser assoc prec",
		unlisted: ["test-assertion", "cached"],
		placeholders: [],
		declaring: nil)

	// A report shows the traits of a parameter one to a line.
	private static let parameters = LanguageTraits(
		listed: "rw\nreadonly\ncopy\nraw\nrequired\nitem\nleading_docs\ntrailing_docs",
		unlisted: [],
		placeholders: [],
		declaring: "a parameter")

	private static let attributes = LanguageTraits(
		listed: "rw readonly box_target leading_docs trailing_docs",
		unlisted: ["default", "required", "DEPRECATED", "built"],
		placeholders: [],
		declaring: "an attribute")

	// The space in front of the name is part of it: nothing says which
	// declarator the variable has.
	private static let variables = LanguageTraits(
		listed: "TypeObject default dynamic export",
		unlisted: [],
		placeholders: ["TypeObject"],
		declaring: " variable")
}
