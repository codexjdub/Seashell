import Foundation
import Testing
@testable import SeashellCore

@MainActor
struct WatchingTests {
    let folder = TestFolder()

    @Test func storeRefreshesWhenFolderChanges() async throws {
        let main = try folder.folder("Stash/Main")
        let store = StashStore(library: StashLibrary(stash: folder.root.appending(path: "Stash"), mover: try folder.mover()))
        var changes = 0
        store.onChange = { changes += 1 }
        store.startWatching()
        #expect(store.items(in: Shelf(url: main)).isEmpty)

        try folder.file("Stash/Main/dropped in Finder.txt")
        for _ in 0..<50 where changes == 0 {
            try await Task.sleep(for: .milliseconds(100))
        }

        #expect(changes > 0)
        #expect(store.items(in: Shelf(url: main)).map(\.name) == ["dropped in Finder.txt"])
    }

    @Test func reloadingAroundAChangeReadsJustThoseShelves() async throws {
        let main = Shelf(url: try folder.folder("Stash/Main"))
        let work = Shelf(url: try folder.folder("Stash/Work"))
        let store = StashStore(library: StashLibrary(stash: folder.root.appending(path: "Stash"), mover: try folder.mover()))
        var changes = 0
        store.onChange = { changes += 1 }
        try folder.file("Stash/Main/a.txt")
        try folder.file("Stash/Work/b.txt")

        store.reload(around: [work.url])
        for _ in 0..<50 where changes == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.items(in: work).map(\.name) == ["b.txt"])
        #expect(store.items(in: main).isEmpty, "not read again")

