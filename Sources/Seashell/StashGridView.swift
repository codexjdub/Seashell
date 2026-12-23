import AppKit
import QuickLookThumbnailing
import SeashellCore
import UniformTypeIdentifiers

/// The grid of items in a shelf. Handles the keyboard (Space, ⌘⌫, ⌘O, ⌘A, ⌘Z),
/// double-click, and selecting what was right-clicked. What those actions do is
/// up to the controller.
@MainActor
final class StashGridView: NSCollectionView {
    var onOpen: (() -> Void)?
    var onDelete: (() -> Void)?
    var onTogglePreview: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onUndo: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?
    /// The pile shown for a stack's folder, to drag out as its items.
    var pileAt: ((URL) -> StashItem?)?

    // ⌘C, ⌘V and ⌘Z arrive here as the standard copy:, paste: and undo: actions.
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
    @objc func undo(_ sender: Any?) { onUndo?() }

    override var acceptsFirstResponder: Bool { true }

    /// Dragging across empty space selects, also in a window that moves by its
    /// background (the panel taken out); otherwise the drag would move the
    /// window instead. The tiles inside follow the grid.
    override var mouseDownCanMoveWindow: Bool { false }

    /// Reloads to show `items`, keeping selected whichever items were selected
    /// before (`old`, what it showed until now): reloading clears the selection.
    /// `byName`: the shelf itself was just renamed, so its items have moved to
    /// a folder of another name. `landing`: tiles for items that weren't in
    /// `old` spring in, if the grid is on screen (not for another shelf shown),
    /// and several at once say how many ("+3").
    func reload(showing items: [StashItem], after old: [StashItem], byName: Bool = false, landing: Bool = true) {
        let key: (StashItem) -> String = byName ? { $0.name } : { $0.url.path(percentEncoded: false) }
        let selected = Set(selectedItemIndexes.compactMap { old.indices.contains($0) ? key(old[$0]) : nil })
        // Tiles moved along for a drop go back at once: the drop's tile now
        // takes the first place, so they stay where they are.
        makeRoom(0, animated: false)
        reloadData()
        let again = items.indices.filter { selected.contains(key(items[$0])) }.map { IndexPath(item: $0, section: itemSection) }
        selectItems(at: Set(again), scrollPosition: [])

        guard landing, window?.isVisible == true else { return }
        let before = Set(old.map(key))
        let arrived = items.indices.filter { !before.contains(key(items[$0])) }
        guard !arrived.isEmpty else { return }
        layoutSubtreeIfNeeded()  // makes the tiles now, to animate
        let cells = arrived.compactMap { item(at: IndexPath(item: $0, section: itemSection)) as? StashItemCell }
        if !Motion.isReduced { cells.forEach { $0.land() } }
        // Several at once: how many, above the first in view.
        guard arrived.count > 1, let first = cells.first(where: { visibleRect.intersects($0.view.frame) }) else { return }
        TileTag.show("+\(arrived.count)", above: first.view.frame, in: self)
    }

    /// Reloads to show `items` after piles fanned out or gathered: tiles slide
    /// from where they were to where they now are; a pile's items spread out
    /// of it, or fly back into it and go. With Reduce Motion on, they're just
    /// where they now are.
    func rearrange(showing items: [StashItem], after old: [StashItem]) {
        let key: (StashItem) -> String = { $0.url.path(percentEncoded: false) }
        let staying = Set(items.map(key))
        var was: [String: NSRect] = [:]
        var leaving: [(picture: NSImage, frame: NSRect, stack: String)] = []
        for cell in visibleItems() {
            guard let index = indexPath(for: cell), index.section == itemSection, old.indices.contains(index.item) else { continue }
            let item = old[index.item]
            was[key(item)] = cell.view.frame
            if !staying.contains(key(item)), let stack = item.stack, let picture = Self.picture(of: cell.view) {
                leaving.append((picture, cell.view.frame, stack.path(percentEncoded: false)))
            }
        }
        reload(showing: items, after: old, landing: false)
        guard window?.isVisible == true, !Motion.isReduced else { return }
        layoutSubtreeIfNeeded()
        // Where each tile ends up, from the layout: a tile just made may not be there yet.
        let frame = { (index: Int) in self.layoutAttributesForItem(at: IndexPath(item: index, section: self.itemSection))?.frame }
        let piles = Dictionary(items.indices.filter { items[$0].isStack }.compactMap { index in
            frame(index).map { (key(items[index]), $0) }
        }, uniquingKeysWith: { first, _ in first })
        // How far `from` is from `to`, middle to middle, in the layer the tiles' layers are in.
        let offset = { (from: NSRect, to: NSRect) -> CGSize in
            let a = self.convertToLayer(NSPoint(x: from.midX, y: from.midY)), b = self.convertToLayer(NSPoint(x: to.midX, y: to.midY))
            return CGSize(width: a.x - b.x, height: a.y - b.y)
        }
        var fanned = 0
        for case let cell as StashItemCell in visibleItems() {
            guard let index = indexPath(for: cell)?.item, items.indices.contains(index), let now = frame(index) else { continue }
            let item = items[index]
            if let from = was[key(item)] {
                let by = offset(from, now)
                if abs(by.width) > 0.5 || abs(by.height) > 0.5 { cell.slide(from: by) }
            } else if let stack = item.stack, let pile = piles[stack.path(percentEncoded: false)] {
                cell.fanOut(from: offset(pile, now), delay: Double(fanned) * 0.025)
                fanned += 1
            }
        }
        for gone in leaving {
            guard let pile = piles[gone.stack] else { continue }
            gather(gone.picture, from: gone.frame, into: pile)
        }
    }

