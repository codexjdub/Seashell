import Foundation

/// Soft Markdown: how a note's Markdown looks in the editor, while the text
/// stays exactly as typed. `#` headings show larger, `**bold**` and `__bold__`
/// semibold, `*italic*` and `_italic_` italic, `` `code` `` monospaced,
/// `~~text~~` struck through and `==text==` highlighted; `>` lines are quotes;
/// the marks themselves (and list markers and to-do boxes) show in grey. Worked
/// out a line at a time, so typing restyles only the lines it touches; only code
/// blocks (CodeBlocks) span lines. Ranges count UTF-16 units, as NSString does.
public enum SoftMarkdown {
    public struct Style: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let bold = Style(rawValue: 1 << 0)
        public static let italic = Style(rawValue: 1 << 1)
        public static let code = Style(rawValue: 1 << 2)
        public static let strike = Style(rawValue: 1 << 3)
        /// A Markdown mark: `#`, `**`, `_`, a backtick, `~~`, `==`, `>`, a list marker or a to-do's box.
        public static let mark = Style(rawValue: 1 << 4)
        /// Under a marker stroke, which covers the `==` on each side too.
        public static let highlight = Style(rawValue: 1 << 5)
    }

    /// Part of a line, and how it looks.
    public struct Run: Equatable, Sendable {
        public let range: NSRange
        public let style: Style

        public init(range: NSRange, style: Style) {
            self.range = range
            self.style = style
        }
    }

    public struct Line: Equatable, Sendable {
        /// 1 to 6 for a `#` heading; nil for any other line.
        public let heading: Int?
        /// A `>` line.
        public let isQuote: Bool
        /// The styled parts, in order, from the line's start; plain text has none.
        public let runs: [Run]
    }

    // Up to three spaces, then one to six #s, then a space or the end of the line.
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}(#{1,6})(?=[ \t]|$)"#)
    // Up to three spaces, then `>`s, then a space or the end of the line.
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}(>(?:[ \t]?>)*)(?=[ \t]|$)"#)
    // Indentation, then a bullet or a number, then a space; a to-do's box after that.
    private static let listMarker = try! NSRegularExpression(pattern: #"^[ \t]*([-*+]|[0-9]{1,9}[.)])[ \t]"#)
    private static let box = try! NSRegularExpression(pattern: #"^[ \t]*(?:[-*+]|[0-9]{1,9}[.)]) (\[[ xX]\])(?=[ \t]|$)"#)
    private static let code = try! NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    // Marks that open and close: not next to a space on the inside, and an
    // underscore not inside a word (snake_case stays plain), nor a star.
    private static let inline: [(pattern: NSRegularExpression, mark: Int, style: Style)] = {
        let marks: [(String, Int, Style)] = [
            (#"(?<![\\*])\*\*(?![\s*])(.+?)(?<![\s\\*])\*\*(?!\*)"#, 2, .bold),
            (#"(?<![\p{L}\p{N}\\_])__(?![\s_])(.+?)(?<![\s\\_])__(?![\p{L}\p{N}_])"#, 2, .bold),
            (#"(?<![\\~])~~(?![\s~])(.+?)(?<![\s\\~])~~(?!~)"#, 2, .strike),
            // Not between a comparison's sides (`a==b && c==d`).
            (#"(?<![A-Za-z0-9_)\]\\=])==(?![\s=])(.+?)(?<![\s\\=])==(?![A-Za-z0-9_(=])"#, 2, .highlight),
            (#"(?<![\p{L}\p{N}\\*])\*(?![\s*])(.+?)(?<![\s\\*])\*(?![\p{L}\p{N}*])"#, 1, .italic),
            (#"(?<![\p{L}\p{N}\\_])_(?![\s_])(.+?)(?<![\s\\_])_(?![\p{L}\p{N}_])"#, 1, .italic),
        ]
        return marks.map { (try! NSRegularExpression(pattern: $0.0), $0.1, $0.2) }
    }()

    /// How `line` (one line, without its line break) looks.
    public static func line(_ line: String) -> Line {
        let units = Array(line.utf16)
        guard !units.isEmpty else { return Line(heading: nil, isQuote: false, runs: []) }
        var styles = [Style](repeating: [], count: units.count)
        // Marks and code, which later marks aren't looked for in.
        var taken = [Bool](repeating: false, count: units.count)
        let whole = NSRange(location: 0, length: units.count)

        func style(_ range: NSRange, _ style: Style) {
            for index in range.location..<NSMaxRange(range) { styles[index].insert(style) }
        }
        func take(_ range: NSRange) {
            for index in range.location..<NSMaxRange(range) { taken[index] = true }
        }
        /// `line` with what's taken blanked out by a character no mark matches.
        func untaken() -> String {
            String(utf16CodeUnits: units.enumerated().map { taken[$0.offset] ? 0x01 : $0.element }, count: units.count)
        }

        var level: Int?
        var isQuote = false
        if let match = heading.firstMatch(in: line, range: whole) {
            level = match.range(at: 1).length
            style(match.range(at: 1), .mark)
            take(match.range)
        } else if let match = quote.firstMatch(in: line, range: whole) {
            isQuote = true
            style(match.range(at: 1), .mark)
            take(match.range)
        } else if let match = listMarker.firstMatch(in: line, range: whole) {
            style(match.range(at: 1), .mark)
            take(match.range)
            if let box = box.firstMatch(in: line, range: whole) {
                style(box.range(at: 1), .mark)
                take(box.range)
            }
        }

        for match in code.matches(in: untaken(), range: whole) {
            let ticks = match.range(at: 1).length
            style(NSRange(location: match.range.location, length: ticks), .mark)
            style(NSRange(location: NSMaxRange(match.range) - ticks, length: ticks), .mark)
            style(match.range(at: 2), .code)
            take(match.range)
        }

        for (pattern, length, look) in inline {
            for match in pattern.matches(in: untaken(), range: whole) {
                let open = NSRange(location: match.range.location, length: length)
                let close = NSRange(location: NSMaxRange(match.range) - length, length: length)
                style(open, .mark)
                style(close, .mark)
                style(look == .highlight ? match.range : match.range(at: 1), look)
                take(open)
                take(close)
            }
        }

        var runs: [Run] = []
        var start = 0
        for index in 1...units.count where index == units.count || styles[index] != styles[start] {
            if !styles[start].isEmpty { runs.append(Run(range: NSRange(location: start, length: index - start), style: styles[start])) }
            start = index
        }
        return Line(heading: level, isQuote: isQuote, runs: runs)
    }

    /// The title: the first line with more than spaces in it (as NoteNaming
    /// takes it), without its line break. Nil if there's none.
    public static func titleLine(in text: NSString) -> NSRange? {
        lineWithWords(in: text, from: 0)
    }

    /// The first line from `location` (a line's start) on with more than
    /// spaces in it, without its line break. Nil if there's none.
    public static func lineWithWords(in text: NSString, from location: Int) -> NSRange? {
        var found: NSRange?
        let rest = NSRange(location: location, length: text.length - location)
        text.enumerateSubstrings(in: rest, options: .byLines) { line, range, _, stop in
            if line?.trimmingCharacters(in: .whitespaces).isEmpty == false {
                found = range
                stop.pointee = true
            }
        }
        return found
    }
}
