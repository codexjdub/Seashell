import AppKit
import Observation
import SeashellCore

/// Stash inside the pull-down panel: shelf tabs across the top, the shelf's
/// items in a grid below. Follows the store, so changes from Finder or another
/// Mac show up live.
@MainActor
final class StashPanelController: NSViewController {
    let grid = StashGridView()
    /// Called when items dragged out of the grid were taken by a drop, with
    /// where it happened (screen coordinates).
    var onDraggedOut: ((NSPoint) -> Void)?
    /// Something was dropped onto a shelf here (from another app, or moved
    /// from the grid onto a tab), for the notes cat to nod at.
    var onShelfDrop: (() -> Void)?
    /// Items started being dragged out of the grid, for the notes cat to wave
    /// at once they leave the panel.
    var onDragOutBegan: (() -> Void)?
    /// A tab dragged out of the panel: that shelf, and where it was let go.
    var onTearOff: ((Shelf, NSPoint) -> Void)?
    /// A shelf renamed, here or in Finder: its old and new names.
    var onRenamed: ((String, String) -> Void)?

    private let store: StashStore
    private let mover: FileMover
    private let dropper: StashDropper
    private let preview = PreviewWindow()
    /// Shelf tabs and the + button, wrapping onto more rows when they don't fit.
    private let tabs = FlowView()
    private let layout = NSCollectionViewFlowLayout()
    private let emptyLabel = PassThroughLabel(labelWithString: "Drop files here, or shake while dragging.")
    private var currentShelfName = SeashellFolders.defaultShelfName
    /// The shown shelf was renamed since the grid was last refreshed.
    private var currentShelfRenamed = false
    private var items: [StashItem] = []
    /// The items in the current drag out of the grid. Text and links go on the
    /// pasteboard as content, not file URLs, so moving to a tab needs these.
    private var draggedURLs: [URL] = []

    init(store: StashStore, mover: FileMover, dropper: StashDropper) {
        self.store = store
        self.mover = mover
        self.dropper = dropper
        super.init(nibName: nil, bundle: nil)
        // Renamed here, in Finder or on another Mac.
        store.onShelfRenamed = { [weak self] old, new in self?.shelfRenamed(from: old, to: new) }
    }

