import AppKit
import SeashellCore

/// Tear-off shelves: one shelf of Stash in its own small window, made by
/// dragging the shelf's tab out of the panel, floating above other windows
/// until unpinned. A window onto the shelf, not a copy: the same files, in
/// iCloud and in the panel. They stay until closed and come back after a
/// restart where they were.
@MainActor
final class TearOffShelves {
    private static let key = "tearOffShelves"

    /// After an item is dropped somewhere: where, so its app can come forward.
    var onDraggedOut: ((NSPoint) -> Void)?
    /// The seal on a tear-off's edge opens Settings, like everywhere else.
    var onSettings: (() -> Void)?

    private let store: StashStore
    private let mover: FileMover
    private let dropper: StashDropper
    private var shelves: [String: TearOffShelf] = [:]

    init(store: StashStore, mover: FileMover, dropper: StashDropper) {
        self.store = store
        self.mover = mover
        self.dropper = dropper
        // A shelf deleted (or renamed) elsewhere takes its window with it.
        observeChanges { [weak self] in self?.closeVanished() }
    }

    /// Opens `shelf` in its own window with its top centered on `point`; if it's
    /// already open, moves that window there.
    func open(_ shelf: Shelf, at point: NSPoint) {
        let window = shelves[shelf.name] ?? make(shelf.name)
        window.show(topCenter: point)
        save()
        Log.info("Tear-off shelf: \(shelf.name) opened")
    }

    /// A shelf renamed, in the panel, in Finder or on another Mac: its window
    /// stays open under the new name.
    func rename(from old: String, to new: String) {
        guard let shelf = shelves.removeValue(forKey: old) else { return }
        shelf.rename(to: new)
        shelves[new] = shelf
        save()
        Log.info("Tear-off shelf: \(old) is now \(new)")
    }

    /// The ones open when Seashell quit, where they were, at their size and pinned or not.
    func restore() {
        guard let saved = UserDefaults.standard.array(forKey: Self.key) as? [[String: Any]] else { return }
        for entry in saved {
            guard let name = entry["name"] as? String, let x = entry["x"] as? Double, let y = entry["y"] as? Double,
                  store.shelves.contains(where: { $0.name == name }) else { continue }
            let columns = entry["columns"] as? Int ?? TearOffShelf.defaultColumns
            let rows = entry["rows"] as? Int ?? TearOffShelf.defaultRows
            make(name, columns: max(columns, 1), rows: max(rows, 1), pinned: entry["pinned"] as? Bool ?? true)
                .show(topLeft: NSPoint(x: x, y: y))
            Log.info("Tear-off shelf: \(name) restored")
        }
    }

    private func make(_ name: String, columns: Int = TearOffShelf.defaultColumns, rows: Int = TearOffShelf.defaultRows,
                      pinned: Bool = true) -> TearOffShelf {
        let shelf = TearOffShelf(shelfName: name, columns: columns, rows: rows, pinned: pinned,
                                 store: store, mover: mover, dropper: dropper)
        shelf.onStateChange = { [weak self] in self?.save() }
        shelf.onClose = { [weak self, weak shelf] in
            guard let self, let shelf else { return }
            self.shelves[shelf.shelfName] = nil
            self.save()
            Log.info("Tear-off shelf: \(shelf.shelfName) closed")
        }
        shelf.onDraggedOut = { [weak self] point in self?.onDraggedOut?(point) }
        shelf.onSettings = { [weak self] in self?.onSettings?() }
        shelf.otherWindows = { [weak self, weak shelf] in
            guard let self else { return [] }
            return shelves.values.filter { $0 !== shelf && $0.isVisible }.map(\.frame)
        }
        shelves[name] = shelf
        return shelf
    }

    private func closeVanished() {
        let names = Set(store.shelves.map(\.name))
        for (name, shelf) in shelves where !names.contains(name) { shelf.close() }
    }

