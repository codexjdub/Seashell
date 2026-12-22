import AppKit
import SeashellCore

/// Turns a drop (files, promised files, links, images, text) into Stash items.
/// Shared by every drop target that stashes (the menu bar icon, the panel, the
/// floating shelf and tear-off shelves) and by Paste.
@MainActor
final class StashDropper {
    static let acceptedTypes: [NSPasteboard.PasteboardType] =
        [.fileURL, .URL, .png, .tiff, .string]
        + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    private static let urlTitleType = NSPasteboard.PasteboardType("public.url-name")

    /// What ⌘Z takes back: each drop or paste is a step, as are moves between
    /// shelves (recorded by the shelf tabs), Put Back and Move to Trash.
    let history = StashUndoHistory()
    private var isUndoing = false
    private let mover: FileMover
    private let store: StashStore
    /// Moved to the Trash but held back (see `moveToTrash`), not yet on their way.
    private var waitingForTrash: Set<URL> = []
    private let promiseQueue = OperationQueue()
    /// Where promised files land before they move into a shelf.
    private static let incomingRoot = URL.temporaryDirectory.appending(path: "Seashell-Incoming", directoryHint: .isDirectory)

    init(mover: FileMover, store: StashStore) {
        self.mover = mover
        self.store = store
        // Nothing is on its way in at launch: whatever is here was left behind.
        try? FileManager.default.removeItem(at: Self.incomingRoot)
    }

    /// Answer `move` only for files: Finder leaves the moving to us. A text
    /// source such as TextEdit would delete the dragged text on `move`. Files
    /// whose drag doesn't allow moving (⌥ held, or an app that only lets them be
    /// copied) are a `copy`, and copied in.
    /// Items dragged out of Seashell's own grid are already stashed: refused here
    /// (moving them between shelves is the shelf tabs' job).
    static func operation(for info: any NSDraggingInfo) -> NSDragOperation {
        if info.draggingSource is StashGridView { return [] }
        let offered = info.draggingSourceOperationMask
        let hasFiles = info.draggingPasteboard.canReadObject(forClasses: [NSURL.self],
                                                             options: [.urlReadingFileURLsOnly: true])
        if hasFiles, offered.contains(.move) { return .move }
        if offered.contains(.copy) { return .copy }
        return offered.contains(.generic) ? .generic : []
    }

    /// Stashes everything in the drop into `shelf`: files move in, or are copied
    /// in when the drop is a copy (see `operation(for:)`), so they go as the
    /// pointer's badge says. Returns false if nothing was usable.
    /// The shell in the window it landed in catches it.
    func accept(_ info: any NSDraggingInfo, into shelf: URL) -> Bool {
        let accepted = accept(info.draggingPasteboard, into: shelf, copyingFiles: Self.operation(for: info) == .copy)
        if accepted { SealView.react(.catchDrop, in: info.draggingDestinationWindow) }
        return accepted
    }

    /// "Stash in Seashell" in the Services menu: like a drop of the selection.
    func stash(_ pasteboard: NSPasteboard, into shelf: URL) -> Bool {
        accept(pasteboard, into: shelf, copyingFiles: false)
    }

    /// ⌘V into a shelf: like a drop, except files are copied in and the
    /// originals stay, as pasting does everywhere.
    func paste(into shelf: URL) -> Bool {
        Log.info("Pasting into \(shelf.lastPathComponent)")
        return accept(NSPasteboard.general, into: shelf, copyingFiles: true)
    }

