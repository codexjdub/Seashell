import Foundation
import Testing
@testable import SeashellCore

struct StacksTests {
    let folder = TestFolder()
    let stash: URL
    let main: URL
    let library: StashLibrary
    let mover: FileMover

    init() throws {
        stash = try folder.folder("Stash")
        main = try folder.folder("Stash/Main")
        mover = try folder.mover()
        library = StashLibrary(stash: stash, mover: mover)
    }

    private var mainShelf: Shelf { Shelf(url: main) }

    /// A stack on Main holding `names`, moved in from Downloads in that order.
    private func stack(_ name: String, holding names: [String]) throws -> URL {
        let stack = try mover.makeStack(named: name, on: main)
        let files = try names.map { try folder.file("Downloads/\($0)", $0) }
        for result in mover.stash(files, into: stack) { _ = try result.get() }
        return stack
    }

    // MARK: On disk

    @Test func aStackIsAFolderItsManifestMarks() throws {
        let stack = try mover.makeStack(named: "Beach day", on: main)
        #expect(stack.lastPathComponent == "Beach day")
        #expect(StashLibrary.isStack(stack))
        #expect(ShelfManifest.read(in: main).order == ["Beach day"], "first among the shelf's items")

        let plain = try folder.folder("Stash/Main/Receipts")
        #expect(!StashLibrary.isStack(plain), "a folder dropped in stays a folder")
    }

    @Test func aStackTakesAFreeName() throws {
        try mover.makeStack(named: "Beach day", on: main)
        #expect(try mover.makeStack(named: "Beach day", on: main).lastPathComponent == "Beach day 2")
        #expect(try mover.makeStack(named: "a/b", on: main).lastPathComponent != "a/b")
    }

    @Test func onlyAStacksManifestSaysSo() throws {
        try mover.stash(try folder.file("Downloads/a.txt"), into: main)
        let json = try text(ShelfManifest.url(in: main))
        #expect(!json.contains("stack"), "a shelf's manifest is written as before")

        let stack = try self.stack("Trip", holding: ["one.txt"])
        #expect(ShelfManifest.read(in: stack).stack, "stashing into it keeps the mark")
        #expect(ShelfManifest.read(in: stack).order == ["one.txt"])
    }

