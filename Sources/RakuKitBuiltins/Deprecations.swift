// Code declared `is DEPRECATED`: each call of it is noted with the place it
// was made from, and `Deprecation.report` tells what was noted, once.
//
// The notes live in a hash variable of the global package under a name no
// program can write, one entry per piece of deprecated code. The key is
// what tells the pieces apart and orders the report; the value is a text
// that holds the rest (`Note`).

import RakuKitCore

enum Deprecations {
	static let typeName = "Deprecation"
	// The variable the notes are kept in.
	static let notesName = "%deprecated code"

	// Registered behind everything else, so that the native functions
	// registered before keep their numbers.
	static func install(into runtime: inout Runtime) {
		guard let type = try? runtime.defineType(name: typeName, parents: [.any]) else {
			fatalError("RakuKit: the type \(typeName) cannot be defined")
		}
		runtime.addMethod("report", to: type, report)
		runtime.registerRoutine(Runtime.deprecatedCallRoutineName, noteCall)
		runtime.registerRoutine(endReportName, reportAtEnd)
	}

	// The routine queued to run when the program ends, once notes start
	// to be kept; no program can name it.
	static let endReportName = "deprecated code at the end"

	// What follows the report when the program ends.
	static let endReportAdvice = "Please contact the author to have these occurrences of deprecated code\nadapted, so that this message will disappear!"

	// MARK: The notes

	// What is noted for one piece of deprecated code.
	struct Note {
		var kind: String
		var name: String
		var package: String
		var alternative: String
		// The places of the calls: each source once, in the order of the
		// first call from it, with the lines the calls stand on.
		var places: [(file: String, lines: [Int])] = []

		// The text the note is kept as: the fields, then one field per
		// place, each separated from the next by a character no name has.
		static let fieldSeparator: Character = "\u{0}"
		static let lineSeparator: Character = "\u{1}"

		var text: String {
			var fields = [kind, name, package, alternative]
			for place in places {
				fields.append(([place.file] + place.lines.map(String.init)).joined(separator: String(Note.lineSeparator)))
			}
			return fields.joined(separator: String(Note.fieldSeparator))
		}

		init(kind: String, name: String, package: String, alternative: String) {
			self.kind = kind
			self.name = name
			self.package = package
			self.alternative = alternative
		}

		init?(text: String) {
			let fields = text.split(separator: Note.fieldSeparator, omittingEmptySubsequences: false).map(String.init)
			guard fields.count >= 4 else {
				return nil
			}
			self.init(kind: fields[0], name: fields[1], package: fields[2], alternative: fields[3])
			for field in fields.dropFirst(4) {
				let parts = field.split(separator: Note.lineSeparator, omittingEmptySubsequences: false)
				guard let file = parts.first else {
					continue
				}
				places.append((file: String(file), lines: parts.dropFirst().compactMap { Int($0) }))
			}
		}

		mutating func add(file: String, line: Int) {
			if let index = places.firstIndex(where: { $0.file == file }) {
				if !places[index].lines.contains(line) {
					places[index].lines.append(line)
				}
			} else {
				places.append((file: file, lines: [line]))
			}
		}
	}

	// `deprecated call`: see `Runtime.deprecatedCallRoutineName`.
	static func noteCall(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		try Support.expect(5, arguments, Runtime.deprecatedCallRoutineName, &runtime)
		let given = runtime.heap.decont(arguments[0])
		let alternative = Support.isNil(runtime, given) ? "something else" : try runtime.stringify(given)
		let kind = try runtime.stringify(arguments[1])
		let name = try runtime.stringify(arguments[2])
		let package = try runtime.stringify(arguments[3])
		let file = try runtime.stringify(arguments[4])
		// The code is told apart by where it is written and what it is
		// called, and the report is in the order of these keys.
		let key = [typeName, file, kind, package, name].joined(separator: "|")
		let notes = runtime.globalVariable(notesName)
		if runtime.heap.hashCount(notes.ref) == 0, let atEnd = runtime.routineValue(named: endReportName) {
			// The first note since the last report: what is noted is told
			// when the program ends, unless a report takes it first.
			runtime.addEndPhaser(atEnd)
		}
		let kept = runtime.hashFind(notes.ref, key)
		let noted = kept.isAbsent ? nil : Note(text: runtime.heap.string(of: runtime.heap.decont(kept)))
		var note = noted ?? Note(kind: kind, name: name, package: package, alternative: alternative)
		if let place = runtime.callerLocation(1), let line = place.line {
			note.add(file: place.file, line: line)
		}
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = runtime.heap.keep(runtime.heap.makeStr(note.text))
		try runtime.hashStore(notes.ref, key: key, text)
		return runtime.nilValue
	}

	// MARK: The report

	// `Deprecation.report`: the text that tells every piece of deprecated
	// code called since the last report and where it was called from, or
	// `Nil` when there is none. The notes are cleared.
	static func report(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		guard let notes = runtime.existingGlobalVariable(notesName) else {
			return runtime.nilValue
		}
		var keyed: [(key: String, note: Note)] = []
		for entry in 0..<runtime.heap.hashEntryCount(notes.ref) {
			let key = runtime.heap.hashEntryKey(notes.ref, entry)
			guard !key.isAbsent else {
				continue
			}
			let text = runtime.heap.string(of: runtime.heap.decont(runtime.heap.hashEntrySlot(notes.ref, entry)))
			if let note = Note(text: text) {
				keyed.append((key: runtime.heap.string(of: key), note: note))
			}
		}
		for (key, _) in keyed {
			_ = runtime.hashDelete(notes.ref, key)
		}
		guard !keyed.isEmpty else {
			return runtime.nilValue
		}
		keyed.sort { $0.key.unicodeScalars.lexicographicallyPrecedes($1.key.unicodeScalars) }
		return runtime.heap.makeStr(reportText(keyed.map { $0.note }))
	}

	// `deprecated code at the end`: the report, if there is anything to
	// report, on the standard error, with the advice behind it.
	static func reportAtEnd(_ runtime: inout Runtime, _ arguments: Arguments) throws(Raise) -> Value {
		let scope = runtime.heap.openScope()
		defer { runtime.heap.closeScope(scope) }
		let text = runtime.heap.keep(try report(&runtime, arguments))
		guard runtime.heap.isStr(text), let note = runtime.findRoutine("note") else {
			return runtime.nilValue
		}
		_ = try runtime.callNative(note, [text])
		let advice = runtime.heap.keep(runtime.heap.makeStr(endReportAdvice))
		_ = try runtime.callNative(note, [advice])
		return runtime.nilValue
	}

	static let heavyRule = String(repeating: "=", count: 80)
	static let lightRule = String(repeating: "-", count: 80)

	// The report on notes in their order, without the line end of its
	// last line.
	static func reportText(_ notes: [Note]) -> String {
		var lines: [String] = []
		lines.append(notes.count == 1 ? "Saw 1 occurrence of deprecated code." : "Saw \(notes.count) occurrences of deprecated code.")
		lines.append(heavyRule)
		for note in notes {
			lines.append("\(note.kind) \(note.name) (from \(note.package)) seen at:")
			for place in note.places {
				let shown = place.lines.sorted().map(String.init).joined(separator: ",")
				lines.append(place.lines.count == 1 ? "  \(place.file), line \(shown)" : "  \(place.file), lines \(shown)")
			}
			lines.append("Please use \(note.alternative) instead.")
			lines.append(lightRule)
		}
		return lines.joined(separator: "\n")
	}
}