    /// Names, top left corners (in screen coordinates), sizes in tiles and pins.
    private func save() {
        let entries: [[String: Any]] = shelves.values.map { shelf in
            ["name": shelf.shelfName, "x": Double(shelf.frame.minX), "y": Double(shelf.frame.maxY),
             "columns": shelf.columns, "rows": shelf.rows, "pinned": shelf.isPinned]
        }
        UserDefaults.standard.set(entries, forKey: Self.key)
    }
}

/// One tear-off shelf: a small window with the shelf's name, a pin, a close
/// button and its items. It does what a shelf in the panel does: drop to stash,
/// drag out for a copy, double-click or ⌘O to open, Space to preview, ⌘⌫ and
/// the right-click menu. Its edges and corners resize it a column or row of
/// tiles at a time.
@MainActor
final class TearOffShelf: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSWindowDelegate {
    static let defaultColumns = 4
    static let defaultRows = 2
    private static let padding: CGFloat = 10
    private static let spacing: CGFloat = 6
    /// The shelf's name, its pin and its close button, along the top.
    private static var titleBarHeight: CGFloat { UIScale.pt(26) }

    private(set) var shelfName: String
    /// Tiles across and rows down as you sized it, kept for next time; more items scroll.
    private(set) var columns: Int
    private(set) var rows: Int
    /// What's shown: the same, or as much as fits on a smaller screen.
    private var shown: (columns: Int, rows: Int)
    /// Above every other window; unpinned, other windows can cover it.
    private(set) var isPinned: Bool {
        didSet {
            window.setFloating(isPinned)
            pinButton.showPin(isPinned, pointSize: 10)
        }
    }
    /// Moved, resized, pinned or unpinned: what's kept for next time changed.
    var onStateChange: (() -> Void)?
    var onClose: (() -> Void)?
    var onDraggedOut: ((NSPoint) -> Void)?
    var onSettings: (() -> Void)?
    /// The other tear-offs on screen, which moving this one snaps beside.
    var otherWindows: (() -> [NSRect])?

