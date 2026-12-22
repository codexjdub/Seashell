import AppKit
import SeashellCore

/// Watches for a shake of the pointer with ⌥ held and no mouse button down:
/// the gesture for the grab shelf. ⌥ keeps it from firing when you shake the
/// pointer just to find it (macOS enlarges the pointer on a plain shake).
///
/// It listens for ⌥ and follows the pointer only while ⌥ is held: watching
/// every mouse move would wake Seashell over 100 times a second whenever the
/// pointer moves. (Hearing modifier keys needs no Accessibility permission.)
@MainActor
final class OptionShakeWatcher {
    var onShake: ((NSPoint) -> Void)?

    /// Nil when shaking is off in Settings.
    private var detector: ShakeDetector?
    private var keyMonitors: [Any] = []
    private var pointerMonitors: [Any] = []

    /// Starts watching, or stops altogether when shaking is off.
    func setShakeSensitivity(_ sensitivity: ShakeSensitivity) {
        detector = sensitivity.detector
        detector == nil ? stop() : start()
    }

    private func start() {
        guard keyMonitors.isEmpty else { return }
        keyMonitors = Self.monitor(.flagsChanged) { [weak self] in self?.modifiersChanged($0) }
        Log.info(keyMonitors.count == 2 ? "Watching for ⌥-shake" : "Couldn’t watch for ⌥; ⌥-shake won’t open the grab shelf")
    }

    private func stop() {
        guard !keyMonitors.isEmpty else { return }
        stopFollowingPointer()
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
        Log.info("Stopped watching for ⌥-shake (shaking is off)")
    }

    private func modifiersChanged(_ event: NSEvent) {
        Self.isOptionAlone(event) ? followPointer() : stopFollowingPointer()
    }

    private func followPointer() {
        guard pointerMonitors.isEmpty else { return }
        detector?.reset()
        pointerMonitors = Self.monitor(.mouseMoved) { [weak self] in self?.pointerMoved($0) }
    }

    private func stopFollowingPointer() {
        pointerMonitors.forEach(NSEvent.removeMonitor)
        pointerMonitors = []
    }

    private func pointerMoved(_ event: NSEvent) {
        // ⌥ can be let go unheard, e.g. while a password field has the keyboard.
        guard Self.isOptionAlone(event) else { return stopFollowingPointer() }
        let point = NSEvent.mouseLocation
        if detector?.add(x: point.x, at: event.timestamp) == true {
            onShake?(point)
        }
    }

    private static func isOptionAlone(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .shift, .option, .control]) == .option
    }

    /// Global for events in other apps; local for Seashell's own windows.
    private static func monitor(_ events: NSEvent.EventTypeMask, _ handle: @escaping @MainActor (NSEvent) -> Void) -> [Any] {
        let global = NSEvent.addGlobalMonitorForEvents(matching: events) { event in
            MainActor.assumeIsolated { handle(event) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            MainActor.assumeIsolated { handle(event) }
            return event
        }
        return [global, local].compactMap { $0 }
    }
}