    /// The panel stays on a renamed shelf, with the same items selected, and
    /// its tear-off follows.
    private func shelfRenamed(from old: String, to new: String) {
        if currentShelfName == old {
            currentShelfName = new
            currentShelfRenamed = true
        }
        onRenamed?(old, new)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var currentShelf: Shelf? {
        store.shelves.first { $0.name == currentShelfName }
    }

    // MARK: Layout

    override func loadView() {
        let root = NSView()

        tabs.spacing = 6
        let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New shelf")!,
                           target: self, action: #selector(addShelf))
        add.bezelStyle = .accessoryBarAction
        add.toolTip = "New shelf"
        tabs.views = [add]
        let header = tabs

        layout.itemSize = StashItemCell.tileSize
        layout.minimumInteritemSpacing = 6
        layout.minimumLineSpacing = 6
        layout.sectionInset = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
        grid.register(StashItemCell.self, forItemWithIdentifier: StashItemCell.identifier)
        grid.dataSource = self
        grid.delegate = self
        grid.registerForDraggedTypes(StashDropper.acceptedTypes)
        // Out to other apps: a copy, the item stays. Within Seashell: onto a tab to
        // move it, or onto the notes list, which takes a copy of its text.
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        grid.onOpen = { [weak self] in self?.openSelection() }
        grid.onDelete = { [weak self] in self?.deleteSelection() }
        grid.contextMenu = { [weak self] in self?.itemMenu() }
        grid.onTogglePreview = { [weak self] in self?.togglePreview() }
        grid.onCopy = { [weak self] in self.map { ItemActions.copy($0.selectedItems) } }
        grid.onPaste = { [weak self] in self?.pasteIntoShelf() }
        grid.onUndo = { [weak self] in self?.undo() }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        emptyLabel.textColor = .secondaryLabelColor

        for subview in [header, scroll, emptyLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }
        // Rows as tall as Notes' header, so the first row and Notes' header
        // sit on one center line.
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        view = root
        observeChanges { [weak self] in self?.refresh() }
        observeChanges { [weak self] in self?.applyTextSize() }
    }

    /// Re-sizes text, tiles and tabs. Reads the text size, so it runs again when that changes.
    private func applyTextSize() {
        _ = TextSizeSetting.shared.size
        emptyLabel.font = UIScale.font(14)
        tabs.rowHeight = UIScale.pt(28)
        tabButtons.forEach { $0.font = UIScale.font(13) }
        tabs.needsLayout = true
        layout.itemSize = StashItemCell.tileSize
        layout.invalidateLayout()
        grid.reloadData()
    }

    func willHide() {
        closePreview()
    }

    // MARK: Preview

    private func togglePreview() {
        if preview.isShowing {
            closePreview()
            return
        }
        guard let item = selectedItems.first, let window = grid.window, let screen = window.screen else { return }
        note("preview of \(item.name)")
        preview.show(item.url, below: window, in: screen.visibleFrame)
    }

    /// Closes the preview if it's open; true if it was.
    @discardableResult
    func closePreview() -> Bool {
        guard preview.isShowing else { return false }
        note("preview closed")
        preview.hide()
        return true
    }

    /// An open preview follows the selection, e.g. with the arrow keys.
    private func previewFollowsSelection() {
        guard preview.isShowing else { return }
        if let item = selectedItems.first {
            preview.update(item.url)
        } else {
            closePreview()
        }
    }

    // MARK: Following the store

    /// Re-reads shelves and items from the store. Reading them inside
    /// `observeChanges` is what makes this run again when they change.
    private func refresh() {
        let shelves = store.shelves
        if !shelves.contains(where: { $0.name == currentShelfName }) {
            currentShelfName = SeashellFolders.defaultShelfName
        }
        updateTabs(for: shelves)

        let newItems = currentShelf.map { store.items(in: $0) } ?? []
        emptyLabel.isHidden = !newItems.isEmpty
        let renamed = currentShelfRenamed
        currentShelfRenamed = false
        guard newItems != items else { return }
        let old = items
        items = newItems
        grid.reload(showing: items, after: old, byName: renamed)
    }

    /// Shows the shelf called `name`, if there is one.
    func select(shelfNamed name: String) {
        guard store.shelves.contains(where: { $0.name == name }) else { return }
        show(shelfNamed: name)
    }

    private func show(shelfNamed name: String) {
        currentShelfName = name
        items = []
        grid.reloadData()
        refresh()
    }

    // MARK: Tabs

    private var tabButtons: [ShelfTabButton] {
        tabs.views.compactMap { $0 as? ShelfTabButton }
    }

    /// Rebuilds the tabs only when the shelves changed, so a drag hovering over
    /// a tab isn't interrupted by unrelated refreshes.
    private func updateTabs(for shelves: [Shelf]) {
        if tabButtons.map(\.shelf) != shelves {
            var buttons: [ShelfTabButton] = []
            for shelf in shelves {
                let button = ShelfTabButton(shelf: shelf, target: self, action: #selector(tabClicked))
                button.font = UIScale.font(13)
                button.operation = { [weak self] info in self?.dropOperation(info, onto: shelf) ?? [] }
                button.onDrop = { [weak self] info in self?.drop(info, onto: shelf) ?? false }
                button.onReorder = { [weak self] name, after in self?.moveShelf(named: name, nextTo: shelf, after: after) }
                button.onTearOff = { [weak self] point in
                    self?.note("tab “\(shelf.name)” torn off")
                    self?.onTearOff?(shelf, point)
                }
                button.menu = shelf.isDefault ? nil : tabMenu(for: shelf)
                buttons.append(button)
            }
            // The + button stays last.
            tabs.views = buttons + tabs.views.filter { !($0 is ShelfTabButton) }
        }
        for button in tabButtons {
            button.state = button.shelf.name == currentShelfName ? .on : .off
        }
    }

    /// A tab dragged onto another goes just before or after it. Main stays first.
    private func moveShelf(named name: String, nextTo target: Shelf, after: Bool) {
        guard name != target.name, let dragged = store.shelves.first(where: { $0.name == name }) else { return }
        let others = store.shelves.filter { !$0.isDefault && $0.name != name }.map(\.name)
        let index = target.isDefault ? 0 : (others.firstIndex(of: target.name).map { after ? $0 + 1 : $0 } ?? others.count)
        note("tab “\(name)” moved \(after ? "after" : "before") “\(target.name)”")
        do {
            try store.library.moveShelf(dragged, to: index)
            store.reloadShelves()
        } catch {
            Alerts.showError("Couldn’t move “\(name)”", error)
        }
    }

    @objc private func tabClicked(_ sender: ShelfTabButton) {
        note("tab “\(sender.shelf.name)” clicked")
        show(shelfNamed: sender.shelf.name)
    }

    private func tabMenu(for shelf: Shelf) -> NSMenu {
        let menu = NSMenu()
        let rename = menu.addItem(withTitle: "Rename…", action: #selector(renameShelf), keyEquivalent: "")
        let delete = menu.addItem(withTitle: "Delete…", action: #selector(deleteShelf), keyEquivalent: "")
        for item in [rename, delete] {
            item.target = self
            item.representedObject = shelf.name
        }
        return menu
    }

    @objc private func addShelf() {
        note("+ clicked")
        guard let name = Alerts.askForName("New shelf", confirm: "Create") else { return note("new shelf cancelled") }
        do {
            let shelf = try store.library.createShelf(named: name)
            store.reloadShelves()
            show(shelfNamed: shelf.name)
        } catch {
            Alerts.showError("Couldn’t create the shelf", error)
        }
    }

    @objc private func renameShelf(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let shelf = store.shelves.first(where: { $0.name == name }) else { return }
        note("Rename… chosen for “\(name)”")
        guard let newName = Alerts.askForName("Rename “\(name)”", initial: name, confirm: "Rename"), newName != name else {
            return note("rename cancelled")
        }
        do {
            try store.renameShelf(shelf, to: newName)  // the store reports it, as for one renamed in Finder
        } catch {
            Alerts.showError("Couldn’t rename “\(name)”", error)
        }
    }

    @objc private func deleteShelf(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let shelf = store.shelves.first(where: { $0.name == name }) else { return }
        note("Delete… chosen for “\(name)”")
        let count = store.items(in: shelf).count
        if count > 0, !Alerts.confirm("Move “\(name)” to the Trash?",
                                      detail: "Its \(count) \(count == 1 ? "item goes" : "items go") with it.",
                                      confirm: "Move to Trash") {
            return note("delete cancelled")
        }
        do {
            try store.library.deleteShelf(shelf)
            store.reloadShelves()
        } catch {
            Alerts.showError("Couldn’t delete “\(name)”", error)
        }
    }

    // MARK: Dropping onto a tab

    private func dropOperation(_ info: any NSDraggingInfo, onto shelf: Shelf) -> NSDragOperation {
        if info.draggingSource is StashGridView {
            return shelf.name == currentShelfName ? [] : .move
        }
        return StashDropper.operation(for: info)
    }

    private func drop(_ info: any NSDraggingInfo, onto shelf: Shelf) -> Bool {
        guard info.draggingSource is StashGridView else {
            note("drop from another app onto tab “\(shelf.name)”")
            let accepted = dropper.accept(info, into: shelf.url)
            if accepted { onShelfDrop?() }
            return accepted
        }
        let urls = draggedURLs
        note("\(count(urls.count)) dragged from the grid onto tab “\(shelf.name)”")
        move(urls, to: shelf.url)
        if !urls.isEmpty {
            SealView.react(.catchDrop, in: view.window)
            onShelfDrop?()
        }
        return !urls.isEmpty
    }

    /// Moves items onto another shelf, as one step for ⌘Z.
    private func move(_ urls: [URL], to destination: URL) {
        guard !urls.isEmpty else { return }
        let mover = self.mover
        let step = dropper.history.begin()
        step.expect()
        Task {
            defer { step.landed() }
            let results = await Task.detached { mover.move(urls, toShelf: destination) }.value
            for (url, result) in zip(urls, results) {
                switch result {
                case .success(let moved): step.record(.movedBetweenShelves(moved, from: url))
                case .failure(let error): Alerts.showError("Couldn’t move “\(url.lastPathComponent)”", error)
                }
            }
            store.reload(around: urls + [destination])
        }
    }

    // MARK: Item actions

    private var selectedItems: [StashItem] {
        grid.selectionIndexPaths.sorted().compactMap { items.indices.contains($0.item) ? items[$0.item] : nil }
    }

    private func itemMenu() -> NSMenu {
        let selection = selectedItems
        note("right-click menu for \(count(selection.count))")
        return ItemActions.menu(for: selection, note: { [weak self] in self?.note($0) }, ItemActions.MenuHandlers(
            open: { [weak self] in self?.openSelection() },
            quickLook: { [weak self] in self?.togglePreview() },
            paste: { [weak self] in self?.pasteIntoShelf() },
            rename: { [weak self] item in
                guard let self else { return }
                note("Rename… \(item.name)")
                ItemActions.rename(item, with: mover)
                store.reload(around: [item.url])
            },
            putBack: { [weak self] items in self?.perform("put back", items) { $0.putBack($1) } },
            moveToTrash: { [weak self] items in self?.perform("move to the Trash", items) { $0.delete($1) } }))
    }

    private func openSelection() {
        note("Open \(count(selectedItems.count))")
        selectedItems.forEach { NSWorkspace.shared.open($0.url) }
    }

    private func pasteIntoShelf() {
        guard let shelf = currentShelf else { return }
        note("Paste into “\(shelf.name)”")
        if dropper.paste(into: shelf.url) {
            SealView.react(.catchDrop, in: view.window)
        } else {
            NSSound.beep()
        }
    }

    /// ⌘Z: the latest drop, paste or move between shelves goes back.
    private func undo() {
        note("Undo")
        Task {
            if await dropper.undoLast() {
                store.reload(around: nil)
            } else {
                NSSound.beep()
                SealView.react(.shake, in: view.window)
            }
        }
    }

    private func deleteSelection() {
        perform("move to the Trash", selectedItems) { $0.delete($1) }
    }

    private func note(_ message: String) {
        Log.info("Panel: \(message)")
    }

    private func count(_ n: Int) -> String {
        "\(n) \(n == 1 ? "item" : "items")"
    }

    /// Notes it in the log, then runs a file operation on `items` (see ItemActions.perform).
    private func perform<T: Sendable>(_ verb: String, _ items: [StashItem],
                                      _ operation: @escaping @Sendable (FileMover, [URL]) -> [Result<T, any Error>]) {
        guard !items.isEmpty else { return }
        note("\(verb): \(count(items.count))")
        ItemActions.perform(verb, items.map(\.url), with: mover, store: store, operation)
    }
}

// MARK: Grid data and drops

extension StashPanelController: NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: StashItemCell.identifier, for: indexPath)
        (cell as? StashItemCell)?.configure(with: items[indexPath.item], thumbnails: .shared,
                                                scale: collectionView.window?.backingScaleFactor ?? 2)
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    // Dragging out

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        true
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        DragOut.writer(for: items[indexPath.item])
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        draggedURLs = indexPaths.sorted().map { items[$0.item].url }
        let kinds = indexPaths.sorted().map { "\(items[$0.item].kind)" }.joined(separator: ", ")
        note("dragging out \(count(indexPaths.count)) (\(kinds))")
        ItemActions.startDownloading(indexPaths.map { items[$0.item] })
        onDragOutBegan?()
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        draggedURLs = []
        let how = [(NSDragOperation.copy, "copy"), (.move, "move"), (.link, "link"), (.generic, "generic")]
            .filter { operation.contains($0.0) }.map(\.1).joined(separator: "+")
        note(operation.isEmpty ? "drag out ended: not taken (cancelled or refused)" : "drag out ended: taken as \(how)")
        if !operation.isEmpty { onDraggedOut?(screenPoint) }
    }

    // Dropping in from elsewhere

    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: any NSDraggingInfo,
                        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        dropOperation.pointee = .before
        return StashDropper.operation(for: draggingInfo)
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: any NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let shelf = currentShelf else { return false }
        note("drop from another app into “\(shelf.name)”")
        let accepted = dropper.accept(draggingInfo, into: shelf.url)
        if accepted { onShelfDrop?() }
        return accepted
    }
}

