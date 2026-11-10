import Foundation

/// A folder's `.seashell.json` (a shelf's items, the order of the shelves,
/// the pinned notes), read and written the same way whatever it holds. It
/// syncs with the folder, so every Mac sees the same.
protocol FolderManifest: Codable {
    init()
}

extension FolderManifest {
    static func url(in folder: URL) -> URL {
        folder.appending(path: ShelfManifest.fileName, directoryHint: .notDirectory)
    }

    /// The folder's manifest. A missing or unreadable one counts as empty.
    static func read(in folder: URL) -> Self {
        let url = url(in: folder)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return Self() }
        do {
            return try Coordinated.read(url) { try JSONDecoder().decode(Self.self, from: Data(contentsOf: $0)) }
        } catch {
            Log.error("Unreadable \(ShelfManifest.fileName) in \(folder.lastPathComponent): \(error.localizedDescription)")
            return Self()
        }
    }

    /// Read, change and write back under one coordinated write. Merging, so
    /// iCloud hands over the current version before it's read. One that exists
    /// but can't be read is left as it is: writing a fresh one would drop
    /// what it holds (every item's place and Put Back, say), on every Mac.
    static func update(in folder: URL, _ change: (inout Self) -> Void) throws {
        try Coordinated.write(url(in: folder), options: .forMerging) { url in
            var manifest = Self()
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                do {
                    manifest = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
                } catch {
                    throw ShelfManifestError.unreadable(folder.lastPathComponent)
                }
            }
            change(&manifest)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: url, options: .atomic)
        }
    }
}
