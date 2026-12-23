import Foundation

/// A note's paper color, chosen in its right-click menu: Stickies' six. The
/// names are what NotesManifest keeps.
public enum NoteColor: String, CaseIterable, Sendable {
    case yellow, pink, purple, blue, green, gray

    /// As the menu names it.
    public var name: String { rawValue.capitalized }
}

/// A note: one Markdown file in `Documents/Seashell/Notes`.
public struct Note: Identifiable, Hashable, Sendable {
    public let url: URL
    /// When it was last edited, as of reading it from disk.
    public let modified: Date
    /// Kept at the top of the list (see NotesManifest).
    public let isPinned: Bool
    public let color: NoteColor
    public var id: URL { url }
    /// The file name without `.md`, which Seashell keeps matching the first line.
    public var title: String { url.deletingPathExtension().lastPathComponent }
}

public enum NoteNaming {
    public static let untitled = "Untitled"
    public static let maxTitleLength = 60

    /// A note's title: its first non-empty line, without Markdown heading marks
    /// or a to-do's `- [ ]`. Reads only as far as that line: it runs as you type.
    public static func title(for text: String) -> String {
        var firstLine = ""
        text.enumerateLines { line, stop in
            firstLine = line.trimmingCharacters(in: .whitespaces)
            stop = !firstLine.isEmpty
        }
        var title = Checklist.withoutMarker(firstLine)
        while title.hasPrefix("#") { title.removeFirst() }
        title = FileNaming.sanitized(title)
        if title.count > maxTitleLength {
            title = String(title.prefix(maxTitleLength)).trimmingCharacters(in: .whitespaces)
        }
        title = FileNaming.fitted(title)
        return title.isEmpty ? untitled : title
    }
}

public enum NoteSaveResult: Equatable, Sendable {
    case saved(Note)
    /// The file had changed on disk since it was read (another Mac, another app),
    /// so this version went to a separate note and nothing was overwritten.
    case savedAsCopy(Note)

    public var note: Note {
        switch self {
        case .saved(let note), .savedAsCopy(let note): note
        }
    }
}

/// Reads and writes notes. The folder is the source of truth.
public struct NotesLibrary: Sendable {
    public let folder: URL
    private let trash: FileMover.Trash

    public init(folder: URL, trash: @escaping FileMover.Trash = FileMover.systemTrash) {
        self.folder = folder
        self.trash = trash
    }

    /// Markdown files: pinned ones first, then the rest, each in the order
    /// they've been arranged in (see `arranged`).
    public func notes() -> [Note] {
        contents().notes
    }