    /// A tile's picture, to fly back into its pile once the tile has gone.
    private static func picture(of view: NSView) -> NSImage? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    /// `picture`, at `frame`, shrinks into `pile` and fades (both in the grid's points).
    private func gather(_ picture: NSImage, from frame: NSRect, into pile: NSRect) {
        guard let host = layer else { return }
        let flier = CALayer()
        flier.contents = picture
        flier.frame = convertToLayer(frame)
        flier.zPosition = 10
        host.addSublayer(flier)
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: flier.position)
        move.toValue = NSValue(point: convertToLayer(NSPoint(x: pile.midX, y: pile.midY)))
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 0.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [move, shrink, fade]
        group.duration = 0.24
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        CATransaction.begin()
        CATransaction.setCompletionBlock { flier.removeFromSuperlayer() }
        flier.opacity = 0
        flier.add(group, forKey: "gather")
        CATransaction.commit()
    }

    /// A pile dragged out is its items: each becomes a drag item of its own,
    /// as several tiles would, so Finder or Mail gets the files themselves.
    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent,
                                       source: any NSDraggingSource) -> NSDraggingSession {
        var dragged: [NSDraggingItem] = []
        let side = StashItemCell.iconSize
        let scale = window?.backingScaleFactor ?? 2
        for item in items {
            guard let url = item.item as? URL, let pile = pileAt?(url), pile.isStack, !pile.contents.isEmpty else {
                dragged.append(item)
                continue
            }
            let tile = item.draggingFrame
            let top = isFlipped ? tile.minY + 6 : tile.maxY - 6 - side
            for (index, inside) in pile.contents.enumerated() {
                let shift = CGFloat(min(index, 4)) * 3
                let square = NSRect(x: tile.midX - side / 2 + shift, y: top + (isFlipped ? shift : -shift), width: side, height: side)
                let picture = ThumbnailLoader.shared.cached(for: inside, size: side, scale: scale)
                    ?? NSWorkspace.shared.icon(forFile: inside.url.path(percentEncoded: false))
                let each = NSDraggingItem(pasteboardWriter: DragOut.writer(for: inside))
                // The frame stretches what it shows, so it takes the picture's shape.
                let size = picture.size.fitted(in: side)
                each.setDraggingFrame(NSRect(x: square.midX - size.width / 2, y: square.midY - size.height / 2,
                                             width: size.width, height: size.height), contents: picture)
                dragged.append(each)
            }
        }
        let session = super.beginDraggingSession(with: dragged, event: event, source: source)
        if dragged.count > items.count { session.draggingFormation = .pile }
        return session
    }

    /// Copied: each of these tiles sends out a ring, and "Copied" shows above
    /// the first one in view.
    func showCopied(_ indexPaths: Set<IndexPath>) {
        let cells = indexPaths.sorted().compactMap { item(at: $0) as? StashItemCell }
            .filter { visibleRect.intersects($0.view.frame) }
        cells.forEach { $0.sendRing() }
        guard let first = cells.first else { return }
        TileTag.show("Copied", above: first.view.frame, in: self)
    }

    /// Where the tile for item `index` is on screen, if it's in view.
    func screenRect(ofItemAt index: Int) -> NSRect? {
        guard let window, let tile = item(at: IndexPath(item: index, section: itemSection))?.view.frame,
              visibleRect.intersects(tile) else { return nil }
        return window.convertToScreen(convert(tile, to: nil))
    }

    /// The selected items, by their place among the items, in order.
    var selectedItemIndexes: [Int] {
        selectionIndexPaths.filter { $0.section == itemSection }.map(\.item).sorted()
    }

    /// An item's tile is at `point`, not a copy's on its way in.
    private func isItem(at point: NSPoint) -> Bool {
        indexPathForItem(at: point)?.section == itemSection
    }

    // MARK: Copies on their way in

    /// Where this is on (the panel and tear-offs), what's still copying into
    /// the shelf after a moment shows first, in a section of its own.
    var showsCopies = false {
        didSet { if showsCopies { register(CopyingCell.self, forItemWithIdentifier: CopyingCell.identifier) } }
    }
    /// The items' section: after the copies', where they show.
    var itemSection: Int { showsCopies ? 1 : 0 }
    /// What the copies' tiles show, newest first.
    private(set) var copies: [IncomingCopy] = []
    private var copiesShown: Set<UUID> = []

    /// Catches up with what's copying into the shelf called `shelf` that isn't
    /// among `items` yet (one that's landed stays until its item shows). How
    /// far along they are shows at once; returns whether tiles came or went,
    /// for the caller to reload them (`reloadCopies`, or everything).
    func updateCopies(into shelf: String, apartFrom items: [StashItem]) -> Bool {
        guard showsCopies else { return false }
        let names = Set(items.map(\.name))
        let now = IncomingCopies.shared.copies(into: shelf).filter { !names.contains($0.name) }
        let changed = now.map(\.id) != copies.map(\.id)
        copies = now
        copiesShown.formIntersection(now.map(\.id))
        if !changed {
            for case let cell as CopyingCell in visibleItems() {
                if let copy = now.first(where: { $0.id == cell.copyID }) { cell.update(copy) }
            }
        }
        return changed
    }

    /// Reloads just the copies' tiles: the items' stay as they are, selected or not.
    func reloadCopies() {
        guard showsCopies else { return }
        if numberOfSections > 1 { reloadSections(IndexSet(integer: 0)) } else { reloadData() }
    }

    /// The tile for the copy at `indexPath`, in the copies' section. A new one fades in.
    func copyCell(at indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = makeItem(withIdentifier: CopyingCell.identifier, for: indexPath)
        let copy = copies[indexPath.item]
        (cell as? CopyingCell)?.show(copy, appearing: copiesShown.insert(copy.id).inserted)
        return cell
    }

    /// The flow layout's insets for `section`: none for the copies' while there
    /// aren't any, so the items sit as they would without them; with some, a
    /// row's spacing between them and the items.
    func inset(forSection section: Int, normally inset: NSEdgeInsets, lineSpacing: CGFloat) -> NSEdgeInsets {
        guard showsCopies, !copies.isEmpty else { return section == itemSection ? inset : NSEdgeInsetsZero }
        var inset = inset
        if section == itemSection { inset.top = lineSpacing } else { inset.bottom = 0 }
        return inset
    }

    /// The grab shelf is never the key window: the first click must start a drag.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Making room for a drop

    /// A drag from another app is over the grid: the tiles move along a
    /// place for each thing it brings, opening the first places, where those
    /// land (newest first), and move back if it leaves. Dropped, the room
    /// stays open until they're there (`reload`), or for a couple of seconds
    /// if they don't come. Not with Reduce Motion.
    private var roomMade = 0
    private var closeRoom: Task<Void, Never>?
    /// The most places it opens: past this, the rest just turn up.
    private static let mostRoom = 12

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingEntered(sender)
        makeRoom(room(for: sender, operation))
        return operation
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let operation = super.draggingUpdated(sender)
        makeRoom(room(for: sender, operation))
        return operation
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        makeRoom(0)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let accepted = super.performDragOperation(sender)
        guard accepted, roomMade > 0 else {
            makeRoom(0)
            return accepted
        }
        closeRoom = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.makeRoom(0)
        }
        return accepted
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        super.draggingEnded(sender)
        if closeRoom == nil { makeRoom(0) }
    }

    /// Places for what's being dragged in from another app, if it can be dropped.
    private func room(for sender: any NSDraggingInfo, _ operation: NSDragOperation) -> Int {
        guard !operation.isEmpty, sender.draggingSource == nil else { return 0 }
        return min(Self.mostRoom, max(1, sender.draggingPasteboard.pasteboardItems?.count ?? 1))
    }

    /// Moves the visible tiles along `places` (back with 0).
    private func makeRoom(_ places: Int, animated: Bool = true) {
        closeRoom?.cancel()
        closeRoom = nil
        guard places != roomMade, places == 0 || !Motion.isReduced else { return }
        roomMade = places
        let section = itemSection
        let count = numberOfItems(inSection: section)
        let frame = { (index: Int) in self.layoutAttributesForItem(at: IndexPath(item: index, section: section))?.frame }
        for path in indexPathsForVisibleItems() where path.section == section {
            guard let cell = item(at: path) as? StashItemCell, let from = frame(path.item) else { continue }
            var offset = CGSize.zero
            if places > 0, let to = place(path.item + places, count: count, frame: frame) {
                offset = CGSize(width: to.minX - from.minX, height: to.minY - from.minY)
            }
            cell.makeRoom(by: offset, animated: animated)
        }
    }

    /// Where the tile at `index` goes: its own frame, or past the last tile,
    /// along the rows after it.
    private func place(_ index: Int, count: Int, frame: (Int) -> NSRect?) -> NSRect? {
        if index < count { return frame(index) }
        guard count > 0, let first = frame(0), var slot = frame(count - 1) else { return nil }
        let second = frame(1).flatMap { $0.minY == first.minY ? $0 : nil }
        let along = second.map { $0.minX - first.minX } ?? slot.width + 6
        let lineSpacing = (collectionViewLayout as? NSCollectionViewFlowLayout)?.minimumLineSpacing ?? 6
        for _ in count...index {
            slot = slot.maxX + along <= bounds.width
                ? slot.offsetBy(dx: along, dy: 0)
                : NSRect(x: first.minX, y: slot.maxY + lineSpacing, width: slot.width, height: slot.height)
        }
        return slot
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.keyCode, modifiers) {
        case (49, []): onTogglePreview?()          // Space
        case (51, [.command]): onDelete?()         // ⌘⌫
        case (31, [.command]): onOpen?()           // ⌘O
        default: super.keyDown(with: event)        // ⌘A and arrows are handled by NSCollectionView
        }
    }

    /// Where the second click of a double-click on an item went down: it opens
    /// the item when it's let go there, not when it presses, which may be the
    /// start of a drag.
    private var doubleClickStart: NSPoint?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        doubleClickStart = event.clickCount == 2 && isItem(at: point) ? point : nil
        super.mouseDown(with: event)
    }

    /// A drag out never gets here (the drag takes the release); one that went
    /// nowhere has moved off.
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard let start = doubleClickStart else { return }
        doubleClickStart = nil
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - start.x, point.y - start.y) <= 4, isItem(at: point) { onOpen?() }
    }

    // MARK: Hover

    /// The tile under the pointer, lit faintly to show what you'd grab. One
    /// tracking area for the whole grid, since tiles are reused as it scrolls;
    /// always on, since Seashell is never the active app.
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHover()
    }

    /// Scrolling moves the tiles under a pointer that stays put.
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        updateHover()
    }

    /// Reloading makes the tiles afresh; they're laid out here.
    override func layout() {
        super.layout()
        updateHover()
    }

    /// Asks where the pointer is rather than trusting the last event: a window
    /// that closed with the pointer inside never hears it leave.
    private func updateHover() {
        guard let window, window.isVisible else { return showHover(at: nil) }
        showHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    /// Lights the tile at `point`, the pointer's place in the grid, and only
    /// that one; a pile there is skimmed.
    func showHover(at point: NSPoint?) {
        let point = point.flatMap { visibleRect.contains($0) ? $0 : nil }
        let hovered = point.flatMap(indexPathForItem)
        for case let cell as StashItemCell in visibleItems() {
            let isHovered = hovered != nil && indexPath(for: cell) == hovered
            cell.isHovered = isHovered
            cell.skim(at: isHovered ? point.map { ($0.x - cell.view.frame.minX) / max(cell.view.frame.width, 1) } : nil)
        }
    }

    /// Right-clicking an item that isn't selected selects just that item first, like Finder.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let indexPath = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
              indexPath.section == itemSection else { return nil }
        if !selectionIndexPaths.contains(indexPath) {
            deselectAll(nil)
            selectItems(at: [indexPath], scrollPosition: [])
        }
        return contextMenu?()
    }
}

