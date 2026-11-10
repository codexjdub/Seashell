import Foundation

/// The Notes folder's `.seashell.json`: which notes are pinned to the top of
/// the list. Read and written as FolderManifest says.
public struct NotesManifest: FolderManifest, Equatable, Sendable {
    public static let fileName = ShelfManifest.fileName

    public var version = 1
    /// File names of pinned notes.
    public var pinned: [String] = []

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        pinned = try container.decodeIfPresent([String].self, forKey: .pinned) ?? []
    }
}