    /// The notes (see `notes()`), the names with a pin or a color whose note is
    /// gone (deleted or renamed in Finder, say), and whether an order has been saved yet,
    /// from one look at the folder and its manifest.
    public func contents() -> (notes: [Note], vanished: Set<String>, isArranged: Bool) {
        // Fresh URLs, so the dates they bring along are current.
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                  options: [.skipsHiddenFiles])) ?? []
        let manifest = NotesManifest.read(in: folder)
        let pins = Set(manifest.pinned)
        let found = urls
            .filter { $0.pathExtension.lowercased() == "md" }
            .compactMap { url -> (note: Note, created: Date)? in
                guard let values = try? url.resourceValues(forKeys: keys), let modified = values.contentModificationDate else { return nil }
                let name = url.lastPathComponent
                return (Note(url: url, modified: modified, isPinned: pins.contains(name), color: manifest.color(of: name)),
                        values.creationDate ?? modified)
            }
        let listed = Set(urls.map(\.lastPathComponent))
        let vanished = pins.union(manifest.colors.keys).filter { name in
            !listed.contains(name) && !FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false))
        }
        return (Self.arranged(found, order: manifest.order), vanished, manifest.order != nil)
    }

    /// Pinned notes first, then the rest. Within each, notes missing from
    /// `order` (new from Finder or another Mac) come first, newest first, then
    /// the rest as `order` has them. With no order saved yet, most recently
    /// edited first, as before notes could be arranged.
    static func arranged(_ found: [(note: Note, created: Date)], order: [String]?) -> [Note] {
        var rank: [String: Int] = [:]
        for (index, name) in (order ?? []).enumerated() where rank[name] == nil { rank[name] = index }
        return found.sorted { a, b in
            if a.note.isPinned != b.note.isPinned { return a.note.isPinned }
            guard order != nil else { return a.note.modified > b.note.modified }
            switch (rank[a.note.url.lastPathComponent], rank[b.note.url.lastPathComponent]) {
            case let (first?, second?): return first < second
            case (nil, .some): return true
            case (.some, nil): return false
            case (nil, nil): return a.created > b.created
            }
        }.map(\.note)
    }

    /// The list's order after dragging `name` to just above `row` (`names.count`
    /// for the bottom), where the drop line shows it.
    public static func reordered(_ names: [String], moving name: String, above row: Int) -> [String] {
        guard let from = names.firstIndex(of: name) else { return names }
        var result = names
        result.remove(at: from)
        result.insert(name, at: min(from < row ? row - 1 : row, result.count))
        return result
    }

    /// Saves the list's order: every note's file name, top first, as the list
    /// shows them.
    public func saveOrder(_ names: [String]) throws {
        try NotesManifest.update(in: folder) { $0.order = names }
    }

    public func note(at url: URL) -> Note? {
        Self.modified(url).map {
            let manifest = NotesManifest.read(in: folder), name = url.lastPathComponent
            return Note(url: url, modified: $0, isPinned: manifest.pinned.contains(name), color: manifest.color(of: name))
        }
    }

    /// Pins or unpins a note; either way it goes to the top of its group.
    public func setPinned(_ note: Note, _ pinned: Bool) throws {
        let name = note.url.lastPathComponent
        try NotesManifest.update(in: folder) { manifest in
            manifest.pinned.removeAll { $0 == name }
            if pinned { manifest.pinned.append(name) }
        }
        Log.info("\(pinned ? "Pinned" : "Unpinned") note \(note.title)")
        placeFirst(note.url)
    }

    /// Gives a note its color. It stays where it is in the list.
    public func setColor(_ note: Note, _ color: NoteColor) throws {
        try setColor(color, of: note.url.lastPathComponent)
        Log.info("Note \(note.title) is \(color.rawValue)")
    }

    private func setColor(_ color: NoteColor, of name: String) throws {
        try NotesManifest.update(in: folder) { $0.colors[name] = color == .yellow ? nil : color.rawValue }
    }

    /// Drops those notes' pins and colors.
    public func forget(_ names: Set<String>) throws {
        guard !names.isEmpty else { return }
        try NotesManifest.update(in: folder) { manifest in names.forEach { manifest.forget($0) } }
    }

    public func read(_ note: Note) throws -> String {
        try Coordinated.read(note.url) { try String(contentsOf: $0, encoding: .utf8) }
    }

    /// Writes a new note, named after its first line, in `color` (a
    /// duplicate's, say).
    public func create(text: String, color: NoteColor = .yellow) throws -> Note {
        let url = FileNaming.uniqueDestination(for: NoteNaming.title(for: text) + ".md", in: folder, isDirectory: false)
        try write(text, to: url)
        paint(url, color)
        let note = try existing(url)
        Log.info("Created note \(note.title)")
        placeFirst(url)
        return note
    }

    /// Gives a note just written its color. It's still written if this can't
    /// be: it's only how it looks.
    private func paint(_ url: URL, _ color: NoteColor) {
        guard color != .yellow else { return }
        do {
            try setColor(color, of: url.lastPathComponent)
        } catch {
            Log.error("Couldn’t color \(url.lastPathComponent) in Notes’ \(NotesManifest.fileName): \(error.localizedDescription)")
        }
    }

    /// Saves `text` over `note`, unless the file changed on disk since `note`
    /// was read: then the text goes to a separate note, so nothing is overwritten.
    public func save(_ text: String, to note: Note) throws -> NoteSaveResult {
        if let onDisk = Self.modified(note.url), onDisk.timeIntervalSince(note.modified) > 0.001 {
            let url = FileNaming.uniqueDestination(for: "\(note.title) (edited here).md", in: folder, isDirectory: false)
            try write(text, to: url)
            Log.info("Note \(note.title) changed elsewhere; saved this version as \(url.lastPathComponent)")
            paint(url, NotesManifest.read(in: folder).color(of: note.url.lastPathComponent))
            placeFirst(url)
            return .savedAsCopy(try existing(url))
        }
        try write(text, to: note.url)
        // Same file, so still pinned or not, and its color: no need to read them again.
        guard let modified = Self.modified(note.url) else { throw CocoaError(.fileNoSuchFile) }
        return .saved(Note(url: note.url, modified: modified, isPinned: note.isPinned, color: note.color))
    }

    /// Renames the note to match its first line, and returns it as it is afterwards.
    public func renameToFirstLine(_ note: Note, text: String) throws -> Note {
        let name = NoteNaming.title(for: text) + ".md"
        let current = note.url.lastPathComponent
        guard name != current else { return note }
        // Already a numbered copy ("Groceries 2.md"), or the version saved when
        // the note changed elsewhere ("Groceries (edited here).md", named after
        // the file, so also "Groceries 2 (edited here).md" or "Groceries (edited
        // here) 2.md"), because another note has the plain name: it stays put,
        // or every visit would rename it again (and lose the hint which version is which).
        let withoutHint = current.replacingOccurrences(of: " (edited here)", with: "", options: .caseInsensitive)
        let isSavedHere = withoutHint != current
            && (withoutHint.lowercased() == name.lowercased() || FileNaming.isNumberedCopy(withoutHint, of: name))
        if FileNaming.isNumberedCopy(current, of: name) || isSavedHere,
           FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false)) {
            return note
        }
        // A change of case only: the unique-name check would see the note itself.
        let destination = name.lowercased() == current.lowercased()
            ? folder.appending(path: name)
            : FileNaming.uniqueDestination(for: name, in: folder, isDirectory: false)
        try Coordinated.move(note.url, to: destination)
        Log.info("Renamed note \(note.title) → \(destination.deletingPathExtension().lastPathComponent)")
        // Still pinned, if it was, in the same place and the same color.
        let renamed = destination.lastPathComponent
        let manifest = NotesManifest.read(in: folder)
        if manifest.pinned.contains(current) || manifest.order?.contains(current) == true || manifest.colors[current] != nil {
            try NotesManifest.update(in: folder) { manifest in
                manifest.pinned = manifest.pinned.map { $0 == current ? renamed : $0 }
                manifest.colors[renamed] = manifest.colors.removeValue(forKey: current)
                manifest.order = manifest.order?.filter { $0 != renamed }.map { $0 == current ? renamed : $0 }
            }
        }
        return try existing(destination)
    }

    /// Sends a note to the Trash.
    public func delete(_ note: Note) throws {
        try Coordinated.write(note.url, options: .forDeleting) { try trash($0) }
        Log.info("Moved note \(note.title) to the Trash")
        let name = note.url.lastPathComponent
        let manifest = NotesManifest.read(in: folder)
        if manifest.pinned.contains(name) || manifest.order?.contains(name) == true || manifest.colors[name] != nil {
            try NotesManifest.update(in: folder) { manifest in
                manifest.forget(name)
                manifest.order?.removeAll { $0 == name }
            }
        }
    }

    /// Puts the note at the top of its group (pinned or not), saving the list
    /// as it shows now with this note first, so notes not yet in the saved
    /// order keep their places too. A note is still made, pinned or saved if
    /// this can't be written: it's only where it shows.
    private func placeFirst(_ url: URL) {
        let name = url.lastPathComponent
        do {
            try saveOrder([name] + contents().notes.map(\.url.lastPathComponent).filter { $0 != name })
        } catch {
            Log.error("Couldn’t put \(name) first in Notes’ \(NotesManifest.fileName): \(error.localizedDescription)")
        }
    }

    private func write(_ text: String, to url: URL) throws {
        try Coordinated.write(url, options: .forReplacing) { try Data(text.utf8).write(to: $0, options: .atomic) }
    }

    private func existing(_ url: URL) throws -> Note {
        guard let note = note(at: url) else { throw CocoaError(.fileNoSuchFile) }
        return note
    }

    /// A fresh URL each time: URLs cache resource values, and a cached date
    /// would hide a change made elsewhere.
    static func modified(_ url: URL) -> Date? {
        try? URL(filePath: url.path(percentEncoded: false))
            .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}
