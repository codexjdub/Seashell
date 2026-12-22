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
    /// An empty shelf: the shell from the panel's edge, faded, above a hint
    /// that changes each time an empty shelf comes into view.
    private let emptyLabel = PassThroughLabel(wrappingLabelWithString: "")
    private let emptyShell = PassThroughImageView()
    private var emptyShellSize: [NSLayoutConstraint] = []
    private var hints = EmptyShelfHints()
    /// A hint has been shown, so the next empty shelf in view gets the next one.
    private var shownHint = false
    private let undoPill = UndoPill()
    private var currentShelfName = SeashellFolders.defaultShelfName
    /// The shown shelf was renamed since the grid was last refreshed.
    private var currentShelfRenamed = false
    /// Another shelf is being shown: its tiles don't spring in.
    private var isSwitchingShelf = false
    /// What the grid shows: the shelf's items, with the piles in `openStacks` fanned out.
    private var items: [StashItem] = []
    /// The shelf's items, as the store has them.
    private var shelfItems: [StashItem] = []
    /// Piles fanned out in place, until they're gathered again, the shelf
    /// changes or the panel closes.
    private var openStacks: Set<URL> = []
    /// The names of the current shelf's items that are new (not yet seen in
    /// the panel): they get a pearl.
    private var arrivedHere: Set<String> = []
    /// What's new that the panel has shown since it opened, by shelf: seen
    /// once it closes. Other shelves' new items stay new, their tabs with a pearl.
    private var seenWhileOpen: [String: Set<String>] = [:]
    /// The items in the current drag out of the grid. Text and links go on the
    /// pasteboard as content, not file URLs, so moving to a tab needs these.
    private var draggedURLs: [URL] = []
    /// The shelf a drag out of the grid started on: a tab can spring open
    /// mid-drag, and dropped into the shelf it opened, the items move there.
    private var dragStartShelf: String?
    /// A tab being renamed in place: the field over it, and its shelf.
    private var renaming: (field: NSTextField, shelf: Shelf)?
    private var renameResignObserver: (any NSObjectProtocol)?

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
        if let seen = seenWhileOpen.removeValue(forKey: old) { seenWhileOpen[new, default: []].formUnion(seen) }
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
        grid.showsCopies = true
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
        grid.onCopy = { [weak self] in self?.copySelection() }
        grid.onPaste = { [weak self] in self?.pasteIntoShelf() }
        grid.onUndo = { [weak self] in self?.undo() }
        grid.pileAt = { [weak self] url in self?.items.first { $0.url == url && $0.isStack } }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.maximumNumberOfLines = 2
        emptyLabel.stringValue = hints.current
        emptyShell.image = Seal.picture
        emptyShell.imageScaling = .scaleProportionallyUpOrDown
        emptyShell.alphaValue = 0.3
        emptyShell.setAccessibilityElement(false)
        emptyShellSize = [emptyShell.widthAnchor.constraint(equalToConstant: UIScale.pt(48)),
                          emptyShell.heightAnchor.constraint(equalToConstant: UIScale.pt(48))]

        for subview in [header, scroll, emptyShell, emptyLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }
        undoPill.place(in: root, over: scroll, inset: 10)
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
            // The shell and the hint together, centered.
            emptyShell.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyShell.bottomAnchor.constraint(equalTo: scroll.centerYAnchor, constant: 4),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.topAnchor.constraint(equalTo: emptyShell.bottomAnchor, constant: 6),
        ] + emptyShellSize)
        view = root
        observeChanges { [weak self] in self?.refresh() }
        observeChanges { [weak self] in self?.applyTextSize() }
    }

    /// Re-sizes text, tiles and tabs. Reads the text size, so it runs again when that changes.
    private func applyTextSize() {
        _ = TextSizeSetting.shared.size
        emptyLabel.font = UIScale.font(14)
        emptyShellSize.forEach { $0.constant = UIScale.pt(48) }
        tabs.rowHeight = UIScale.pt(28)
        tabButtons.forEach { $0.font = UIScale.font(13) }
        tabs.needsLayout = true
        layout.itemSize = StashItemCell.tileSize
        layout.invalidateLayout()
        grid.reloadData()
    }

    /// The panel is opening: pearls on what's new (on tiles and other
    /// shelves' tabs) grow in once it's down, and an empty shelf shows its next hint.
    func willShow() {
        if items.isEmpty { emptyShelfCameIntoView() }
        seenWhileOpen = [:]
        if !arrivedHere.isEmpty { seenWhileOpen[currentShelfName] = arrivedHere }
        updateTabs(for: store.shelves, animated: false)
        let tabs = tabButtons.filter(\.showsNews)
        guard !arrivedHere.isEmpty || !tabs.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            grid.visibleItems().forEach { ($0 as? StashItemCell)?.popPearl() }
            tabs.forEach { $0.popPearl() }
        }
    }

    /// A long hint wraps rather than running past a narrow shelf.
    override func viewDidLayout() {
        super.viewDidLayout()
        let width = max(120, (grid.enclosingScrollView?.frame.width ?? 300) - 40)
        if emptyLabel.preferredMaxLayoutWidth != width { emptyLabel.preferredMaxLayoutWidth = width }
    }

    func willHide() {
        endRenaming(keep: true)
        closePreview(animated: false)
        gatherStacks(animated: false)
        undoPill.hide(animated: false)
        let seen = seenWhileOpen
        seenWhileOpen = [:]
        store.markArrivalsSeen(seen)
    }

    /// Each time an empty shelf comes into view, a new hint (the first one, the first time).
    private func emptyShelfCameIntoView() {
        if shownHint { hints.advance() }
        shownHint = true
        emptyLabel.stringValue = hints.current
    }

    // MARK: Preview

    private func togglePreview() {
        if preview.isShowing {
            closePreview()
            return
        }
        // A pile: fanned out, with its first item previewed.
        if let pile = selectedItems.first, pile.isStack {
            if !openStacks.contains(pile.url) { toggle([pile]) }
            guard let first = pile.contents.first, let index = items.firstIndex(where: { $0.url == first.url }) else { return }
            grid.deselectAll(nil)
            grid.selectItems(at: [IndexPath(item: index, section: grid.itemSection)], scrollPosition: .nearestHorizontalEdge)
        }
        guard let item = selectedItems.first, let window = grid.window, let screen = window.screen else { return }
        note("preview of \(item.name)")
        preview.show(item.url, below: window, in: screen.visibleFrame, from: tileRect(for: item.url))
    }

    /// Closes the preview if it's open; true if it was. Animated, it shrinks
    /// back into its item's tile, or fades if the tile is gone.
    @discardableResult
    func closePreview(animated: Bool = true) -> Bool {
        guard preview.isShowing else { return false }
        note("preview closed")
        if animated {
            preview.close(into: preview.url.flatMap(tileRect(for:)))
        } else {
            preview.hide()
        }
        return true
    }

    /// Where the tile for the item at `url` is on screen, if it's in view.
    private func tileRect(for url: URL) -> NSRect? {
        items.firstIndex { $0.url == url }.flatMap(grid.screenRect(ofItemAt:))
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
        let arrived = store.arrivals[currentShelfName] ?? []
        // Shown in the open panel: seen, once it closes.
        if view.window?.isVisible == true, !arrived.isEmpty { seenWhileOpen[currentShelfName, default: []].formUnion(arrived) }
        updateTabs(for: shelves)

        shelfItems = currentShelf.map { store.items(in: $0) } ?? []
        openStacks = openStacks.filter { open in shelfItems.contains { $0.url == open && $0.isStack } }
        let newItems = Stacks.tiles(shelfItems, open: openStacks)
        // What's still copying in (read here, so it follows them too), into a stack too.
        let copiesCameOrWent = grid.updateCopies(into: currentShelfName, apartFrom: newItems + shelfItems.flatMap(\.contents))
        let empty = newItems.isEmpty && grid.copies.isEmpty
        if empty, emptyLabel.isHidden, view.window?.isVisible == true { emptyShelfCameIntoView() }
        emptyLabel.isHidden = !empty
        emptyShell.isHidden = !empty
        let renamed = currentShelfRenamed
        currentShelfRenamed = false
        guard newItems != items else {
            if copiesCameOrWent { grid.reloadCopies() }
            // Only what's new changed: the pearls, on the tiles as they are.
            if arrived != arrivedHere {
                arrivedHere = arrived
                for case let cell as StashItemCell in grid.visibleItems() {
                    guard let index = grid.indexPath(for: cell)?.item, items.indices.contains(index) else { continue }
                    cell.isNew = isNew(items[index])
                }
            }
            return
        }
        let old = items
        items = newItems
        arrivedHere = arrived
        grid.reload(showing: items, after: old, byName: renamed, landing: !isSwitchingShelf)
    }

    /// Shows the shelf called `name`, if there is one.
    func select(shelfNamed name: String) {
        guard store.shelves.contains(where: { $0.name == name }) else { return }
        show(shelfNamed: name)
    }

    private func show(shelfNamed name: String) {
        let names = store.shelves.map(\.name)
        let forward = (names.firstIndex(of: name) ?? 0) > (names.firstIndex(of: currentShelfName) ?? 0)
        let leaving = name != currentShelfName && view.window?.isVisible == true && !Motion.isReduced ? pictureOfShelf() : nil
        // Another shelf: the last one's empty state goes, so an empty one
        // coming into view gets the next hint. The same one again keeps its hint.
        if name != currentShelfName {
            emptyLabel.isHidden = true
            emptyShell.isHidden = true
        }
        currentShelfName = name
        items = []
        openStacks = []
        grid.reloadData()
        isSwitchingShelf = true
        refresh()
        isSwitchingShelf = false
        if let leaving { slideIn(replacing: leaving, forward: forward) }
    }

    // MARK: Sliding between shelves

    /// What the shelf shows now (its tiles, or its empty shell and hint), as
    /// a picture, to slide away as the next shelf slides in.
    private func pictureOfShelf() -> (image: CGImage, frame: NSRect)? {
        guard let scroll = grid.enclosingScrollView, let layer = view.layer, let window = view.window,
              scroll.frame.width >= 1, scroll.frame.height >= 1 else { return nil }
        let frame = scroll.frame
        let scale = window.backingScaleFactor
        guard let context = CGContext(data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -frame.minX, y: view.isFlipped ? frame.maxY : -frame.minY)
        if view.isFlipped { context.scaleBy(x: 1, y: -1) }
        layer.render(in: context)
        return context.makeImage().map { ($0, frame) }
    }

    /// Shelves side by side: the one that was showing slides away from the
    /// tab you picked and fades, as the new one slides in from that side
    /// (from the right for a tab further along), in a quarter of a second.
    private func slideIn(replacing leaving: (image: CGImage, frame: NSRect), forward: Bool) {
        let distance = min(48, leaving.frame.width * 0.12) * (forward ? 1 : -1)
        let curve = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.4, 1)
        let duration: CFTimeInterval = 0.26
        func slide(_ layer: CALayer, from: CGFloat, to: CGFloat, fading: (from: Float, to: Float)) {
            let move = CABasicAnimation(keyPath: "transform.translation.x")
            move.fromValue = from
            move.toValue = to
            move.isAdditive = true
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = fading.from
            fade.toValue = fading.to
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = duration
            group.timingFunction = curve
            layer.add(group, forKey: "shelf slide")
        }
        // Away, inside the shelf's frame.
        let cover = PassThroughView(frame: leaving.frame)
        cover.wantsLayer = true
        cover.layer?.masksToBounds = true
        let picture = CALayer()
        picture.frame = CGRect(origin: .zero, size: leaving.frame.size)
        picture.contents = leaving.image
        picture.opacity = 0
        cover.layer?.addSublayer(picture)
        view.addSubview(cover)
        CATransaction.begin()
        CATransaction.setCompletionBlock { cover.removeFromSuperview() }
        slide(picture, from: 0, to: -distance, fading: (1, 0))
        CATransaction.commit()
        // In: the tiles inside the scroll view, which keeps them in its frame.
        if let tiles = grid.layer { slide(tiles, from: distance, to: 0, fading: (0, tiles.opacity)) }
        for empty in [emptyShell, emptyLabel] where !empty.isHidden {
            if let layer = empty.layer { slide(layer, from: distance, to: 0, fading: (0, layer.opacity)) }
        }
    }

    // MARK: Tabs

    private var tabButtons: [ShelfTabButton] {
        tabs.views.compactMap { $0 as? ShelfTabButton }
    }

    /// Rebuilds the tabs only when the shelves changed, so a drag hovering over
    /// a tab isn't interrupted by unrelated refreshes. Other shelves with new
    /// items the panel hasn't shown get a pearl on their tab.
    private func updateTabs(for shelves: [Shelf], animated: Bool = true) {
        if tabButtons.map(\.shelf) != shelves {
            var buttons: [ShelfTabButton] = []
            for shelf in shelves {
                let button = ShelfTabButton(shelf: shelf, target: self, action: #selector(tabClicked))
                button.font = UIScale.font(13)
                button.operation = { [weak self] info in self?.dropOperation(info, onto: shelf) ?? [] }
                button.onDrop = { [weak self] info in self?.drop(info, onto: shelf) ?? false }
                button.onReorder = { [weak self] name, after in self?.moveShelf(named: name, nextTo: shelf, after: after) }
                button.canSpring = { [weak self] info in
                    guard let self, shelf.name != currentShelfName else { return false }
                    return !dropOperation(info, onto: shelf).isEmpty
                }
                button.onSpring = { [weak self] in
                    self?.note("tab “\(shelf.name)” sprang open during a drag")
                    self?.show(shelfNamed: shelf.name)
                }
                button.onTearOff = { [weak self] point in
                    self?.note("tab “\(shelf.name)” torn off")
                    self?.onTearOff?(shelf, point)
                }
                button.menu = shelf.isDefault ? nil : tabMenu(for: shelf)
                if !shelf.isDefault { button.onRename = { [weak self, weak button] in button.map { self?.beginRenaming($0) } } }
                buttons.append(button)
            }
            // The + button stays last.
            tabs.views = buttons + tabs.views.filter { !($0 is ShelfTabButton) }
        }
        let visible = animated && view.window?.isVisible == true
        for button in tabButtons {
            let name = button.shelf.name
            button.state = name == currentShelfName ? .on : .off
            let unseen = (store.arrivals[name] ?? []).subtracting(seenWhileOpen[name] ?? [])
            button.setShowsNews(name != currentShelfName && !unseen.isEmpty, animated: visible)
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
        endRenaming(keep: true)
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
        guard let newName = Alerts.askForName("Rename “\(name)”", initial: name, confirm: "Rename") else {
            return note("rename cancelled")
        }
        rename(shelf, to: newName)
    }

    private func rename(_ shelf: Shelf, to newName: String) {
        guard newName != shelf.name else { return note("rename left as it was") }
        do {
            try store.renameShelf(shelf, to: newName)  // the store reports it, as for one renamed in Finder
        } catch {
            Alerts.showError("Couldn’t rename “\(shelf.name)”", error)
        }
    }

    /// A double-click on a tab: its name becomes a field in place, all of it
    /// selected. Return or clicking elsewhere renames; Esc puts it back.
    private func beginRenaming(_ button: ShelfTabButton) {
        guard renaming == nil, let window = view.window else { return }
        note("renaming “\(button.shelf.name)” in place")
        let field = NSTextField(string: button.shelf.name)
        field.font = button.font
        field.alignment = .center
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.sizeToFit()
        let tab = view.convert(button.bounds, from: button)
        let width = min(max(tab.width + UIScale.pt(24), UIScale.pt(100)), view.bounds.width - 8)
        let height = field.frame.height
        let x = min(max(tab.midX - width / 2, 4), view.bounds.width - width - 4)
        field.frame = NSRect(x: x, y: (tab.midY - height / 2).rounded(), width: width, height: height)
        view.addSubview(field)
        renaming = (field, button.shelf)
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        // Pinned or taken out, the panel stays when you click in another app: that renames too.
        renameResignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endRenaming(keep: true) }
        }
    }

    private func endRenaming(keep: Bool) {
        guard let (field, shelf) = renaming else { return }
        renaming = nil
        if let observer = renameResignObserver { NotificationCenter.default.removeObserver(observer) }
        renameResignObserver = nil
        let newName = field.stringValue
        if view.window?.firstResponder === field.currentEditor() { view.window?.makeFirstResponder(grid) }
        field.removeFromSuperview()
        guard keep else { return note("rename cancelled") }
        rename(shelf, to: newName)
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
            undoPill.hide()  // ⌘Z would take back this drop now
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

    /// Moves items onto another shelf, as one step for ⌘Z, and says so on
    /// the pill, with Undo.
    private func move(_ urls: [URL], to destination: URL) {
        guard !urls.isEmpty else { return }
        let mover = self.mover
        let step = dropper.history.begin()
        step.expect()
        Task {
            defer { step.landed() }
            let (results, emptied) = await Task.detached {
                (mover.move(urls, toShelf: destination), mover.removeEmptyStacks(around: urls))
            }.value
            var moved: [String] = []
            for (url, result) in zip(urls, results) {
                switch result {
                case .success(let item):
                    step.record(.movedBetweenShelves(item, from: url))
                    moved.append(url.lastPathComponent)
                case .failure(let error): Alerts.showError("Couldn’t move “\(url.lastPathComponent)”", error)
                }
            }
            for stack in emptied { step.record(.emptiedStack(stack)) }
            store.reload(around: urls + [destination])
            showOnPill(.moved(toShelf: destination.lastPathComponent), names: moved, step: step)
        }
    }

    /// Says what was done to the items called `names`, with Undo, which takes
    /// back `step`; `gone` is called once the pill goes.
    private func showOnPill(_ action: UndoPillText.Action, names: [String], step: StashUndoHistory.Step,
                            gone: (() -> Void)? = nil) {
        guard let text = UndoPillText.text(for: action, names: names) else { return }
        undoPill.show(text, undo: { [weak self] in self?.undo(step) }, gone: gone)
    }

    // MARK: Item actions

    private var selectedItems: [StashItem] {
        grid.selectedItemIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil }
    }

    private func itemMenu() -> NSMenu {
        let selection = selectedItems
        note("right-click menu for \(count(selection.count))")
        return ItemActions.menu(for: selection, note: { [weak self] in self?.note($0) }, ItemActions.MenuHandlers(
            open: { [weak self] in self?.openSelection() },
            quickLook: { [weak self] in self?.togglePreview() },
            copy: { [weak self] in self?.copySelection() },
            paste: { [weak self] in self?.pasteIntoShelf() },
            rename: { [weak self] item in
                guard let self else { return }
                note("Rename… \(item.name)")
                ItemActions.rename(item, with: mover)
                store.reload(around: [item.url])
            },
            putBack: { [weak self] items in self?.putBack(items) },
            moveToTrash: { [weak self] items in self?.moveToTrash(items) },
            unstack: { [weak self] piles in self?.unstack(piles) }))
    }

    /// Opens files and folders; piles fan out in place, or gather again.
    private func openSelection() {
        let selection = selectedItems
        note("Open \(count(selection.count))")
        selection.filter { !$0.isStack }.forEach { NSWorkspace.shared.open($0.url) }
        toggle(selection.filter(\.isStack))
    }

    // MARK: Stacks

    /// Fans `piles` out after themselves, or gathers those already fanned out.
    private func toggle(_ piles: [StashItem]) {
        guard !piles.isEmpty else { return }
        for pile in piles where openStacks.remove(pile.url) == nil { openStacks.insert(pile.url) }
        note("stacks fanned out: \(openStacks.count)")
        showStacks(animated: true)
    }

    /// Gathers every pile fanned out. True if any were.
    @discardableResult
    func gatherStacks(animated: Bool = true) -> Bool {
        guard !openStacks.isEmpty else { return false }
        openStacks = []
        showStacks(animated: animated)
        return true
    }

    private func showStacks(animated: Bool) {
        let old = items
        items = Stacks.tiles(shelfItems, open: openStacks)
        if animated { grid.rearrange(showing: items, after: old) } else { grid.reload(showing: items, after: old, landing: false) }
    }

    /// A pearl for something new on the shelf: a pile's items share its pearl,
    /// shown on the pile only.
    private func isNew(_ item: StashItem) -> Bool {
        guard arrivedHere.contains(item.entryName) else { return false }
        return item.stack.map { !openStacks.contains($0) } ?? true
    }

    private func role(of item: StashItem) -> StashItemCell.StackRole {
        if item.isStack { return .pile(open: openStacks.contains(item.url)) }
        return item.stack.map(openStacks.contains) == true ? .inOpenStack : .none
    }

    private func unstack(_ piles: [StashItem]) {
        note("unstack \(count(piles.count))")
        openStacks.subtract(piles.map(\.url))
        Task {
            let unstacked = await dropper.unstack(piles)
            showOnPill(.unstacked, names: unstacked.names, step: unstacked.step)
        }
    }

    /// ⌘C or Copy: onto the clipboard, and each tile shows it.
    private func copySelection() {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        ItemActions.copy(selection)
        grid.showCopied(grid.selectionIndexPaths)
    }

    private func pasteIntoShelf() {
        guard let shelf = currentShelf else { return }
        note("Paste into “\(shelf.name)”")
        undoPill.hide()  // ⌘Z would take back this paste now
        if dropper.paste(into: shelf.url) {
            SealView.react(.catchDrop, in: view.window)
        } else {
            NSSound.beep()
        }
    }

    /// ⌘Z: the latest drop, paste, move between shelves, Put Back or Move to
    /// Trash goes back. The pill's Undo: its `step` goes back, even if
    /// something newer was done elsewhere since. The pill goes once it has:
    /// going first would send what it held back to the Trash.
    private func undo(_ step: StashUndoHistory.Step? = nil) {
        note(step == nil ? "Undo" : "Undo on the pill")
        undoPill.stay()
        let pill = undoPill.shown
        Task {
            let undone = if let step { await dropper.undo(step) } else { await dropper.undoLast() }
            undoPill.hide(ifStill: pill)
            if undone {
                store.reload(around: nil)
            } else {
                NSSound.beep()
                SealView.react(.shake, in: view.window)
            }
        }
    }

    private func deleteSelection() {
        moveToTrash(selectedItems)
    }

    /// Off the shelf at once; into the Trash once the pill saying so goes.
    private func moveToTrash(_ items: [StashItem]) {
        guard !items.isEmpty else { return }
        note("move to the Trash: \(count(items.count))")
        let urls = items.map(\.url)
        let trashed = dropper.moveToTrash(urls)
        showOnPill(.movedToTrash, names: trashed.names, step: trashed.step) { [weak self] in self?.dropper.finishTrashing(urls) }
    }

    private func putBack(_ items: [StashItem]) {
        guard !items.isEmpty else { return }
        note("put back: \(count(items.count))")
        let urls = items.map(\.url)
        Task {
            let putBack = await dropper.putBack(urls)
            showOnPill(.putBack, names: putBack.names, step: putBack.step)
        }
    }

    private func note(_ message: String) {
        Log.info("Panel: \(message)")
    }

    private func count(_ n: Int) -> String {
        "\(n) \(n == 1 ? "item" : "items")"
    }
}

