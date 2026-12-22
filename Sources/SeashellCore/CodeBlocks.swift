import Foundation

/// The code blocks in a note: the lines from one that starts with ```` ``` ````
/// through the next one that is only ```` ``` ````. Until that closing line is
/// there, nothing is a block, so typing the first ```` ``` ```` doesn't turn the
/// rest of the note into code. Inside one nothing is Markdown: no styles, no
/// lists and no to-dos. Ranges count UTF-16 units, as NSString does.
public struct CodeBlocks: Equatable, Sendable {
    /// Each block's lines, top to bottom, from the opening ```` ``` ```` through
    /// the closing one, without the line break after it.
    public let ranges: [NSRange]

    // Up to three spaces, three or more backticks, and on an opening line maybe a language.
    private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(`{3,})([^`]*)$"#)

    public init(in text: String) {
        self.init(in: text as NSString)
    }

    /// Looks only at the lines with ```` ``` ```` in them: it runs as you type.
    public init(in text: NSString) {
        var ranges: [NSRange] = []
        var open: (start: Int, ticks: Int)?
        var location = 0
        while location < text.length {
            let rest = NSRange(location: location, length: text.length - location)
            let found = text.range(of: "```", options: .literal, range: rest)
            guard found.location != NSNotFound else { break }
            let line = NoteLines.contents(ofLineAt: found.location, in: text)
            location = max(NSMaxRange(line), NSMaxRange(found))
            let contents = text.substring(with: line)
            guard let match = Self.fence.firstMatch(in: contents, range: NSRange(location: 0, length: line.length)) else { continue }
            let ticks = match.range(at: 1).length
            guard let opened = open else {
                open = (line.location, ticks)
                continue
            }
            // Fewer backticks, or words after them, are part of the code.
            let after = (contents as NSString).substring(with: match.range(at: 2))
            guard ticks >= opened.ticks, after.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            ranges.append(NSRange(location: opened.start, length: NSMaxRange(line) - opened.start))
            open = nil
        }
        self.ranges = ranges
    }

    /// The block holding `location`: anywhere on its lines, their ends too.
    public func block(at location: Int) -> NSRange? {
        ranges.first { $0.location <= location && location <= NSMaxRange($0) }
    }

    /// Whether `line` (without its line break) is the first or the last of its block: the ```` ``` ````.
    public static func isFence(_ line: NSRange, of block: NSRange) -> Bool {
        line.location == block.location || NSMaxRange(line) == NSMaxRange(block)
    }

    /// The whole lines whose look may have changed, with these blocks in `text`
    /// now and `old` before an edit that left `edited` in place of what it
    /// replaced and made the text longer by `delta`: the lines typed in, what
    /// Return pushed onto a line of its own, and blocks that came or went.
    public func linesToRestyle(in text: NSString, from old: CodeBlocks, edited: NSRange, delta: Int) -> [NSRange] {
        ([edited] + changed(from: old, edited: edited, delta: delta)).map { range in
            let start = min(range.location, text.length)
            // One further than it goes: the line right after a line break typed.
            return text.lineRange(for: NSRange(location: start, length: min(NSMaxRange(range) + 1, text.length) - start))
        }
    }

    /// The blocks that aren't where these were: both the ones now there and
    /// where the ones that went were.
    func changed(from old: CodeBlocks, edited: NSRange, delta: Int) -> [NSRange] {
        guard !(ranges.isEmpty && old.ranges.isEmpty) else { return [] }
        /// A place in the old text, in the new.
        func moved(_ location: Int, isEnd: Bool) -> Int {
            let oldEnd = NSMaxRange(edited) - delta
            if location < edited.location || (location == edited.location && !isEnd) { return location }
            return location >= oldEnd ? location + delta : NSMaxRange(edited)
        }
        let before = old.ranges.map { range in
            let start = moved(range.location, isEnd: false)
            return NSRange(location: start, length: max(0, moved(NSMaxRange(range), isEnd: true) - start))
        }
        return ranges.filter { !before.contains($0) } + before.filter { !ranges.contains($0) }
    }
}
