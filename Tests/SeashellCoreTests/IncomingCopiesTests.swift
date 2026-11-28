import Foundation
import Testing
@testable import SeashellCore

/// The slow copies take half a second or more: with the whole suite running
/// at once, a watch's first look can come late.
struct CopyWatchTests {
    let folder = TestFolder()

    /// What a watch said, in order.
    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [CopyEvent] = []
        var all: [CopyEvent] { lock.withLock { events } }
        func add(_ event: CopyEvent) { lock.withLock { events.append(event) } }
    }

    /// Writes `chunks` of 1000 bytes to `staging`, `pause` apart, then moves it to `destination`.
    static func slowCopy(to staging: URL, then destination: URL, chunks: Int, pause: TimeInterval) throws {
        FileManager.default.createFile(atPath: staging.path(percentEncoded: false), contents: nil)
        let handle = try FileHandle(forWritingTo: staging)
        for _ in 0..<chunks {
            try handle.write(contentsOf: Data(repeating: 7, count: 1000))
            Thread.sleep(forTimeInterval: pause)
        }
        try handle.close()
        try FileManager.default.moveItem(at: staging, to: destination)
    }

    @Test func aQuickCopySaysNothing() throws {
        let heard = Heard()
        let shelf = try folder.folder("Stash/Main")
        let source = try folder.file("Downloads/a.txt", "A")
        try CopyWatch(after: 0.2, every: 0.05).run(source, to: shelf.appending(path: ".staging"), as: "a.txt", in: shelf,
                                                   total: nil, report: heard.add) {
            try FileManager.default.copyItem(at: source, to: shelf.appending(path: "a.txt"))
        }
        Thread.sleep(forTimeInterval: 0.4)
        #expect(heard.all.isEmpty)
    }

    @Test func aSlowCopySaysHowItsGoing() throws {
        let heard = Heard()
        let shelf = try folder.folder("Stash/Main")
        let source = try folder.file("Downloads/big.bin", String(repeating: "x", count: 4000))
        let staging = shelf.appending(path: ".staging")
        try CopyWatch(after: 0.05, every: 0.03).run(source, to: staging, as: "big.bin", in: shelf,
                                                    total: nil, report: heard.add) {
            try Self.slowCopy(to: staging, then: shelf.appending(path: "big.bin"), chunks: 4, pause: 0.15)
        }
        let events = heard.all
        guard case .started(let copy) = events.first else { Issue.record("didn't start: \(events)"); return }
        #expect((copy.shelf, copy.name, copy.total) == ("Main", "big.bin", 4000))
        #expect(events.last == .finished(copy.id, landed: true))
        let copied = events.compactMap { if case .progressed(copy.id, let bytes) = $0 { bytes } else { nil } }
        #expect(copied.count >= 2)
        #expect(copied == copied.sorted(), "only ever more")
        #expect(copied.contains { $0 < 4000 }, "partway")
    }

    @Test func aSizeTakenEarlierIsTheTotal() throws {
        let heard = Heard()
        let shelf = try folder.folder("Stash/Main")
        let source = try folder.file("Downloads/big.bin", "small")
        let staging = shelf.appending(path: ".staging")
        try CopyWatch(after: 0.02, every: 0.02).run(source, to: staging, as: "big.bin", in: shelf,
                                                    total: 2000, report: heard.add) {
            try Self.slowCopy(to: staging, then: shelf.appending(path: "big.bin"), chunks: 2, pause: 0.25)
        }
        guard case .started(let copy) = heard.all.first else { Issue.record("didn't start"); return }
        #expect(copy.total == 2000)
    }

    @Test func aCopyThatFailsSaysSo() throws {
        let heard = Heard()
        let shelf = try folder.folder("Stash/Main")
        let source = try folder.file("Downloads/a.txt", "A")
        #expect(throws: FileMoverError.copyMismatch("a.txt")) {
            try CopyWatch(after: 0.02, every: 0.02).run(source, to: shelf.appending(path: ".staging"), as: "a.txt", in: shelf,
                                                        total: nil, report: heard.add) {
                Thread.sleep(forTimeInterval: 0.5)
                throw FileMoverError.copyMismatch("a.txt")
            }
        }
        guard case .started(let copy) = heard.all.first else { Issue.record("didn't start"); return }
        #expect(heard.all.last == .finished(copy.id, landed: false))
    }

    @Test func aCopyFromElsewhereLeavesNoHiddenCopyBehind() throws {
        let heard = Heard()
        let shelf = try folder.folder("Stash/Main")
        let original = try folder.file("Downloads/report.pdf", "PDF")
        let mover = FileMover(trash: { _ in }, simulateOtherVolume: true, copyProgress: heard.add)
        let copy = try mover.stashCopy(original, into: shelf)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "PDF")
        #expect(folder.names(in: shelf) == [ShelfManifest.fileName, "report.pdf"])
        Thread.sleep(forTimeInterval: 0.6)
        #expect(heard.all.isEmpty, "quick, so it never showed")
    }
}

@MainActor
struct IncomingCopiesTests {
    let source = URL(filePath: "/Volumes/Disk/big.mov")

    @Test func aCopyShowsOnItsShelfNewestFirst() {
        let copies = IncomingCopies()
        let first = IncomingCopy(shelf: "Main", name: "a.mov", source: source, total: 100)
        let second = IncomingCopy(shelf: "Main", name: "b.mov", source: source, total: 100)
        let elsewhere = IncomingCopy(shelf: "Work", name: "c.mov", source: source, total: 100)
        [first, second, elsewhere].forEach { copies.apply(.started($0)) }
        #expect(copies.copies(into: "Main").map(\.name) == ["b.mov", "a.mov"])
        #expect(copies.copies(into: "Trip").isEmpty)
    }

    @Test func howFarAlongIsEverythingStillCopyingTogether() {
        let copies = IncomingCopies()
        #expect(copies.fraction == nil)
        let small = IncomingCopy(shelf: "Main", name: "a.mov", source: source, total: 100)
        let big = IncomingCopy(shelf: "Work", name: "b.mov", source: source, total: 300)
        copies.apply(.started(small))
        copies.apply(.started(big))
        copies.apply(.progressed(small.id, copied: 100))
        copies.apply(.progressed(big.id, copied: 100))
        #expect(copies.fraction == 0.5)
        #expect(copies.copies(into: "Work").first?.fraction == 1 / 3.0)
    }

    @Test func doneItStaysAMomentThenGoes() async throws {
        let copies = IncomingCopies()
        copies.linger = .milliseconds(50)
        let copy = IncomingCopy(shelf: "Main", name: "a.mov", source: source, total: 100)
        copies.apply(.started(copy))
        copies.apply(.finished(copy.id, landed: true))
        #expect(copies.copies(into: "Main").map(\.isDone) == [true])
        #expect(copies.copies(into: "Main").first?.fraction == 1)
        #expect(copies.fraction == nil, "nothing still copying")
        try await Task.sleep(for: .milliseconds(200))
        #expect(copies.copies.isEmpty)
    }

    @Test func givenUpItGoesAtOnce() {
        let copies = IncomingCopies()
        let copy = IncomingCopy(shelf: "Main", name: "a.mov", source: source, total: 100)
        copies.apply(.started(copy))
        copies.apply(.finished(copy.id, landed: false))
        #expect(copies.copies.isEmpty)
    }
}
