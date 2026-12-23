import Foundation
import Testing
@testable import SeashellCore

struct NoteNamingTests {
    @Test func firstLineIsTheTitle() {
        #expect(NoteNaming.title(for: "Groceries\nmilk\neggs") == "Groceries")
        #expect(NoteNaming.title(for: "\n\n   Trip plan  \nday 1") == "Trip plan")
    }

    @Test func headingMarksAreDropped() {
        #expect(NoteNaming.title(for: "## Meeting notes") == "Meeting notes")
    }

    @Test func unsafeCharactersAndLength() {
        #expect(NoteNaming.title(for: "a/b: c") == "a-b- c")
        #expect(NoteNaming.title(for: String(repeating: "x", count: 100)).count == NoteNaming.maxTitleLength)
    }

    @Test func emojiTitlesFitAFileName() {
        let family = "👨‍👩‍👧‍👦"  // one character, 11 UTF-16 units
        let title = NoteNaming.title(for: String(repeating: family, count: 30))
        #expect(title.utf16.count <= FileNaming.maxNameLength)
        #expect(!title.isEmpty && title.allSatisfy { $0 == Character(family) }, "cut between emoji, not inside one")
    }

    @Test func onlyTheFirstFilledLineCounts() {
        #expect(NoteNaming.title(for: "\r\n  \r\nTrip\r\nday 1") == "Trip")
        #expect(NoteNaming.title(for: "Trip") == "Trip", "a single line with no break")
    }

    @Test func emptyIsUntitled() {
        #expect(NoteNaming.title(for: " \n\t") == "Untitled")
        #expect(NoteNaming.title(for: "###") == "Untitled")
    }
}

struct NotesLibraryTests {
    let folder = TestFolder()
    let notesFolder: URL
    let library: NotesLibrary