/// The grab shelf: pops up next to the pointer on ⌥-shake with the most recent
/// items from every shelf, to drag straight out (a copy lands; the item stays).
/// It goes away after a drag out, a click elsewhere, or when the pointer moves
/// well away, unless pinned; More… opens the full panel.
@MainActor
final class GrabShelf: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    static let maxItems = 8
    private static let columns = 4
    private static let padding: CGFloat = 12
    private static let spacing: CGFloat = 6

    var onMore: ((NSPoint) -> Void)?
    /// The seal on its edge opens Settings, like the panel's.
    var onSettings: (() -> Void)?
    /// After an item is dropped somewhere: where, so its app can come forward.
    var onDraggedOut: ((NSPoint) -> Void)?

    private let store: StashStore
    private var items: [StashItem] = []
    private let grid = StashGridView()
    private let layout = NSCollectionViewFlowLayout()
    private let title = NSTextField(labelWithString: "Recent in Stash")
    private let emptyLabel = NSTextField(labelWithString: "Nothing in Stash yet")
    private lazy var moreButton = NSButton(title: "More…", target: self, action: #selector(moreClicked))
    private lazy var panel = makePanel()
    private var monitors: [Any] = []
    private var isDragging = false
    private var gridTop: NSLayoutConstraint?
    private lazy var seal = Seal.button(target: self, action: #selector(sealClicked), toolTip: "Seashell Settings")
    /// Sizes around the seal and the pill, written at Small and scaled with the text.
    private var scaledConstraints: [(constraint: NSLayoutConstraint, base: CGFloat)] = []
    private var sealCenter: NSLayoutConstraint?
    /// Pin, and close while pinned, over the bottom right corner like the panel's.
    private let pill = NSVisualEffectView()
    private var pillHeight: NSLayoutConstraint?
    private lazy var pinButton = PillButton(target: self, action: #selector(togglePin))
    private lazy var closeButton = PillButton(target: self, action: #selector(closeClicked))
    /// Pinned, it stays up through clicks elsewhere, the pointer moving away
    /// and drags out, and moves by its header, until closed or ⌥-shaken away.
    /// Each ⌥-shake shows it unpinned.
    private var isPinned = false {
        didSet {
            panel.isMovableByWindowBackground = isPinned
            updatePin()
        }
    }
    private(set) var isShowing = false
    /// Counts showings, so a fold still running when it shows again doesn't
    /// put it away afterwards.
    private var showings = 0
    /// Moving away doesn't count until then: the end of the shake itself can
    /// carry the pointer off before you reach for the shelf.
    private var shownAt = ContinuousClock.now
    private static let grace: Duration = .seconds(1)
    /// How far the pointer can wander from the shelf before it goes away.
    private static let reach: CGFloat = 220

    init(store: StashStore) {
        self.store = store
        super.init()
        observeChanges { [weak self] in self?.refresh() }
    }

    /// A second ⌥-shake while it's up puts it away, pinned or not.
    func toggle(at point: NSPoint) {
        isShowing ? hide(reason: "⌥-shake again") : show(at: point)
    }

    func show(at point: NSPoint) {
        showings += 1
        stopFolding()
        items = store.recentItems(limit: Self.maxItems)
        title.font = UIScale.font(13, weight: .semibold)
        emptyLabel.font = UIScale.font(13)
        moreButton.font = UIScale.font(12)
        layout.itemSize = StashItemCell.tileSize
        gridTop?.constant = Self.padding + UIScale.pt(28)
        isPinned = false
        let size = fill()
        panel.setFrameOrigin(Self.origin(near: point, size: size))
        panel.orderFrontRegardless()
        isShowing = true
        shownAt = .now
        watchForLeaving()
        fanOut(from: point)
        Log.info("⌥-shake: grab shelf shown with \(items.count) item\(items.count == 1 ? "" : "s")")
    }

    func hide(reason: String) {
        guard isShowing else { return }
        isShowing = false
        stopWatching()
        foldAway(toward: NSEvent.mouseLocation)
        Log.info("Grab shelf hidden (\(reason))")
    }

    // MARK: Fanning out and folding away

    private var cells: [StashItemCell] {
        (0..<items.count).compactMap { grid.item(at: IndexPath(item: $0, section: 0)) as? StashItemCell }
    }

    /// Where on the grid a screen point is, kept inside it: the tiles come
    /// from (and go to) the side of the shelf nearest the pointer.
    private func gridPoint(nearest point: NSPoint) -> NSPoint {
        let inWindow = panel.convertPoint(fromScreen: point)
        let inGrid = grid.convert(inWindow, from: nil)
        let bounds = grid.bounds
        return NSPoint(x: min(max(inGrid.x, bounds.minX), bounds.maxX), y: min(max(inGrid.y, bounds.minY), bounds.maxY))
    }

    /// From `point` (in the grid) to the middle of `cell`, as its layer moves:
    /// small at `point`, and the layer's own transform once there.
    private func transform(of cell: StashItemCell, atPoint point: NSPoint) -> CATransform3D? {
        guard let layer = cell.view.layer else { return nil }
        let frame = cell.view.frame
        let dx = point.x - frame.midX
        // How far up, in the grid's terms (flipped, y grows down), then in its layer's.
        let up = (point.y - frame.midY) * (grid.isFlipped ? -1 : 1)
        let dy = up * Motion.upward(for: layer)
        return CATransform3DConcat(Motion.transform(for: layer, scale: 0.2), CATransform3DMakeTranslation(dx, dy, 0))
    }

    /// Each tile flies out from the pointer's side to its place, one after
    /// another with a small overshoot; the shelf around them fades in.
    /// They can be grabbed meanwhile (only their pictures move).
    private func fanOut(from point: NSPoint) {
        guard !Motion.isReduced else { return }
        panel.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        grid.layoutSubtreeIfNeeded()
        let start = gridPoint(nearest: point)
        let now = CACurrentMediaTime()
        for (index, cell) in cells.enumerated() {
            guard let layer = cell.view.layer, let from = transform(of: cell, atPoint: start) else { continue }
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: from)
            move.toValue = NSValue(caTransform3D: layer.transform)
            move.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.12
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = 0.3
            group.beginTime = now + Double(index) * 0.025
            group.fillMode = .backwards
            layer.add(group, forKey: "fan")
        }
    }

    /// The tiles fold back toward the pointer's side, last first, the shelf
    /// fades, and then it goes. At once with Reduce Motion on.
    private func foldAway(toward point: NSPoint) {
        let cells = self.cells
        guard !Motion.isReduced, !cells.isEmpty, panel.isVisible else { return panel.orderOut(nil) }
        panel.ignoresMouseEvents = true
        let end = gridPoint(nearest: point)
        let now = CACurrentMediaTime()
        let step = 0.015, length = 0.16
        for (order, cell) in cells.reversed().enumerated() {
            guard let layer = cell.view.layer, let to = transform(of: cell, atPoint: end) else { continue }
            layer.removeAnimation(forKey: "fan")
            let move = CABasicAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? layer.transform)
            move.toValue = NSValue(caTransform3D: to)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [move, fade]
            group.duration = length
            group.beginTime = now + Double(order) * step
            group.timingFunction = CAMediaTimingFunction(name: .easeIn)
            group.fillMode = .both
            group.isRemovedOnCompletion = false
            layer.add(group, forKey: "fold")
        }
        let total = length + Double(cells.count - 1) * step
        let showing = showings
        NSAnimationContext.runAnimationGroup { context in
            context.duration = total
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.7, 0, 1, 1)
            panel.animator().alphaValue = 0
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(total + 0.02))
            guard let self, showings == showing, !isShowing else { return }
            panel.orderOut(nil)
            stopFolding()
        }
    }

    /// Ready to show again: whole, and taking clicks.
    private func stopFolding() {
        grid.visibleItems().forEach { $0.view.layer?.removeAnimation(forKey: "fold") }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
    }

    /// Shows `items` and sizes the window to fit them all.
    private func fill() -> NSSize {
        emptyLabel.isHidden = !items.isEmpty
        grid.reloadData()
        _ = panel  // built first, so its seal constraints exist to size
        let shelf = Self.size(for: items.count)
        for (constraint, base) in scaledConstraints { constraint.constant = UIScale.pt(base) }
        sealCenter?.constant = Seal.centerOffset(inHeight: shelf.height)
        updatePin()
        // The window is a little wider than the shelf, for the seal on its edge.
        let size = NSSize(width: shelf.width + UIScale.pt(Seal.sideRoom), height: shelf.height)
        panel.setContentSize(size)
        return size
    }

    /// While it's up (pinned, that can be a while), items stashed meanwhile
    /// show; its top edge stays put as it grows or shrinks, as far as the
    /// screen allows (it may have been moved to the bottom of it).
    private func refresh() {
        let recent = store.recentItems(limit: Self.maxItems)
        guard isShowing, recent != items else { return }
        items = recent
        let old = panel.frame
        let size = fill()
        panel.setFrameOrigin(Self.onScreen(NSPoint(x: old.minX, y: old.maxY - size.height), size: size,
                                           near: NSPoint(x: old.midX, y: old.maxY)))
    }

    private static func size(for count: Int) -> NSSize {
        let tile = StashItemCell.tileSize
        let columns = max(1, min(count, Self.columns))
        let rows = max(1, Int(ceil(Double(count) / Double(Self.columns))))
        let header = UIScale.pt(28)
        // All of them at once, never scrolling; a couple of points spare so rounding
        // at any text size can't push a column or row out.
        let width = CGFloat(columns) * tile.width + CGFloat(columns - 1) * spacing + 2 * padding + 2
        let gridHeight = count == 0 ? UIScale.pt(40) : CGFloat(rows) * tile.height + CGFloat(rows - 1) * spacing + 2
        // Tall enough, empty, for the pill to clear the seal.
        return NSSize(width: max(width, UIScale.pt(240)), height: max(header + gridHeight + 2 * padding, UIScale.pt(140)))
    }

    /// Above the pointer, like the drop shelf; kept on screen.
    private static func origin(near point: NSPoint, size: NSSize) -> NSPoint {
        var origin = NSPoint(x: point.x - size.width / 2, y: point.y + 30)
        if let visible = NSScreen.containing(point)?.visibleFrame, origin.y + size.height > visible.maxY - 8 {
            origin.y = point.y - 30 - size.height
        }
        return onScreen(origin, size: size, near: point)
    }

    /// `origin`, moved as little as it takes for the shelf to fit on the screen holding `point`.
    private static func onScreen(_ origin: NSPoint, size: NSSize, near point: NSPoint) -> NSPoint {
        guard let visible = NSScreen.containing(point)?.visibleFrame else { return origin }
        return NSPoint(x: min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8),
                       y: min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8))
    }

    // MARK: Going away

    /// A click outside, or the pointer moving well away (not while dragging out).
    private func watchForLeaving() {
        stopWatching()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hide(reason: "click elsewhere") }
        }) {
            monitors.append(global)
        }
        if let moves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.hideIfFarAway() }
        }) {
            monitors.append(moves)
        }
    }

    private func hideIfFarAway() {
        guard !isDragging, ContinuousClock.now - shownAt > Self.grace,
              !panel.frame.insetBy(dx: -Self.reach, dy: -Self.reach).contains(NSEvent.mouseLocation) else { return }
        hide(reason: "pointer moved away")
    }

    private func stopWatching() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    @objc private func sealClicked() {
        hide(reason: "seal clicked")
        onSettings?()
    }

    @objc private func togglePin() {
        isPinned.toggle()
        // Unpinned, it goes away again as it did, from where it is now.
        isPinned ? stopWatching() : watchForLeaving()
        Log.info(isPinned ? "Grab shelf pinned" : "Grab shelf unpinned")
    }

    @objc private func closeClicked() {
        hide(reason: "close button")
    }

    private func updatePin() {
        pinButton.image = PanelController.symbol(isPinned ? "pin.fill" : "pin", isPinned ? "Unpin" : "Pin")
        pinButton.contentTintColor = isPinned ? .controlAccentColor : .secondaryLabelColor
        pinButton.toolTip = isPinned ? "Unpin: go away when clicking elsewhere or moving away"
                                     : "Pin: stay up after a drag out or a click elsewhere (drag the header to move it)"
        closeButton.image = PanelController.symbol("xmark", "Close")
        closeButton.isHidden = !isPinned
        // A circle around the pin alone; it grows down for close.
        let buttons: CGFloat = isPinned ? 2 : 1
        pillHeight?.constant = UIScale.pt(buttons * PanelController.pillButtonSize + (buttons - 1) * 4 + 8)
    }

    @objc private func moreClicked() {
        let point = NSEvent.mouseLocation
        hide(reason: "More…")
        onMore?(point)
    }

    // MARK: Items

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: StashItemCell.identifier, for: indexPath)
        (cell as? StashItemCell)?.configure(with: items[indexPath.item], thumbnails: .shared,
                                                scale: collectionView.window?.backingScaleFactor ?? 2)
        return cell
    }

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool {
        true
    }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        DragOut.writer(for: items[indexPath.item])
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        isDragging = true
        if indexPaths.count > 1 { session.draggingFormation = .pile }  // as Finder does
        let names = indexPaths.sorted().map { items[$0.item].name }.joined(separator: ", ")
        Log.info("Grab shelf: dragging out \(names)")
        ItemActions.startDownloading(ItemActions.spread(indexPaths.map { items[$0.item] }))
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        endedAt screenPoint: NSPoint, dragOperation operation: NSDragOperation) {
        isDragging = false
        Log.info(operation.isEmpty ? "Grab shelf: drag out ended, not taken" : "Grab shelf: drag out taken")
        guard !operation.isEmpty else { return }
        if !isPinned { hide(reason: "dropped") }
        onDraggedOut?(screenPoint)
    }

    // MARK: Building

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size(for: 1)),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Over the pull-down panel. Floating first: setting it resets the level.
        panel.isFloatingPanel = true
        panel.level = PanelController.shelfLevel
        panel.hidesOnDeactivate = false
        panel.allowsToolTipsWhenApplicationIsInactive = true  // Seashell never is active
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true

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
        grid.allowsMultipleSelection = false
        grid.backgroundColors = [.clear]
        grid.register(StashItemCell.self, forItemWithIdentifier: StashItemCell.identifier)
        grid.dataSource = self
        grid.pileAt = { [weak self] url in self?.items.first { $0.url == url && $0.isStack } }
        grid.delegate = self
        // Out to other apps as a copy; the item stays in Stash.
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.setDraggingSourceOperationMask([], forLocal: true)

        title.textColor = .secondaryLabelColor
        emptyLabel.textColor = .tertiaryLabelColor
        moreButton.bezelStyle = .accessoryBarAction
        moreButton.toolTip = "Open the panel"

        // A collection view lays out its items inside a scroll view; this one is
        // sized to show them all and never scrolls or bounces.
        let scroll = FixedScrollView()
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        for view in [title, moreButton, scroll, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(view)
        }
        let p = Self.padding
        let gridTop = scroll.topAnchor.constraint(equalTo: background.topAnchor, constant: p + UIScale.pt(28))
        self.gridTop = gridTop
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: background.topAnchor, constant: p),
            title.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: p + 2),
            moreButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            moreButton.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -p),
            scroll.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: p),
            scroll.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -p),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -p),
            gridTop,
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
        ])
        // The pill under it: its top stays put, so the pin doesn't move when
        // close appears below it.
        let size = PanelController.pillButtonSize
        pill.material = .popover
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.masksToBounds = true
        pill.layer?.cornerRadius = UIScale.pt(PanelController.pillWidth) / 2
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Close"
        let buttons = NSStackView(views: [pinButton, closeButton])
        buttons.orientation = .vertical
        buttons.spacing = 4
        buttons.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(buttons)
        let pillHeight = pill.heightAnchor.constraint(equalToConstant: 0)
        self.pillHeight = pillHeight

        // The shelf, with the seal a fifth of the way down its right edge.
        let container = NSView()
        for view in [background, seal, pill] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        let scaled: [(NSLayoutConstraint, CGFloat)] = [
            (container.trailingAnchor.constraint(equalTo: background.trailingAnchor), Seal.sideRoom),
            (seal.trailingAnchor.constraint(equalTo: background.trailingAnchor), Seal.overhang),
            (seal.widthAnchor.constraint(equalToConstant: 0), Seal.size),
            (seal.heightAnchor.constraint(equalToConstant: 0), Seal.size),
            (background.bottomAnchor.constraint(equalTo: pill.topAnchor), PanelController.cornerInset + 4 + 2 * size + 12),
            (pill.widthAnchor.constraint(equalToConstant: 0), PanelController.pillWidth),
            (pinButton.widthAnchor.constraint(equalToConstant: 0), size),
            (pinButton.heightAnchor.constraint(equalToConstant: 0), size),
            (closeButton.widthAnchor.constraint(equalToConstant: 0), size),
            (closeButton.heightAnchor.constraint(equalToConstant: 0), size),
        ]
        scaledConstraints = scaled.map { (constraint: $0.0, base: $0.1) }
        for (constraint, base) in scaledConstraints { constraint.constant = UIScale.pt(base) }
        let sealCenter = seal.centerYAnchor.constraint(equalTo: background.topAnchor, constant: 60)
        self.sealCenter = sealCenter
        NSLayoutConstraint.activate(scaledConstraints.map(\.constraint) + [
            background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            background.topAnchor.constraint(equalTo: container.topAnchor),
            background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            sealCenter,
            pillHeight,
            pill.centerXAnchor.constraint(equalTo: seal.centerXAnchor),
            buttons.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            buttons.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        panel.contentView = container
        return panel
    }
}

/// A scroll view that never shows scroll bars or scrolls. The collection view
/// turns its scroll bar back on as it lays out, and with a mouse connected
/// that bar takes room from the grid, squeezing it to three columns.
final class FixedScrollView: NSScrollView {
    override var hasVerticalScroller: Bool {
        get { false }
        set {}
    }

    override var hasHorizontalScroller: Bool {
        get { false }
        set {}
    }

    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }
}