// MARK: Renaming a tab in place

extension StashPanelController: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === renaming?.field else { return false }
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)): endRenaming(keep: false)
        case #selector(NSResponder.insertNewline(_:)): endRenaming(keep: true)
        default: return false
        }
        return true
    }

    /// Clicked elsewhere in the panel.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === renaming?.field else { return }
        endRenaming(keep: true)
    }
}

// MARK: Grid data and drops

extension StashPanelController: NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    // What's copying in first (see `StashGridView.showsCopies`), then the items.

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        grid.itemSection + 1
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        section == grid.itemSection ? items.count : grid.copies.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard indexPath.section == grid.itemSection else { return grid.copyCell(at: indexPath) }
        let cell = collectionView.makeItem(withIdentifier: StashItemCell.identifier, for: indexPath)
        let item = items[indexPath.item]
        (cell as? StashItemCell)?.configure(with: item, thumbnails: .shared, scale: collectionView.window?.backingScaleFactor ?? 2,
                                                isNew: isNew(item), stackRole: role(of: item))
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        insetForSectionAt section: Int) -> NSEdgeInsets {
        grid.inset(forSection: section, normally: layout.sectionInset, lineSpacing: layout.minimumLineSpacing)
    }

    /// A copy on its way in can't be selected until it lands.
    func collectionView(_ collectionView: NSCollectionView, shouldSelectItemsAt indexPaths: Set<IndexPath>) -> Set<IndexPath> {
        indexPaths.filter { $0.section == grid.itemSection }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    // Dragging out

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        indexPaths.allSatisfy { $0.section == grid.itemSection }
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        indexPath.section == grid.itemSection ? DragOut.writer(for: items[indexPath.item]) : nil
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        let indexPaths = indexPaths.filter { $0.section == grid.itemSection }
        draggedURLs = indexPaths.sorted().map { items[$0.item].url }
        dragStartShelf = currentShelfName
        if indexPaths.count > 1 { session.draggingFormation = .pile }  // as Finder does
        let kinds = indexPaths.sorted().map { "\(items[$0.item].kind)" }.joined(separator: ", ")
        note("dragging out \(count(indexPaths.count)) (\(kinds))")
        ItemActions.startDownloading(ItemActions.spread(indexPaths.map { items[$0.item] }))
        onDragOutBegan?()
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        draggedURLs = []
        dragStartShelf = nil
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
        if isFromThisGrid(draggingInfo) { return isOnAnotherShelf ? .move : [] }
        return StashDropper.operation(for: draggingInfo)
    }

    /// Items dragged out of this grid, with the panel now showing another
    /// shelf (a tab sprang open on the way): dropped, they move there.
    private func isFromThisGrid(_ info: any NSDraggingInfo) -> Bool {
        (info.draggingSource as AnyObject?) === grid
    }

    private var isOnAnotherShelf: Bool {
        dragStartShelf.map { $0 != currentShelfName } ?? false
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: any NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let shelf = currentShelf else { return false }
        if isFromThisGrid(draggingInfo) {
            guard isOnAnotherShelf, !draggedURLs.isEmpty else { return false }
            note("\(count(draggedURLs.count)) dragged into “\(shelf.name)”, its tab sprung open")
            move(draggedURLs, to: shelf.url)
            SealView.react(.catchDrop, in: view.window)
            onShelfDrop?()
            return true
        }
        note("drop from another app into “\(shelf.name)”")
        undoPill.hide()  // ⌘Z would take back this drop now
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
    /// A double-click: rename it in place (not Main, which can't be renamed).
    var onRename: (() -> Void)?
    /// Whether a drag held over this tab springs it open (shows its shelf):
    /// one it could drop there, onto a shelf that isn't showing.
    var canSpring: ((any NSDraggingInfo) -> Bool)?
    var onSpring: (() -> Void)?
    /// macOS's spring-loading highlight: emphasized as it flashes before springing.
    private var springHighlight: NSSpringLoadingHighlight = .none {
        didSet { if springHighlight != oldValue { needsDisplay = true } }
    }
    /// Where a dragged tab would land: true after this one, false before it.
    private var insertAfter: Bool? {
        didSet { needsDisplay = true }
    }
    /// Something new on its shelf that the panel hasn't shown: a pearl at its top right.
    private(set) var showsNews = false
    private let pearl = PearlView()

    init(shelf: Shelf, target: AnyObject, action: Selector) {
        self.shelf = shelf
        super.init(frame: .zero)
        wantsLayer = true  // to bob
        pearl.isHidden = true
        addSubview(pearl)
        cell = SelectedStaysBlueCell(textCell: shelf.name)
        title = shelf.name
        self.target = target
        self.action = action
        setButtonType(.pushOnPushOff)
        bezelStyle = .accessoryBar
        registerForDraggedTypes(StashDropper.acceptedTypes + [Self.shelfType])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: The pearl

    override func layout() {
        super.layout()
        let side = UIScale.pt(7)
        pearl.frame = NSRect(x: bounds.maxX - side - 1, y: isFlipped ? 1 : bounds.maxY - side - 1, width: side, height: side)
    }

    /// Animated, it pops in or off; else it just shows or goes.
    func setShowsNews(_ show: Bool, animated: Bool) {
        guard show != showsNews else { return }
        showsNews = show
        if show {
            pearl.isHidden = false
            if animated { pearl.pearl.pop() } else { pearl.pearl.removeAnimation(forKey: "popOff") }
        } else if animated {
            pearl.pearl.popOff { [weak self] in
                guard let self, !self.showsNews else { return }
                pearl.isHidden = true
                pearl.pearl.removeAnimation(forKey: "popOff")
            }
        } else {
            pearl.isHidden = true
        }
    }

    /// Grows in, as the panel opens.
    func popPearl() {
        if showsNews { pearl.pearl.pop() }
    }

    // MARK: Dragging the tab

    /// A click selects the tab, and a second one renames it; moving a few
    /// points first drags it instead.
    override func mouseDown(with event: NSEvent) {
        // Control-click still opens the tab's menu.
        guard !event.modifierFlags.contains(.control), let window else { return super.mouseDown(with: event) }
        let start = event.locationInWindow
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                if event.clickCount == 2, let onRename {
                    onRename()
                } else {
                    sendAction(action, to: target)
                }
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
        let taken = onDrop?(sender) ?? false
        if taken { bob() }
        return taken
    }

    /// Something landed on this tab's shelf: it bobs up once and settles.
    private func bob() {
        guard !Motion.isReduced, let layer else { return }
        let bob = CAKeyframeAnimation(keyPath: "transform.translation.y")
        bob.values = [0, 5, -1, 0].map { $0 * Motion.upward(for: layer) }
        bob.keyTimes = [0, 0.35, 0.7, 1]
        bob.duration = 0.4
        bob.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                               CAMediaTimingFunction(name: .easeInEaseOut)]
        bob.isAdditive = true
        layer.add(bob, forKey: "bob")
    }

    /// A line on the side where a dragged tab would land; the accent color
    /// over it as it flashes before springing open.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if springHighlight == .emphasized {
            let bezel = bounds.insetBy(dx: 1, dy: 2)
            NSColor.controlAccentColor.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: bezel, xRadius: bezel.height / 4, yRadius: bezel.height / 4).fill()
        }
        guard let insertAfter else { return }
        NSColor.controlAccentColor.setFill()
        NSRect(x: insertAfter ? bounds.maxX - 2 : 0, y: 2, width: 2, height: bounds.height - 4).fill()
    }
}

