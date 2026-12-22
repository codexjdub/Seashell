import Foundation

public struct Shelf: Identifiable, Hashable, Sendable {
    public let url: URL
    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var isDefault: Bool { name == SeashellFolders.defaultShelfName }
}

public struct StashItem: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case file
        /// A real folder. Packages such as apps count as files.
        case folder
        /// A `.txt`: dragged out as its text, so it can go into text fields.
        case text
        /// A `.webloc`: dragged out as its address.
        case link
        /// A folder whose own manifest marks it as a stack: things dropped
        /// together, shown as one pile and dragged out as its items (see Stacks).
        case stack
    }

    public let url: URL
    public let kind: Kind
    /// Folder it came from, if Put Back is possible.
    public let origin: String?
    /// Part of the item's identity for redrawing: editing the file in place or
    /// iCloud finishing a download changes the item, so its tile refreshes.
    public let modified: Date?
    /// When it arrived on its shelf, for the grab shelf's newest first.
    public let added: Date?
    public let cloud: CloudState
    /// A stack's items, in its order; nothing for anything else.
    public let contents: [StashItem]
    /// The stack it's in, for one of a stack's items.
    public let stack: URL?
    public var id: URL { url }
    public var name: String { url.lastPathComponent }
    public var isFolder: Bool { kind == .folder }
    public var isStack: Bool { kind == .stack }
    /// What it is among its shelf's items: its own name, or its stack's.
    public var entryName: String { stack?.lastPathComponent ?? name }

    public init(url: URL, kind: Kind, origin: String?, modified: Date?, added: Date?, cloud: CloudState,
                contents: [StashItem] = [], stack: URL? = nil) {
        self.url = url
        self.kind = kind
        self.origin = origin
        self.modified = modified
        self.added = added
        self.cloud = cloud
        self.contents = contents
        self.stack = stack
    }

    /// The same stack holding only `contents`.
    public func holding(_ contents: [StashItem]) -> StashItem {
        StashItem(url: url, kind: kind, origin: origin, modified: modified, added: added, cloud: cloud,
                  contents: contents, stack: stack)
    }

    static func kind(of url: URL, isDirectory: Bool, isPackage: Bool) -> Kind {
        if isDirectory, !isPackage { return .folder }
        switch url.pathExtension.lowercased() {
        case "txt": return .text
        case "webloc": return .link
        default: return .file
        }
    }
}

public enum ShelfError: LocalizedError, Equatable {
    case invalidName(String)
    case nameTaken(String)
    case defaultShelf

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name): "“\(name)” can’t be used as a shelf name."
        case .nameTaken(let name): "There’s already a shelf called “\(name)”."
        case .defaultShelf: "The \(SeashellFolders.defaultShelfName) shelf can’t be renamed, moved or deleted."
        }
    }
}

/// What a shelf holds, as `StashLibrary.contents(of:)` reads it.
public struct ShelfContents: Equatable, Sendable {
    public let items: [StashItem]
    /// Names its manifest lists whose items are gone.
    public let vanished: Set<String>
}

/// Reads and manages shelves on disk. The folders are the source of truth.
public struct StashLibrary: Sendable {
    public let stash: URL
    private let mover: FileMover

    public init(stash: URL, mover: FileMover = FileMover()) {
        self.stash = stash
        self.mover = mover
    }

    /// What Seashell itself has just put on a shelf (see LocalWrites).
    var localWrites: LocalWrites { mover.localWrites }

    /// Main first, then the order you dragged the tabs into (the Stash folder's
    /// `.seashell.json`, so it syncs), then any shelves it doesn't list yet
    /// (made in Finder or on another Mac) in Finder's name order.
    public func shelves() -> [Shelf] {
        ordered(contents(of: stash, keys: [.isDirectoryKey])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(Shelf.init))
    }

