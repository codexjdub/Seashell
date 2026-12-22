import Foundation

/// Getting done to-dos out of the way: to the bottom of their list, or gone.
///
/// A list is a run of list items; a blank line, a heading or any other line
/// that isn't indented under an item ends it, and so does an item further out,
/// so lists under different headings don't mix. An item takes the lines indented under it along, and nested lists
/// are tidied the same way, each on its own. A done to-do with an open one
/// somewhere under it stays where it is, and so does everything without a box.
/// Numbered items take the numbers in the order they were, so 1, 2, 3 still counts.
extension Checklist {
    /// Each list's done to-dos to its bottom, in the order they were. Nil if they're all there already.
    public static func moveDoneToBottom(in text: String, selection: NSRange) -> NoteEdit? {
        tidy(text, selection: selection, deleting: false)
    }

    /// The done to-dos gone, with what's under them. Nil if there are none to delete.
    public static func deleteDone(in text: String, selection: NSRange) -> NoteEdit? {
        tidy(text, selection: selection, deleting: true)
    }

    private struct Row {
        /// Which line of the text it was.
        let line: Int
        var text: String
        /// In columns, a tab going on to the next multiple of four.
        let indent: Int
        let isBlank: Bool
        let isItem: Bool
        /// Nil without a box.
        let isDone: Bool?
        /// Inside a code block, below its first line: it goes where the line above goes.
        let isGlued: Bool
    }

    /// An item and the lines under it.
    private struct Block {
        var head: Row
        /// As they were: `arranged` tidies them in their turn.
        let body: [Row]

        /// Done, with nothing open under it.
        var isFinished: Bool { head.isDone == true && !body.contains { $0.isDone == false } }
    }

    private static func tidy(_ text: String, selection: NSRange, deleting: Bool) -> NoteEdit? {
        let ns = text as NSString
        guard items(in: text).contains(where: \.isDone) else { return nil }
        let lines = NoteLines.lines(in: ns, covering: NSRange(location: 0, length: ns.length))
        let rows = rows(of: lines, in: text)
        let tidied = arranged(rows[...], deleting: deleting)
        guard tidied.map(\.line) != rows.map(\.line) else { return nil }

        // Only from the first line that changed through the last one, so the rest isn't touched.
        let same = { (a: Row, b: Row) in a.line == b.line && a.text == b.text }
        let head = zip(rows, tidied).prefix(while: same).count
        let tail = zip(rows.reversed(), tidied.reversed()).prefix(while: same).count
        let kept = min(tail, rows.count - head, tidied.count - head)
        let old = head..<(rows.count - kept)
        let new = tidied[head..<(tidied.count - kept)]

        // Line breaks stay where they were, so a last line without one still
        // has none; with fewer lines, the first ones' stay and the last one's.
        var start = lines[old.lowerBound].contents.location
        let end = NSMaxRange(lines[old.upperBound - 1].terminator)
        if new.isEmpty, old.lowerBound > 0, lines[old.upperBound - 1].terminator.length == 0 {
            start = NSMaxRange(lines[old.lowerBound - 1].contents)
        }
        var replacement = ""
        var starts: [Int: Int] = [:]  // where each line of the old text now starts
        for (index, row) in new.enumerated() {
            starts[row.line] = start + (replacement as NSString).length
            let terminator = index == new.count - 1 ? old.upperBound - 1 : old.lowerBound + index
            replacement += row.text + ns.substring(with: lines[terminator].terminator)
        }
        let edit = NSRange(location: start, length: end - start)
        let length = (replacement as NSString).length

        /// The cursor keeps its place in its line; if that line went, it's at the start of the next that didn't.
        func moved(_ location: Int) -> Int {
            if location < start { return location }
            guard let line = lines.firstIndex(where: { location <= NSMaxRange($0.contents) || location < NSMaxRange($0.terminator) }),
                  old.contains(line) else { return location + length - edit.length }
            if let newStart = starts[line], let row = new.first(where: { $0.line == line }) {
                // From the line's end: its number may be shorter or longer now.
                let fromEnd = max(0, NSMaxRange(lines[line].contents) - location)
                return newStart + max(0, (row.text as NSString).length - fromEnd)
            }
            let next = new.map(\.line).filter { $0 > line }.min()
            return next.flatMap { starts[$0] } ?? start + length
        }
        return NoteEdit(range: edit, replacement: replacement, selection: NSRange(location: moved(selection.location), length: 0))
    }

    private static func rows(of lines: [NoteLines.Line], in text: String) -> [Row] {
        let ns = text as NSString
        let code = CodeBlocks(in: ns)
        return lines.enumerated().map { index, line in
            let words = ns.substring(with: line.contents)
            var indent = 0
            for character in words {
                if character == " " { indent += 1 } else if character == "\t" { indent += 4 - indent % 4 } else { break }
            }
            let block = code.block(at: line.contents.location)
            return Row(line: index, text: words, indent: indent,
                       isBlank: block == nil && words.trimmingCharacters(in: .whitespaces).isEmpty,
                       isItem: block == nil && MarkdownList.isItem(words),
                       isDone: block == nil ? isDone(words) : nil,
                       isGlued: block.map { $0.location < line.contents.location } ?? false)
        }
    }

    private static func arranged(_ rows: ArraySlice<Row>, deleting: Bool) -> [Row] {
        var result: [Row] = []
        var list: [Block] = []

        /// The list so far, tidied: the open ones, then the done ones (or not).
        func endList() {
            let numbers = list.compactMap { block in
                MarkdownList.number(of: block.head.text).map { (block.head.text as NSString).substring(with: $0.digits) }
            }
            var blocks = list.filter { !$0.isFinished }
            if !deleting { blocks += list.filter(\.isFinished) }
            var taken = 0
            for var block in blocks {
                if let digits = MarkdownList.number(of: block.head.text)?.digits {
                    block.head.text = (block.head.text as NSString).replacingCharacters(in: digits, with: numbers[taken])
                    taken += 1
                }
                result.append(block.head)
                result += arranged(block.body[...], deleting: deleting)
            }
            list = []
        }

        var index = rows.startIndex
        while index < rows.endIndex {
            let row = rows[index]
            guard row.isItem else {
                endList()
                result.append(row)
                index += 1
                continue
            }
            if let first = list.first, row.indent + 2 <= first.head.indent { endList() }
            var end = index + 1
            while end < rows.endIndex {
                // Blank lines are under it if what follows them is.
                guard let next = rows[end...].firstIndex(where: { !$0.isBlank }),
                      rows[next].isGlued || rows[next].indent >= row.indent + 2 else { break }
                end = next + 1
            }
            list.append(Block(head: row, body: Array(rows[(index + 1)..<end])))
            index = end
        }
        endList()
        return result
    }
}
