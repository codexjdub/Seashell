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
    /// The folder is a stack (see Stacks): things dropped together, shown as
    /// one pile. Only a stack's own manifest says so, and only then is it
    /// written, so shelves' manifests stay as they were.
    public var stack = false

    private enum CodingKeys: String, CodingKey {
        case version, order, origins, stack
    }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        order = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        origins = try container.decodeIfPresent([String: String].self, forKey: .origins) ?? [:]
        stack = try container.decodeIfPresent(Bool.self, forKey: .stack) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(order, forKey: .order)
        try container.encode(origins, forKey: .origins)
        if stack { try container.encode(true, forKey: .stack) }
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

    /// `names` take `name`'s place in the order (the front, if it isn't
    /// listed), wherever they were; `name` goes. A stack's items, spread out
    /// onto its shelf, stand where it stood.
    mutating func replace(_ name: String, with names: [String]) {
        let moving = Set(names)
        order.removeAll { moving.contains($0) }
        let index = order.firstIndex(of: name) ?? 0
        order.removeAll { $0 == name }
        order.insert(contentsOf: names, at: min(index, order.count))
        origins[name] = nil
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
