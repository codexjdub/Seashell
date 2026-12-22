import AppKit
import SeashellCore

/// The menu bar icon: a menu, and a drop target that stashes into Main.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate, NSWindowDelegate, NSDraggingDestination {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let store: StashStore
    private let notesStore: NotesStore
    private let dropper: StashDropper
    private let panel: PanelController
    private let settings: SettingsWindow
    private let tips: TipsWindow
    private let about = AboutWindow()
    private let menu = NSMenu()

    init(store: StashStore, notesStore: NotesStore, dropper: StashDropper, panel: PanelController,
         settings: SettingsWindow, tips: TipsWindow) {
        self.store = store
        self.notesStore = notesStore
        self.dropper = dropper
        self.panel = panel
        self.settings = settings
        self.tips = tips
        super.init()
        statusItem.button?.image = MenuBarIcon.image
        menu.delegate = self
        statusItem.menu = menu

        observeChanges { [weak self] in self?.showCopying() }

        // The icon's window forwards drag-and-drop calls to its delegate.
        if let window = statusItem.button?.window {
            window.registerForDraggedTypes(StashDropper.acceptedTypes)
            window.delegate = self
        } else {
            Log.error("Menu bar icon has no window; dropping onto it won’t work")
        }
    }

    /// How far the icon is filled, out of 100; nil when it isn't.
    private var shownPercent: Int?

    /// With the panel closed, the icon fills from the bottom while things copy
    /// in (see `IncomingCopies`): the panel's tiles show them when it's open.
    /// Call it when the panel opens or closes; it follows the copies itself.
    func showCopying() {
        let fraction = IncomingCopies.shared.fraction
        // A sliver from the start, so it shows something is coming.
        let percent = panel.isOpen ? nil : fraction.map { max(15, Int(($0 * 100).rounded(.down))) }
        guard percent != shownPercent, let button = statusItem.button else { return }
        shownPercent = percent
        button.image = percent.map { MenuBarIcon.image(filled: Double($0) / 100) } ?? MenuBarIcon.image
        button.setAccessibilityValue(fraction.map { "Copying in, \(Int(($0 * 100).rounded(.down)))%" })
    }

    /// The icon's place on screen, while it's showing (not with the menu bar hidden).
    var iconFrame: NSRect? {
        guard let window = statusItem.button?.window, window.isVisible, window.occlusionState.contains(.visible) else { return nil }
        return window.frame
    }

    /// Something was just stashed through the icon (dropped on it, the drop
    /// shelf flying into it, Stash in Seashell from the Services menu): the
    /// shell squashes and bounces, as the panel's does when a drop lands.
    /// Not with Reduce Motion on.
    func bounce() {
        guard !Motion.isReduced, let button = statusItem.button else { return }
        button.wantsLayer = true
        guard let layer = button.layer else { return }
        // Round the middle of the button, wherever its layer's anchor is.
        let size = layer.bounds.size
        let middle = CGPoint(x: size.width * (0.5 - layer.anchorPoint.x), y: size.height * (0.5 - layer.anchorPoint.y))
        let squash = { (x: CGFloat, y: CGFloat) -> NSValue in
            let toMiddle = CATransform3DMakeTranslation(-middle.x, -middle.y, 0)
            let scaled = CATransform3DConcat(toMiddle, CATransform3DMakeScale(1 + x, 1 + y, 1))
            return NSValue(caTransform3D: CATransform3DConcat(scaled, CATransform3DMakeTranslation(middle.x, middle.y, 0)))
        }
        let bounce = CAKeyframeAnimation(keyPath: "transform")
        bounce.values = [squash(0, 0), squash(0.18, -0.18), squash(-0.08, 0.08), squash(0, 0)]
        bounce.keyTimes = [0, 0.3, 0.6, 1]
        bounce.duration = 0.36
        bounce.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.4, 1)
        layer.add(bounce, forKey: "bounce")
    }

    /// Whether `point` (screen coordinates) is on the menu bar icon.
    func isOnIcon(_ point: NSPoint) -> Bool {
        guard let frame = statusItem.button?.window?.frame else { return false }
        return point.x >= frame.minX && point.x <= frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        Log.info("Menu opened (panel \(panel.stateDescription))")
    }

    /// The panel first; then the shelves and the notes, with counts, each opening
    /// the panel there; then settings; then Tips and About; then Quit.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let toggle = item(panel.togglesClosed ? "Close Seashell" : "Open Seashell", #selector(togglePanel))
        // Shows the keyboard shortcut from Settings beside it.
        let shortcut = AppSettings.shared.panelShortcut
        if let letter = shortcut.letter {
            toggle.keyEquivalent = letter
            toggle.keyEquivalentModifierMask = shortcut == .controlOptionCommandS ? [.control, .option, .command] : [.control, .option]
        }
        menu.addItem(toggle)
        // Reading goes on with the panel closed: it can be stopped here too.
        if ReadAloud.shared.isReading { menu.addItem(item("Stop Reading", #selector(stopReading))) }
        menu.addItem(.separator())

        // Grey headings, with their rows indented under them.
        menu.addItem(.sectionHeader(title: "Stash"))
        for shelf in store.shelves {
            let shelfItem = item(shelf.name, #selector(openShelf), represents: shelf.name)
            // New arrivals (the shells' pearl) rather than the count, while there are any.
            let arrived = store.arrivals[shelf.name]?.count ?? 0
            shelfItem.badge = arrived > 0 ? .newItems(count: arrived) : NSMenuItemBadge(count: store.items(in: shelf).count)
            shelfItem.indentationLevel = 1
            menu.addItem(shelfItem)
        }
        menu.addItem(.sectionHeader(title: "Notes"))
        let newNote = item("New Note", #selector(newNote))
        let newNoteShortcut = AppSettings.shared.newNoteShortcut
        if let letter = newNoteShortcut.letter {
            newNote.keyEquivalent = letter
            newNote.keyEquivalentModifierMask = newNoteShortcut == .controlOptionCommandN ? [.control, .option, .command] : [.control, .option]
        }
        newNote.indentationLevel = 1
        menu.addItem(newNote)
        let notes = item("All Notes", #selector(openNotes))
        notes.badge = NSMenuItemBadge(count: notesStore.notes.count)
        notes.indentationLevel = 1
        menu.addItem(notes)
        menu.addItem(.separator())

        menu.addItem(item("Show in Finder", #selector(showFolder)))

        // For the app you're in (opening this menu leaves it in front).
        if let app = NSWorkspace.shared.frontmostApplication, app != .current, let id = app.bundleIdentifier {
            let ignore = item("Ignore Shakes in \(app.localizedName ?? id)", #selector(toggleIgnoreShakes), represents: id)
            ignore.state = AppSettings.shared.shakeIgnoredApps.contains(id) ? .on : .off
            menu.addItem(ignore)
        }
        let settingsItem = item("Settings…", #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        menu.addItem(item("Tips…", #selector(openTips)))
        menu.addItem(item("About Seashell", #selector(openAbout)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Seashell", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, represents value: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        return item
    }

    @objc private func openShelf(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        panel.open(shelfNamed: name, reason: "menu: shelf \(name)")
    }

    @objc private func openNotes() {
        panel.openNotes(reason: "menu: Notes")
    }

    @objc private func newNote() {
        panel.newNote(reason: "menu: New Note")
    }

    @objc private func toggleIgnoreShakes(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Log.info("Menu: \(sender.title) \(sender.state == .on ? "off" : "on")")
        AppSettings.shared.setShakesIgnored(sender.state != .on, in: id)
    }

    @objc private func openTips() {
        tips.show()
    }

    @objc private func openAbout() {
        about.show()
    }

    @objc private func openSettings() {
        settings.show()
    }

    @objc private func togglePanel() {
        panel.toggle(reason: "menu")
    }

    @objc private func stopReading() {
        ReadAloud.shared.stop()
    }

    /// Seashell's folder (`~/Documents/Seashell` unless you chose another),
    /// which holds both Stash and Notes.
    @objc private func showFolder() {
        Log.info("Menu: Show in Finder")
        NSWorkspace.shared.open(store.library.stash.deletingLastPathComponent())
    }

    // MARK: Drop onto the icon

    func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        statusItem.button?.highlight(true)
        return StashDropper.operation(for: sender)
    }

    func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        StashDropper.operation(for: sender)
    }

    func draggingExited(_ sender: (any NSDraggingInfo)?) {
        statusItem.button?.highlight(false)
    }

    func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        statusItem.button?.highlight(false)
        guard let main = store.defaultShelf else {
            Log.error("No \(SeashellFolders.defaultShelfName) shelf to stash into")
            return false
        }
        let accepted = dropper.accept(sender, into: main.url)
        if accepted { bounce() }
        return accepted
    }
}