    /// `shelves` sorted as `shelves()` sorts them, by the order saved now.
    public func ordered(_ shelves: [Shelf]) -> [Shelf] {
        let order = ShelfManifest.read(in: stash).order
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return shelves.sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            switch (position[a.name], position[b.name]) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    /// Moves `shelf` to `index` among the shelves after Main, and saves the order.
    public func moveShelf(_ shelf: Shelf, to index: Int) throws {
        guard !shelf.isDefault else { throw ShelfError.defaultShelf }
        var names = shelfOrder().filter { $0 != shelf.name }
        names.insert(shelf.name, at: min(max(index, 0), names.count))
        try saveShelfOrder(names)
        Log.info("Moved shelf \(shelf.name) to position \(index + 2)")
    }

    /// The shelves after Main, as they're shown now.
    private func shelfOrder() -> [String] {
        shelves().filter { !$0.isDefault }.map(\.name)
    }

    private func saveShelfOrder(_ names: [String]) throws {
        try ShelfManifest.update(in: stash) { $0.order = names }
    }

    /// Items added outside Seashell (in Finder, or not yet in the manifest) come
    /// first, newest first; then the manifest's order. A name the manifest lists
    /// twice shows once.
    public func items(in shelf: Shelf) -> [StashItem] {
        contents(of: shelf).items
    }

    /// A shelf's items (see `items(in:)`), and the names its manifest still
    /// lists although the item is gone (moved out or deleted in Finder, say),
    /// from one look at the folder and its manifest.
    public func contents(of shelf: Shelf) -> ShelfContents {
        let (items, vanished) = read(shelf.url, stack: nil)
        return ShelfContents(items: items, vanished: vanished)
    }

    /// What `folder` holds, a shelf's way (see `items(in:)`), and the names
    /// its manifest lists whose items are gone. On a shelf (`stack` nil), a
    /// stack's items are read too; in a stack, a stack inside is a folder.
    private func read(_ folder: URL, stack: URL?) -> (items: [StashItem], vanished: Set<String>) {
        let manifest = ShelfManifest.read(in: folder)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        let urls = contents(of: folder, keys: keys)
        let byName = Dictionary(urls.map { ($0.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        let listed = manifest.order.filter { seen.insert($0).inserted }.compactMap { byName[$0] }
        let unlisted = urls
            .filter { !seen.contains($0.lastPathComponent) }
            .sorted { dateAdded($0) > dateAdded($1) }
        let items = (unlisted + listed).map { url in
            let values = try? url.resourceValues(forKeys: keys)
            var kind = StashItem.kind(of: url, isDirectory: values?.isDirectory == true, isPackage: values?.isPackage == true)
            var inside: [StashItem] = []
            if kind == .folder, stack == nil, Self.isStack(url) {
                kind = .stack
                inside = read(url, stack: url).items
            }
            return StashItem(url: url,
                             kind: kind,
                             origin: manifest.origins[url.lastPathComponent],
                             modified: values?.contentModificationDate,
                             added: values?.addedToDirectoryDate,
                             cloud: CloudStatus.state(of: url),
                             contents: inside,
                             stack: stack)
        }
        // Not in the listing; hidden files aren't listed, so those are checked.
        let vanished = Set(manifest.order).union(manifest.origins.keys).filter { name in
            byName[name] == nil && !FileManager.default.fileExists(atPath: folder.appending(path: name).path(percentEncoded: false))
        }
        return (items, vanished)
    }

    /// Whether `folder` is a stack: its own manifest says so.
    public static func isStack(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: ShelfManifest.url(in: folder).path(percentEncoded: false))
            && ShelfManifest.read(in: folder).stack
    }

    /// Drops manifest entries, so a different item later given the same name
    /// doesn't inherit an old position or Put Back origin.
    public func forget(_ names: Set<String>, in shelf: Shelf) throws {
        guard !names.isEmpty else { return }
        try ShelfManifest.update(in: shelf.url) { manifest in
            names.forEach { manifest.remove($0) }
        }
    }

    /// A new shelf goes at the end.
    @discardableResult
    public func createShelf(named name: String) throws -> Shelf {
        let url = try freeShelfURL(for: name)
        let existing = shelfOrder()
        try Coordinated.write(url) { try FileManager.default.createDirectory(at: $0, withIntermediateDirectories: false) }
        Log.info("Created shelf \(url.lastPathComponent)")
        try? saveShelfOrder(existing + [url.lastPathComponent])
        return Shelf(url: url)
    }

    /// Keeps its place in the order.
    @discardableResult
    public func renameShelf(_ shelf: Shelf, to name: String) throws -> Shelf {
        guard !shelf.isDefault else { throw ShelfError.defaultShelf }
        let url = try freeShelfURL(for: name, renaming: shelf)
        let order = shelfOrder().map { $0 == shelf.name ? url.lastPathComponent : $0 }
        try Coordinated.move(shelf.url, to: url)
        Log.info("Renamed shelf \(shelf.name) → \(url.lastPathComponent)")
        try? saveShelfOrder(order)
        return Shelf(url: url)
    }

    /// A shelf renamed outside Seashell (in Finder, or on another Mac) keeps its
    /// place among the tabs: the saved order swaps the old name for the new.
    /// Nothing changes if the order doesn't list the old name, or already lists the new.
    public func carryOrder(from old: String, to new: String) throws {
        let order = ShelfManifest.read(in: stash).order
        guard order.contains(old), !order.contains(new) else { return }
        try saveShelfOrder(order.map { $0 == old ? new : $0 })
    }

    /// The shelf folder's identity on its disk, which a rename keeps. Nil where
    /// the disk has none. A fresh URL, as URLs cache resource values.
    public func folderID(of shelf: Shelf) -> UInt64? {
        try? URL(filePath: shelf.url.path(percentEncoded: false), directoryHint: .isDirectory)
            .resourceValues(forKeys: [.fileIdentifierKey]).fileIdentifier
    }

    /// Sends a shelf and everything in it to the Trash.
    public func deleteShelf(_ shelf: Shelf) throws {
        guard !shelf.isDefault else { throw ShelfError.defaultShelf }
        let order = shelfOrder().filter { $0 != shelf.name }
        try mover.delete(shelf.url)
        try? saveShelfOrder(order)
    }

    /// `renaming`: a change of case only finds that shelf itself, which is fine.
    private func freeShelfURL(for name: String, renaming shelf: Shelf? = nil) throws -> URL {
        let cleaned = FileNaming.sanitized(name)
        guard !cleaned.isEmpty, cleaned == name.trimmingCharacters(in: .whitespaces) else { throw ShelfError.invalidName(name) }
        let url = stash.appending(path: cleaned, directoryHint: .isDirectory)
        let isItself = shelf?.name.lowercased() == cleaned.lowercased()
        guard isItself || !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw ShelfError.nameTaken(cleaned)
        }
        return url
    }

    private func contents(of folder: URL, keys: Set<URLResourceKey>) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
    }

    private func dateAdded(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate) ?? .distantPast
    }
}