/// The selected tab stays blue when the panel doesn't have the keyboard
/// (pinned or taken out, with another app in front), where AppKit draws it
/// grey like every other tab. With the keyboard, AppKit draws it as usual.
final class SelectedStaysBlueCell: NSButtonCell {
    private func drawsOwnSelection(in controlView: NSView) -> Bool {
        state == .on && controlView.window?.isKeyWindow != true
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {
        guard drawsOwnSelection(in: controlView) else { return super.drawBezel(withFrame: frame, in: controlView) }
        // Where AppKit draws the accessory bar's selected bezel.
        let bezel = frame.insetBy(dx: 1, dy: 2)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bezel, xRadius: bezel.height / 4, yRadius: bezel.height / 4).fill()
    }

    override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
        guard drawsOwnSelection(in: controlView) else { return super.drawTitle(title, withFrame: frame, in: controlView) }
        let white = NSMutableAttributedString(attributedString: title)
        white.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: white.length))
        return super.drawTitle(white, withFrame: frame, in: controlView)
    }
}

/// A shelf tab: click to show it; drop files or text on it to stash there, or
/// items from the grid to move them there. Dragging the tab onto another tab
/// reorders the shelves (all but Main, which stays first); dragging it out of
/// the panel tears the shelf off into its own window.
@MainActor
final class ShelfTabButton: NSButton, NSDraggingSource {
    /// What a dragged tab carries: its shelf's name. Only Seashell reads it.
    static let shelfType = NSPasteboard.PasteboardType("io.github.codexjdub.seashell.shelf")

