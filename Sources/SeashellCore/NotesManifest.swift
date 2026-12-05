import Foundation

/// The Notes folder's `.seashell.json`: which notes are pinned to the top of
/// the list, and the list's order. Read and written as FolderManifest says.
public struct NotesManifest: FolderManifest, Equatable, Sendable {
    public static let fileName = ShelfManifest.fileName

    public var version = 1
    /// File names of pinned notes.
    public var pinned: [String] = []
    /// File names of the notes as the list shows them, top first, pinned or
    /// not (pinned ones show first, in this order among themselves). Nil until
    /// it's first saved: notes from before they could be arranged.
    public var order: [String]?

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinned = try container.decodeIfPresent([String].self, forKey: .pinned) ?? []
        order = try container.decodeIfPresent([String].self, forKey: .order)
    }
}
