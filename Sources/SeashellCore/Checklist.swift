import Foundation

/// To-dos in notes, written as Markdown task lines: `- [ ] milk` to do,
/// `- [x] eggs` done (`*`, `+` or a number like `1.` or `1)` work too,
/// indented or not). The note stays plain text; this finds them and works out
/// the edits for ticking, ⌘Return and ⇧⌘Return. (Return on a to-do is
/// MarkdownList's, as for any list item; moving and deleting done ones is in
/// ChecklistTidy.) Lines in a code block aren't to-dos. Ranges count UTF-16
/// units, as NSString and NSTextView do.
public enum Checklist {
    public struct Item: Equatable, Sendable {
        /// The whole line, without its line break.
        public let line: NSRange
        /// From the bullet or number to the box: `- [ ]`, `1. [ ]`. Clicking here ticks it.
        public let marker: NSRange
        /// `[ ]` or `[x]`.
        public let box: NSRange
        public let isDone: Bool
        /// Where the to-do's own words start, after `] `.
        public let textStart: Int

        /// The to-do's own words.
        public var words: NSRange { NSRange(location: textStart, length: NSMaxRange(line) - textStart) }
    }

    // Indentation, a bullet or a number, a space, the box; then a space or the end of the line.
    private static let task = try! NSRegularExpression(
        pattern: #"^[ \t]*([-*+]|[0-9]{1,9}[.)]) \[([ xX])\](?=[ \t]|$)"#, options: [.anchorsMatchLines])
    private static let bullet = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-*+]|[0-9]{1,9}[.)]) "#)

    /// Every to-do in `text`, or in whole lines `range` of it, top to bottom.
    /// `code` is the text's code blocks, if they're known already.
    public static func items(in text: String, range: NSRange? = nil, code: CodeBlocks? = nil) -> [Item] {
        let ns = text as NSString
        let matches = task.matches(in: text, range: range ?? NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        let code = code ?? CodeBlocks(in: ns)
        return matches.filter { code.block(at: $0.range.location) == nil }.map { item(from: $0, in: ns) }
    }

    /// The to-do on the line holding `location`, if that line is one.
    public static func item(at location: Int, in text: String) -> Item? {
        item(at: location, in: text, code: CodeBlocks(in: text))
    }

    static func item(at location: Int, in text: String, code: CodeBlocks) -> Item? {
        let ns = text as NSString
        guard location >= 0, location <= ns.length, code.block(at: location) == nil else { return nil }
        let line = NoteLines.contents(ofLineAt: location, in: ns)
        return task.firstMatch(in: text, range: line).map { item(from: $0, in: ns) }
    }

    /// Whether `line`, one line on its own, is a done to-do; nil if it isn't a to-do.
    static func isDone(_ line: String) -> Bool? {
        let ns = line as NSString
        guard let match = task.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 2)) != " "
    }

    /// Ticks `item`, or unticks it if it's done.
    public static func toggle(_ item: Item) -> NoteEdit {
        NoteEdit(range: NSRange(location: item.box.location + 1, length: 1), replacement: item.isDone ? " " : "x", selection: nil)
    }

    /// What ⌘Return does: the edit, and whether it ticks or unticks to-dos
    /// (rather than giving lines boxes), and which it ticks (their places
    /// don't move), for the editor to draw their strikes.
    public struct TaskToggle: Equatable, Sendable {
        public let edit: NoteEdit
        public let ticks: Bool
        public let ticking: [Item]
    }

    /// ⌘Return, Toggle Task (as in Obsidian), on the line holding the cursor:
    /// a to-do is ticked, or unticked if it's done; a list item without a box
    /// gets one; a plain or empty line becomes a to-do. With several lines
    /// selected, boxes come first: any that lack one get one (blank lines
    /// are skipped); once they all have one, it ticks them all, then unticks
    /// them all. Lines in a code block are left alone.
    public static func toggleTask(in text: String, selection: NSRange) -> TaskToggle {
        let ns = text as NSString
        let code = CodeBlocks(in: ns)
        let lines = NoteLines.lines(in: ns, covering: selection)
        let filled = lines.filter { (lines.count == 1 || $0.contents.length > 0) && code.block(at: $0.contents.location) == nil }
        let todos = filled.compactMap { item(at: $0.contents.location, in: text, code: code) }
        guard !filled.isEmpty, todos.count == filled.count else {
            let edit = NoteLines.rewrite(text, selection: selection) { line, old in
                guard code.block(at: line.location) == nil, item(at: line.location, in: text, code: code) == nil,
                      !(old.isEmpty && lines.count > 1) else { return nil }
                return withBox(old)
            }
            return TaskToggle(edit: edit, ticks: false, ticking: [])
        }
        let open = todos.filter { !$0.isDone }
        let changing = open.isEmpty ? todos : open
        // Only the boxes change, a character each, so the selection stays put.
        let first = changing[0].box.location + 1
        let range = NSRange(location: first, length: changing[changing.count - 1].box.location + 2 - first)
        var replacement = ns.substring(with: range) as NSString
        for todo in changing {
            replacement = replacement.replacingCharacters(in: NSRange(location: todo.box.location + 1 - first, length: 1),
                                                          with: open.isEmpty ? " " : "x") as NSString
        }
        return TaskToggle(edit: NoteEdit(range: range, replacement: replacement as String, selection: selection),
                          ticks: true, ticking: open)
    }

    /// ⇧⌘Return: the line holding the cursor, or every selected line, becomes a
    /// to-do; if they all are already, they go back to plain lines. A plain
    /// bulleted or numbered line keeps its bullet or number. Lines in a code
    /// block are left alone.
    public static func toggleLines(in text: String, selection: NSRange) -> NoteEdit {
        let ns = text as NSString
        let code = CodeBlocks(in: ns)
        let lines = NoteLines.lines(in: ns, covering: selection)
        let filled = lines.filter { $0.contents.length > 0 && code.block(at: $0.contents.location) == nil }
        let removing = !filled.isEmpty && filled.allSatisfy { item(at: $0.contents.location, in: text, code: code) != nil }
        return NoteLines.rewrite(text, selection: selection) { line, old in
            guard code.block(at: line.location) == nil else { return nil }
            if removing, let item = item(at: line.location, in: text, code: code) {
                // Keep the indentation, drop "- [ ] " or "1. [ ] ".
                let indent = ns.substring(with: NSRange(location: line.location, length: item.marker.location - line.location))
                return indent + ns.substring(with: item.words)
            }
            guard !removing, item(at: line.location, in: text, code: code) == nil, !(old.isEmpty && lines.count > 1) else { return nil }
            return withBox(old)
        }
    }

    /// A note's first line as a title: without its to-do marker.
    public static func withoutMarker(_ line: String) -> String {
        let ns = line as NSString
        guard let match = task.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return line }
        return ns.substring(from: NSMaxRange(match.range)).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Helpers

    private static func item(from match: NSTextCheckingResult, in ns: NSString) -> Item {
        let bullet = match.range(at: 1)
        let box = NSRange(location: NSMaxRange(bullet) + 1, length: 3)
        let line = NoteLines.contents(ofLineAt: match.range.location, in: ns)
        var textStart = NSMaxRange(box)
        if textStart < NSMaxRange(line), [" ", "\t"].contains(ns.substring(with: NSRange(location: textStart, length: 1))) {
            textStart += 1
        }
        return Item(line: line, marker: NSRange(location: bullet.location, length: NSMaxRange(box) - bullet.location),
                    box: box, isDone: ns.substring(with: match.range(at: 2)) != " ", textStart: textStart)
    }

    /// "- milk" → "- [ ] milk"; "1. milk" → "1. [ ] milk"; "milk" → "- [ ] milk"; indentation stays.
    private static func withBox(_ line: String) -> String {
        let ns = line as NSString
        if let match = bullet.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(to: NSMaxRange(match.range)) + "[ ] " + ns.substring(from: NSMaxRange(match.range))
        }
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        return indent + "- [ ] " + line.dropFirst(indent.count)
    }
}