    private func accept(_ pasteboard: NSPasteboard, into shelf: URL, copyingFiles: Bool) -> Bool {
        // One object per item, in order of preference.
        let classes: [AnyClass] = [NSFilePromiseReceiver.self, NSURL.self, NSImage.self, NSString.self]
        guard let objects = pasteboard.readObjects(forClasses: classes, options: nil), !objects.isEmpty else {
            Log.info("Nothing Seashell can stash: \(pasteboard.types?.map(\.rawValue) ?? [])")
            return false
        }

        // Read now: the drag's pasteboard is gone by the time a slow promise gives up.
        let fallback = objects.contains { $0 is NSFilePromiseReceiver } ? PromiseFallback(pasteboard) : nil
        let titles = Self.linkTitles(on: pasteboard)
        let links = objects.filter { ($0 as? URL)?.isFileURL == false }.count
        // Each object is its pasteboard item's when every item gave one.
        let items = pasteboard.pasteboardItems ?? []
        let ownItems = items.count == objects.count
        let step = history.begin()
        // Several at once go into a stack of their own.
        let destination = makeStack(for: objects, titles: titles, on: shelf, step: step) ?? shelf

        var files: [URL] = []
        for (index, object) in objects.enumerated() {
            switch object {
            case let receiver as NSFilePromiseReceiver:
                receive(receiver, into: destination, fallback: fallback ?? PromiseFallback(pasteboard), step: step)
            case let url as URL where url.isFileURL:
                files.append(url)
            case let url as URL:
                // Its own title, or a lone link's from the drag as a whole.
                let title = titles[url.absoluteString] ?? (links == 1 ? pasteboard.string(forType: Self.urlTitleType) : nil)
                run("link", step) { try $0.stash(link: url, title: title, into: destination) }
            case let image as NSImage:
                // The picture's own data, converted in the background: making a
                // full-size TIFF of it here would hold everything up (a photo
                // takes a tenth of a second and tens of MB).
                let own = ownItems ? Self.imageData(on: items[index]) : nil
                let lone = objects.count == 1 ? pasteboard.data(forType: .png) : nil
                guard let data = own ?? lone ?? image.tiffRepresentation else { continue }
                runInBackground("image", step) { try $0.stash(imageData: data, into: destination) }
            case let text as String:
                run("text", step) { try $0.stash(text: text, into: destination) }
            default:
                continue
            }
        }
        if !files.isEmpty {
            step.expect()
            Task {
                await stash(files, into: destination, rememberOrigin: true, copying: copyingFiles, step: step)
                step.landed()
            }
        }
        if destination != shelf { removeStackIfNothingLands(destination, step: step) }
        return true
    }

    // MARK: Stacks

    /// A new stack on `shelf` for `objects` dropped (or pasted) together, if
    /// there are several and Settings keeps them together, recorded in `step`
    /// so ⌘Z takes it away with them. Nil to put them on the shelf itself.
    private func makeStack(for objects: [Any], titles: [String: String], on shelf: URL, step: StashUndoHistory.Step) -> URL? {
        guard objects.count > 1, AppSettings.shared.stacksDrops else { return nil }
        let files = objects.compactMap { ($0 as? URL)?.isFileURL == true ? $0 as? URL : nil }
        let name = Stacks.name(count: objects.count, first: Self.name(of: objects[0], titles: titles), files: files)
        do {
            let stack = try mover.makeStack(named: name, on: shelf)
            step.record(.madeStack(stack))
            return stack
        } catch {
            report("Couldn’t make a stack for what you dropped, so it’s on the shelf as it is", error)
            return nil
        }
    }

