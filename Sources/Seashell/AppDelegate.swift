import AppKit
import SeashellCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: StashStore?
    private var menuBar: MenuBarController?
    private var floatingShelf: FloatingShelf?
    private var panel: PanelController?
    private var notesStore: NotesStore?
    private var noteWindows: NoteWindows?
    private var dropper: StashDropper?
    private let dragWatcher = DragWatcher()
    private let edgeScrollWatcher = EdgeScrollWatcher()
    private let optionShakeWatcher = OptionShakeWatcher()
    private var grabShelf: GrabShelf?
    private var tearOffs: TearOffShelves?
    private var services: ServiceProvider?
    private let panelHotKey = HotKey(id: 1)
    private let newNoteHotKey = HotKey(id: 2)
    private let settingsWindow = SettingsWindow()
    private let tipsWindow = TipsWindow()
    private var isSecondCopy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if anotherCopyIsRunning() {
            isSecondCopy = true
            NSApp.terminate(nil)
            return
        }
        Log.trimFile()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        Log.info("Seashell \(version) launched from \(Bundle.main.bundlePath)")

        observeChanges { NSApp.appearance = AppSettings.shared.theme.appearance }

        // Usually straight on; first, if need be, a move to a folder chosen in
        // Settings, or asking about a folder that isn't there.
        if let folders = FolderLocation.foldersIfSettled() {
            launch(with: folders)
        } else {
            Task {
                guard let folders = await FolderLocation.settle() else {
                    NSApp.terminate(nil)
                    return
                }
                launch(with: folders)
            }
        }
    }

    private func launch(with folders: SeashellFolders) {
        let settings = AppSettings.shared
        // Done, but a shelf's list of items couldn't be written: said on its own,
        // so the action itself isn't reported as failed.
        let mover = FileMover(listProblem: { problem in
            let detail = problem.localizedDescription
            Task { @MainActor in
                Alerts.tell("A shelf’s list of items wasn’t updated",
                            detail: detail + " What you did went ahead, but its items may show out of order, and Put Back may not know where they came from.")
            }
        }, copyProgress: IncomingCopies.shared.report)
        let store = StashStore(library: StashLibrary(stash: folders.stash, mover: mover))
        // Finder and iCloud touch hidden files often; log only real changes in what's stashed.
        var lastSummary = Self.summary(of: store)
        store.onChange = { [weak store] in
            guard let store else { return }
            let summary = Self.summary(of: store)
            guard summary != lastSummary else { return }
            lastSummary = summary
            Log.info("Stash changed: \(summary)")
        }
        store.startWatching()
        self.store = store

        let dropper = StashDropper(mover: mover, store: store)
        self.dropper = dropper
        let notesStore = NotesStore(library: NotesLibrary(folder: folders.notes))
        notesStore.startWatching()
        self.notesStore = notesStore
        let noteWindows = NoteWindows(store: notesStore)
        self.noteWindows = noteWindows
        let panel = PanelController(store: store, notesStore: notesStore, noteWindows: noteWindows, mover: mover, dropper: dropper)
        self.panel = panel
        menuBar = MenuBarController(store: store, notesStore: notesStore, dropper: dropper, panel: panel,
                                    settings: settingsWindow, tips: tipsWindow)
        tipsWindow.onOpenPanel = { panel.open(reason: "tips") }
        panel.openSettings = { [settingsWindow] in settingsWindow.show() }
        settingsWindow.shownPanel = { panel.shown }
        panel.onModeChanged = { [settingsWindow] in settingsWindow.settleDown() }
        panel.ignoresClick = { [weak self] point in self?.menuBar?.isOnIcon(point) ?? false }
        let services = ServiceProvider(store: store, notesStore: notesStore, dropper: dropper, panel: panel)
        services.onStashed = { [weak self] in self?.menuBar?.bounce() }
        self.services = services
        NSApp.servicesProvider = services
        let floatingShelf = FloatingShelf(store: store, dropper: dropper)
        self.floatingShelf = floatingShelf
        floatingShelf.iconFrame = { [weak self] in self?.menuBar?.iconFrame }
        floatingShelf.onLanded = { [weak self] in self?.menuBar?.bounce() }

        dragWatcher.onShake = { point in
            guard AppSettings.shared.allowsShake() else { return }
            floatingShelf.show(at: point)
        }
        observeChanges { [dragWatcher] in dragWatcher.setShakeSensitivity(AppSettings.shared.shakeSensitivity) }

        let grabShelf = GrabShelf(store: store)
        self.grabShelf = grabShelf
        grabShelf.onMore = { panel.open(on: NSScreen.containing($0), reason: "More… on the grab shelf") }
        grabShelf.onSettings = { [settingsWindow] in settingsWindow.show() }
        grabShelf.onDraggedOut = { Self.bringForwardApp(at: $0) }

        let tearOffs = TearOffShelves(store: store, mover: mover, dropper: dropper)
        self.tearOffs = tearOffs
        tearOffs.onDraggedOut = { Self.bringForwardApp(at: $0) }
        tearOffs.onSettings = { [settingsWindow] in settingsWindow.show() }
        panel.onTearOff = { shelf, point in tearOffs.open(shelf, at: point) }
        panel.onShelfRenamed = { old, new in tearOffs.rename(from: old, to: new) }

        observeChanges { [panelHotKey] in
            let shortcut = AppSettings.shared.panelShortcut
            panelHotKey.set(shortcut.key) { panel.toggle(reason: "keyboard shortcut \(shortcut.name)") }
        }
        observeChanges { [newNoteHotKey] in
            let shortcut = AppSettings.shared.newNoteShortcut
            newNoteHotKey.set(shortcut.key) { panel.newNote(reason: "keyboard shortcut \(shortcut.name)") }
        }
        tearOffs.restore()
        noteWindows.restore()
        panel.restore()
        optionShakeWatcher.onShake = { point in
            guard AppSettings.shared.allowsShake() else { return }
            grabShelf.toggle(at: point)
        }
        observeChanges { [optionShakeWatcher] in optionShakeWatcher.setShakeSensitivity(AppSettings.shared.shakeSensitivity) }
        dragWatcher.onHoldAtTopEdge = { panel.open(on: NSScreen.containing($0), reason: "drag held at top edge") }
        dragWatcher.onDragMoved = { point in
            SealView.dragMoved(to: point)
            NotesCat.dragMoved(to: point)
        }
        dragWatcher.start()
        // The panel follows the fingers part of the way, then opens or closes.
        edgeScrollWatcher.onUpdate = { update, screen in
            switch update {
            case .partway(.pullDown, let fraction):
                guard settings.opensOnPullDown else { return panel.endPeek() }
                panel.peekOpen(fraction, on: screen)
            case .partway(.pushUp, let fraction):
                panel.peekClosed(fraction)
            case .done(.pullDown):
                guard settings.opensOnPullDown else { return panel.endPeek() }
                Haptics.tap(.gaveIn)
                panel.open(on: screen, reason: "pull down at top edge")
            case .done(.pushUp):
                // A window taken out isn't at the top edge to push away.
                guard !panel.isOut else { return panel.endPeek() }
                Haptics.tap(.gaveIn)
                panel.close(reason: "push up at top edge")
            case .stopped:
                panel.endPeek()
            }
        }
        // Pulling down needs scrolls all the time; pushing up only while the panel is open.
        let updateScrollWatching: @MainActor @Sendable () -> Void = { [edgeScrollWatcher] in
            edgeScrollWatcher.isWatching = AppSettings.shared.opensOnPullDown || panel.isOpen
        }
        panel.onOpenChanged = { [weak self, settingsWindow] in
            updateScrollWatching()
            self?.menuBar?.showCopying()
            if !panel.isOpen { settingsWindow.settleDown() }
        }
        observeChanges(updateScrollWatching)
        // A pearl on every shell while something new hasn't been seen, and what's new in its tooltip.
        observeChanges {
            let arrived = store.arrivals.values.map(\.count).reduce(0, +)
            if arrived > 0, !SealView.showsPearl { Log.info("New and not yet seen in the panel: \(arrived) item(s)") }
            SealView.showsPearl = arrived > 0
            SealView.news = ArrivalSummary.text(store.arrivals, order: store.shelves.map(\.name))
            NotesCat.arrivalsChanged(to: arrived)
        }
        tipsWindow.showIfFirstLaunch()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Alerts.appBecameActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isSecondCopy else { return }
        panel?.saveNotes()
        noteWindows?.tidyAll()
        dropper?.finishTrashingNow()
        Log.info("Seashell quit")
    }

    /// After an item is dropped into another app, typing should go there.
    private static func bringForwardApp(at point: NSPoint) {
        guard let target = PanelController.app(at: point), target != NSRunningApplication.current else { return }
        target.activate()
    }

    private static func summary(of store: StashStore) -> String {
        store.shelves.map { "\($0.name) \(store.items(in: $0).count)" }.joined(separator: ", ")
    }

    /// Two copies would both react to every shake and edge scroll, so a second launch bows out.
    private func anotherCopyIsRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0 != NSRunningApplication.current }
        guard let running = others.first else { return false }
        Log.info("Seashell is already running (pid \(running.processIdentifier)); this copy quits")
        return true
    }
}