    init() throws {
        notesFolder = try folder.folder("Notes")
        let trash = try folder.folder("Trash")
        library = NotesLibrary(folder: notesFolder, trash: { url in
            try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent))
        })
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    @Test func listsMarkdownNewestFirst() throws {
        let old = try folder.file("Notes/Old.md")
        let new = try folder.file("Notes/New.md")
        try folder.file("Notes/picture.png")
        try folder.file("Notes/.hidden.md")
        try setModified(old, Date(timeIntervalSinceNow: -3600))
        try setModified(new, Date(timeIntervalSinceNow: -60))
        #expect(library.notes().map(\.title) == ["New", "Old"])
    }

    @Test func createNamesAfterFirstLine() throws {
        let note = try library.create(text: "Groceries\nmilk")
        #expect(note.url.lastPathComponent == "Groceries.md")
        #expect(try library.read(note) == "Groceries\nmilk")
        #expect(try library.create(text: "Groceries\neggs").url.lastPathComponent == "Groceries 2.md")
    }

    @Test func saveOverwritesWhenUnchangedElsewhere() throws {
        let note = try library.create(text: "Groceries")
        let result = try library.save("Groceries\nmilk", to: note)
        guard case .saved(let saved) = result else { Issue.record("expected a plain save"); return }
        #expect(saved.url == note.url)
        #expect(try library.read(saved) == "Groceries\nmilk")
    }

    @Test func saveKeepsBothWhenChangedElsewhere() throws {
        let note = try library.create(text: "Groceries")
        // Another Mac edits it after we read it.
        try Data("Groceries\nfrom the other Mac".utf8).write(to: note.url)
        try setModified(note.url, note.modified.addingTimeInterval(5))

        let result = try library.save("Groceries\nfrom this Mac", to: note)
        guard case .savedAsCopy(let copy) = result else { Issue.record("expected a separate copy"); return }
        #expect(copy.url.lastPathComponent == "Groceries (edited here).md")
        #expect(try library.read(copy) == "Groceries\nfrom this Mac")
        #expect(try String(contentsOf: note.url, encoding: .utf8) == "Groceries\nfrom the other Mac")
    }

    @Test func renameFollowsFirstLine() throws {
        let note = try library.create(text: "Draft")
        let renamed = try library.renameToFirstLine(note, text: "Trip plan\nday 1")
        #expect(renamed.url.lastPathComponent == "Trip plan.md")
        #expect(!exists(note.url))
        #expect(try library.renameToFirstLine(renamed, text: "Trip plan\nday 2") == renamed)
    }

    @Test func renameAvoidsOtherNotes() throws {
        _ = try library.create(text: "Groceries")
        let note = try library.create(text: "Other")
        #expect(try library.renameToFirstLine(note, text: "Groceries\nmore").url.lastPathComponent == "Groceries 2.md")
    }

    @Test func renameCanChangeJustTheCase() throws {
        let note = try library.create(text: "groceries")
        let renamed = try library.renameToFirstLine(note, text: "Groceries")
        #expect(library.notes().map(\.url.lastPathComponent) == ["Groceries.md"])
        #expect(renamed.title == "Groceries")
    }

    @Test func deleteSendsToTrash() throws {
        let note = try library.create(text: "Groceries")
        try library.delete(note)
        #expect(library.notes().isEmpty)
        #expect(folder.names(in: folder.root.appending(path: "Trash")) == ["Groceries.md"])
    }

    @Test func noteSharingATitleKeepsItsNumberedName() throws {
        _ = try library.create(text: "Groceries\nmilk")
        var second = try library.create(text: "Groceries\neggs")
        #expect(second.title == "Groceries 2")
        for _ in 0..<3 { second = try library.renameToFirstLine(second, text: "Groceries\neggs") }
        #expect(second.title == "Groceries 2", "leaving it again and again doesn't rename it")
        #expect(library.notes().map(\.title).sorted() == ["Groceries", "Groceries 2"])
    }

    @Test func versionSavedHereKeepsItsName() throws {
        let note = try library.create(text: "Groceries")
        try Data("Groceries\nfrom the other Mac".utf8).write(to: note.url)
        try setModified(note.url, note.modified.addingTimeInterval(5))
        guard case .savedAsCopy(var copy) = try library.save("Groceries\nfrom this Mac", to: note) else {
            Issue.record("expected a separate copy"); return
        }
        for _ in 0..<2 { copy = try library.renameToFirstLine(copy, text: "Groceries\nfrom this Mac") }
        #expect(copy.url.lastPathComponent == "Groceries (edited here).md", "not renamed Groceries 2")
        // A second one ("Groceries (edited here) 2.md") stays too.
        let second = try library.create(text: "Groceries (edited here)")
        #expect(second.url.lastPathComponent == "Groceries (edited here) 2.md")
        #expect(try library.renameToFirstLine(second, text: "Groceries\nagain").url.lastPathComponent == "Groceries (edited here) 2.md")
        // A new first line still renames it.
        #expect(try library.renameToFirstLine(copy, text: "Shopping\nfrom this Mac").url.lastPathComponent == "Shopping.md")
    }

    @Test func versionOfANumberedNoteSavedHereKeepsItsName() throws {
        _ = try library.create(text: "Groceries\nmilk")
        let numbered = try library.create(text: "Groceries\neggs")
        #expect(numbered.url.lastPathComponent == "Groceries 2.md")
        try Data("Groceries\nfrom the other Mac".utf8).write(to: numbered.url)
        try setModified(numbered.url, numbered.modified.addingTimeInterval(5))
        guard case .savedAsCopy(let copy) = try library.save("Groceries\nfrom this Mac", to: numbered) else {
            Issue.record("expected a separate copy"); return
        }
        #expect(copy.url.lastPathComponent == "Groceries 2 (edited here).md")
        #expect(try library.renameToFirstLine(copy, text: "Groceries\nfrom this Mac").url.lastPathComponent
                == "Groceries 2 (edited here).md", "not renamed Groceries 3")
    }

    @Test func versionSavedHereTakesThePlainNameOnceFree() throws {
        let note = try library.create(text: "Groceries")
        let copy = try folder.file("Notes/Groceries (edited here).md")
        try library.delete(note)
        let kept = try #require(library.note(at: copy))
        #expect(try library.renameToFirstLine(kept, text: "Groceries\nmilk").url.lastPathComponent == "Groceries.md")
    }

    @Test func numberedNoteTakesThePlainNameOnceFree() throws {
        let first = try library.create(text: "Groceries\nmilk")
        let second = try library.create(text: "Groceries\neggs")
        try library.delete(first)
        #expect(try library.renameToFirstLine(second, text: "Groceries\neggs").title == "Groceries")
    }

    // MARK: Pinning

    @Test func pinnedNotesComeFirst() throws {
        let old = try folder.file("Notes/Old.md")
        let middle = try folder.file("Notes/Middle.md")
        try folder.file("Notes/New.md")
        try setModified(old, Date(timeIntervalSinceNow: -3600))
        try setModified(middle, Date(timeIntervalSinceNow: -1800))
        for name in ["Old", "Middle"] {
            try library.setPinned(try #require(library.notes().first { $0.title == name }), true)
        }
        #expect(library.notes().map(\.title) == ["Middle", "Old", "New"])
        #expect(library.notes().map(\.isPinned) == [true, true, false])
        #expect(library.note(at: old)?.isPinned == true)

        try library.setPinned(try #require(library.note(at: old)), false)
        #expect(library.notes().map(\.title) == ["Middle", "Old", "New"], "unpinned: on top of the rest")
    }

    @Test func pinFollowsARenameAndLeavesWithTheTrash() throws {
        let note = try library.create(text: "Draft")
        try library.setPinned(note, true)
        let renamed = try library.renameToFirstLine(note, text: "Trip plan")
        #expect(renamed.isPinned)
        #expect(NotesManifest.read(in: notesFolder).pinned == ["Trip plan.md"])

        try library.delete(renamed)
        #expect(NotesManifest.read(in: notesFolder).pinned.isEmpty)
    }

    @Test func pinningTwiceKeepsOneEntry() throws {
        let note = try library.create(text: "Groceries")
        try library.setPinned(note, true)
        try library.setPinned(note, true)
        #expect(NotesManifest.read(in: notesFolder).pinned == ["Groceries.md"])
    }

    @Test func unreadablePinsAreLeftAlone() throws {
        let note = try library.create(text: "Groceries")
        let manifest = try folder.file("Notes/\(NotesManifest.fileName)", "{ not json")
        #expect(throws: ShelfManifestError.unreadable("Notes")) { try library.setPinned(note, true) }
        #expect(try text(manifest) == "{ not json")
        #expect(library.notes().map(\.title) == ["Groceries"])
    }

    @Test func pinsOfNotesGoneAreFoundWithTheList() throws {
        let kept = try library.create(text: "Kept")
        let gone = try library.create(text: "Gone")
        try library.setPinned(kept, true)
        try library.setPinned(gone, true)
        try FileManager.default.removeItem(at: gone.url)
        let contents = library.contents()
        #expect(contents.notes.map(\.title) == ["Kept"])
        #expect(contents.vanished == ["Gone.md"])
    }

    @Test func savingKeepsThePin() throws {
        let note = try library.create(text: "Groceries")
        try library.setPinned(note, true)
        let pinned = try #require(library.note(at: note.url))
        #expect(try library.save("Groceries\nmilk", to: pinned).note.isPinned)
    }

    @MainActor @Test func pinsOfNotesGoneElsewhereAreForgottenAfterAWhile() async throws {
        let note = try library.create(text: "Groceries\nmilk")
        try library.setPinned(note, true)
        try FileManager.default.removeItem(at: note.url)  // deleted in Finder

        let store = NotesStore(library: library, pruneGrace: 0.3)
        #expect(NotesManifest.read(in: notesFolder).pinned == ["Groceries.md"], "kept during the grace period")
        for _ in 0..<30 where !NotesManifest.read(in: notesFolder).pinned.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(NotesManifest.read(in: notesFolder).pinned.isEmpty)
        #expect(try library.create(text: "Groceries\neggs").isPinned == false, "a new note of that name isn't pinned")
        withExtendedLifetime(store) {}
    }

    @MainActor @Test func aPinnedNoteBackWithinTheGraceKeepsItsPin() async throws {
        let note = try library.create(text: "Groceries\nmilk")
        try library.setPinned(note, true)
        let away = folder.root.appending(path: "Groceries.md")
        try FileManager.default.moveItem(at: note.url, to: away)

        let store = NotesStore(library: library, pruneGrace: 0.5)
        try FileManager.default.moveItem(at: away, to: note.url)  // e.g. iCloud catching up
        try await Task.sleep(for: .milliseconds(900))
        #expect(NotesManifest.read(in: notesFolder).pinned == ["Groceries.md"])
        withExtendedLifetime(store) {}
    }

    // MARK: Colors

    @Test func notesAreYellowUntilGivenAColor() throws {
        let note = try library.create(text: "Groceries")
        #expect(note.color == .yellow)
        try library.setColor(note, .pink)
        #expect(library.note(at: note.url)?.color == .pink)
        #expect(library.notes().map(\.color) == [.pink])
        #expect(NotesManifest.read(in: notesFolder).colors == ["Groceries.md": "pink"])

        try library.setColor(note, .yellow)
        #expect(library.notes().map(\.color) == [.yellow])
        #expect(NotesManifest.read(in: notesFolder).colors.isEmpty, "yellow is what a note has anyway")
    }

    @Test func aColorDoesNotMoveOrTouchTheNote() throws {
        for title in ["One", "Two", "Three"] { try library.setPinned(library.create(text: title), title == "One") }
        let before = library.notes()
        try library.setColor(try #require(before.last), .blue)
        let after = library.notes()
        #expect(after.map(\.url) == before.map(\.url))
        #expect(after.map(\.modified) == before.map(\.modified))
        #expect(after.map(\.isPinned) == before.map(\.isPinned))
        #expect(after.last?.color == .blue)
    }

    @Test func aColorFollowsARenameAndLeavesWithTheTrash() throws {
        let note = try library.create(text: "Draft")
        try library.setColor(note, .green)
        let renamed = try library.renameToFirstLine(note, text: "Trip plan")
        #expect(renamed.color == .green)
        #expect(NotesManifest.read(in: notesFolder).colors == ["Trip plan.md": "green"])

        try library.delete(renamed)
        #expect(NotesManifest.read(in: notesFolder).colors.isEmpty)
        #expect(try library.create(text: "Trip plan").color == .yellow, "a new note of that name")
    }

    @Test func aRenameDoesNotPickUpAColorLeftUnderItsNewName() throws {
        let gone = try library.create(text: "Trip plan")
        try library.setColor(gone, .purple)
        try FileManager.default.removeItem(at: gone.url)  // in Finder: its color is kept a while
        let note = try library.create(text: "Draft")
        #expect(try library.renameToFirstLine(note, text: "Trip plan").color == .yellow)
    }

    @Test func savingKeepsTheColorAndSoDoesASeparateCopy() throws {
        let note = try library.create(text: "Groceries")
        try library.setColor(note, .blue)
        let blue = try #require(library.note(at: note.url))
        let saved = try library.save("Groceries\nmilk", to: blue)
        #expect(saved.note.color == .blue)

        try setModified(note.url, Date(timeIntervalSinceNow: 60))  // changed elsewhere
        let copy = try library.save("Groceries\neggs", to: saved.note)
        #expect(copy == .savedAsCopy(copy.note))
        #expect(copy.note.color == .blue)
    }

    @Test func aDuplicateCanTakeTheColorAlong() throws {
        let copy = try library.create(text: "Groceries", color: .gray)
        #expect(copy.color == .gray)
        #expect(library.notes().map(\.color) == [.gray])
    }

    @Test func colorsItDoesNotKnowShowYellowAndAreKept() throws {
        let note = try library.create(text: "Groceries")
        try library.setColor(try library.create(text: "Trip"), .pink)
        try NotesManifest.update(in: notesFolder) { $0.colors["Groceries.md"] = "teal" }  // a newer Seashell's
        #expect(library.note(at: note.url)?.color == .yellow)
        try library.setPinned(note, true)
        #expect(NotesManifest.read(in: notesFolder).colors == ["Groceries.md": "teal", "Trip.md": "pink"])
    }

    @Test func aManifestFromBeforeColorsStillReads() throws {
        try folder.file("Notes/Groceries.md", "Groceries")
        try folder.file("Notes/\(NotesManifest.fileName)", #"{"order": ["Groceries.md"], "pinned": ["Groceries.md"], "version": 1}"#)
        let note = try #require(library.notes().first)
        #expect(note.isPinned)
        #expect(note.color == .yellow)
        try library.setColor(note, .green)
        let manifest = NotesManifest.read(in: notesFolder)
        #expect(manifest.pinned == ["Groceries.md"])
        #expect(manifest.order == ["Groceries.md"])
    }

    @MainActor @Test func colorsOfNotesGoneElsewhereAreForgottenAfterAWhile() async throws {
        let note = try library.create(text: "Groceries")
        try library.setColor(note, .pink)
        try FileManager.default.removeItem(at: note.url)

        let store = NotesStore(library: library, pruneGrace: 0.3)
        #expect(NotesManifest.read(in: notesFolder).colors == ["Groceries.md": "pink"], "kept during the grace period")
        for _ in 0..<30 where !NotesManifest.read(in: notesFolder).colors.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(NotesManifest.read(in: notesFolder).colors.isEmpty)
        withExtendedLifetime(store) {}
    }

    @MainActor @Test func theStoreShowsANewColor() throws {
        let note = try library.create(text: "Groceries")
        let store = NotesStore(library: library)
        try library.setColor(note, .purple)
        store.reload()
        #expect(store.notes.map(\.color) == [.purple])
    }

    // MARK: Order

    @Test func newNotesGoOnTopAndEditingDoesNotMoveThem() throws {
        let first = try library.create(text: "First")
        _ = try library.create(text: "Second")
        #expect(library.notes().map(\.title) == ["Second", "First"])
        _ = try library.save("First\nmore", to: try #require(library.note(at: first.url)))
        #expect(library.notes().map(\.title) == ["Second", "First"], "editing doesn't move it")
    }

    @Test func theSavedOrderIsFollowed() throws {
        for name in ["A", "B", "C"] { _ = try library.create(text: name) }
        try library.saveOrder(["B.md", "C.md", "A.md"])
        #expect(library.notes().map(\.title) == ["B", "C", "A"])
    }

    @Test func notesMissingFromTheOrderComeFirstNewestFirst() throws {
        _ = try library.create(text: "Kept")
        let older = try folder.file("Notes/Older.md")
        let newer = try folder.file("Notes/Newer.md")  // added in Finder or on another Mac
        for (url, age) in [(older, -3600.0), (newer, -60.0)] {
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: age)], ofItemAtPath: url.path(percentEncoded: false))
        }
        #expect(library.notes().map(\.title) == ["Newer", "Older", "Kept"])
    }

    @Test func pinnedNotesKeepTheirOwnOrderAtTheTop() throws {
        for name in ["A", "B", "C", "D"] { _ = try library.create(text: name) }
        try library.saveOrder(["A.md", "B.md", "C.md", "D.md"])
        func pin(_ title: String, _ pinned: Bool) throws {
            try library.setPinned(try #require(library.notes().first { $0.title == title }), pinned)
        }
        try pin("C", true)
        #expect(library.notes().map(\.title) == ["C", "A", "B", "D"])
        try pin("A", true)
        #expect(library.notes().map(\.title) == ["A", "C", "B", "D"], "pinned: on top of the pinned")
        try pin("C", false)
        #expect(library.notes().map(\.title) == ["A", "C", "B", "D"], "unpinned: on top of the rest")
    }

    @Test func aRenamedNoteKeepsItsPlaceAndATrashedOneLeavesTheOrder() throws {
        for name in ["A", "B", "C"] { _ = try library.create(text: name) }
        let renamed = try library.renameToFirstLine(try #require(library.notes().first { $0.title == "B" }), text: "Bee")
        #expect(library.notes().map(\.title) == ["C", "Bee", "A"])
        try library.delete(renamed)
        #expect(NotesManifest.read(in: notesFolder).order == ["C.md", "A.md"])
    }

    @Test func reorderedPutsTheNoteAboveTheDropRow() {
        let names = ["A", "B", "C", "D"]
        #expect(NotesLibrary.reordered(names, moving: "A", above: 3) == ["B", "C", "A", "D"])
        #expect(NotesLibrary.reordered(names, moving: "D", above: 1) == ["A", "D", "B", "C"])
        #expect(NotesLibrary.reordered(names, moving: "B", above: 4) == ["A", "C", "D", "B"])
        #expect(NotesLibrary.reordered(names, moving: "B", above: 2) == names, "just below itself: it stays")
    }

    @Test func anUnreadableManifestDoesNotStopANewNote() throws {
        let manifest = try folder.file("Notes/\(NotesManifest.fileName)", "{ not json")
        #expect(try library.create(text: "Groceries").title == "Groceries")
        #expect(try text(manifest) == "{ not json")
    }

    @MainActor @Test func notesFromBeforeKeepTheOrderTheyHad() throws {
        let old = try folder.file("Notes/Old.md")
        let new = try folder.file("Notes/New.md")
        try setModified(old, Date(timeIntervalSinceNow: -3600))
        try setModified(new, Date(timeIntervalSinceNow: -60))
        let store = NotesStore(library: library)
        #expect(NotesManifest.read(in: notesFolder).order == ["New.md", "Old.md"])
        try setModified(old, Date())  // edited since
        store.reload()
        #expect(store.notes.map(\.title) == ["New", "Old"])
    }

    // MARK: Long names

    @Test func emojiTitlesStillSave() throws {
        let family = try library.create(text: String(repeating: "👨‍👩‍👧‍👦", count: 30))
        #expect(exists(family.url))
        // A note of 60 flags, changed on another Mac: this version goes to its
        // " (edited here)" copy, which must fit too.
        let flags = try library.create(text: String(repeating: "🇺🇸", count: 60))
        try Data("from the other Mac".utf8).write(to: flags.url)
        try setModified(flags.url, flags.modified.addingTimeInterval(5))
        guard case .savedAsCopy(let copy) = try library.save("from this Mac", to: flags) else {
            Issue.record("expected a separate copy")
            return
        }
        #expect(try library.read(copy) == "from this Mac")
    }
}
