import Foundation
import Testing
@testable import SeashellCore

/// Items moved to the Trash but held back until the pill saying so goes:
/// out of sight at once, still on disk, so ⌘Z can keep them.
@MainActor
struct HeldForTrashTests {
    let folder = TestFolder()
    let main: Shelf
    let work: Shelf
    let store: StashStore

    init() throws {
        main = Shelf(url: try folder.folder("Stash/Main"))
        work = Shelf(url: try folder.folder("Stash/Work"))
        try folder.file("Stash/Main/a.txt")
        try folder.file("Stash/Main/b.txt")
        try folder.file("Stash/Work/a.txt")
        store = StashStore(library: StashLibrary(stash: folder.root.appending(path: "Stash"), mover: try folder.mover()))
    }

    private func names(in shelf: Shelf) -> [String] {
        store.items(in: shelf).map(\.name).sorted()
    }

    @Test func heldItemsAreOutOfSightButStillThere() {
        let held = main.url.appending(path: "a.txt")
        store.holdForTrash([held])
        #expect(names(in: main) == ["b.txt"])
        #expect(!store.recentItems(limit: 8).contains { $0.url == held }, "nor on the grab shelf")
        #expect(exists(held))
    }

    @Test func theSameNameOnAnotherShelfStaysInSight() {
        store.holdForTrash([main.url.appending(path: "a.txt")])
        #expect(names(in: work) == ["a.txt"])
    }

    @Test func releasedItemsComeBack() {
        let held = main.url.appending(path: "a.txt")
        store.holdForTrash([held])
        store.release([held])
        #expect(names(in: main) == ["a.txt", "b.txt"])
        #expect(store.heldForTrash.isEmpty)
    }

    @Test func aHeldItemIsForgottenOnceItsGone() throws {
        let held = main.url.appending(path: "a.txt")
        store.holdForTrash([held])
        try FileManager.default.removeItem(at: held)  // into the Trash
        store.reload()
        #expect(store.heldForTrash.isEmpty)

        try folder.file("Stash/Main/a.txt", "a new one")
        store.reload()
        #expect(names(in: main) == ["a.txt", "b.txt"], "something new by that name shows")
    }

    @Test func aHeldItemStaysHeldThroughAReRead() {
        store.holdForTrash([main.url.appending(path: "a.txt")])
        store.reload()
        #expect(names(in: main) == ["b.txt"])
    }
}
