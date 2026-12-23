import Foundation

/// The Notes folder's `.seashell.json`: which notes are pinned to the top of
/// the list, the list's order, and the notes' colors. Read and written as FolderManifest says.
public struct NotesManifest: FolderManifest, Equatable, Sendable {
    public static let fileName = ShelfManifest.fileName

    public var version = 1
    /// File names of pinned notes.
    public var pinned: [String] = []
    /// File names of the notes as the list shows them, top first, pinned or
    /// not (pinned ones show first, in this order among themselves). Nil until
    /// it's first saved: notes from before they could be arranged.
    public var order: [String]?
    /// Colors by file name (NoteColor's names); a note not here is yellow. Kept
    /// as they're written, so one from a newer Seashell isn't lost here.
    public var colors: [String: String] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinned = try container.decodeIfPresent([String].self, forKey: .pinned) ?? []
        order = try container.decodeIfPresent([String].self, forKey: .order)
        colors = try container.decodeIfPresent([String: String].self, forKey: .colors) ?? [:]
    }

    /// The color of the note called `name`; yellow for one it doesn't know.
    func color(of name: String) -> NoteColor {
        colors[name].flatMap(NoteColor.init) ?? .yellow
    }

    /// Forgets what's kept about the note called `name`, but for its place in the order.
    mutating func forget(_ name: String) {
        pinned.removeAll { $0 == name }
        colors[name] = nil
    }
}