    private let store: StashStore
    private let mover: FileMover
    private let dropper: StashDropper
    /// What the grid shows: the shelf's items, with the piles in `openStacks` fanned out.
    private var items: [StashItem] = []
    /// The shelf's items, as the store has them.
    private var shelfItems: [StashItem] = []
    /// Piles fanned out in place, until they're gathered again or it closes.
    private var openStacks: Set<URL> = []
    private lazy var seal = Seal.button(target: self, action: #selector(sealClicked), toolTip: "Seashell Settings")
    private var sealConstraints: [(constraint: NSLayoutConstraint, base: CGFloat)] = []
    private var sealCenter: NSLayoutConstraint?
    private let grid = StashGridView()
    private let layout = NSCollectionViewFlowLayout()
    private let title = NSTextField(labelWithString: "")
    private lazy var closeButton = PillButton(target: self, action: #selector(closeClicked))
    private lazy var pinButton = PillButton(target: self, action: #selector(togglePin))
    private let preview = PreviewWindow()
    private let undoPill = UndoPill()
    private var headerHeight: NSLayoutConstraint?
    /// The pin's and the close button's.
    private var buttonSizes: [NSLayoutConstraint] = []
    private lazy var window = makeWindow()
    private var isClosing = false

    var frame: NSRect { window.frame }
    var isVisible: Bool { window.isVisible }

    init(shelfName: String, columns: Int, rows: Int, pinned: Bool,
         store: StashStore, mover: FileMover, dropper: StashDropper) {
        self.shelfName = shelfName
        self.columns = columns
        self.rows = rows
        shown = (columns, rows)
        isPinned = pinned
        self.store = store
        self.mover = mover
        self.dropper = dropper
        super.init()
        title.stringValue = shelfName
        // Before following the store, so it follows what's copying in too.
        grid.showsCopies = true
        observeChanges { [weak self] in self?.refresh() }
        observeChanges { [weak self] in self?.applyTextSize() }
    }

    func show(topCenter point: NSPoint) {
        show(topLeft: NSPoint(x: point.x - window.frame.width / 2, y: point.y + Self.padding))
    }

    func show(topLeft point: NSPoint) {
        place(topLeft: point)
        window.comeForward()
    }

    /// Puts the top left corner at `point`, at the size you chose or as much
    /// of it as fits on that screen (one smaller than where you sized it), and
    /// back on a screen if its spot is gone (a display unplugged).
    private func place(topLeft point: NSPoint) {
        var frame = NSRect(origin: NSPoint(x: point.x, y: point.y - window.frame.height), size: window.frame.size)
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(frame) } ?? NSScreen.main
        let fitting = screen.map { gridFitting($0.visibleFrame.size) } ?? (columns: columns, rows: rows)
        frame.size = setShown(columns: fitting.columns, rows: fitting.rows)
        frame.origin.y = point.y - frame.height
        if let visible = screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        }
        window.setFrame(frame, display: true)
    }

    func rename(to name: String) {
        shelfName = name
        title.stringValue = name
        refresh(renamed: true)
    }

    func close() {
        guard !isClosing else { return }
        isClosing = true
        preview.hide()
        undoPill.hide(animated: false)
        window.orderOut(nil)
        onClose?()
    }

    // MARK: Content

    private var shelf: Shelf? { store.shelves.first { $0.name == shelfName } }

    /// `renamed`: the shelf was just renamed, and keeps its selection by name.
    private func refresh(renamed: Bool = false) {
        shelfItems = shelf.map { store.items(in: $0) } ?? []
        openStacks = openStacks.filter { open in shelfItems.contains { $0.url == open && $0.isStack } }
        let newItems = Stacks.tiles(shelfItems, open: openStacks)
        // What's still copying in (read here, so it follows them too), into a stack too.
        let copiesCameOrWent = grid.updateCopies(into: shelfName, apartFrom: newItems + shelfItems.flatMap(\.contents))
        guard newItems != items else {
            if copiesCameOrWent { grid.reloadCopies() }
            return
        }
        let old = items
        items = newItems
        grid.reload(showing: items, after: old, byName: renamed)
        previewFollowsSelection()
    }

    private func applyTextSize() {
        _ = TextSizeSetting.shared.size
        title.font = UIScale.font(13, weight: .semibold)
        headerHeight?.constant = Self.titleBarHeight
        buttonSizes.forEach { $0.constant = UIScale.pt(20) }
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: UIScale.pt(10), weight: .semibold))
        pinButton.showPin(isPinned, pointSize: 10)
        layout.itemSize = StashItemCell.tileSize
        layout.invalidateLayout()
        grid.reloadData()
        for (constraint, base) in sealConstraints { constraint.constant = UIScale.pt(base) }
        // The same tiles across and down, bigger or smaller, as far as the
        // screen allows; the top left corner stays put.
        let old = window.frame
        place(topLeft: NSPoint(x: old.minX, y: old.maxY))
    }

    /// Shows `columns` × `rows` and returns the window's size for them,
    /// leaving the window itself to the caller.
    private func setShown(columns: Int, rows: Int) -> NSSize {
        shown = (columns, rows)
        let size = windowSize(columns: columns, rows: rows)
        sealCenter?.constant = Self.sealOffset(inHeight: size.height)
        return size
    }

    /// Below the title bar, so on a shelf a row tall it doesn't cover the close button.
    private static func sealOffset(inHeight height: CGFloat) -> CGFloat {
        Seal.centerOffset(inHeight: height, clearing: padding + titleBarHeight)
    }

    /// The shelf for `columns` × `rows` tiles, and room for the seal on its right edge.
    private func windowSize(columns: Int, rows: Int) -> NSSize {
        let tile = StashItemCell.tileSize
        return NSSize(width: TileGrid.length(of: columns, tile: tile.width, spacing: Self.spacing) + Self.extraWidth + UIScale.pt(Seal.sideRoom),
                      height: TileGrid.length(of: rows, tile: tile.height, spacing: Self.spacing) + Self.extraHeight)
    }

    /// Up to the columns and rows you chose, as many as fit in `space`.
    private func gridFitting(_ space: NSSize) -> (columns: Int, rows: Int) {
        let tile = StashItemCell.tileSize
        let across = TileGrid.count(fitting: space.width - Self.extraWidth - UIScale.pt(Seal.sideRoom), tile: tile.width, spacing: Self.spacing)
        let down = TileGrid.count(fitting: space.height - Self.extraHeight, tile: tile.height, spacing: Self.spacing)
        return (min(columns, across), min(rows, down))
    }

    /// Around the tiles across: padding, a scroll bar (which takes width when a
    /// mouse is connected) and a point each side.
    private static var extraWidth: CGFloat {
        2 * padding + NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle) + 2
    }

    /// Around the tiles down: the header, padding and a point each side.
    private static var extraHeight: CGFloat { titleBarHeight + 2 * padding + 2 }

    @objc private func closeClicked() {
        close()
    }

    @objc private func togglePin() {
        preview.hide()  // shown for the old level and Spaces
        isPinned.toggle()
        if isPinned { window.orderFrontRegardless() }
        onStateChange?()
        note(isPinned ? "pinned: above other windows" : "unpinned: other windows can cover it")
    }

    @objc private func sealClicked() {
        onSettings?()
    }

    func windowDidMove(_ notification: Notification) {
        onStateChange?()
    }

    // MARK: Resizing

    /// The edges a handle moves.
    private struct Edges: OptionSet {
        let rawValue: Int
        static let left = Edges(rawValue: 1 << 0)
        static let right = Edges(rawValue: 1 << 1)
        static let top = Edges(rawValue: 1 << 2)
        static let bottom = Edges(rawValue: 1 << 3)
    }

    /// While an edge or corner is dragged: the frame it started from, and how
    /// far the pointer has gone since (y grows downward).
    private var resizeStart: NSRect?
    private var resizeDrag = CGSize.zero

    /// Invisible strips along the edges and squares at the corners, under
    /// everything else, so the title, close button and tiles keep their clicks.
    private func addResizeHandles(to background: NSView) {
        let edge: CGFloat = 6
        let corner: CGFloat = 14
        let handles: [(NSCursor.FrameResizePosition, Edges)] = [
            (.left, .left), (.right, .right), (.top, .top), (.bottom, .bottom),
            (.topLeft, [.top, .left]), (.topRight, [.top, .right]), (.bottomLeft, [.bottom, .left]), (.bottomRight, [.bottom, .right]),
        ]
        var constraints: [NSLayoutConstraint] = []
        for (position, edges) in handles {
            let handle = DragHandle(.frame(position))
            background.addSubview(handle, positioned: .below, relativeTo: nil)
            handle.onDrag = { [weak self] dx, dy in self?.resize(edges, by: CGSize(width: dx, height: dy)) }
            handle.onEnd = { [weak self] in self?.endResize() }
            if edges.contains(.left) { constraints.append(handle.leadingAnchor.constraint(equalTo: background.leadingAnchor)) }
            if edges.contains(.right) { constraints.append(handle.trailingAnchor.constraint(equalTo: background.trailingAnchor)) }
            if edges.contains(.top) { constraints.append(handle.topAnchor.constraint(equalTo: background.topAnchor)) }
            if edges.contains(.bottom) { constraints.append(handle.bottomAnchor.constraint(equalTo: background.bottomAnchor)) }
            switch edges {
            case .left, .right:  // the side between the corners
                constraints += [handle.widthAnchor.constraint(equalToConstant: edge),
                                handle.topAnchor.constraint(equalTo: background.topAnchor, constant: corner),
                                handle.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -corner)]
            case .top, .bottom:
                constraints += [handle.heightAnchor.constraint(equalToConstant: edge),
                                handle.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: corner),
                                handle.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -corner)]
            default:
                constraints += [handle.widthAnchor.constraint(equalToConstant: corner),
                                handle.heightAnchor.constraint(equalToConstant: corner)]
            }
        }
        NSLayoutConstraint.activate(constraints)
    }

    /// Follows the drag a whole column or row at a time, the tile counts
    /// nearest to where the pointer is, as far as the screen allows on that
    /// side. The opposite edges stay put.
    private func resize(_ edges: Edges, by delta: CGSize) {
        if resizeStart == nil {
            resizeStart = window.frame
            resizeDrag = .zero
            preview.hide()
        }
        guard let start = resizeStart, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        resizeDrag.width += delta.width
        resizeDrag.height += delta.height
        let tile = StashItemCell.tileSize
        let side = UIScale.pt(Seal.sideRoom)
        var newColumns = shown.columns
        var newRows = shown.rows
        let across = !edges.isDisjoint(with: [.left, .right])
        let down = !edges.isDisjoint(with: [.top, .bottom])
        if across {
            // Dragging right widens from the right edge and narrows from the left.
            let width = start.width + (edges.contains(.left) ? -resizeDrag.width : resizeDrag.width)
            let room = edges.contains(.left) ? start.maxX - visible.minX : visible.maxX - start.minX
            let most = TileGrid.count(fitting: room - Self.extraWidth - side, tile: tile.width, spacing: Self.spacing)
            newColumns = TileGrid.count(nearest: width - Self.extraWidth - side, tile: tile.width, spacing: Self.spacing, maximum: most)
        }
        if down {
            // Dragging down lowers the bottom edge, or the top edge.
            let height = start.height + (edges.contains(.top) ? -resizeDrag.height : resizeDrag.height)
            let room = edges.contains(.top) ? visible.maxY - start.minY : start.maxY - visible.minY
            let most = TileGrid.count(fitting: room - Self.extraHeight, tile: tile.height, spacing: Self.spacing)
            newRows = TileGrid.count(nearest: height - Self.extraHeight, tile: tile.height, spacing: Self.spacing, maximum: most)
        }
        // Only the way you drag is what you chose; the other may just be what fits.
        if across { columns = newColumns }
        if down { rows = newRows }
        guard newColumns != shown.columns || newRows != shown.rows else { return }
        let size = setShown(columns: newColumns, rows: newRows)
        let x = edges.contains(.left) ? start.maxX - size.width : start.minX
        let y = edges.contains(.top) ? start.minY : start.maxY - size.height
        window.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func endResize() {
        guard resizeStart != nil else { return }
        resizeStart = nil
        onStateChange?()
        note("resized to \(columns) × \(rows) tiles")
    }

    // MARK: Items

    private var selectedItems: [StashItem] {
        grid.selectedItemIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil }
    }

    // What's copying in first (see `StashGridView.showsCopies`), then the items.

    func numberOfSections(in collectionView: NSCollectionView) -> Int {
        grid.itemSection + 1
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        section == grid.itemSection ? items.count : grid.copies.count
    }

    func collectionView(_ collectionView: NSCollectionView, layout collectionViewLayout: NSCollectionViewLayout,
                        insetForSectionAt section: Int) -> NSEdgeInsets {
        grid.inset(forSection: section, normally: layout.sectionInset, lineSpacing: layout.minimumLineSpacing)
    }

    /// A copy on its way in can't be selected until it lands.
    func collectionView(_ collectionView: NSCollectionView, shouldSelectItemsAt indexPaths: Set<IndexPath>) -> Set<IndexPath> {
        indexPaths.filter { $0.section == grid.itemSection }
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        guard indexPath.section == grid.itemSection else { return grid.copyCell(at: indexPath) }
        let cell = collectionView.makeItem(withIdentifier: StashItemCell.identifier, for: indexPath)
        let item = items[indexPath.item]
        let role: StashItemCell.StackRole = item.isStack ? .pile(open: openStacks.contains(item.url))
            : item.stack.map(openStacks.contains) == true ? .inOpenStack : .none
        (cell as? StashItemCell)?.configure(with: item, thumbnails: .shared,
                                                scale: collectionView.window?.backingScaleFactor ?? 2, stackRole: role)
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        previewFollowsSelection()
    }

    /// An open preview follows the selection, and closes when nothing is selected.
    private func previewFollowsSelection() {
        guard preview.isShowing else { return }
        if let item = selectedItems.first {
            preview.update(item.url)
        } else {
            preview.hide()
        }
    }

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        indexPaths.allSatisfy { $0.section == grid.itemSection }
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        indexPath.section == grid.itemSection ? DragOut.writer(for: items[indexPath.item]) : nil
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        let indexPaths = indexPaths.filter { $0.section == grid.itemSection }
        if indexPaths.count > 1 { session.draggingFormation = .pile }  // as Finder does
        ItemActions.startDownloading(ItemActions.spread(indexPaths.map { items[$0.item] }))
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        guard !operation.isEmpty, !window.frame.contains(screenPoint) else { return }
        note("item dragged out")
        onDraggedOut?(screenPoint)
    }

    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: any NSDraggingInfo,
                        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                        dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        dropOperation.pointee = .before
        return StashDropper.operation(for: draggingInfo)
    }

    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: any NSDraggingInfo,
                        indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        guard let shelf else { return false }
        note("drop into “\(shelf.name)”")
        undoPill.hide()  // ⌘Z would take back this drop now
        return dropper.accept(draggingInfo, into: shelf.url)
    }

    // MARK: Actions

    /// Opens files and folders; piles fan out in place, or gather again.
    private func openSelection() {
        let selection = selectedItems
        selection.filter { !$0.isStack }.forEach { NSWorkspace.shared.open($0.url) }
        toggle(selection.filter(\.isStack))
    }

    /// Fans `piles` out after themselves, or gathers those already fanned out.
    private func toggle(_ piles: [StashItem]) {
        guard !piles.isEmpty else { return }
        for pile in piles where openStacks.remove(pile.url) == nil { openStacks.insert(pile.url) }
        note("stacks fanned out: \(openStacks.count)")
        showStacks(animated: true)
    }

    /// Gathers every pile fanned out. True if any were.
    @discardableResult
    private func gatherStacks(animated: Bool = true) -> Bool {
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

    private func unstack(_ piles: [StashItem]) {
        note("unstack \(count(piles.count))")
        openStacks.subtract(piles.map(\.url))
        Task {
            let unstacked = await dropper.unstack(piles)
            showOnPill(.unstacked, names: unstacked.names, step: unstacked.step)
        }
    }

    /// The preview grows out of its item's tile, and shrinks back into it. A
    /// pile fans out, with its first item previewed.
    private func togglePreview() {
        if preview.isShowing {
            closePreview()
            return
        }
        if let pile = selectedItems.first, pile.isStack {
            if !openStacks.contains(pile.url) { toggle([pile]) }
            guard let first = pile.contents.first, let index = items.firstIndex(where: { $0.url == first.url }) else { return }
            grid.deselectAll(nil)
            grid.selectItems(at: [IndexPath(item: index, section: grid.itemSection)], scrollPosition: .nearestHorizontalEdge)
        }
        if let item = selectedItems.first, let screen = window.screen {
            preview.show(item.url, below: window, in: screen.visibleFrame, from: tileRect(for: item.url))
        }
    }

    /// Into its item's tile, or fading if that's gone.
    private func closePreview() {
        preview.close(into: preview.url.flatMap(tileRect(for:)))
    }

    /// Where the tile for the item at `url` is on screen, if it's in view.
    private func tileRect(for url: URL) -> NSRect? {
        items.firstIndex { $0.url == url }.flatMap(grid.screenRect(ofItemAt:))
    }

    /// ⌘C or Copy: onto the clipboard, and each tile shows it.
    private func copySelection() {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        ItemActions.copy(selection)
        grid.showCopied(grid.selectionIndexPaths)
    }

    private func itemMenu() -> NSMenu {
        ItemActions.menu(for: selectedItems, note: { [weak self] in self?.note($0) }, ItemActions.MenuHandlers(
            open: { [weak self] in self?.openSelection() },
            quickLook: { [weak self] in self?.togglePreview() },
            copy: { [weak self] in self?.copySelection() },
            paste: { [weak self] in self?.paste() },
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

    private func paste() {
        guard let shelf else { return }
        note("paste")
        undoPill.hide()  // ⌘Z would take back this paste now
        if dropper.paste(into: shelf.url) {
            SealView.react(.catchDrop, in: window)
        } else {
            NSSound.beep()
        }
    }

    /// ⌘Z: the latest drop, paste, move between shelves, Put Back or Move to
    /// Trash goes back. The pill's Undo: its `step` goes back, even if
    /// something newer was done elsewhere since. The pill goes once it has:
    /// going first would send what it held back to the Trash.
    private func undo(_ step: StashUndoHistory.Step? = nil) {
        note(step == nil ? "undo" : "undo on the pill")
        undoPill.stay()
        let pill = undoPill.shown
        Task {
            let undone = if let step { await dropper.undo(step) } else { await dropper.undoLast() }
            undoPill.hide(ifStill: pill)
            if undone {
                store.reload(around: nil)
            } else {
                NSSound.beep()
                SealView.react(.shake, in: window)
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

    /// Says what was done to the items called `names`, with Undo, which takes
    /// back `step`; `gone` is called once the pill goes.
    private func showOnPill(_ action: UndoPillText.Action, names: [String], step: StashUndoHistory.Step,
                            gone: (() -> Void)? = nil) {
        guard let text = UndoPillText.text(for: action, names: names) else { return }
        undoPill.show(text, undo: { [weak self] in self?.undo(step) }, gone: gone)
    }

    private func count(_ n: Int) -> String {
        "\(n) \(n == 1 ? "item" : "items")"
    }

    private func note(_ message: String) {
        Log.info("Tear-off shelf \(shelfName): \(message)")
    }

    // MARK: Building

    private func makeWindow() -> NSPanel {
        let window = TearOffWindow(contentRect: NSRect(origin: .zero, size: windowSize(columns: shown.columns, rows: shown.rows)),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.setFloating(isPinned)
        window.hidesOnDeactivate = false
        window.allowsToolTipsWhenApplicationIsInactive = true  // Seashell never is active
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.delegate = self
        // Esc closes the preview, else gathers piles fanned out.
        window.onEscape = { [weak self] in
            guard let self else { return }
            if self.preview.isShowing { self.closePreview() } else { self.gatherStacks() }
        }

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        background.layer?.masksToBounds = true

        layout.minimumInteritemSpacing = Self.spacing
        layout.minimumLineSpacing = Self.spacing
        grid.collectionViewLayout = layout
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
        grid.register(StashItemCell.self, forItemWithIdentifier: StashItemCell.identifier)
        grid.dataSource = self
        grid.delegate = self
        grid.registerForDraggedTypes(StashDropper.acceptedTypes)
        // Out to other apps as a copy; the item stays on the shelf.
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.setDraggingSourceOperationMask([], forLocal: true)
        grid.onOpen = { [weak self] in self?.openSelection() }
        grid.onDelete = { [weak self] in self?.deleteSelection() }
        grid.onTogglePreview = { [weak self] in self?.togglePreview() }
        grid.onCopy = { [weak self] in self?.copySelection() }
        grid.onPaste = { [weak self] in self?.paste() }
        grid.onUndo = { [weak self] in self?.undo() }
        grid.contextMenu = { [weak self] in self?.itemMenu() }
        grid.pileAt = { [weak self] url in self?.items.first { $0.url == url && $0.isStack } }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Close (the shelf stays in Stash)"

        for view in [title, pinButton, closeButton, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        addResizeHandles(to: background)
        let p = Self.padding
        let header = title.heightAnchor.constraint(equalToConstant: Self.titleBarHeight)
        headerHeight = header
        buttonSizes = [pinButton, closeButton].flatMap { button in
            [button.widthAnchor.constraint(equalToConstant: UIScale.pt(20)),
             button.heightAnchor.constraint(equalToConstant: UIScale.pt(20))]
        }
        NSLayoutConstraint.activate(buttonSizes + [
            title.topAnchor.constraint(equalTo: background.topAnchor, constant: p),
            title.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: p + 4),
            title.trailingAnchor.constraint(lessThanOrEqualTo: pinButton.leadingAnchor, constant: -8),
            header,
            pinButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            pinButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -4),
            closeButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -p),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: p),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -p),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -p),
        ])
        undoPill.place(in: background, over: scroll, inset: 6)
        // The shelf, with the seal a fifth of the way down its right edge.
        let container = NSView()
        for view in [background, seal] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        let scaled: [(NSLayoutConstraint, CGFloat)] = [
            (container.trailingAnchor.constraint(equalTo: background.trailingAnchor), Seal.sideRoom),
            (seal.trailingAnchor.constraint(equalTo: background.trailingAnchor), Seal.overhang),
            (seal.widthAnchor.constraint(equalToConstant: 0), Seal.size),
            (seal.heightAnchor.constraint(equalToConstant: 0), Seal.size),
        ]
        sealConstraints = scaled.map { (constraint: $0.0, base: $0.1) }
        for (constraint, base) in sealConstraints { constraint.constant = UIScale.pt(base) }
        let sealCenter = seal.centerYAnchor.constraint(equalTo: background.topAnchor,
                                                       constant: Self.sealOffset(inHeight: windowSize(columns: shown.columns, rows: shown.rows).height))
        self.sealCenter = sealCenter
        NSLayoutConstraint.activate(sealConstraints.map(\.constraint) + [
            background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            background.topAnchor.constraint(equalTo: container.topAnchor),
            background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            sealCenter,
        ])
        window.contentView = container
        window.moveRegions = [container, background, title]
        window.snap = { [weak self] frame in
            guard let self, let screen = NSScreen.containing(NSPoint(x: frame.midX, y: frame.maxY - 1)) ?? window.screen else { return frame }
            return WindowSnap().snap(frame, in: screen.visibleFrame, others: otherWindows?() ?? [])
        }
        return window
    }
}

/// A borderless panel that can take keys (Space, ⌘⌫, ⌘O, Esc) without making
/// Seashell the active app. Dragged by its header or empty edges, it moves
/// itself rather than leaving it to macOS, so it can snap.
final class TearOffWindow: NSPanel {
    var onEscape: (() -> Void)?
    /// The views a drag on which moves the window: its background and title.
    var moveRegions: [NSView] = []
    /// Where a frame it's being moved to ends up: snapped to an edge or another window.
    var snap: ((NSRect) -> NSRect)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func sendEvent(_ event: NSEvent) {
        comeForwardIfClicked(event)
        if event.type == .leftMouseDown, let content = contentView, let snap {
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            if let hit = content.hitTest(point), moveRegions.contains(where: { $0 === hit }) {
                if !isKeyWindow { makeKey() }
                move(snapping: snap)
                return
            }
        }
        super.sendEvent(event)
    }

    /// Follows the pointer until the button is let go, snapping, and never
    /// with its top above the menu bar.
    private func move(snapping snap: (NSRect) -> NSRect) {
        let start = NSEvent.mouseLocation
        let origin = frame.origin
        var moving = false
        var snapped = false
        while let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let point = NSEvent.mouseLocation
            let dx = point.x - start.x, dy = point.y - start.y
            if !moving, hypot(dx, dy) < 2 { continue }
            moving = true
            var proposed = NSRect(origin: NSPoint(x: origin.x + dx, y: origin.y + dy), size: frame.size)
            let free = proposed
            proposed = snap(proposed)
            // A tap as it lines up, not again while it stays lined up.
            if proposed.origin != free.origin, !snapped { Haptics.tap(.linedUp) }
            snapped = proposed.origin != free.origin
            if let top = NSScreen.containing(point)?.visibleFrame.maxY, proposed.maxY > top { proposed.origin.y = top - proposed.height }
            setFrameOrigin(proposed.origin)
        }
    }

    /// No menu bar of its own: ⌘C, ⌘V, ⌘A and ⌘Z go to the grid by hand, and
    /// ⌘+ / ⌘− / ⌘0 set the text size, as in the panel (EditShortcuts).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        EditShortcuts.perform(event, from: self) || super.performKeyEquivalent(with: event)
    }
}