/// One item in the grid. Files and folders show a thumbnail and their name.
/// Text shows as a note card with its first lines, or in its color if it's a
/// color code (`#FF7A59`); a link as a card with its title and site. A cloud badge marks items that are only in iCloud.
@MainActor
final class StashItemCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("StashItemCell")
    // Sizes at the current text size (see UIScale).
    static var iconSize: CGFloat { UIScale.pt(56) }
    static var tileSize: NSSize { NSSize(width: UIScale.pt(92), height: UIScale.pt(104)) }

    /// Where a tile stands among stacks: a pile (fanned open or not), one of
    /// an open pile's items, or neither.
    enum StackRole: Equatable {
        case none
        case pile(open: Bool)
        case inOpenStack
    }

    // Files and folders
    private let icon = NSImageView()
    // Stacks
    private let pile = PileView()
    // Labels let the mouse through: AppKit makes wrapping labels selectable, and a
    // selectable label would start a text selection instead of dragging the item.
    private let name = PassThroughLabel(wrappingLabelWithString: "")
    // Text
    private let noteCard = CardView(color: NoteTint.color, fill: NoteTint.fill, border: NoteTint.border)
    private let noteText = PassThroughLabel(wrappingLabelWithString: "")
    /// The words at the card's top, or a color's code at its bottom.
    private var noteTextAtTop: NSLayoutConstraint?
    private var noteTextAtBottom: NSLayoutConstraint?
    // Links
    private let linkCard = CardView(color: LinkTint.card, fill: LinkTint.fill, border: LinkTint.border)
    private let linkSymbol = NSImageView()
    private let linkTitle = PassThroughLabel(wrappingLabelWithString: "")
    private let linkSite = PassThroughLabel(labelWithString: "")

    private let cloudBadge = NSImageView()
    /// Arrived from another Mac, an iPhone or Finder since the panel was last open.
    private let pearl = PearlView()
    /// The shadow under a tile lifted by the pointer, outside it only.
    private let liftShadow = CALayer()
    private var shownURL: URL?
    private var iconWidth: NSLayoutConstraint?
    private var iconHeight: NSLayoutConstraint?
    private var pearlSize: [NSLayoutConstraint] = []

    override func loadView() {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8

        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.imageAlignment = .alignBottom  // a wide picture sits just above its name
        name.alignment = .center
        // The lines are laid out beforehand (TileName), Finder's way. In case
        // one still runs over: truncating line-break modes turn wrapping off in
        // AppKit, so wrap by word and let the last visible line end in "…".
        name.maximumNumberOfLines = 2
        name.lineBreakMode = .byWordWrapping
        name.cell?.truncatesLastVisibleLine = true

        noteText.textColor = .labelColor
        noteText.maximumNumberOfLines = 5  // what fits in one tile at 13 pt
        noteText.lineBreakMode = .byWordWrapping
        noteText.cell?.truncatesLastVisibleLine = true

        linkSymbol.image = NSImage(systemSymbolName: "link", accessibilityDescription: "Link")
        linkSymbol.contentTintColor = LinkTint.symbol
        linkTitle.alignment = .center
        linkTitle.maximumNumberOfLines = 2  // at this size, 3 lines would push the site off the card
        linkTitle.lineBreakMode = .byWordWrapping
        linkTitle.cell?.truncatesLastVisibleLine = true
        linkSite.textColor = .secondaryLabelColor
        linkSite.alignment = .center
        linkSite.lineBreakMode = .byTruncatingMiddle

        cloudBadge.image = NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: "In iCloud only")
        cloudBadge.contentTintColor = .secondaryLabelColor
        pearl.isHidden = true

        liftShadow.shadowColor = NSColor.black.cgColor
        liftShadow.shadowOpacity = 0
        liftShadow.shadowRadius = 5
        view.layer?.insertSublayer(liftShadow, at: 0)

        Self.add([noteText], to: noteCard)
        Self.add([linkSymbol, linkTitle, linkSite], to: linkCard)
        // The pearl top left: the cloud badge has the top right.
        Self.add([icon, pile, name, noteCard, linkCard, cloudBadge, pearl], to: view)
        pearlSize = [pearl.widthAnchor.constraint(equalToConstant: 10), pearl.heightAnchor.constraint(equalToConstant: 10)]
        let iconWidth = icon.widthAnchor.constraint(equalToConstant: Self.iconSize)
        let iconHeight = icon.heightAnchor.constraint(equalToConstant: Self.iconSize)
        pile.isHidden = true
        self.iconWidth = iconWidth
        self.iconHeight = iconHeight
        let noteTextAtTop = noteText.topAnchor.constraint(equalTo: noteCard.topAnchor, constant: 6)
        self.noteTextAtTop = noteTextAtTop
        noteTextAtBottom = noteText.bottomAnchor.constraint(equalTo: noteCard.bottomAnchor, constant: -6)
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconWidth,
            iconHeight,
            pile.topAnchor.constraint(equalTo: icon.topAnchor),
            pile.leadingAnchor.constraint(equalTo: icon.leadingAnchor),
            pile.trailingAnchor.constraint(equalTo: icon.trailingAnchor),
            pile.bottomAnchor.constraint(equalTo: icon.bottomAnchor),
            name.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),

            // Cards fill the tile, inset so the selection highlight shows around them.
            noteCard.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            noteCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
            noteCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            noteCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            noteTextAtTop,
            noteText.leadingAnchor.constraint(equalTo: noteCard.leadingAnchor, constant: 6),
            noteText.trailingAnchor.constraint(equalTo: noteCard.trailingAnchor, constant: -6),
            noteText.bottomAnchor.constraint(lessThanOrEqualTo: noteCard.bottomAnchor, constant: -6),

            linkCard.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            linkCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
            linkCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            linkCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            linkSymbol.topAnchor.constraint(equalTo: linkCard.topAnchor, constant: 10),
            linkSymbol.centerXAnchor.constraint(equalTo: linkCard.centerXAnchor),
            linkTitle.topAnchor.constraint(equalTo: linkSymbol.bottomAnchor, constant: 6),
            linkTitle.leadingAnchor.constraint(equalTo: linkCard.leadingAnchor, constant: 5),
            linkTitle.trailingAnchor.constraint(equalTo: linkCard.trailingAnchor, constant: -5),
            linkSite.topAnchor.constraint(greaterThanOrEqualTo: linkTitle.bottomAnchor, constant: 2),
            linkSite.bottomAnchor.constraint(equalTo: linkCard.bottomAnchor, constant: -6),
            linkSite.leadingAnchor.constraint(equalTo: linkCard.leadingAnchor, constant: 4),
            linkSite.trailingAnchor.constraint(equalTo: linkCard.trailingAnchor, constant: -4),

            cloudBadge.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            cloudBadge.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            cloudBadge.widthAnchor.constraint(equalToConstant: 16),
            cloudBadge.heightAnchor.constraint(equalToConstant: 16),

            pearl.topAnchor.constraint(equalTo: view.topAnchor, constant: 3),
            pearl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
        ] + pearlSize)
        self.view = view
        imageView = icon
        textField = name
    }

    override var isSelected: Bool {
        didSet { updateBackground() }
    }

    /// Under the pointer (the grid keeps it): a faint grey, alike in Light and
    /// Dark Mode, and lifted a little toward you, unless Reduce Motion is on.
    var isHovered = false {
        didSet { if isHovered != oldValue { updateBackground() } }
    }

    /// Shows the pearl for something new; `isNew` as configured.
    var isNew = false {
        didSet { pearl.isHidden = !isNew }
    }

    /// An open pile and its items share a faint tint of the accent color, so
    /// they read as one band; an open pile spreads its cards.
    var stackRole = StackRole.none {
        didSet {
            guard stackRole != oldValue else { return }
            pile.isOpen = stackRole == .pile(open: true)
            updateBackground()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        updateLift(animated: false)
        view.layer?.removeAnimation(forKey: "land")
        view.layer?.removeAnimation(forKey: "slide")
        view.layer?.removeAnimation(forKey: "fan out")
        makeRoom(by: .zero, animated: false)
    }

    /// How far along it has moved to make room for a drop, in the grid's points.
    private var roomOffset = CGSize.zero

    /// Moved along by `offset` (in the grid's points, y down) while a drop
    /// is coming, or back with `.zero`; added to whatever else it's doing
    /// (lifted, landing).
    func makeRoom(by offset: CGSize, animated: Bool) {
        guard let layer = view.layer, offset != roomOffset else { return }
        let up = Motion.upward(for: layer)
        let shift = { (size: CGSize) in NSValue(size: CGSize(width: size.width, height: -up * size.height)) }
        let from = roomOffset
        roomOffset = offset
        layer.removeAnimation(forKey: "making room")
        guard animated || offset != .zero else { return }
        let move = CABasicAnimation(keyPath: "transform.translation")
        move.fromValue = shift(from)
        move.toValue = shift(offset)
        move.isAdditive = true
        move.duration = animated ? 0.22 : 0
        move.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.4, 1)
        move.fillMode = .forwards
        move.isRemovedOnCompletion = offset == .zero
        layer.add(move, forKey: "making room")
    }

    private func updateBackground() {
        let band = stackRole == .inOpenStack || stackRole == .pile(open: true)
        view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).cgColor
            : isHovered ? NSColor(white: 0.5, alpha: 0.14).cgColor
            : band ? NSColor.controlAccentColor.withAlphaComponent(0.09).cgColor : nil
        updateLift(animated: true)
    }

    /// Hovered: 2 pt up, 4% bigger, with a soft shadow below.
    private func updateLift(animated: Bool) {
        guard let layer = view.layer else { return }
        let lifted = isHovered && !Motion.isReduced
        if lifted {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let bounds = layer.bounds
            let outline = CGPath(roundedRect: bounds, cornerWidth: 8, cornerHeight: 8, transform: nil)
            liftShadow.frame = bounds
            liftShadow.shadowPath = outline
            liftShadow.shadowOffset = CGSize(width: 0, height: -2 * Motion.upward(for: liftShadow))
            // Only outside the tile: inside, it would darken what's on it.
            let outside = CAShapeLayer()
            let around = CGMutablePath()
            around.addRect(bounds.insetBy(dx: -16, dy: -16))
            around.addPath(outline)
            outside.path = around
            outside.fillRule = .evenOdd
            liftShadow.mask = outside
            CATransaction.commit()
        }
        Motion.ease(layer, "transform", to: NSValue(caTransform3D: lifted ? Motion.transform(for: layer, scale: 1.04, rise: 2)
                                                                      : CATransform3DIdentity), animated: animated)
        Motion.ease(liftShadow, "shadowOpacity", to: Float(lifted ? 0.22 : 0), animated: animated)
    }

    /// Slides from `offset` away (in its layer's superlayer) to where it is.
    func slide(from offset: CGSize) {
        guard let layer = view.layer else { return }
        let move = CASpringAnimation(keyPath: "transform.translation")
        move.fromValue = NSValue(size: offset)
        move.toValue = NSValue(size: .zero)
        move.isAdditive = true
        move.damping = 22
        move.stiffness = 260
        move.duration = move.settlingDuration
        layer.add(move, forKey: "slide")
    }

    /// Comes out of its pile, `offset` away (in its layer's superlayer): from
    /// small and faint there to full size here, overshooting a little.
    func fanOut(from offset: CGSize, delay: CFTimeInterval) {
        guard let layer = view.layer else { return }
        let start = CATransform3DConcat(Motion.transform(for: layer, scale: 0.45),
                                        CATransform3DMakeTranslation(offset.width, offset.height, 0))
        let grow = CASpringAnimation(keyPath: "transform")
        grow.fromValue = NSValue(caTransform3D: start)
        grow.toValue = NSValue(caTransform3D: layer.transform)
        grow.damping = 17
        grow.stiffness = 240
        grow.duration = grow.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = grow.duration
        group.beginTime = CACurrentMediaTime() + delay
        group.fillMode = .backwards
        layer.add(group, forKey: "fan out")
    }

    /// Springs in: from 60% to a little past full size and back, fading in.
    func land() {
        guard let layer = view.layer else { return }
        let grow = CAKeyframeAnimation(keyPath: "transform")
        grow.values = [0.6, 1.05, 0.985, 1].map { NSValue(caTransform3D: Motion.transform(for: layer, scale: $0)) }
        grow.keyTimes = [0, 0.55, 0.8, 1]
        grow.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                                CAMediaTimingFunction(name: .easeInEaseOut)]
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = 0.34
        layer.add(group, forKey: "land")
    }

    /// One ring in the accent color, out from the tile and fading; with
    /// Reduce Motion on, an outline that fades where it is.
    func sendRing() {
        guard let layer = view.layer else { return }
        let ring = CAShapeLayer()
        ring.frame = layer.bounds
        ring.path = CGPath(roundedRect: layer.bounds, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ring.fillColor = nil
        ring.lineWidth = 2
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.strokeColor = NSColor.controlAccentColor.cgColor
        }
        ring.opacity = 0
        layer.addSublayer(ring)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        var animations: [CAAnimation] = [fade]
        if !Motion.isReduced {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = 1.14
            animations.append(grow)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = Motion.isReduced ? 0.6 : 0.5
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "ring")
        CATransaction.commit()
    }

    /// The pearl grows in, as the panel opens.
    func popPearl() {
        guard isNew else { return }
        pearl.pearl.pop()
    }

    /// Fonts and sizes for the current text size; tiles are reconfigured when it changes.
    private func applyTextSize() {
        let tile = Self.tileSize
        iconWidth?.constant = Self.iconSize
        iconHeight?.constant = Self.iconSize
        name.font = UIScale.font(12)
        name.preferredMaxLayoutWidth = tile.width - 8
        pearlSize.forEach { $0.constant = UIScale.pt(10) }
        noteText.font = UIScale.font(13)  // same as the note editor
        noteText.preferredMaxLayoutWidth = tile.width - 22  // card inset 10, padding 12
        linkSymbol.symbolConfiguration = .init(pointSize: UIScale.pt(18), weight: .medium)
        linkTitle.font = UIScale.font(14, weight: .semibold)
        linkTitle.preferredMaxLayoutWidth = tile.width - 20
        linkSite.font = UIScale.font(13)
    }

    /// `scale`: the backing scale of the screen the grid is on, for thumbnails.
    /// `isNew`: it arrived since the panel was last open (the panel only).
    func configure(with item: StashItem, thumbnails: ThumbnailLoader, scale: CGFloat, isNew: Bool = false,
                   stackRole: StackRole = .none) {
        applyTextSize()
        shownURL = item.url
        stack = nil
        loadPicture = nil
        self.isNew = isNew
        self.stackRole = stackRole
        let cloudOnly = item.cloud == .cloudOnly
        cloudBadge.isHidden = !cloudOnly
        let title = item.url.deletingPathExtension().lastPathComponent
        thumbnails.fetchIfOnlyInICloud(item)

        switch item.kind {
        case .text:
            show(.text)
            // Read in the background (file coordination can wait on iCloud); the
            // title stands in until then.
            let showText: @MainActor @Sendable (String?) -> Void = { [weak self] preview in
                guard let self, self.shownURL == item.url else { return }
                self.noteText.stringValue = preview.map { String($0.prefix(400)) } ?? title
                self.showColor(preview.flatMap(ColorCode.init))
                // Hovering shows only what the card can't: the rest of the text,
                // or why it shows just the name.
                if let preview {
                    self.view.toolTip = self.cardCutsShort(preview) ? preview : nil
                } else {
                    self.view.toolTip = cloudOnly ? "\(title) (in iCloud)" : nil
                }
            }
            showText(thumbnails.cachedText(for: item))
            thumbnails.loadText(item, completion: showText)
        case .link:
            show(.link)
            showLinkTitle(title)
            let showLink: @MainActor @Sendable (URL?) -> Void = { [weak self] link in
                guard let self, self.shownURL == item.url else { return }
                self.linkSite.stringValue = link?.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? ""
                self.view.toolTip = link.map { "\(title)\n\($0.absoluteString)" } ?? title
            }
            showLink(thumbnails.cachedLink(for: item))
            thumbnails.loadLink(item, completion: showLink)
        case .stack:
            show(.stack)
            let lines = showName(of: item)
            let count = item.contents.count
            name.spokenText = "\(item.name), a stack of \(count) items"
            view.toolTip = TileName.isShortened(lines, from: item.name) ? "\(item.name) (\(count) items)" : "\(count) items"
            stack = item
            loadPicture = { [weak self] index in
                guard let self else { return }
                let inside = item.contents[index], size = Self.iconSize
                self.pile.show(thumbnails.cached(for: inside, size: size, scale: scale)
                    ?? NSWorkspace.shared.icon(forFile: inside.url.path(percentEncoded: false)), at: index)
                thumbnails.fetchIfOnlyInICloud(inside)
                thumbnails.load(inside, size: size, scale: scale) { [weak self] image in
                    // Still this stack, holding what it did.
                    guard let self, self.stack == item else { return }
                    self.pile.show(image, at: index)
                }
            }
            pile.show(count: count)
            loadPictures()
        case .file, .folder:
            show(.file)
            let lines = showName(of: item)
            name.spokenText = item.name  // read whole, not as two broken lines
            view.toolTip = TileName.isShortened(lines, from: item.name) ? item.name : nil
            let size = Self.iconSize
            icon.image = thumbnails.cached(for: item, size: size, scale: scale)
                ?? NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false))
            thumbnails.load(item, size: size, scale: scale) { [weak self] image in
                guard let self, self.shownURL == item.url else { return }
                self.icon.image = image
            }
        }
    }

    /// `item`'s name under the tile, as the lines it returns.
    @discardableResult
    private func showName(of item: StashItem) -> [String] {
        let lines = TileName.lines(item.name, fits: nameFits)
        name.stringValue = lines.joined(separator: "\n")
        return lines
    }

    // MARK: Skimming a pile

    /// The stack this tile shows, if it's one; and what brings the picture of
    /// the item at an index in it: for the few that show, as they come up.
    private var stack: StashItem?
    private var loadPicture: ((Int) -> Void)?

    /// The pointer at `place` across the tile, 0 at its left edge to 1 at its
    /// right: a pile shows the item that far through it, with its name, as the
    /// pointer moves. Nil (the pointer gone) puts it back. An open pile's items
    /// are out beside it already, so it stays as it is.
    func skim(at place: CGFloat?) {
        guard let stack else { return }
        let index = stackRole == .pile(open: true) ? nil : place.flatMap { Skim.index(at: $0, of: stack.contents.count) }
        guard index != pile.skimmed else { return }
        pile.skimmed = index
        loadPictures()
        showName(of: index.map { stack.contents[$0] } ?? stack)
    }

    private func loadPictures() {
        for index in pile.visible where !pile.hasPicture(at: index) { loadPicture?(index) }
    }

    /// Whether a line of a file's name fits under the tile at the current text
    /// size: its width less the label's insets (4 pt a side) and the text's own
    /// padding (2 pt a side), with a point to spare for rounding.
    private func nameFits(_ line: String) -> Bool {
        let width = (line as NSString).size(withAttributes: [.font: name.font ?? UIScale.font(12)]).width
        return width <= Self.tileSize.width - 8 - 4 - 1
    }

    /// Whether the note card leaves some of `text` out: more lines than it
    /// shows. Measured by a label like the card's, since measuring the text by
    /// hand doesn't wrap quite as a label does.
    private func cardCutsShort(_ text: String) -> Bool {
        let measure = Self.measure
        measure.font = noteText.font
        measure.preferredMaxLayoutWidth = noteText.preferredMaxLayoutWidth
        measure.stringValue = text
        measure.maximumNumberOfLines = 0
        let whole = measure.intrinsicContentSize.height
        measure.maximumNumberOfLines = noteText.maximumNumberOfLines
        return whole > measure.intrinsicContentSize.height + 0.5
    }

    private static let measure: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: "")
        label.lineBreakMode = .byWordWrapping
        return label
    }()

    /// The note card in `color`, its code on one line at the bottom, as large
    /// as fits; or as any other text's, with nil.
    private func showColor(_ color: ColorCode?) {
        noteCard.swatch = color.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha) }
        if let color {
            let code = noteText.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            noteText.stringValue = code
            let room = noteText.preferredMaxLayoutWidth - 4 - 1  // the text's own padding, and a point for rounding
            let fonts = stride(from: 13, through: 8, by: -0.5).map { UIScale.font($0, weight: .medium) }
            noteText.font = fonts.first { (code as NSString).size(withAttributes: [.font: $0]).width <= room } ?? fonts.last
            noteText.textColor = NSColor(name: nil) {
                color.suitsDarkText(over: $0.isDark ? 0.2 : 0.9) ? NSColor(white: 0, alpha: 0.85) : .white
            }
        } else {
            noteText.font = UIScale.font(13)
            noteText.textColor = .labelColor
        }
        // The one going first, so they're never both on.
        (color == nil ? noteTextAtBottom : noteTextAtTop)?.isActive = false
        (color == nil ? noteTextAtTop : noteTextAtBottom)?.isActive = true
    }

    /// A word too long for the card breaks at a syllable, with a hyphen
    /// ("Light-" / "house"), not wherever the line runs out.
    private func showLinkTitle(_ title: String) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        style.hyphenationFactor = 1
        linkTitle.attributedStringValue = NSAttributedString(string: title, attributes: [
            .font: linkTitle.font ?? UIScale.font(14, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
    }

    private func show(_ kind: StashItem.Kind) {
        icon.isHidden = kind == .text || kind == .link || kind == .stack
        if icon.isHidden { icon.image = nil }  // a reused tile may still hold another file's thumbnail
        pile.isHidden = kind != .stack
        name.isHidden = kind == .text || kind == .link
        noteCard.isHidden = kind != .text
        linkCard.isHidden = kind != .link
    }

    /// What a drag shows. macOS builds it from the icon and name by default;
    /// text and links show their card instead.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let card: NSView? = !noteCard.isHidden ? noteCard : (!linkCard.isHidden ? linkCard : nil)
        guard let card, let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else {
            return super.draggingImageComponents
        }
        card.cacheDisplay(in: card.bounds, to: rep)
        let image = NSImage(size: card.bounds.size)
        image.addRepresentation(rep)
        let component = NSDraggingImageComponent(key: .icon)
        component.contents = image
        component.frame = card.frame
        return [component]
    }

    private static func add(_ subviews: [NSView], to parent: NSView) {
        for subview in subviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(subview)
        }
    }
}