/// Holding a drag over a tab springs it open, as Finder's folders do, at
/// macOS's spring-loading speed (and not when that's off); a force click
/// springs it at once. macOS flashes it first.
extension ShelfTabButton: NSSpringLoadingDestination {
    private func springOptions(_ info: any NSDraggingInfo) -> NSSpringLoadingOptions {
        canSpring?(info) == true ? .enabled : .disabled
    }

    func springLoadingEntered(_ draggingInfo: any NSDraggingInfo) -> NSSpringLoadingOptions {
        springOptions(draggingInfo)
    }

    func springLoadingUpdated(_ draggingInfo: any NSDraggingInfo) -> NSSpringLoadingOptions {
        springOptions(draggingInfo)
    }

    func springLoadingHighlightChanged(_ draggingInfo: any NSDraggingInfo) {
        springHighlight = draggingInfo.springLoadingHighlight
    }

    func springLoadingActivated(_ activated: Bool, draggingInfo: any NSDraggingInfo) {
        springHighlight = .none
        if activated {
            Haptics.tap(.linedUp)
            onSpring?()
        }
    }

    func springLoadingExited(_ draggingInfo: any NSDraggingInfo) {
        springHighlight = .none
    }
}

/// A view that lets clicks and drops through to whatever is underneath.
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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

/// A picture that lets clicks and drops through to whatever is underneath.
final class PassThroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Runs `apply` now, and again whenever an @Observable value it read changes.
@MainActor
func observeChanges(_ apply: @escaping @MainActor @Sendable () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in observeChanges(apply) }
    }
}
