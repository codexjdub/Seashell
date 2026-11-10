import Foundation

/// A shelf's `.seashell.json`: item order and where each item came from. The
/// Stash folder has one too, for the order of the shelves. Read and written as
/// FolderManifest says.
public struct ShelfManifest: FolderManifest, Equatable, Sendable {
    public static let fileName = ".seashell.json"

    public var version = 1
    /// Item names, newest first. Items missing from it (added in Finder) show before these.
    public var order: [String] = []
    /// Item name → path of the folder it came from, for Put Back.
    public var origins: [String: String] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        origins = try container.decodeIfPresent([String: String].self, forKey: .origins) ?? [:]
    }

    /// Puts `name` first and records its origin, replacing any earlier entry.
    mutating func add(_ name: String, origin: String?) {
        remove(name)
        order.insert(name, at: 0)
        origins[name] = origin
    }

    /// Same place in the order, same origin, new name. An entry already under
    /// the new name (an item since deleted in Finder, say) goes, so the item
    /// isn't listed twice or given that one's Put Back.
    mutating func rename(_ name: String, to newName: String) {
        guard newName != name else { return }
        remove(newName)
        if let index = order.firstIndex(of: name) { order[index] = newName }
        if let origin = origins.removeValue(forKey: name) { origins[newName] = origin }
    }

    mutating func remove(_ name: String) {
        order.removeAll { $0 == name }
        origins[name] = nil
    }
}

public enum ShelfManifestError: LocalizedError, Equatable {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let shelf):
            "Seashell couldn’t read the list of items in “\(shelf)” (\(ShelfManifest.fileName)), so it left it untouched."
        }
    }
}