/// A word in a small accent-colored tag above a tile ("Copied", or "+3" for
/// several items landing): it rises a little and fades. With Reduce Motion
/// on, it shows and goes where it is.
@MainActor
final class TileTag: NSView {
    private let label: NSTextField

    private init(_ text: String) {
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        wantsLayer = true
        label.font = UIScale.font(11, weight: .semibold)
        label.textColor = .white
        label.sizeToFit()
        addSubview(label)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    /// Over the tile at `tile` (in `grid`'s coordinates), or just inside its
    /// top if the row above is out of view.
    static func show(_ text: String, above tile: NSRect, in grid: NSView) {
        let tag = TileTag(text)
        let text = tag.label.frame.size
        let size = NSSize(width: (text.width + 14).rounded(), height: (text.height + 4).rounded())
        tag.label.frame.origin = NSPoint(x: ((size.width - text.width) / 2).rounded(), y: ((size.height - text.height) / 2).rounded())
        // The grid is flipped: smaller y is higher up.
        var y = tile.minY - size.height - 2
        if y < grid.visibleRect.minY + 2 { y = tile.minY + 4 }
        tag.frame = NSRect(origin: NSPoint(x: (tile.midX - size.width / 2).rounded(), y: y), size: size)
        tag.alphaValue = 0
        grid.addSubview(tag)
        let rise: CGFloat = Motion.isReduced ? 0 : 6
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            tag.animator().alphaValue = 1
        })
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 1.1
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            tag.animator().setFrameOrigin(NSPoint(x: tag.frame.minX, y: tag.frame.minY - rise))
        }, completionHandler: {
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.25
                    tag.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated { tag.removeFromSuperview() }
                })
            }
        })
    }
}