    /// What a dropped thing is called, to name its stack after: a file's name
    /// without its extension, a link's title or site, a text's first words.
    private static func name(of object: Any, titles: [String: String]) -> String {
        switch object {
        case let receiver as NSFilePromiseReceiver:
            return receiver.fileNames.first.map { ($0 as NSString).deletingPathExtension } ?? ""
        case let url as URL where url.isFileURL:
            return url.deletingPathExtension().lastPathComponent
        case let url as URL:
            return titles[url.absoluteString] ?? url.host(percentEncoded: false) ?? "Link"
        case is NSImage:
            return "Picture"
        case let text as String:
            let words = text.split(maxSplits: 6, whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
            return String(words.prefix(40))
        default:
            return ""
        }
    }

    /// Once everything dropped has landed (or given up), the stack goes if
    /// nothing went into it: every file declined as too big, say.
    private func removeStackIfNothingLands(_ stack: URL, step: StashUndoHistory.Step) {
        let mover = self.mover
        Task {
            _ = await step.untilLanded(within: .seconds(600))
            if await Task.detached(operation: { mover.removeIfEmptyStack(stack) }).value {
                store.reload(around: [stack])
            }
        }
    }

    /// Unstack, as one ⌘Z step: each pile's items go onto its shelf where it
    /// stood, and it goes; undo stacks them again. The names of the stacks
    /// taken apart, and the step, for the pill.
    func unstack(_ piles: [StashItem]) async -> (names: [String], step: StashUndoHistory.Step) {
        let step = history.begin()
        step.expect()
        defer { step.landed() }
        let mover = self.mover
        var done: [String] = []
        for pile in piles where pile.isStack {
            let items = pile.contents.map(\.url)
            let results = await Task.detached { mover.unstack(pile.url, items: items) }.value
            var moved = 0
            for (from, result) in zip(items, results) {
                switch result {
                case .success(let item):
                    step.record(.movedBetweenShelves(item, from: from))
                    moved += 1
                case .failure(let error):
                    report("Couldn’t take “\(from.lastPathComponent)” out of “\(pile.name)”", error)
                }
            }
            if !FileManager.default.fileExists(atPath: pile.url.path(percentEncoded: false)) { step.record(.emptiedStack(pile.url)) }
            if moved > 0 { done.append(pile.name) }
        }
        store.reload(around: piles.map(\.url))
        return (done, step)
    }

    /// A picture's data as its pasteboard item holds it, PNG or TIFF first:
    /// anything ImageIO can read.
    private static func imageData(on item: NSPasteboardItem) -> Data? {
        let types = [NSPasteboard.PasteboardType.png, .tiff] + item.types
        return types.lazy
            .filter { item.types.contains($0) && ImageConversion.readableTypes.contains($0.rawValue) }
            .compactMap { item.data(forType: $0) }
            .first
    }

    /// Each link's title, by its address: browsers put both on the link's own
    /// pasteboard item. The address is spelled as the dropped URL spells it
    /// (“Zürich” comes in as “Z%C3%BCrich”), so they match.
    private static func linkTitles(on pasteboard: NSPasteboard) -> [String: String] {
        var titles: [String: String] = [:]
        for item in pasteboard.pasteboardItems ?? [] {
            if let address = item.string(forType: .URL), let title = item.string(forType: urlTitleType) {
                titles[URL(string: address)?.absoluteString ?? address] = title
            }
        }
        return titles
    }

    /// Moves files in, off the main thread, after asking about any over the
    /// limit in Settings; the shelf's manifest is written once for them all.
    private func stash(_ files: [URL], into shelf: URL, rememberOrigin: Bool, copying: Bool = false,
                       step: StashUndoHistory.Step) async {
        let mover = self.mover
        var accepted: [URL] = []
        // Sizes taken for asking, so moving from another disk needn't walk a folder again.
        var measured: [URL: FileSize.Measurement] = [:]
        for file in files {
            if let limit = AppSettings.shared.largeFileLimit.bytes {
                let size = await Task.detached { try? FileSize.measure(file) }.value
                measured[file] = size
                let bytes = size?.bytes ?? 0
                if bytes > limit, !confirmLarge(file, size: bytes) {
                    Log.info("Skipped \(file.lastPathComponent) (\(bytes) bytes): declined")
                    if !rememberOrigin { try? FileManager.default.removeItem(at: file) }
                    continue
                }
            }
            accepted.append(file)
        }
        guard !accepted.isEmpty else { return }
        let sources = accepted
        let sizes = measured
        let results = await Task.detached {
            copying ? mover.stashCopies(sources, into: shelf) : mover.stash(sources, into: shelf, rememberOrigin: rememberOrigin, measured: sizes)
        }.value
        for (file, result) in zip(sources, results) {
            switch result {
            case .success(let stashed):
                // A file from a folder goes back there on undo; a copy, or a file
                // an app wrote somewhere temporary, goes to the Trash.
                if stashed != file {
                    step.record(copying || !rememberOrigin ? .added(stashed) : .movedIn(stashed, from: file))
                }
            case .failure(let error):
                report("Couldn’t stash “\(file.lastPathComponent)”", error)
            }
        }
    }

    /// Apps such as Photos, Mail and web browsers hand over a file only when it's
    /// dropped. It is written to a temporary folder on the same disk, then moved
    /// into the shelf.
    private func receive(_ receiver: NSFilePromiseReceiver, into shelf: URL, fallback: PromiseFallback,
                         step: StashUndoHistory.Step) {
        let incoming = Self.incomingRoot.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        } catch {
            report("Couldn’t receive the dropped file", error)
            return
        }
        // The reader below is called once for each promised file.
        for _ in 0..<max(1, receiver.fileNames.count) { step.expect() }
        // Runs on promiseQueue. Marked @Sendable so Swift doesn't treat it as
        // main-thread-only (it's written inside a main-actor method) and stop the app.
        receiver.receivePromisedFiles(atDestination: incoming, options: [:], operationQueue: promiseQueue) { @Sendable file, error in
            Task { @MainActor in
                defer {
                    Self.cleanUp(file, in: incoming)
                    step.landed()
                }
                if let error {
                    self.report("Couldn’t receive “\(file.lastPathComponent)”", error)
                    return
                }
                await self.finishPromise(file, into: shelf, fallback: fallback, step: step)
            }
        }
    }