    @Test func aShelfReadsItsStacksWithTheirItemsInOrder() throws {
        try mover.stash(try folder.file("Downloads/loose.pdf"), into: main)
        _ = try self.stack("Trip", holding: ["one.txt", "two.txt", "three.txt"])
        let items = library.items(in: mainShelf)

        #expect(items.map(\.name) == ["Trip", "loose.pdf"])
        let pile = try #require(items.first)
        #expect(pile.isStack)
        #expect(pile.contents.map(\.name) == ["three.txt", "two.txt", "one.txt"], "newest first, like a shelf")
        #expect(pile.contents.allSatisfy { $0.stack == pile.url && $0.entryName == "Trip" })
        #expect(pile.contents.first?.origin == folder.root.appending(path: "Downloads", directoryHint: .isDirectory).path(percentEncoded: false),
                "each keeps where it came from, for Put Back")
        #expect(items[1].stack == nil && !items[1].isStack)
    }

    @Test func aStackInsideAStackIsAFolder() throws {
        let stack = try self.stack("Outer", holding: ["one.txt", "two.txt"])
        try mover.makeStack(named: "Inner", on: stack)
        let pile = try #require(library.items(in: mainShelf).first)
        #expect(pile.contents.first { $0.name == "Inner" }?.kind == .folder)
    }

    // MARK: What a shelf shows

    @Test func aPileOfOneShowsAsItsItemAndAnEmptyOneNotAtAll() throws {
        _ = try self.stack("Two", holding: ["a.txt", "b.txt"])
        _ = try self.stack("One", holding: ["c.txt"])
        try mover.makeStack(named: "None", on: main)
        let shown = Stacks.visible(library.items(in: mainShelf))
        #expect(shown.map(\.name) == ["c.txt", "Two"])
        #expect(shown[0].entryName == "One", "still in its stack")
    }

    @Test func itemsHeldBackLeaveTheirPile() throws {
        _ = try self.stack("Three", holding: ["a.txt", "b.txt", "c.txt"])
        let items = library.items(in: mainShelf)
        // By name: the store holds them back by path, however it's spelled.
        let held = { (names: Set<String>) in { (url: URL) in names.contains(url.lastPathComponent) } }

        let two = Stacks.visible(items, hiding: held(["a.txt"]))
        #expect(two.first?.contents.map(\.name) == ["c.txt", "b.txt"])
        #expect(Stacks.visible(items, hiding: held(["a.txt", "b.txt"])).map(\.name) == ["c.txt"])
        #expect(Stacks.visible(items, hiding: held(["Three"])).isEmpty, "the whole stack held back")
    }

    @Test func anOpenStacksItemsFollowItsPile() throws {
        try mover.stash(try folder.file("Downloads/loose.pdf"), into: main)
        _ = try self.stack("Trip", holding: ["one.txt", "two.txt"])
        try mover.stash(try folder.file("Downloads/newest.pdf"), into: main)
        let items = library.items(in: mainShelf)
        let pile = try #require(items.first { $0.isStack })
        #expect(Stacks.tiles(items, open: []).map(\.name) == ["newest.pdf", "Trip", "loose.pdf"])
        #expect(Stacks.tiles(items, open: [pile.url]).map(\.name) == ["newest.pdf", "Trip", "two.txt", "one.txt", "loose.pdf"])
    }

    // MARK: Taking stacks apart

    @Test func unstackingPutsTheItemsWhereTheStackStood() throws {
        try mover.stash(try folder.file("Downloads/old.pdf"), into: main)
        let stack = try self.stack("Trip", holding: ["one.txt", "two.txt"])
        try mover.stash(try folder.file("Downloads/new.pdf"), into: main)
        let pile = try #require(library.items(in: mainShelf).first { $0.isStack })

        let results = mover.unstack(stack, items: pile.contents.map(\.url))
        #expect(results.allSatisfy { (try? $0.get()) != nil })
        #expect(!exists(stack), "empty, so it went")
        #expect(library.items(in: mainShelf).map(\.name) == ["new.pdf", "two.txt", "one.txt", "old.pdf"])
        #expect(ShelfManifest.read(in: main).origins["one.txt"] == folder.root.appending(path: "Downloads", directoryHint: .isDirectory).path(percentEncoded: false),
                "Put Back still knows where they came from")
    }

    @Test func aStackGoesOnlyWhenEmpty() throws {
        let stack = try self.stack("Trip", holding: ["one.txt", "two.txt"])
        let other = try folder.folder("Stash/Work")
        _ = try mover.move(stack.appending(path: "one.txt"), toShelf: other)
        #expect(mover.removeEmptyStacks(around: [stack.appending(path: "one.txt")]).isEmpty)
        #expect(exists(stack))

        // Finder's .DS_Store doesn't count; a copy still coming in does.
        try folder.file("Stash/Main/Trip/.DS_Store")
        try folder.file("Stash/Main/Trip/.Seashell-copying-three.txt")
        _ = try mover.move(stack.appending(path: "two.txt"), toShelf: other)
        #expect(!mover.removeIfEmptyStack(stack))
        try FileManager.default.removeItem(at: stack.appending(path: ".Seashell-copying-three.txt"))

        #expect(mover.removeEmptyStacks(around: [stack.appending(path: "two.txt")]) == [stack])
        #expect(!exists(stack))
        #expect(!ShelfManifest.read(in: main).order.contains("Trip"))
        #expect(!mover.removeIfEmptyStack(try folder.folder("Stash/Main/Plain")), "a plain folder never goes")
    }

    // MARK: Undo

    @Test func undoingADropThatMadeAStackTakesItAway() throws {
        let stack = try mover.makeStack(named: "Trip", on: main)
        let file = try folder.file("Downloads/one.txt")
        let stashed = try mover.stash(file, into: stack)
        let changes: [StashChange] = [.madeStack(stack), .movedIn(stashed, from: file)]

        for result in mover.undo(changes.reversed()) { _ = try result.get() }
        #expect(exists(file))
        #expect(!exists(stack))
        #expect(ShelfManifest.read(in: main).order.isEmpty)
    }

    @Test func undoingAMoveThatEmptiedAStackMakesItAgain() throws {
        let stack = try self.stack("Trip", holding: ["one.txt"])
        let work = try folder.folder("Stash/Work")
        let from = stack.appending(path: "one.txt")
        let moved = try mover.move(from, toShelf: work)
        #expect(mover.removeEmptyStacks(around: [from]) == [stack])

        let changes: [StashChange] = [.movedBetweenShelves(moved, from: from), .emptiedStack(stack)]
        #expect(!StashChange.emptiedStack(stack).needsItem)
        for result in mover.undo(changes.reversed()) { _ = try result.get() }
        #expect(StashLibrary.isStack(stack))
        #expect(exists(from))
        #expect(ShelfManifest.read(in: stack).order == ["one.txt"])
        #expect(ShelfManifest.read(in: main).order == ["Trip"])
    }

    @Test func undoingAnUnstackPutsTheStackBackWhereItStood() throws {
        try mover.stash(try folder.file("Downloads/old.pdf"), into: main)
        let stack = try self.stack("Trip", holding: ["one.txt", "two.txt"])
        try mover.stash(try folder.file("Downloads/new.pdf"), into: main)
        let pile = try #require(library.items(in: mainShelf).first { $0.isStack })
        let froms = pile.contents.map(\.url)
        let moved = try mover.unstack(stack, items: froms).map { try $0.get() }

        let changes = zip(moved, froms).map { StashChange.movedBetweenShelves($0, from: $1) } + [.emptiedStack(stack)]
        for result in mover.undo(changes.reversed()) { _ = try result.get() }
        #expect(library.items(in: mainShelf).map(\.name) == ["new.pdf", "Trip", "old.pdf"])
        #expect(ShelfManifest.read(in: stack).order == ["two.txt", "one.txt"])
    }

    // MARK: Names

    private let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)

    private func files(in folder: String, _ names: [String]) -> [URL] {
        names.map { URL(filePath: "\(folder)/\($0)") }
    }

    @Test func aStackIsNamedForTheFolderItsFilesCameFrom() {
        let photos = files(in: "/Users/someone/Pictures/Beach day", ["Sunset.jpg", "Waves.jpg"])
        #expect(Stacks.name(count: 2, first: "Sunset", files: photos, home: home) == "Beach day")
    }

    @Test func aGeneralFolderOrAMixGivesTheFirstNameAndHowManyMore() {
        for place in ["/Users/someone/Desktop", "/Users/someone/Downloads", "/Users/someone/Documents", "/Users/someone",
                      "/Users/someone/Library/Mobile Documents/com~apple~CloudDocs", "/Volumes/Backup",
                      "/private/var/folders/xy/T/com.apple.Photos"] {
            let dropped = files(in: place, ["Sunset.jpg", "Waves.jpg", "Sand.jpg"])
            #expect(Stacks.name(count: 3, first: "Sunset", files: dropped, home: home) == "Sunset and 2 more", "from \(place)")
        }
        let mixed = files(in: "/Users/someone/Pictures/A", ["one.jpg"]) + files(in: "/Users/someone/Pictures/B", ["two.jpg"])
        #expect(Stacks.name(count: 2, first: "one", files: mixed, home: home) == "one and 1 more")
        // A link or some text among them: not all files.
        let some = files(in: "/Users/someone/Pictures/Beach day", ["Sunset.jpg"])
        #expect(Stacks.name(count: 2, first: "Sunset", files: some, home: home) == "Sunset and 1 more")
        #expect(Stacks.name(count: 4, first: "", files: [], home: home) == "Untitled and 3 more")
    }

    @Test func pillSaysWhatWasUnstacked() {
        #expect(UndoPillText.text(for: .unstacked, names: ["Trip"]) == "Unstacked “Trip”")
        #expect(UndoPillText.text(for: .unstacked, names: ["Trip", "Work"]) == "Unstacked 2 stacks")
    }
}

struct SkimTests {
    @Test func eachItemHasAnEqualShare() {
        #expect([0, 0.19, 0.2, 0.5, 0.79, 0.8, 0.99].map { Skim.index(at: $0, of: 5) } == [0, 0, 1, 2, 3, 4, 4])
    }

    @Test func theEdgesAreTheFirstAndTheLast() {
        #expect(Skim.index(at: -0.1, of: 3) == 0)
        #expect(Skim.index(at: 1, of: 3) == 2)
        #expect(Skim.index(at: 7, of: 3) == 2)
    }

    @Test func nothingToSkimThrough() {
        #expect(Skim.index(at: 0.5, of: 0) == nil)
        #expect(Skim.index(at: 0.5, of: 1) == nil)
        #expect(Skim.index(at: .nan, of: 3) == nil)
    }
}