/// The faint yellow notes are drawn in, alike on Stash's note cards and the
/// Notes card. Opacities of `color`, washed over the card underneath; Light
/// Mode needs a little more to show.
@MainActor
enum NoteTint {
    static let color = NSColor.systemYellow
    static let fill = Opacity(light: 0.10, dark: 0.06)
    static let border = Opacity(light: 0.30, dark: 0.22)
    /// The selected note in the Notes list, and one under the pointer.
    static let selection = Opacity(light: 0.22, dark: 0.16)
    static let hover = Opacity(light: 0.11, dark: 0.08)
    /// A row of a note in another color: always washed in it, a little more
    /// under the pointer, and most when selected.
    static let colored = Opacity(light: 0.14, dark: 0.14)
    static let coloredHover = Opacity(light: 0.20, dark: 0.20)
    static let coloredSelection = Opacity(light: 0.32, dark: 0.30)
}

/// Link cards are neutral, with only the link symbol in blue: a blue card
/// would look selected.
@MainActor
enum LinkTint {
    static let card = NSColor.labelColor
    static let fill = Opacity(light: 0.04, dark: 0.06)
    static let border = Opacity(light: 0.14, dark: 0.18)
    static let symbol = NSColor.systemBlue
}

extension NSSize {
    /// The largest size of these proportions that fits a square of side `side`.
    func fitted(in side: CGFloat) -> NSSize {
        guard width > 0, height > 0 else { return NSSize(width: side, height: side) }
        let scale = side / max(width, height)
        return NSSize(width: width * scale, height: height * scale)
    }
}

