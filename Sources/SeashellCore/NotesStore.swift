import Foundation
import Observation

/// The live list of notes for the UI, refreshed whenever the Notes folder
/// changes on disk (including iCloud bringing in another Mac's edits).
@MainActor @Observable
public final class NotesStore {
    public private(set) var notes: [Note] = []

    @ObservationIgnored public let library: NotesLibrary
    @ObservationIgnored private var watcher: FolderWatcher?
    /// Pins and colors whose notes have gone.
    @ObservationIgnored private let vanished: VanishedEntries
    /// The first order is saved once a launch at most (see `saveFirstOrder`).
    @ObservationIgnored private var triedFirstOrder = false

    /// `pruneGrace`: how long a note must stay gone before its pin and color
    /// are forgotten (see VanishedEntries).
    public init(library: NotesLibrary, pruneGrace: TimeInterval = 60) {
        self.library = library
        vanished = VanishedEntries(grace: pruneGrace)
        reload()
    }

    /// Re-reads the folder; only a real difference is published.
    public func reload() {
        let contents = library.contents()
        if contents.notes != notes { notes = contents.notes }
        forget(vanished: contents.vanished)
        if !contents.isArranged { saveFirstOrder(contents.notes) }
    }

    public func startWatching() {
        watcher = FolderWatcher(folder: library.folder) { [weak self] _ in self?.reload() }
    }

    /// Notes from before they could be arranged have no saved order: the list
    /// as it shows now (most recently edited first) becomes it, so nothing
    /// moves, and from then on editing a note doesn't move it to the top.
    private func saveFirstOrder(_ notes: [Note]) {
        guard !notes.isEmpty, !triedFirstOrder else { return }
        triedFirstOrder = true
        do {
            try library.saveOrder(notes.map(\.url.lastPathComponent))
            Log.info("Saved the order of \(notes.count) note(s), as they were listed")
        } catch {
            Log.error("Couldn’t save the notes’ order in \(NotesManifest.fileName): \(error.localizedDescription)")
        }
    }

    /// The pin and color of a note that has stayed gone (deleted or renamed in
    /// Finder, say) are forgotten, so a later note of that name doesn't come
    /// back pinned or colored.
    private func forget(vanished gone: Set<String>) {
        let expired = vanished.expired(among: gone) { [weak self] in self?.reload() }
        guard !expired.isEmpty else { return }
        do {
            try library.forget(expired)
            Log.info("Forgot the pins and colors of \(expired.count) note(s) no longer in Notes: \(expired.sorted().joined(separator: ", "))")
        } catch {
            Log.error("Couldn’t update Notes’ \(NotesManifest.fileName): \(error.localizedDescription)")
        }
    }
}