    /// Stashes a promised file once its app has finished writing it. If it never
    /// does (it stays empty), the picture's web address or data from the same
    /// drag stands in. An empty file is never stashed.
    private func finishPromise(_ file: URL, into shelf: URL, fallback: PromiseFallback,
                               step: StashUndoHistory.Step) async {
        let name = file.lastPathComponent
        let started = ContinuousClock.now
        if await PromisedFile.waitUntilWritten(file) {
            let waited = ContinuousClock.now - started
            Log.info("Promised \(name) arrived after \(waited.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))")
            await stash([file], into: shelf, rememberOrigin: false, step: step)
            return
        }
        Log.info("Promised \(name) was still empty after 15 s")
        try? FileManager.default.removeItem(at: file)
        if let address = fallback.webAddress, let data = await Self.downloadImage(address) {
            do {
                try data.write(to: file)
                Log.info("Downloaded \(name) from \(address.host() ?? "the web") instead")
                await stash([file], into: shelf, rememberOrigin: false, step: step)
                return
            } catch {
                Log.error("Couldn’t save the downloaded \(name): \(error.localizedDescription)")
            }
        }
        if let data = fallback.imageData {
            Log.info("Saved the dragged picture data instead of \(name)")
            runInBackground("picture", step) { try $0.stash(imageData: data, into: shelf) }
            return
        }
        report("Couldn’t get “\(name)”", DropError.neverWritten)
    }