    let shelf: Shelf
    var operation: ((any NSDraggingInfo) -> NSDragOperation)?
    var onDrop: ((any NSDraggingInfo) -> Bool)?
    /// A tab dropped here: its shelf's name, and whether it goes after this tab.
    var onReorder: ((_ name: String, _ after: Bool) -> Void)?
    /// This tab dropped outside the panel: where, on screen.
    var onTearOff: ((NSPoint) -> Void)?
    /// Where a dragged tab would land: true after this one, false before it.
    private var insertAfter: Bool? {
        didSet { needsDisplay = true }
    }

    init(shelf: Shelf, target: AnyObject, action: Selector) {
        self.shelf = shelf
        super.init(frame: .zero)
        cell = SelectedStaysBlueCell(textCell: shelf.name)
        title = shelf.name
        self.target = target
        self.action = action
        setButtonType(.pushOnPushOff)
        bezelStyle = .accessoryBar
        registerForDraggedTypes(StashDropper.acceptedTypes + [Self.shelfType])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Dragging the tab

    /// A click selects the tab; moving a few points first drags it instead.
    override func mouseDown(with event: NSEvent) {
        // Control-click still opens the tab's menu.
        guard !event.modifierFlags.contains(.control), let window else { return super.mouseDown(with: event) }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                sendAction(action, to: target)
                return
            }
            if hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 {
                beginDraggingTab(with: event)
                return
            }
        }
    }

    private func beginDraggingTab(with event: NSEvent) {
        let item = NSPasteboardItem()
        item.setString(shelf.name, forType: Self.shelfType)
        let dragged = NSDraggingItem(pasteboardWriter: item)
        let snapshot = NSImage(size: bounds.size)
        if let rep = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: rep)
            snapshot.addRepresentation(rep)
        }
        dragged.setDraggingFrame(bounds, contents: snapshot)
        beginDraggingSession(with: [dragged], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        // Let go outside the panel, it becomes a window there: no sliding back.
        session.animatesToStartingPositionsOnCancelOrFail = false
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard operation.isEmpty, let window, !window.frame.contains(screenPoint) else { return }
        onTearOff?(screenPoint)
    }

    // MARK: Drops

    private static func draggedShelf(_ info: any NSDraggingInfo) -> String? {
        info.draggingPasteboard.string(forType: shelfType)
    }

    /// Nothing goes before Main.
    /// Main can be dragged out to tear it off, but not reordered.
    private func reorder(_ info: any NSDraggingInfo, name: String) -> NSDragOperation {
        guard name != shelf.name, name != SeashellFolders.defaultShelfName else {
            insertAfter = nil
            return []
        }
        insertAfter = shelf.isDefault || convert(info.draggingLocation, from: nil).x > bounds.midX
        return .move
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let name = Self.draggedShelf(sender) { return reorder(sender, name: name) }
        let result = operation?(sender) ?? []
        isHighlighted = !result.isEmpty
        return result
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if let name = Self.draggedShelf(sender) { return reorder(sender, name: name) }
        return operation?(sender) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        isHighlighted = false
        insertAfter = nil
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        isHighlighted = false
        if let name = Self.draggedShelf(sender) {
            defer { insertAfter = nil }
            guard let after = insertAfter else { return false }
            onReorder?(name, after)
            return true
        }
        return onDrop?(sender) ?? false
    }

    /// A line on the side where a dragged tab would land.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let insertAfter else { return }
        NSColor.controlAccentColor.setFill()
        NSRect(x: insertAfter ? bounds.maxX - 2 : 0, y: 2, width: 2, height: bounds.height - 4).fill()
    }
}

/// A label that lets clicks and drags through to whatever is underneath.
final class PassThroughLabel: NSTextField {
    /// What VoiceOver reads, when it isn't what's shown (a name broken over two lines).
    var spokenText: String?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityValue() -> String? {
        spokenText ?? super.accessibilityValue()
    }
}

/// Runs `apply` now, and again whenever an @Observable value it read changes.
@MainActor
func observeChanges(_ apply: @escaping @MainActor @Sendable () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in observeChanges(apply) }
    }
}