/// An opacity that can differ between Light and Dark Mode.
struct Opacity {
    let light: CGFloat
    let dark: CGFloat

    init(light: CGFloat, dark: CGFloat) {
        self.light = light
        self.dark = dark
    }

    init(_ both: CGFloat) {
        self.init(light: both, dark: both)
    }

    func value(in appearance: NSAppearance) -> CGFloat {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
    }
}

/// A rounded, tinted card. Drawn rather than layer-styled, so it can be
/// captured for a drag image and follows light and dark mode.
final class CardView: NSView {
    private let color: NSColor
    private let fill: Opacity
    private let border: Opacity
    /// A color to show, all over, instead of the card's own faint tint.
    var swatch: NSColor? {
        didSet { if swatch != oldValue { needsDisplay = true } }
    }

    init(color: NSColor, fill: Opacity = Opacity(0.18), border: Opacity = Opacity(0.45)) {
        self.color = color
        self.fill = fill
        self.border = border
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks and drags go to the tile underneath, which the grid handles.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        (swatch ?? color.withAlphaComponent(fill.value(in: effectiveAppearance))).setFill()
        path.fill()
        // A swatch's edge is neutral, so white shows on a light panel and black on a dark one.
        (swatch == nil ? color.withAlphaComponent(border.value(in: effectiveAppearance)) : .labelColor.withAlphaComponent(0.2)).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// What tiles show that has to be read from disk: Quick Look thumbnails, and
/// the text or address of text and link items. Loaded in the background and
/// cached per file, modification date and whether it's on this Mac yet
/// (thumbnails per size and scale too). One for every grid: the panel, the grab
/// shelf and tear-offs show the same items.
@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let thumbnails = Loads<NSImage>()
    private let texts = Loads<NSString>()
    private let links = Loads<NSURL>()

    /// Text and link items only in iCloud are fetched once a tile shows them,
    /// so the card shows their words or address rather than the file's name.
    /// Only small ones (snippets and links are a few hundred bytes), once each;
    /// the tile redraws when the download lands, as for any item that changes.
    func fetchIfOnlyInICloud(_ item: StashItem) {
        guard item.cloud == .cloudOnly, item.kind == .text || item.kind == .link,
              fetching.insert(item.url).inserted else { return }
        let url = item.url
        Task.detached(priority: .utility) {
            // The size iCloud reports for a file not yet downloaded.
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 1_000_000 else { return }
            try? CloudStatus.startDownloading(url)
        }
    }

    private var fetching: Set<URL> = []

    func cachedText(for item: StashItem) -> String? {
        texts.cached(key(for: item)) as String?
    }

    /// Nil if it can't be read (too big, not text, or only in iCloud).
    func loadText(_ item: StashItem, completion: @escaping @MainActor (String?) -> Void) {
        let url = item.url
        texts.load(key(for: item), completion: { completion($0 as String?) }) {
            await Task.detached { ItemContent.preview(of: url, maxCharacters: 1000) }.value.map { $0 as NSString }
        }
    }

    func cachedLink(for item: StashItem) -> URL? {
        links.cached(key(for: item)) as URL?
    }

    func loadLink(_ item: StashItem, completion: @escaping @MainActor (URL?) -> Void) {
        let url = item.url
        links.load(key(for: item), completion: { completion($0 as URL?) }) {
            await Task.detached { ItemContent.link(of: url) }.value.map { $0 as NSURL }
        }
    }

    /// A download doesn't change the modification date, but what Quick Look
    /// can show for it does.
    private func key(for item: StashItem) -> String {
        let here = item.cloud == .local || item.cloud == .downloaded
        return "\(item.url.path(percentEncoded: false))|\(item.modified?.timeIntervalSince1970 ?? 0)|\(here ? "here" : "cloud")"
    }

    func cached(for item: StashItem, size: CGFloat, scale: CGFloat) -> NSImage? {
        thumbnails.cached(thumbnailKey(for: item, size: size, scale: scale))
    }

    /// Calls `completion` only with a thumbnail, never for one that failed.
    func load(_ item: StashItem, size: CGFloat, scale: CGFloat, completion: @escaping @MainActor (NSImage) -> Void) {
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: size, height: size),
                                                   scale: scale, representationTypes: .all)
        let isPicture = UTType(filenameExtension: item.url.pathExtension)?.conforms(to: .image) == true
        thumbnails.load(thumbnailKey(for: item, size: size, scale: scale), completion: { $0.map(completion) }) {
            let image = await withCheckedContinuation { continuation in
                // Called on a background queue; @Sendable keeps Swift from treating it as main-thread-only.
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { @Sendable representation, _ in
                    continuation.resume(returning: representation?.cgImage)
                }
            }
            return image.map { Self.thumbnail($0, within: size, rounded: isPicture) }
        }
    }

    /// `image` as large as fits a square of side `size`, in its own
    /// proportions. A picture's corners are rounded a little; a document's
    /// page keeps its square ones, as in Finder.
    private static func thumbnail(_ image: CGImage, within size: CGFloat, rounded: Bool) -> NSImage {
        let fitted = NSSize(width: image.width, height: image.height).fitted(in: size)
        let thumbnail = NSImage(cgImage: image, size: fitted)
        guard rounded, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return thumbnail }
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // A sixteenth of the tile's picture, but never more than half a thin picture's side.
        let radius = min(size / 16 * whole.width / fitted.width, whole.width / 2, whole.height / 2)
        context.addPath(CGPath(roundedRect: whole, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(image, in: whole)
        return context.makeImage().map { NSImage(cgImage: $0, size: fitted) } ?? thumbnail
    }

    /// A thumbnail made for one icon size or screen doesn't do for another.
    private func thumbnailKey(for item: StashItem, size: CGFloat, scale: CGFloat) -> String {
        "\(key(for: item))|\(size)@\(scale)x"
    }
}

