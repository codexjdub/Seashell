import Foundation

/// Things dropped together stay together. A stack is a folder on a shelf whose
/// own manifest says so (`ShelfManifest.stack`), holding the things dropped
/// together, their order and where each came from. A shelf shows it as one
/// pile, fanned open in place with a double-click, and dragged out as its
/// items. In Finder, on an iPhone, or in an older Seashell, it's a folder.
public enum Stacks {
    /// What a shelf shows of `items`, less those `hidden` (held back from
    /// the Trash, say): a pile holds only its items still in sight; a pile of
    /// one shows as that one item (still in its stack's folder, so ⌘Z can
    /// put the others back), and an empty one not at all.
    public static func visible(_ items: [StashItem], hiding hidden: (URL) -> Bool = { _ in false }) -> [StashItem] {
        items.compactMap { item in
            guard !hidden(item.url) else { return nil }
            guard item.isStack else { return item }
            let inside = item.contents.filter { !hidden($0.url) }
            switch inside.count {
            case 0: return nil
            case 1: return inside[0]
            default: return inside.count == item.contents.count ? item : item.holding(inside)
            }
        }
    }

    /// The tiles for `items`, with the stacks in `open` fanned out: each one's
    /// items follow its pile.
    public static func tiles(_ items: [StashItem], open: Set<URL>) -> [StashItem] {
        items.flatMap { item in item.isStack && open.contains(item.url) ? [item] + item.contents : [item] }
    }

    /// What a stack made for a drop of `count` things is called. If they're
    /// all files (`files`) from one folder, that folder's name ("Beach day"),
    /// unless everything passes through it (see `isPassThrough`); otherwise
    /// the first one's name (`first`, a file's without its extension) and how
    /// many more ("Sunset and 4 more").
    public static func name(count: Int, first: String, files: [URL], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let folders = Set(files.map { $0.deletingLastPathComponent().standardizedFileURL.path(percentEncoded: false) })
        if files.count == count, folders.count == 1, let folder = files.first?.deletingLastPathComponent(),
           !isPassThrough(folder, home: home) {
            let name = FileNaming.fitted(FileNaming.sanitized(folder.lastPathComponent))
            if !name.isEmpty { return name }
        }
        let firstName = FileNaming.sanitized(first)
        let base = firstName.isEmpty ? "Untitled" : String(firstName.prefix(60)).trimmingCharacters(in: .whitespaces)
        return FileNaming.fitted(count > 1 ? "\(base) and \(count - 1) more" : base)
    }

    /// Folders too general to name a stack after: the home folder, the
    /// Desktop, Documents and Downloads, iCloud Drive itself, a disk, and
    /// anywhere temporary (where apps hand over files they drag out).
    public static func isPassThrough(_ folder: URL, home: URL) -> Bool {
        let path = folder.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        let homePath = home.resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false)
        let base = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
        let iCloud = "\(base)/Library/Mobile Documents/com~apple~CloudDocs"
        let general = [base, "\(base)/Desktop", "\(base)/Documents", "\(base)/Downloads",
                       iCloud, "\(iCloud)/Desktop", "\(iCloud)/Documents", "/"]
        if general.contains(trimmed) { return true }
        let components = trimmed.split(separator: "/")
        if components.first == "Volumes", components.count <= 2 { return true }  // a disk's top level
        let temporary = ["/private/var/folders/", "/var/folders/", "/private/tmp/", "/tmp/", "/Library/Caches/"]
        return temporary.contains { trimmed.hasPrefix($0) || trimmed.contains($0) || "\(trimmed)/".hasPrefix($0) }
    }
}

/// Skimming a stack's pile: the pointer's place across the tile says which of
/// its items shows.
public enum Skim {
    /// The item at `place`, 0 at the tile's left edge to 1 at its right, each
    /// of `count` having an equal share; nil with nothing to skim through.
    public static func index(at place: Double, of count: Int) -> Int? {
        guard count > 1, place.isFinite else { return nil }
        return Int(min(max(place, 0) * Double(count), Double(count - 1)))
    }
}