        store.reload(around: [main.url.appending(path: "a.txt")])
        for _ in 0..<50 where changes == 1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.items(in: main).map(\.name) == ["a.txt"])
    }

    @Test func reloadingShelvesReadsItemsOnlyOfNewOnes() throws {
        let main = Shelf(url: try folder.folder("Stash/Main"))
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        try folder.file("Stash/Main/a.txt")  // not read yet
        let work = try store.library.createShelf(named: "Work")
        try folder.file("Stash/Work/b.txt")

        store.reloadShelves()
        #expect(store.shelves.map(\.name) == ["Main", "Work"])
        #expect(store.items(in: work).map(\.name) == ["b.txt"])
        #expect(store.items(in: main).isEmpty, "a shelf already known keeps its items until it's re-read")

        let projects = try store.library.renameShelf(work, to: "Projects")
        store.reloadShelves()
        #expect(store.shelves.map(\.name) == ["Main", "Projects"])
        #expect(store.items(in: projects).map(\.name) == ["b.txt"], "renamed: new to the list, so read")
        #expect(store.arrivals.isEmpty)
    }

    @Test func aNewShelfShowsUpWhenStashChanges() async throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        var changes = 0
        store.onChange = { changes += 1 }
        try folder.file("Stash/Ideas/c.txt")

        store.reload(around: [stash])
        for _ in 0..<50 where changes == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.shelves.map(\.name) == ["Main", "Ideas"])
        #expect(store.items(in: Shelf(url: stash.appending(path: "Ideas"))).map(\.name) == ["c.txt"])

        try FileManager.default.removeItem(at: stash.appending(path: "Ideas"))
        store.reload(around: [stash.appending(path: "Ideas")])  // as if only the shelf's own folder were reported
        for _ in 0..<50 where changes == 1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.shelves.map(\.name) == ["Main"])
    }

    @Test func aShelfRenamedInFinderKeepsItsPlace() async throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        for name in ["Work", "Garden", "Trip"] { try store.library.createShelf(named: name) }
        try folder.file("Stash/Garden/seeds.txt")
        store.reloadShelves()
        #expect(store.shelves.map(\.name) == ["Main", "Work", "Garden", "Trip"])
        var renames: [String] = []
        var listedThen: [String] = []
        store.onShelfRenamed = {
            renames.append("\($0) → \($1)")
            listedThen = store.shelves.map(\.name)
        }
        var changes = 0
        store.onChange = { changes += 1 }

        try FileManager.default.moveItem(at: stash.appending(path: "Garden"), to: stash.appending(path: "Garden 2026"))
        store.reload(around: [stash])
        for _ in 0..<50 where changes == 0 { try await Task.sleep(for: .milliseconds(20)) }

        #expect(store.shelves.map(\.name) == ["Main", "Work", "Garden 2026", "Trip"], "not moved to the end")
        #expect(ShelfManifest.read(in: stash).order == ["Work", "Garden 2026", "Trip"])
        #expect(renames == ["Garden → Garden 2026"])
        #expect(listedThen == ["Main", "Work", "Garden 2026", "Trip"], "reported once the new list is out")
        #expect(store.items(in: Shelf(url: stash.appending(path: "Garden 2026"))).map(\.name) == ["seeds.txt"])
        #expect(store.arrivals.isEmpty, "its items didn't just arrive")
    }

    @Test func aShelfRemovedAndAnotherAddedIsNoRename() throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        for name in ["Work", "Garden", "Trip"] { try store.library.createShelf(named: name) }
        store.reloadShelves()
        var renames = 0
        store.onShelfRenamed = { _, _ in renames += 1 }

        try FileManager.default.removeItem(at: stash.appending(path: "Garden"))
        _ = try folder.folder("Stash/Allotment")
        store.reloadShelves()

        #expect(store.shelves.map(\.name) == ["Main", "Work", "Trip", "Allotment"])
        #expect(renames == 0)
    }

    @Test func renamingHereStillReportsTheRenameOnce() throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        let work = try store.library.createShelf(named: "Work")
        try store.library.createShelf(named: "Trip")
        store.reloadShelves()
        var renames: [String] = []
        store.onShelfRenamed = { renames.append("\($0) → \($1)") }

        _ = try store.library.renameShelf(work, to: "Projects")
        store.reloadShelves()

        #expect(store.shelves.map(\.name) == ["Main", "Projects", "Trip"])
        #expect(renames == ["Work → Projects"])
    }

    @Test func renamingThroughTheStoreReportsItOnceTheListIsOut() throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        let work = try store.library.createShelf(named: "Work")
        try store.library.createShelf(named: "Trip")
        store.reloadShelves()
        var renames: [String] = []
        store.onShelfRenamed = { old, new in renames.append("\(old) → \(new) \(store.shelves.contains { $0.name == new })") }

        try store.renameShelf(work, to: "Projects")

        #expect(store.shelves.map(\.name) == ["Main", "Projects", "Trip"])
        #expect(renames == ["Work → Projects true"])
    }

    @Test func unseenArrivalsGoWithARenamedShelf() async throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        let garden = try store.library.createShelf(named: "Garden")
        store.reloadShelves()
        var changes = 0
        store.onChange = { changes += 1 }
        try folder.file("Stash/Garden/from the iPhone.jpg")
        store.reload(around: [garden.url])
        for _ in 0..<50 where changes == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.arrivals == ["Garden": ["from the iPhone.jpg"]])

        try FileManager.default.moveItem(at: garden.url, to: stash.appending(path: "Allotment"))
        store.reloadShelves()

        #expect(store.arrivals == ["Allotment": ["from the iPhone.jpg"]])
    }

    @Test func aShelfReplacedUnderTheSameNameIsStillFollowed() throws {
        _ = try folder.folder("Stash/Main")
        let stash = folder.root.appending(path: "Stash")
        let store = StashStore(library: StashLibrary(stash: stash, mover: try folder.mover()))
        for name in ["Trip", "Work"] { try store.library.createShelf(named: name) }
        store.reloadShelves()
        var renames: [String] = []
        store.onShelfRenamed = { renames.append("\($0) → \($1)") }

        // A new Trip in place of the old, both between two looks.
        try FileManager.default.removeItem(at: stash.appending(path: "Trip"))
        _ = try folder.folder("Stash/Trip")
        store.reloadShelves()
        try FileManager.default.moveItem(at: stash.appending(path: "Trip"), to: stash.appending(path: "Trip 2027"))
        store.reloadShelves()

        #expect(renames == ["Trip → Trip 2027"])
        #expect(store.shelves.map(\.name) == ["Main", "Trip 2027", "Work"])
    }

    @Test func vanishedEntriesArePrunedAfterGrace() async throws {
        let main = try folder.folder("Stash/Main")
        let stashed = try folder.mover().stash(try folder.file("Downloads/report.pdf"), into: main)
        try FileManager.default.removeItem(at: stashed)

        let store = StashStore(library: StashLibrary(stash: folder.root.appending(path: "Stash"), mover: try folder.mover()),
                               pruneGrace: 0.3)
        #expect(ShelfManifest.read(in: main).order == ["report.pdf"], "kept during the grace period")
        for _ in 0..<30 where !ShelfManifest.read(in: main).order.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(ShelfManifest.read(in: main) == ShelfManifest())
        withExtendedLifetime(store) {}
    }

    @Test func itemBackWithinGraceKeepsItsEntry() async throws {
        let main = try folder.folder("Stash/Main")
        let stashed = try folder.mover().stash(try folder.file("Downloads/report.pdf"), into: main)
        let away = folder.root.appending(path: "report.pdf")
        try FileManager.default.moveItem(at: stashed, to: away)

        let store = StashStore(library: StashLibrary(stash: folder.root.appending(path: "Stash"), mover: try folder.mover()),
                               pruneGrace: 0.5)
        try FileManager.default.moveItem(at: away, to: stashed)  // e.g. iCloud catching up
        try await Task.sleep(for: .milliseconds(900))

        #expect(ShelfManifest.read(in: main).origins["report.pdf"] != nil)
        withExtendedLifetime(store) {}
    }

    @Test func localFilesAreNotInICloud() throws {
        #expect(CloudStatus.state(of: try folder.file("local.txt")) == .local)
    }
}
