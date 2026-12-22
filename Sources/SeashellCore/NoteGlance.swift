import Foundation

/// What the notes list shows of a note besides its title: a peek at the
/// words after the title, and how many of its to-dos are done.
public struct NoteGlance: Equatable, Sendable {
    /// The lines after the title, joined with commas, without blank lines or
    /// Markdown marks (list markers, to-do boxes, `#`, `**`, a code block's
    /// ```` ``` ````…). Only as long as a row could show: the row cuts it short with "…".
    public let peek: String
    public let done: Int
    public let total: Int

    /// About as much as a row in the list could ever show.
    static let peekLength = 160

    public init(text: String) {
        let todos = Checklist.items(in: text)
        done = todos.filter(\.isDone).count
        total = todos.count
        peek = Self.peek(of: text as NSString)
    }

    private static func peek(of text: NSString) -> String {
        guard let title = SoftMarkdown.titleLine(in: text) else { return "" }
        var peek = ""
        let code = CodeBlocks(in: text)
        let rest = NSRange(location: NSMaxRange(title), length: text.length - NSMaxRange(title))
        text.enumerateSubstrings(in: rest, options: .byLines) { line, range, _, stop in
            guard let line else { return }
            let block = code.block(at: range.location)
            if let block, CodeBlocks.isFence(range, of: block) { return }
            // Code is as typed.
            let words = (block == nil ? withoutMarks(line) : line).trimmingCharacters(in: .whitespaces)
            guard !words.isEmpty else { return }
            if let last = peek.last {
                // A line that ends a sentence or a clause needs no comma after it.
                peek += ".,;:!?…".contains(last) ? " " : ", "
            }
            peek += words
            stop.pointee = ObjCBool(peek.count >= peekLength)
        }
        return peek
    }

    /// `line` without the parts soft Markdown shows in grey.
    private static func withoutMarks(_ line: String) -> String {
        let ns = line as NSString
        var kept = ""
        var location = 0
        for run in SoftMarkdown.line(line).runs where run.style.contains(.mark) {
            kept += ns.substring(with: NSRange(location: location, length: run.range.location - location))
            location = NSMaxRange(run.range)
        }
        return kept + ns.substring(from: location)
    }
}

/// The tips an empty note shows under its placeholder, one after another:
/// each time an empty note comes into view, the next, back to the first after
/// the last (as the empty shelf's hints go round).
public struct NoteTips: Sendable {
    public static let all = [
        "- [ ] makes a to-do",
        "⌘↩ ticks a to-do",
        "⌥↑ ⌥↓ move lines",
        "⇧⌘↩ turns lines into to-dos, and back",
        "Tab nests a list item",
        "Right-click a note to open it in its own window",
    ]

    private var index = 0

    public init() {}

    /// The tip to show now.
    public var current: String { Self.all[index] }

    /// On to the next tip.
    public mutating func advance() {
        index = (index + 1) % Self.all.count
    }
}