/// Cached values, and the loads still on their way: asked again for one that's
/// coming (a grid reloading while thumbnails are made), it waits for that load
/// instead of starting another.
@MainActor
private final class Loads<Value: AnyObject> {
    private let cache = NSCache<NSString, Value>()
    /// Keys whose load brought nothing (text only in iCloud, a file Quick Look
    /// can't draw): not tried again on every reload. A download or an edit
    /// changes the key, and that one is tried.
    private var failed: Set<String> = []
    private var waiting: [String: [@MainActor (Value?) -> Void]] = [:]

    func cached(_ key: String) -> Value? {
        cache.object(forKey: key as NSString)
    }

    /// Calls `completion` with what `load` brings (nil if it couldn't), unless
    /// it's cached already or brought nothing before.
    func load(_ key: String, completion: @escaping @MainActor (Value?) -> Void,
              _ load: @escaping @MainActor () async -> Value?) {
        guard cached(key) == nil, !failed.contains(key) else { return }
        guard waiting[key] == nil else {
            waiting[key]?.append(completion)
            return
        }
        waiting[key] = [completion]
        Task {
            let value = await load()
            if let value {
                cache.setObject(value, forKey: key as NSString)
            } else {
                failed.insert(key)
            }
            waiting.removeValue(forKey: key)?.forEach { $0(value) }
        }
    }
}