    /// The picture at `address`, if it's a picture: dragging a linked image can
    /// carry the link's page instead.
    private static func downloadImage(_ address: URL) async -> Data? {
        guard address.scheme == "https" else { return nil }
        let request = URLRequest(url: address, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              response.mimeType?.hasPrefix("image/") == true, !data.isEmpty
        else { return nil }
        return data
    }

    /// Runs something that makes a new item, which undo sends to the Trash.
    private func run(_ what: String, _ step: StashUndoHistory.Step, _ body: (FileMover) throws -> URL) {
        do {
            step.record(.added(try body(mover)))
        } catch {
            report("Couldn’t stash the \(what)", error)
        }
    }

    /// Like `run`, off the main thread: converting a big picture takes a moment.
    private func runInBackground(_ what: String, _ step: StashUndoHistory.Step,
                                 _ body: @escaping @Sendable (FileMover) throws -> URL) {
        let mover = self.mover
        step.expect()
        Task {
            defer { step.landed() }
            do {
                step.record(.added(try await Task.detached { try body(mover) }.value))
            } catch {
                report("Couldn’t stash the \(what)", error)
            }
        }
    }

    // MARK: Put Back and Move to Trash

    /// Put Back, as one ⌘Z step: undo brings them back onto their shelves.
    /// The names of those put back, and the step, for the pill.
    func putBack(_ urls: [URL]) async -> (names: [String], step: StashUndoHistory.Step) {
        let step = history.begin()
        step.expect()
        defer { step.landed() }
        let mover = self.mover
        let (results, emptied) = await Task.detached { (mover.putBack(urls), mover.removeEmptyStacks(around: urls)) }.value
        var done: [String] = []
        for (url, result) in zip(urls, results) {
            switch result {
            case .success(let destination):
                step.record(.putBack(destination, from: url))
                done.append(url.lastPathComponent)
            case .failure(let error):
                report("Couldn’t put back “\(url.lastPathComponent)”", error)
            }
        }
        for stack in emptied { step.record(.emptiedStack(stack)) }
        store.reload(around: urls)
        return (done, step)
    }

    /// Move to Trash, as one ⌘Z step. The items leave their shelves at once
    /// but stay on disk until `finishTrashing` (when the pill saying so goes),
    /// so until then ⌘Z keeps them. Should Seashell stop before then, they're
    /// still on their shelves. The names, and the step, for the pill.
    func moveToTrash(_ urls: [URL]) -> (names: [String], step: StashUndoHistory.Step) {
        if !urls.isEmpty { Sounds.play(.trashed) }
        let step = history.begin()
        for url in urls { step.record(.heldForTrash(url)) }
        waitingForTrash.formUnion(urls)
        store.holdForTrash(urls)
        return (urls.map(\.lastPathComponent), step)
    }

    /// Those of `urls` still held back go to the Trash now.
    func finishTrashing(_ urls: [URL]) {
        let going = urls.filter { waitingForTrash.remove($0) != nil }
        guard !going.isEmpty else { return }
        let mover = self.mover
        Task {
            let results = await Task.detached {
                let results = mover.delete(going)
                _ = mover.removeEmptyStacks(around: going)
                return results
            }.value
            var refused: [URL] = []
            for (url, result) in zip(going, results) {
                if case .failure(let error) = result {
                    refused.append(url)
                    report("Couldn’t move “\(url.lastPathComponent)” to the Trash", error)
                }
            }
            store.release(refused)
            store.reload(around: going)
        }
    }

    /// Seashell is quitting: everything still held back goes to the Trash now.
    func finishTrashingNow() {
        guard !waitingForTrash.isEmpty else { return }
        let going = Array(waitingForTrash)
        waitingForTrash = []
        for (url, result) in zip(going, mover.delete(going)) {
            if case .failure(let error) = result {
                Log.error("Couldn’t move \(url.lastPathComponent) to the Trash on quitting: \(error.localizedDescription)")
            }
        }
        _ = mover.removeEmptyStacks(around: going)
    }

    // MARK: Undo

    /// How long ⌘Z waits for a drop still landing before taking back what has.
    private static let landingWait = Duration.seconds(60)

    /// ⌘Z: takes back the latest drop, paste, move between shelves, Put Back or
    /// Move to Trash, whichever shelf it was on. Items held back from the Trash
    /// stay on their shelves; once they've gone to the Trash, that step has
    /// nothing left to take back (a beep), and the next ⌘Z goes on to the one
    /// before. One still landing (a big copy, a promised file) is taken
    /// back once it has landed, or after a minute what has (the rest, landing
    /// later, is the next ⌘Z's). A drop that lands with nothing (a promised
    /// file that never came) has nothing to take back, so the one before it
    /// goes instead. False if there was nothing left to take back, or an
    /// earlier ⌘Z is still waiting.
    func undoLast() async -> Bool {
        guard !isUndoing else { return false }
        isUndoing = true
        defer { isUndoing = false }
        while let step = history.popLatest() {
            if let undone = await takeBack(step) { return undone }
            Log.info("Undo: the last drop landed with nothing; taking back the one before")
        }
        return false
    }

    /// A pill's Undo: takes back `step`, what the pill says, even after
    /// something newer was done elsewhere (another shelf, the menu bar icon),
    /// which ⌘Z would take back instead. False if there was nothing left to
    /// take back (⌘Z already did), or an earlier undo is still waiting.
    func undo(_ step: StashUndoHistory.Step) async -> Bool {
        guard !isUndoing else { return false }
        guard history.take(step) else {
            Log.info("Undo: the pill’s step was already taken back")
            return false
        }
        isUndoing = true
        defer { isUndoing = false }
        return await takeBack(step) ?? false
    }

    /// Undoes `step`, already out of the history, once it has landed. Nil if
    /// it landed with nothing to take back; false if all it had is gone.
    private func takeBack(_ step: StashUndoHistory.Step) async -> Bool? {
        if step.isLanding {
            Log.info("Undo: waiting for the drop to land")
            if !(await step.untilLanded(within: Self.landingWait)) {
                Log.info("Undo: the drop hasn’t finished landing after \(Self.landingWait); taking back what has")
            }
        }
        let changes = step.takeBack()
        guard !changes.isEmpty else { return nil }
        let held = changes.compactMap(\.heldForTrash)
        if !held.isEmpty {
            let kept = held.filter { waitingForTrash.remove($0) != nil }
            store.release(kept)
            Log.info("Undo: \(kept.count) of \(held.count) kept from the Trash")
            return !kept.isEmpty
        }
        // Items since moved, renamed or trashed are left alone. A stack that
        // went is made again, for what was in it.
        let present = changes.filter { !$0.needsItem || FileManager.default.fileExists(atPath: $0.item.path(percentEncoded: false)) }
        Log.info("Undo: \(present.count) of \(changes.count) \(changes.count == 1 ? "item" : "items") from the drop")
        guard !present.isEmpty else { return false }
        let mover = self.mover
        let newestFirst = Array(present.reversed())
        let results = await Task.detached { mover.undo(newestFirst) }.value
        for (change, result) in zip(newestFirst, results) {
            if case .failure(let error) = result { report("Couldn’t undo “\(change.item.lastPathComponent)”", error) }
        }
        return true
    }

    /// Once a promised file has moved into a shelf (or couldn't), what's left of
    /// it goes, and its folder too once empty.
    private static func cleanUp(_ file: URL, in folder: URL) {
        try? FileManager.default.removeItem(at: file)
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func confirmLarge(_ file: URL, size: Int64) -> Bool {
        Alerts.confirm("Stash “\(file.lastPathComponent)”?",
                       detail: "It’s \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))."
                           + (FolderLocation.isInICloud ? " Everything in Stash uploads to iCloud and counts against your iCloud storage." : ""),
                       confirm: "Stash")
    }

    private func report(_ message: String, _ error: any Error) {
        Alerts.showError(message, error)
    }
}

/// What else a drag with a promised file carried, in case the promise is never kept.
struct PromiseFallback: Sendable {
    let imageData: Data?
    let webAddress: URL?

    @MainActor
    init(_ pasteboard: NSPasteboard) {
        imageData = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        webAddress = urls.first { !$0.isFileURL }
    }
}

private enum DropError: LocalizedError {
    case neverWritten

    var errorDescription: String? {
        "The app it came from never finished handing it over, and the drag had no picture to use instead."
    }
}
