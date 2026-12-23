import AppKit
import SeashellCore
import UniformTypeIdentifiers

/// The Settings window, from "Settings…" in the menu bar menu or ⌘, in the panel.
/// The only place to choose the theme and text size besides ⌘+ / ⌘− / ⌘0.
/// Its pages are listed in a sidebar; it's as big as the biggest of them.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private lazy var window = makeWindow()
    private let sidebar = SettingsSidebar()
    private var pages: [SettingsPage: NSView] = [:]
    /// The one showing. Closed and opened again, Settings is where you left it.
    private var page = SettingsPage.general
    private let themePopup = NSPopUpButton()
    private let textSizePopup = NSPopUpButton()
    private let loginCheckbox = NSButton(checkboxWithTitle: "Open Seashell when you log in", target: nil, action: nil)
    private let loginNote = SettingsWindow.note("Allow Seashell in System Settings → General → Login Items.")
    private var loginNoteRow: NSGridRow?
    private let largeFilePopup = NSPopUpButton()
    private let shakePopup = NSPopUpButton()
    private let pullDownCheckbox = NSButton(checkboxWithTitle: "Pull down at the top edge to open the panel", target: nil, action: nil)
    private let catCheckbox = NSButton(checkboxWithTitle: "Show a cat by your notes", target: nil, action: nil)
    private let catButton = NSButton(title: "Coat and Name…", target: nil, action: nil)
    /// While its sheet is up.
    private var adoption: CatAdoption?
    private let catPortrait = CatPortrait(width: SettingsWindow.labelWidth - 16)
    private let soundsCheckbox = NSButton(checkboxWithTitle: "Play sounds", target: nil, action: nil)
    private let stackCheckbox = NSButton(checkboxWithTitle: "Keep them together in a stack", target: nil, action: nil)
    private let ignoredApps = IgnoredAppsView()
    private let shortcutPopup = NSPopUpButton()
    private let newNotePopup = NSPopUpButton()
    private let folderPath = NSTextField(labelWithString: "")

    /// The pull-down panel's frame and level while it's open, so Settings
    /// opens below it, or comes in front of it.
    var shownPanel: (() -> (frame: NSRect, level: NSWindow.Level)?)?
    /// Lifted in front of the panel, until the panel closes or changes.
    private var isLifted = false

    /// Asked for while the open panel covers it (pulled down over it since,
    /// or too tall to leave room below), it comes in front of the panel where
    /// it is, until the panel closes; otherwise it's an ordinary window.
    func show() {
        let isNew = !window.isVisible
        refreshLoginItem()
        if isNew { place() }
        if let panel = shownPanel?(), panel.frame.intersects(window.frame) {
            window.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
            isLifted = true
        } else {
            settleDown()
        }
        NSApp.activate()
        // A non-activating panel: it takes the keyboard even if macOS doesn't
        // bring Seashell forward (as when opened from the pull-down panel).
        window.makeKeyAndOrderFront(nil)
        catPortrait.isShowing = page == .notes
        Log.info("Settings opened")
    }

    func windowWillClose(_ notification: Notification) {
        catPortrait.isShowing = false
    }

    private func turn(to page: SettingsPage) {
        self.page = page
        window.title = page.title
        for (other, view) in pages { view.isHidden = other != page }
        catPortrait.isShowing = page == .notes && window.isVisible
    }

    /// The panel closed, or its level changed: an ordinary window again, which
    /// the panel (and other apps' windows) can go over.
    func settleDown() {
        guard isLifted else { return }
        isLifted = false
        window.level = .normal
    }

    /// Below the pull-down panel if it's open, so neither covers the other;
    /// otherwise in the middle of the screen.
    private func place() {
        guard let panel = shownPanel?()?.frame, let screen = NSScreen.screens.first(where: { $0.frame.intersects(panel) }) else {
            window.center()
            return
        }
        let size = window.frame.size
        let visible = screen.visibleFrame
        let x = min(max(panel.midX - size.width / 2, visible.minX + 16), visible.maxX - size.width - 16)
        let y = max(panel.minY - 16 - size.height, visible.minY + 16)
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: Changes

    @objc private func themeChosen(_ sender: NSPopUpButton) {
        guard let theme = Self.chosen(Theme.self, in: sender) else { return }
        AppSettings.shared.theme = theme
    }

    @objc private func textSizeChosen(_ sender: NSPopUpButton) {
        guard let size = Self.chosen(TextSize.self, in: sender) else { return }
        TextSizeSetting.shared.size = size
    }

    @objc private func largeFileLimitChosen(_ sender: NSPopUpButton) {
        guard let limit = Self.chosen(LargeFileLimit.self, in: sender) else { return }
        AppSettings.shared.largeFileLimit = limit
    }

    @objc private func shakeChosen(_ sender: NSPopUpButton) {
        guard let sensitivity = Self.chosen(ShakeSensitivity.self, in: sender) else { return }
        AppSettings.shared.shakeSensitivity = sensitivity
    }

    @objc private func shortcutChosen(_ sender: NSPopUpButton) {
        guard let shortcut = Self.chosen(PanelShortcut.self, in: sender) else { return }
        AppSettings.shared.panelShortcut = shortcut
    }

    @objc private func newNoteShortcutChosen(_ sender: NSPopUpButton) {
        guard let shortcut = Self.chosen(NewNoteShortcut.self, in: sender) else { return }
        AppSettings.shared.newNoteShortcut = shortcut
    }

    /// The first time, it's adopted; not adopted after all, it stays off.
    /// Turned on with sounds on, the cat meows, so you hear its sounds are now the cat's.
    @objc private func catToggled(_ sender: NSButton) {
        guard sender.state == .off || AppSettings.shared.catIsAdopted else { return chooseCat() }
        AppSettings.shared.showsNotesCat = sender.state == .on
        if sender.state == .on { Sounds.play(.allDone) }
    }

    @objc private func chooseCat() {
        guard adoption == nil else { return }
        let settings = AppSettings.shared
        let isFirst = !settings.catIsAdopted
        let adoption = CatAdoption(isFirst: isFirst, coat: settings.catCoat, name: settings.catName) { coat, name in
            settings.catCoat = coat
            settings.catName = name
            settings.catIsAdopted = true
            settings.showsNotesCat = true
            if isFirst { Sounds.play(.allDone) }
        }
        self.adoption = adoption
        adoption.show(on: window) { [weak self] in
            self?.adoption = nil
            // Out of its box already, on the sheet.
            self?.showCat(hops: false)
            self?.refresh()
        }
    }

    /// Turned on, the landing sound plays, so you hear what they're like.
    @objc private func soundsToggled(_ sender: NSButton) {
        AppSettings.shared.playsSounds = sender.state == .on
        Sounds.play(.landed)
    }

    @objc private func stackToggled(_ sender: NSButton) {
        AppSettings.shared.stacksDrops = sender.state == .on
    }

    @objc private func pullDownToggled(_ sender: NSButton) {
        AppSettings.shared.opensOnPullDown = sender.state == .on
    }

    @objc private func chooseFolder() {
        Log.info("Settings: Choose… for Seashell’s folder")
        let panel = FolderLocation.folderPanel()
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            // Once the sheet has gone, or it stays on screen behind what change asks.
            DispatchQueue.main.async { FolderLocation.change(to: url) }
        }
    }

    @objc private func showFolder() {
        NSWorkspace.shared.open(FolderLocation.folders.root)
    }

    @objc private func useDocuments() {
        FolderLocation.change(to: SeashellFolders.defaultParent)
    }

    @objc private func loginToggled(_ sender: NSButton) {
        do {
            try LoginItem.set(sender.state == .on)
        } catch {
            Alerts.showError(sender.state == .on ? "Couldn’t make Seashell open at login" : "Couldn’t stop Seashell opening at login", error)
        }
        refreshLoginItem()
        // macOS may want you to allow it first.
        if LoginItem.needsApproval { LoginItem.openSystemSettings() }
    }

    // MARK: Showing the current settings

    /// Runs again whenever a setting changes, from here, the menu or ⌘+ / ⌘−.
    private func refresh() {
        let settings = AppSettings.shared
        Self.select(settings.theme, in: themePopup)
        Self.select(TextSizeSetting.shared.size, in: textSizePopup)
        Self.select(settings.largeFileLimit, in: largeFilePopup)
        Self.select(settings.shakeSensitivity, in: shakePopup)
        Self.select(settings.panelShortcut, in: shortcutPopup)
        Self.select(settings.newNoteShortcut, in: newNotePopup)
        pullDownCheckbox.state = settings.opensOnPullDown ? .on : .off
        // Ticked while it waits in its box, too.
        catCheckbox.state = settings.showsNotesCat || adoption != nil ? .on : .off
        catButton.isEnabled = settings.showsNotesCat
        showCat(hops: true)
        soundsCheckbox.state = settings.playsSounds ? .on : .off
        stackCheckbox.state = settings.stacksDrops ? .on : .off
        ignoredApps.show(settings.shakeIgnoredApps)
    }

    /// On its page. Not while its sheet is up: it's on there.
    private func showCat(hops: Bool) {
        let settings = AppSettings.shared
        let (coat, name, isOut) = (settings.catCoat, settings.catName, settings.showsNotesCat)
        guard adoption == nil else { return }
        catPortrait.show(coat: coat, name: name, isOut: isOut, hops: hops)
    }

    /// Not observable: macOS owns it, and you can change it in System Settings.
    private func refreshLoginItem() {
        loginCheckbox.state = LoginItem.isOn || LoginItem.needsApproval ? .on : .off
        loginNoteRow?.isHidden = !LoginItem.needsApproval
    }

    // MARK: Building

    private func makeWindow() -> NSWindow {
        let window = SettingsPanelWindow(title: page.title)

        Self.fill(themePopup, with: Theme.allCases, name: \.name, target: self, action: #selector(themeChosen))
        Self.fill(textSizePopup, with: TextSize.allCases, name: \.name, target: self, action: #selector(textSizeChosen))
        Self.fill(largeFilePopup, with: LargeFileLimit.allCases, name: \.name, target: self, action: #selector(largeFileLimitChosen))
        Self.fill(shakePopup, with: ShakeSensitivity.allCases, name: \.name, target: self, action: #selector(shakeChosen))
        Self.fill(shortcutPopup, with: PanelShortcut.allCases, name: \.name, target: self, action: #selector(shortcutChosen))
        Self.fill(newNotePopup, with: NewNoteShortcut.allCases, name: \.name, target: self, action: #selector(newNoteShortcutChosen))
        for (checkbox, action) in [(loginCheckbox, #selector(loginToggled)), (pullDownCheckbox, #selector(pullDownToggled)),
                                  (catCheckbox, #selector(catToggled)), (soundsCheckbox, #selector(soundsToggled)),
                                  (stackCheckbox, #selector(stackToggled))] {
            checkbox.target = self
            checkbox.action = action
        }

        catButton.target = self
        catButton.action = #selector(chooseCat)

        pages = [.general: generalPage(), .opening: openingPage(), .shelves: shelvesPage(), .notes: notesPage()]
        let content = NSViewController()
        content.view = NSView()
        for page in pages.values {
            page.translatesAutoresizingMaskIntoConstraints = false
            content.view.addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: content.view.safeAreaLayoutGuide.topAnchor, constant: 12),
                page.bottomAnchor.constraint(lessThanOrEqualTo: content.view.bottomAnchor, constant: -20),
                page.leadingAnchor.constraint(equalTo: content.view.leadingAnchor, constant: 24),
                page.trailingAnchor.constraint(lessThanOrEqualTo: content.view.trailingAnchor, constant: -24),
            ])
        }

        let split = NSSplitViewController()
        let side = NSSplitViewItem(sidebarWithViewController: sidebar)
        side.minimumThickness = SettingsSidebar.width
        side.maximumThickness = SettingsSidebar.width
        side.canCollapse = false
        split.addSplitViewItem(side)
        split.addSplitViewItem(NSSplitViewItem(viewController: content))

        window.styleMask.insert(.fullSizeContentView)
        // Empty: it puts the page's name over the page, not over the sidebar.
        let toolbar = NSToolbar(identifier: "Settings")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        // No line or shade of its own behind the name: pages don't scroll under it.
        window.titlebarAppearsTransparent = true
        window.contentViewController = split
        // Hidden pages count too, so it never changes size.
        window.setContentSize(split.view.fittingSize)
        window.initialFirstResponder = sidebar.table
        window.delegate = self

        sidebar.select(page)
        for (other, view) in pages { view.isHidden = other != page }
        sidebar.onChoose = { [weak self] in self?.turn(to: $0) }
        observeChanges { [weak self] in self?.refresh() }
        return window
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }

    // MARK: Pages

    private func generalPage() -> NSView {
        // Where Seashell keeps things; it changes only by restarting, so it's
        // filled in once.
        let root = FolderLocation.folders.root
        folderPath.stringValue = FolderLocation.display(root)
        folderPath.toolTip = root.path(percentEncoded: false)
        folderPath.lineBreakMode = .byTruncatingMiddle
        folderPath.widthAnchor.constraint(lessThanOrEqualToConstant: Self.noteWidth).isActive = true
        let documentsButton = NSButton(title: "Use Documents", target: self, action: #selector(useDocuments))
        documentsButton.isHidden = FolderLocation.isInDocuments
        let folderButtons = NSStackView(views: [NSButton(title: "Choose…", target: self, action: #selector(chooseFolder)),
                                                NSButton(title: "Show in Finder", target: self, action: #selector(showFolder)),
                                                documentsButton])
        folderButtons.spacing = 8
        return Self.grid([
            [Self.label("Theme:"), themePopup],
            [Self.label("Text size:"), textSizePopup],
            [Self.empty, Self.note("In the panel: ⌘+ bigger, ⌘− smaller, ⌘0 Medium.")],
            [Self.label("Sounds:"), soundsCheckbox],
            [Self.empty, Self.note("Soft ones when something lands on a shelf or goes to the Trash, when you make a note, and when you tick a to-do (a fuller one for a note’s last). Quiet while the Mac’s interface sound effects are off.")],
            [Self.label("Folder:"), folderPath],
            [Self.empty, folderButtons],
            [Self.empty, Self.note(FolderLocation.isInICloud ? "In iCloud Drive, so your other Macs have it too." : "Not in iCloud Drive, so only this Mac has it.")],
        ], groups: [soundsCheckbox, folderPath])
    }

    private func openingPage() -> NSView {
        let grid = Self.grid([
            [Self.label("Startup:"), loginCheckbox],
            [Self.empty, loginNote],
            [Self.label("Top edge:"), pullDownCheckbox],
            [Self.label("Keyboard shortcut:"), shortcutPopup],
            [Self.empty, Self.note("Opens and closes the panel from any app.")],
            [Self.label("New note shortcut:"), newNotePopup],
            [Self.empty, Self.note("Opens the panel on an empty note, from any app.")],
        ], groups: [pullDownCheckbox, shortcutPopup, newNotePopup])
        loginNoteRow = grid.cell(for: loginNote)?.row
        loginNoteRow?.isHidden = !LoginItem.needsApproval
        return grid
    }

    private func shelvesPage() -> NSView {
        let storageNote = Self.note("Everything in Stash uploads to iCloud and counts against your storage.")
        let grid = Self.grid([
            [Self.label("Ask before stashing:"), largeFilePopup],
            [Self.empty, storageNote],
            [Self.label("Dropping several:"), stackCheckbox],
            [Self.empty, Self.note("Things dropped or pasted at once stay together as one pile. Double-click it to fan it out; right-click ▸ Unstack spreads them on the shelf.")],
            [Self.label("Shake to show the shelf:"), shakePopup],
            [Self.empty, Self.note("Shake while dragging something to drop it; ⌥-shake to grab from Stash.")],
            [Self.label("Ignore shakes in:"), ignoredApps],
        ], groups: [stackCheckbox, shakePopup])
        // The list has no baseline: line its label up with the top of the list.
        let appsRow = grid.cell(for: ignoredApps)?.row
        appsRow?.rowAlignment = .none
        appsRow?.yPlacement = .top
        // Only iCloud counts it against storage.
        grid.cell(for: storageNote)?.row?.isHidden = !FolderLocation.isInICloud
        return grid
    }

    /// The cat where the other pages have their labels.
    private func notesPage() -> NSView {
        let choices = NSStackView(views: [
            catCheckbox, catButton,
            Self.note("Click it to pet it, stroke its back with the pointer, or press and hold beside it for a red dot to chase. While it’s there, Seashell’s sounds are the cat’s."),
        ])
        choices.orientation = .vertical
        choices.alignment = .leading
        choices.spacing = 8
        let page = NSView()
        for view in [catPortrait, choices] {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
        }
        // Only as tall as the taller of the two.
        let snug = page.heightAnchor.constraint(equalToConstant: 0)
        snug.priority = .defaultLow
        snug.isActive = true
        NSLayoutConstraint.activate([
            // Room for its hearts, and its ears when it hops.
            catPortrait.topAnchor.constraint(equalTo: page.topAnchor, constant: 8),
            catPortrait.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            catPortrait.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor),
            choices.topAnchor.constraint(equalTo: page.topAnchor),
            choices.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: Self.labelWidth + Self.columnSpacing),
            choices.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            choices.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor),
        ])
        return page
    }

    /// As wide as the longest label on any page, so what you set stays in one
    /// column from page to page.
    private static let labelWidth = ceil(label("Shake to show the shelf:").intrinsicContentSize.width)
    private static let columnSpacing: CGFloat = 8
    private static let noteWidth: CGFloat = 280
    private static var empty: NSView { NSGridCell.emptyContentView }

    /// Labels on the left, what they're for on the right, and a little more
    /// room above each view in `groups`.
    private static func grid(_ rows: [[NSView]], groups: [NSView]) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = columnSpacing
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = labelWidth
        for first in groups { grid.cell(for: first)?.row?.topPadding = 8 }
        return grid
    }

    private static func label(_ text: String) -> NSTextField {
        NSTextField(labelWithString: text)
    }

    private static func note(_ text: String) -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = noteWidth
        return note
    }

    private static func fill<Choice: RawRepresentable>(_ popup: NSPopUpButton, with choices: [Choice], name: (Choice) -> String,
                                                        target: AnyObject, action: Selector) where Choice.RawValue == String {
        popup.removeAllItems()
        for choice in choices {
            popup.addItem(withTitle: name(choice))
            popup.lastItem?.representedObject = choice.rawValue
        }
        popup.target = target
        popup.action = action
    }

    private static func select<Choice: RawRepresentable>(_ choice: Choice, in popup: NSPopUpButton) where Choice.RawValue == String {
        popup.selectItem(at: popup.indexOfItem(withRepresentedObject: choice.rawValue))
    }

    private static func chosen<Choice: RawRepresentable>(_ type: Choice.Type, in popup: NSPopUpButton) -> Choice? where Choice.RawValue == String {
        guard let raw = popup.selectedItem?.representedObject as? String else { return nil }
        return Choice(rawValue: raw)
    }
}

/// A menu bar app has no menu with ⌘W, so the window handles it, and Esc too.
/// Settings and Tips: an ordinary titled window that, like the pull-down panel,
/// takes the keyboard without making Seashell the active app. Other apps'
/// windows go over it as usual.
final class SettingsPanelWindow: NSPanel {
    init(title: String) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        level = .normal
        isFloatingPanel = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        performClose(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.shortcutKey == "w" {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The apps in which shakes are ignored: a short list with + and − below it.
@MainActor
final class IgnoredAppsView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let buttons = NSSegmentedControl(images: [NSImage(systemSymbolName: "plus", accessibilityDescription: "Add an app")!,
                                                      NSImage(systemSymbolName: "minus", accessibilityDescription: "Remove the app")!],
                                             trackingMode: .momentary, target: nil, action: nil)
    private let placeholder = NSTextField(wrappingLabelWithString: "None yet. The menu bar menu can add the app you’re in.")
    private var ids: [String] = []

    init() {
        super.init(frame: .zero)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 24
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        buttons.target = self
        buttons.action = #selector(buttonClicked)
        buttons.setEnabled(false, forSegment: 1)
        placeholder.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        placeholder.textColor = .tertiaryLabelColor
        placeholder.alignment = .center
        for view in [scroll, buttons, placeholder] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 280),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 80),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor),
            placeholder.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            placeholder.leadingAnchor.constraint(equalTo: scroll.leadingAnchor, constant: 16),
            placeholder.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ ids: [String]) {
        guard ids != self.ids else { return }
        self.ids = ids
        table.reloadData()
        placeholder.isHidden = !ids.isEmpty
        buttons.setEnabled(table.selectedRow >= 0, forSegment: 1)
    }

    @objc private func buttonClicked() {
        if buttons.selectedSegment == 0 {
            chooseApps()
        } else if ids.indices.contains(table.selectedRow) {
            AppSettings.shared.setShakesIgnored(false, in: ids[table.selectedRow])
        }
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Ignore Shakes"
        panel.message = "Choose apps where shaking the pointer shouldn’t open Seashell’s shelves."
        let add: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            for id in panel.urls.compactMap({ Bundle(url: $0)?.bundleIdentifier }) {
                AppSettings.shared.setShakesIgnored(true, in: id)
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: add) } else { add(panel.runModal()) }
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { ids.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let (name, icon) = Self.appInfo(ids[row])
        let cell = NSTableCellView()
        let image = NSImageView(image: icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!)
        let label = NSTextField(labelWithString: name)
        label.lineBreakMode = .byTruncatingTail
        for view in [image, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 18),
            image.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        cell.toolTip = ids[row]
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        buttons.setEnabled(table.selectedRow >= 0, forSegment: 1)
    }

    /// Its name and icon, or just the bundle ID if it isn't on this Mac.
    private static func appInfo(_ id: String) -> (String, NSImage?) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return (id, nil) }
        let path = url.path(percentEncoded: false)
        var name = FileManager.default.displayName(atPath: path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return (name, NSWorkspace.shared.icon(forFile: path))
    }
}
