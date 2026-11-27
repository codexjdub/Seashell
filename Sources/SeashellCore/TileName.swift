import Foundation

/// How a file's name fits in two lines under its tile, the way Finder lays out
/// icon names. A name that doesn't fit on one line breaks after a space or
/// hyphen, or before its extension ("Moodboard" / ".png"), not in the middle
/// of a word unless the word alone is too long; and a second line that's still
/// too long loses letters from its middle, so the end of the name stays
/// ("at 10.4…13.png").
public enum TileName {
    static let breaksAfter: Set<Character> = [" ", "-", "–", "—"]

    /// The name's lines, one or two. `fits`: whether a line fits the tile.
    public static func lines(_ name: String, fits: (String) -> Bool) -> [String] {
        if fits(name) { return [name] }
        let letters = Array(name)
        // How many letters fit on the first line.
        var fitting = 0
        while fitting < letters.count, fits(String(letters[...fitting])) { fitting += 1 }
        guard fitting > 0 else { return [shortened(name, fits: fits)] }

        let first = String(letters[..<breakPoint(in: letters, fitting: fitting)])
        let rest = String(letters[first.count...]).trimmingLeadingSpaces
        let firstLine = first.trimmingTrailingSpaces
        guard !rest.isEmpty else { return [firstLine] }
        return [firstLine, fits(rest) ? rest : shortened(rest, fits: fits)]
    }

    /// Whether `lines` leave letters of `name` out, so the tile should show the
    /// whole name on hover. Breaking a line only drops spaces.
    public static func isShortened(_ lines: [String], from name: String) -> Bool {
        lines.joined().filter { $0 != " " } != name.filter { $0 != " " }
    }

    /// Where the first line ends: the last good break within the letters that
    /// fit, or where they run out.
    private static func breakPoint(in letters: [Character], fitting: Int) -> Int {
        let extensionDot = letters.lastIndex(of: ".").flatMap { $0 > 0 ? $0 : nil }
        let best = (1...fitting).last { index in
            breaksAfter.contains(letters[index - 1])
                || (index < letters.count && letters[index] == " ")
                || index == extensionDot
        }
        return best ?? fitting
    }

    /// `text` with letters taken from its middle until it fits, keeping its
    /// extension whole when there's room.
    static func shortened(_ text: String, fits: (String) -> Bool) -> String {
        let letters = Array(text)
        let extensionLength = letters.lastIndex(of: ".").map { letters.count - $0 } ?? 0
        for kept in stride(from: letters.count - 1, through: 1, by: -1) {
            let tail = min(max(kept / 2, extensionLength), kept)
            let head = String(letters[..<(kept - tail)]).trimmingTrailingSpaces
            let line = head + "…" + String(letters[(letters.count - tail)...])
            if fits(line) { return line }
        }
        return "…"
    }
}

private extension String {
    var trimmingTrailingSpaces: String {
        String(reversed().drop { $0 == " " }.reversed())
    }

    var trimmingLeadingSpaces: String {
        String(drop { $0 == " " })
    }
}
