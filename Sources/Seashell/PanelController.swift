import AppKit
import SeashellCore

/// The pull-down panel: slides out from under the menu bar on the display the
/// pointer is on, and shows Stash (shelf tabs and items) and Notes. Taken out
/// (the top button beside it), the same panel becomes an ordinary window you
/// can move and size, until it's closed or put back.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    private static let pinnedKey = "panelPinned"
    /// Just below the menu bar's, so it slides out from under it.
    static let level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
    /// For the shelves that pop up at the pointer, which go over the panel.
    static let shelfLevel = NSWindow.Level(rawValue: level.rawValue + 1)

    private(set) var isOpen = false {
        didSet { if isOpen != oldValue { onOpenChanged?() } }
    }
    /// Whenever it opens or closes.
    var onOpenChanged: (() -> Void)?
    /// Pinned: clicking elsewhere doesn't close it (Esc, pushing up and the menu
    /// still do). Remembered until unpinned, across closes and launches.
    private var isPinned = UserDefaults.standard.bool(forKey: PanelController.pinnedKey) {
        didSet {
            UserDefaults.standard.set(isPinned, forKey: Self.pinnedKey)
            updatePinButton()
        }
    }
    /// Taken out as a window: moves by any empty spot, resizes from every
    /// edge, stays when you click elsewhere and sits among other windows.
    /// Closing it puts it back for next time; open when Seashell quits, it
    /// comes back where it was.
    private(set) var isOut = false {
        didSet { PanelLayoutMemory.isOut = isOut }
    }
    /// Taken out and pinned: above every other window.
    private var isOnTop = PanelLayoutMemory.outOnTop {
        didSet { PanelLayoutMemory.outOnTop = isOnTop }
    }
    /// Seashell itself is moving the window (for a new text size), which
    /// doesn't change where it's remembered.
    private var isPlacing = false
    /// The display it's open on.
    private var openDisplay: CGDirectDisplayID?
    /// The display it last opened on: opening on another, a glint runs along its top.
    private var lastDisplay: CGDirectDisplayID?
    /// The panel's rounded backdrop, which the glint runs along.
    private weak var backdrop: NSView?
    /// Clicks for which this answers true don't count as "outside", e.g. on
    /// Seashell's own menu bar icon, which may live outside Seashell's process.
    var ignoresClick: ((NSPoint) -> Bool)?
    /// ⌘, in the panel.
    var openSettings: (() -> Void)?
    /// A shelf's tab dragged out of the panel.
    var onTearOff: ((Shelf, NSPoint) -> Void)? {
        get { stash.onTearOff }
        set { stash.onTearOff = newValue }
    }
    /// A shelf renamed, in the panel or in Finder: its old and new names.
    var onShelfRenamed: ((String, String) -> Void)? {
        get { stash.onRenamed }
        set { stash.onRenamed = newValue }
    }

    private let stash: StashPanelController
    private let notes: NotesPanelController
    private lazy var panel = makePanel()
    private let stashCard = PanelCard()
    /// The yellow of the note cards in Stash, so notes look alike in both.
    private let notesCard = PanelCard(isNotes: true)
    private var splitConstraint: NSLayoutConstraint?
    /// Sizes beside the panel (app icon, pill, buttons), written at Small and scaled with the text.
    private var scaledConstraints: [(constraint: NSLayoutConstraint, base: CGFloat)] = []
    private let pill = NSVisualEffectView()
    static let pillWidth: CGFloat = 34
    /// From the panel's edges to the cards, and between them.
    static let cardInset: CGFloat = 8
    static let pillButtonSize: CGFloat = 26
    /// From the panel's bottom edge to the pill.
    static let cornerInset: CGFloat = 6
    private lazy var closeButton: NSButton = {
        let button = PillButton(target: self, action: #selector(closeButtonClicked))
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = "Close (also when pinned)"
        return button
    }()
    private lazy var pinButton = PillButton(target: self, action: #selector(togglePin))
    /// Takes it out as a window, or puts it back under the menu bar.
    private lazy var outButton: NSButton = PillButton(target: self, action: #selector(toggleOut))
    /// Only taken out: under the menu bar the top stays put.
    private let topHandle = DragHandle(.vertical)
    /// The app icon at the top of the pill; opens Settings.
    private lazy var iconButton: SealView = {
        Seal.button(target: self, action: #selector(iconClicked), toolTip: "Seashell Settings")
    }()
    private var clickMonitor: Any?
    private let dragPasteboard = NSPasteboard(name: .drag)
    /// Drag pasteboard change count at a left press outside the panel, until its release.
    private var changeCountAtPressOutside: Int?
    /// Items dragged out of a shelf, until they leave the panel or are let go.
    private var dragOutWatch: Task<Void, Never>?
    /// Moves it under the menu bar a frame at a time: following a pull or a
    /// push, and sliding down and up.
    private lazy var mover = PanelMover(window: panel)
    /// How far past its place the panel slides before settling back.
    private static let settleDepth: CGFloat = 4
    /// Springs for taking over from the fingers, at the speed they were going:
    /// the rest of the way down (passing its place a little, as if settling),
    /// back under the menu bar, back down into place, and on up to close.
    private static let springOpen = PanelMover.Springiness(frequency: 17, damping: 0.72)
    private static let springBack = PanelMover.Springiness(frequency: 26, damping: 1)
    private static let springHome = PanelMover.Springiness(frequency: 22, damping: 0.9)
    private static let springClose = PanelMover.Springiness(frequency: 26, damping: 1)
    /// The opening slide's curve: quick, then easing into place.
    private static let slideDownCurve = TimingCurve(0.25, 0.8, 0.4, 1)
    /// A pull down or push up at the top edge under way, which the panel follows.
    private enum Peek {
        /// Peeking out from under the menu bar on `display`, toward `home`, its place open.
        case opening(display: CGDirectDisplayID?, home: CGRect)
        /// Lifted toward the menu bar from `home`.
        case closing(home: CGRect)
    }
    private var peek: Peek?
    /// How far it follows the fingers: as far as the pull or push needs to go, a little more.
    private static let peekDistance: CGFloat = 48

    init(store: StashStore, notesStore: NotesStore, noteWindows: NoteWindows, mover: FileMover, dropper: StashDropper) {
        stash = StashPanelController(store: store, mover: mover, dropper: dropper)
        notes = NotesPanelController(store: notesStore, windows: noteWindows)
        super.init()
        stash.onDraggedOut = { [weak self] point in self?.droppedElsewhere(at: point) }
        notes.onDraggedOut = { [weak self] point in self?.droppedElsewhere(at: point) }
        stash.onShelfDrop = { [weak self] in self?.notes.catReact(.shelfDrop) }
        stash.onDragOutBegan = { [weak self] in self?.waveWhenDragLeaves() }
        observeChanges { [weak self] in self?.textSizeChanged() }
    }

    /// An open panel grows or shrinks with the text size, on the display it's on.
    private func textSizeChanged() {
        _ = UIScale.factor
        for (constraint, base) in scaledConstraints { constraint.constant = UIScale.pt(base) }
        pill.layer?.cornerRadius = UIScale.pt(Self.pillWidth) / 2
        updateButtons()
        guard isOpen, let screen = panel.screen else { return }
        stash.closePreview(animated: false)
        mover.stop()  // a slide still settling would go to the old size
        let frame = isOut ? outWindowFrame() : windowFrame(on: screen)
        // Taken out, it may have to shrink or move to fit the screen at the
        // new size; that isn't remembered, so it's back as it was at the old size.
        isPlacing = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.isPlacing = false }
        })
    }

    // The window is wider than the panel: the icon and pill stick out past its right edge,
    // and the same room is left empty on the left so the panel stays centered.

    private var sideSpace: CGFloat { UIScale.pt(PanelGeometry.sideColumn) }

    /// The window for the panel at its remembered size on `screen`.
    private func windowFrame(on screen: NSScreen) -> CGRect {
        windowFrame(around: PanelGeometry.frame(in: screen.visibleFrame, scale: UIScale.factor,
                                                size: PanelLayoutMemory.size(on: screen), sideSpace: sideSpace))
    }

    private func windowFrame(around panelFrame: CGRect) -> CGRect {
        panelFrame.insetBy(dx: -sideSpace, dy: 0)
    }

    /// Taken out: where it was left, at the size it was given, on screen.
    private func outWindowFrame() -> CGRect {
        let saved = PanelLayoutMemory.outFrame
        let topLeft = saved?.topLeft ?? CGPoint(x: panelFrame.minX, y: panelFrame.maxY)
        let size = saved?.size ?? CGSize(width: PanelGeometry.maxWidth, height: PanelGeometry.height)
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(topLeft) } ?? panel.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return panel.frame }
        return windowFrame(around: PanelGeometry.outFrame(size: size, topLeft: topLeft, scale: UIScale.factor,
                                                          in: visible, sideSpace: sideSpace))
    }

    /// Its spot, and its size at Small text so it follows the text size.
    private func rememberOutFrame() {
        let frame = panelFrame, scale = UIScale.factor
        PanelLayoutMemory.outFrame = (CGPoint(x: frame.minX, y: frame.maxY),
                                      CGSize(width: frame.width / scale, height: frame.height / scale))
    }

    /// The panel itself, without the room for the pill.
    private var panelFrame: CGRect {
        panel.frame.insetBy(dx: sideSpace, dy: 0)
    }

    /// Its frame and level while it's on screen.
    var shown: (frame: NSRect, level: NSWindow.Level)? { isShowing ? (panel.frame, panel.level) : nil }
    /// Taken out, put back, or pinned or unpinned out: its level may have changed.
    var onModeChanged: (() -> Void)?

    /// Open and actually on screen. Something else (Mission Control, say) can
    /// hide the panel while Seashell still thinks it's open.
    var isShowing: Bool {
        isOpen && panel.isVisible && panel.occlusionState.contains(.visible)
    }

    var stateDescription: String {
        "open: \(isOpen), visible: \(isOpen && panel.isVisible), on screen: \(isShowing), pinned: \(isPinned), out: \(isOut)"
    }

    /// Whether the shortcut or the menu would close it now, rather than open
    /// it or bring it forward. Taken out, only once no other window is over it.
    var togglesClosed: Bool {
        isOut ? isShowing && !isCovered : isShowing
    }

    /// Taken out: another window lies over part of it, another app's or one
    /// of Seashell's own (an unpinned note window or tear-off shelf). (Window
    /// owners and bounds don't need Screen Recording permission.)
    private var isCovered: Bool {
        guard let mainHeight = NSScreen.screens.first?.frame.maxY,
              let above = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .excludeDesktopElements],
                                                     CGWindowID(panel.windowNumber)) as? [[String: Any]]
        else { return false }
        // The panel itself, not the see-through room beside it.
        let frame = panelFrame
        let ours = CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
        return above.contains { info in
            guard info[kCGWindowLayer as String] as? Int == panel.level.rawValue,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo)
            else { return false }
            return bounds.intersects(ours)
        }
    }

    func toggle(reason: String) {
        togglesClosed ? close(reason: reason) : open(reason: reason)
    }

    /// Opens on `screen` (default: the one under the pointer). If already open
    /// on another screen, moves there. Taken out, it opens where it was left,
    /// or comes to the front if it's open.
    func open(on screen: NSScreen? = nil, reason: String) {
        if isOut { return openOut(reason: reason) }
        guard let screen = screen ?? NSScreen.underPointer ?? NSScreen.main else { return }
        // Already open there: nothing to do (comparing frames would restart the
        // slide-in whenever they differ by a fraction of a point). Lifted by a
        // push up that turned back into a pull down, it settles back into place.
        if isShowing, screen.displayID == openDisplay { return endPeek() }
        let frame = windowFrame(on: screen)

        let slidesDown = !isOpen
        // Peeking out there already: it slides the rest of the way from where it is.
        var peeking = false
        if case .opening(let display, _)? = peek, display == screen.displayID { peeking = true }
        peek = nil
        if slidesDown, !peeking {
            mover.stop()
            panel.setFrame(PanelGeometry.hiddenFrame(for: frame), display: false)
            panel.alphaValue = 0
        }
        // Becomes key without activating Seashell, so the app you're in stays in front.
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(stash.grid)
        notes.willShow()
        if slidesDown { stash.willShow() }
        if Motion.isReduced {
            mover.stop()
            panel.setFrame(frame, display: true)
            panel.alphaValue = 1
        } else if slidesDown {
            slideDown(to: frame, fromPull: peeking, on: screen)
        } else {
            // Already open on another display: it moves there.
            mover.stop()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
        if !isOpen {
            isOpen = true
            watchForClicksOutside()
        }
        openDisplay = screen.displayID
        if let last = lastDisplay, last != screen.displayID, NSScreen.screens.count > 1 {
            glint(after: Motion.isReduced ? 0 : slidesDown ? 0.3 : 0.2, on: screen.displayID)
        }
        lastDisplay = screen.displayID
        Log.info("Panel opened on \(screen.localizedName) (\(reason))")
    }

    /// Opened on another display than last time: once it's down, a soft
    /// glint runs along its top edge (0.6 s), saying "over here". With Reduce
    /// Motion on, the edge brightens and fades where it is.
    private func glint(after delay: TimeInterval, on display: CGDirectDisplayID?) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, isOpen, openDisplay == display, let backdrop, let layer = backdrop.layer else { return }
            let inset = UIScale.pt(18), height = UIScale.pt(2.5)
            let edge = Motion.layerRect(NSRect(x: inset, y: backdrop.bounds.maxY - height - 1,
                                               width: backdrop.bounds.width - 2 * inset, height: height), in: backdrop)
            let track = CALayer()
            track.frame = edge
            track.masksToBounds = true
            let shine = CAGradientLayer()
            shine.startPoint = CGPoint(x: 0, y: 0.5)
            shine.endPoint = CGPoint(x: 1, y: 0.5)
            backdrop.effectiveAppearance.performAsCurrentDrawingAppearance {
                let dark = backdrop.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let color = dark ? NSColor.white.withAlphaComponent(0.85) : NSColor.controlAccentColor.withAlphaComponent(0.7)
                shine.colors = [color.withAlphaComponent(0).cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
            }
            track.addSublayer(shine)
            CATransaction.begin()
            CATransaction.setCompletionBlock { track.removeFromSuperlayer() }
            if Motion.isReduced {
                shine.frame = track.bounds
                shine.colors = shine.colors.map { [$0[0], $0[1], $0[1], $0[2]] } ?? []
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 1, 0]
                fade.duration = 0.6
                shine.opacity = 0
                shine.add(fade, forKey: "glint")
            } else {
                let width = edge.width * 0.3
                shine.frame = CGRect(x: -width, y: 0, width: width, height: edge.height)
                let run = CABasicAnimation(keyPath: "position.x")
                run.fromValue = -width / 2
                run.toValue = edge.width + width / 2
                run.duration = 0.6
                run.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                shine.position.x = edge.width + width / 2
                shine.add(run, forKey: "glint")
            }
            layer.addSublayer(track)
            CATransaction.commit()
            Log.info("Panel: glint on another display")
        }
    }

    /// Down from under the menu bar into `frame`. Taking over from a pull, it
    /// springs on at the speed the fingers were going and settles in;
    /// otherwise it slides a little past and back up, as if it settled: 0.28 s in all.
    private func slideDown(to frame: CGRect, fromPull: Bool, on screen: NSScreen) {
        guard !fromPull else {
            panel.alphaValue = 1
            mover.spring(toY: frame.minY, Self.springOpen, settle: Self.settleDepth, on: screen)
            return
        }
        mover.slide([PanelMover.Leg(to: frame.minY - Self.settleDepth, duration: 0.2, timing: Self.slideDownCurve),
                     PanelMover.Leg(to: frame.minY, duration: 0.08, timing: .easeInEaseOut)],
                    fade: PanelMover.Fade(to: 1, duration: 0.2, timing: Self.slideDownCurve), on: screen)
    }

    /// `takesKeyboard`: false when it comes back at launch, while you may be
    /// typing in another app.
    private func openOut(reason: String, takesKeyboard: Bool = true) {
        if isOpen {
            panel.comeForward()
            panel.makeKey()
            Log.info("Panel brought to the front (\(reason))")
            return
        }
        mover.stop()
        panel.setFrame(outWindowFrame(), display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if takesKeyboard { panel.makeKey() }
        panel.makeFirstResponder(stash.grid)
        notes.willShow()
        stash.willShow()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 1
        }
        isOpen = true
        Log.info("Panel opened as a window (\(reason))")
    }

    /// Open as a window if it was one when Seashell quit.
    func restore() {
        guard PanelLayoutMemory.isOut, PanelLayoutMemory.outFrame != nil else { return }
        isOut = true
        applyMode()
        openOut(reason: "a window when Seashell quit", takesKeyboard: false)
    }

    /// Opens on the shelf called `name`, e.g. chosen in the menu bar menu.
    /// Chosen first, so the panel comes down showing it.
    func open(shelfNamed name: String, reason: String) {
        stash.select(shelfNamed: name)
        open(reason: reason)
    }

    /// Opens with the keyboard in Notes, on the note you had open last.
    func openNotes(reason: String) {
        open(reason: reason)
        notes.focusEditor()
    }

    /// Opens on a new note, ready to type.
    func newNote(reason: String) {
        open(reason: reason)
        // Pinned open while you typed in another app, it doesn't have the keyboard yet.
        panel.makeKey()
        notes.newNote()
    }

    /// Opens on `note`, with the keyboard at its end, e.g. one New Seashell Note just made.
    func open(note: Note, reason: String) {
        open(reason: reason)
        notes.show(note)
    }

    func close(reason: String) {
        // Peeking out from a pull down that turned back into a push up: back under the menu bar.
        guard isOpen else { return endPeek() }
        // Lifted by a push: it goes on up from there, at the fingers' speed.
        let lifted = if case .closing? = peek { true } else { false }
        peek = nil
        isOpen = false
        openDisplay = nil
        stopWatchingClicks()
        stash.willHide()
        notes.willHide()
        // Under the menu bar with Reduce Motion on, it goes at once.
        if Motion.isReduced, !isOut {
            mover.stop()
            panel.alphaValue = 0
            finishClosing()
            Log.info("Panel closed (\(reason))")
            return
        }
        if isOut {
            // A window fades where it is.
            mover.stop()
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.finishClosing() }
            })
        } else {
            // The panel slides back under the menu bar, fading.
            let hidden = PanelGeometry.hiddenFrame(for: panel.frame).minY
            let fade = PanelMover.Fade(to: 0, duration: 0.12, timing: .linear)
            let finish: () -> Void = { [weak self] in self?.finishClosing() }
            if lifted {
                mover.spring(toY: hidden, Self.springClose, fade: fade, on: panel.screen, then: finish)
            } else {
                mover.slide([PanelMover.Leg(to: hidden, duration: 0.12, timing: .linear)], fade: fade, on: panel.screen, then: finish)
            }
        }
        Log.info("Panel closed (\(reason))")
    }

    // MARK: Following a pull or a push

    /// A pull down at the top edge, part of the way (`fraction` of it): the
    /// panel's bottom peeks out from under the menu bar as far as the fingers
    /// have gone, without opening (no keyboard, nothing marked seen). Not
    /// with Reduce Motion on, taken out, or already open. A push up turned
    /// back into a pull down: the open panel settles back into place.
    func peekOpen(_ fraction: Double, on screen: NSScreen) {
        if case .closing? = peek { return endPeek() }
        guard !Motion.isReduced, !isOut, !isOpen else { return }
        let home: CGRect
        if case .opening(let display, let place)? = peek, display == screen.displayID {
            home = place
        } else {
            home = windowFrame(on: screen)
            mover.stop()
            panel.setFrame(PanelGeometry.hiddenFrame(for: home), display: false)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            peek = .opening(display: screen.displayID, home: home)
        }
        let shown = Self.peekDistance * min(CGFloat(fraction), 1)
        mover.follow(toY: PanelGeometry.hiddenFrame(for: home).minY - shown, on: screen)
    }

    /// A push up at the top edge, part of the way: the open panel lifts
    /// toward the menu bar as far as the fingers have gone. A pull down
    /// turned back into a push up: the peek goes back under the menu bar.
    func peekClosed(_ fraction: Double) {
        if case .opening? = peek { return endPeek() }
        guard !Motion.isReduced, !isOut, isOpen else { return }
        let home: CGRect
        if case .closing(let place)? = peek {
            home = place
        } else {
            guard let screen = panel.screen else { return }
            // A settle still under way gives way to the push, from where it is.
            home = windowFrame(on: screen)
            peek = .closing(home: home)
        }
        mover.follow(toY: home.minY + Self.peekDistance * min(CGFloat(fraction), 1), on: panel.screen)
    }

    /// Stopped short (the fingers lifted, or turned back): back under the
    /// menu bar, or back down into place, springing from the speed it was going.
    func endPeek() {
        guard let ending = peek else { return }
        peek = nil
        switch ending {
        case .opening(_, let home):
            guard !isOpen else { return }
            mover.spring(toY: PanelGeometry.hiddenFrame(for: home).minY, Self.springBack, on: panel.screen) { [weak self] in
                guard let self, !self.isOpen, self.peek == nil else { return }
                self.panel.orderOut(nil)
            }
        case .closing(let home):
            guard isOpen else { return }
            mover.spring(toY: home.minY, Self.springHome, settle: Self.settleDepth, on: panel.screen)
        }
    }

    /// The notes cat waves bye-bye once items dragged out of a shelf leave the
    /// panel; not when they only go onto another of its tabs.
    private func waveWhenDragLeaves() {
        dragOutWatch?.cancel()
        dragOutWatch = Task { [weak self] in
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                guard let self, isOpen else { return }
                if !panelFrame.contains(NSEvent.mouseLocation) { return notes.catReact(.dragOut) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// After an item is dropped into another app, typing should go there, not to
    /// the panel (which holds keyboard focus). Close the panel, or if it's pinned
    /// just let go of focus, and bring the app that took the drop to the front.
    private func droppedElsewhere(at point: NSPoint) {
        guard isOpen, !panelFrame.contains(point) else { return }  // onto the panel's own tabs
        let target = Self.app(at: point)
        let name = target?.localizedName ?? "another app"
        if isPinned || isOut {
            // Ordering out and straight back in keeps it on screen without focus.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        } else {
            close(reason: "dropped into \(name)")
        }
        guard let target, target != NSRunningApplication.current else { return }
        let brought = target.activate()
        Log.info(brought ? "Brought \(name) to the front after the drop" : "macOS didn’t let Seashell bring \(name) to the front")
    }

    /// The app owning the frontmost ordinary window at `point`. Window owner and
    /// bounds don't need Screen Recording permission.
    static func app(at point: NSPoint) -> NSRunningApplication? {
        // Window list coordinates start at the top left of the main display.
        guard let mainHeight = NSScreen.screens.first?.frame.maxY,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let flipped = CGPoint(x: point.x, y: mainHeight - point.y)
        for info in windows {  // front to back
            guard info[kCGWindowLayer as String] as? Int == 0,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo), bounds.contains(flipped),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t
            else { continue }
            return NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }

    private func finishClosing() {
        // Reopened (or peeking out again) while the close animation ran: leave it up.
        guard !isOpen, peek == nil else { return }
        panel.orderOut(nil)
        // A window closed goes back under the menu bar for next time.
        if isOut {
            isOut = false
            applyMode()
        }
    }

    // MARK: Taking it out

    @objc private func toggleOut() {
        isOut ? putBack() : takeOut()
    }

    /// Becomes a window a little below where it was, at the same size.
    private func takeOut() {
        guard isOpen, !isOut, let screen = panel.screen else { return }
        stash.closePreview(animated: false)
        let scale = UIScale.factor, frame = panelFrame
        let out = PanelGeometry.outFrame(size: CGSize(width: frame.width / scale, height: frame.height / scale),
                                         topLeft: CGPoint(x: frame.minX, y: frame.maxY - PanelGeometry.takenOutDrop),
                                         scale: scale, in: screen.visibleFrame, sideSpace: sideSpace)
        isOut = true
        openDisplay = nil
        stopWatchingClicks()
        applyMode()
        mover.stop()
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().setFrame(windowFrame(around: out), display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.rememberOutFrame() }
        })
        Log.info("Panel taken out as a window")
    }

    /// Back under the menu bar of the screen it's on, still open.
    private func putBack() {
        guard isOut, let screen = panel.screen ?? NSScreen.main else { return }
        stash.closePreview(animated: false)
        isOut = false
        applyMode()
        openDisplay = screen.displayID
        if isOpen { watchForClicksOutside() }
        mover.stop()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().setFrame(windowFrame(on: screen), display: true)
        }
        Log.info("Panel put back under the menu bar on \(screen.localizedName)")
    }

    /// Level, moving and the buttons for under the menu bar or taken out.
    private func applyMode() {
        // Floating first: setting it resets the level to .floating.
        if isOut {
            panel.setFloating(isOnTop)
        } else {
            panel.isFloatingPanel = true
            panel.level = Self.level
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        }
        panel.isMovableByWindowBackground = isOut
        topHandle.isHidden = !isOut
        updateButtons()
        onModeChanged?()
    }

    /// Where it's moved to is remembered as it happens (and its size when an
    /// edge drag ends), so nothing is left to save when it closes or Seashell quits.
    func windowDidMove(_ notification: Notification) {
        if isOut, isOpen, !isPlacing { rememberOutFrame() }
    }

    /// Global monitors only see clicks in other apps, which is exactly "outside".
    /// A left press closes the panel only once released without having dragged
    /// anything: pressing on a file to drag it into the panel must leave it open.
    private func watchForClicksOutside() {
        let events: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handleOutside(event) }
        }
    }

    private func handleOutside(_ event: NSEvent) {
        if isPinned {
            changeCountAtPressOutside = nil
            return
        }
        if event.type != .leftMouseUp, ignoresClick?(NSEvent.mouseLocation) == true {
            changeCountAtPressOutside = nil
            Log.info("Click on the menu bar icon: panel left as it is")
            return
        }
        switch event.type {
        case .leftMouseDown:
            changeCountAtPressOutside = dragPasteboard.changeCount
        case .leftMouseUp:
            guard let pressed = changeCountAtPressOutside else { return }
            changeCountAtPressOutside = nil
            if dragPasteboard.changeCount == pressed {
                close(reason: "click outside")
            } else {
                Log.info("Panel kept open: a drag started outside it")
            }
        default:
            close(reason: "click outside")
        }
    }

    // MARK: Resizing

    /// Invisible strips: the bottom edge sets the height, the side edges the
    /// width (staying centered), and the gap between the cards the split.
    /// Taken out, each edge moves only itself, and the top one works too.
    private func addDragHandles(to background: NSView) {
        let bottom = DragHandle(.vertical)
        let left = DragHandle(.horizontal)
        let right = DragHandle(.horizontal)
        let split = DragHandle(.horizontal)
        let top = topHandle
        top.isHidden = true
        for handle in [bottom, left, right, top, split] { background.addSubview(handle) }
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            top.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            top.topAnchor.constraint(equalTo: background.topAnchor),
            top.heightAnchor.constraint(equalToConstant: 5),
            bottom.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            bottom.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            bottom.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            bottom.heightAnchor.constraint(equalToConstant: 7),
            left.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            left.widthAnchor.constraint(equalToConstant: 7),
            left.topAnchor.constraint(equalTo: background.topAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
            right.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            right.widthAnchor.constraint(equalToConstant: 7),
            right.topAnchor.constraint(equalTo: background.topAnchor, constant: 16),
            right.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -16),
            split.leadingAnchor.constraint(equalTo: stashCard.trailingAnchor),
            split.trailingAnchor.constraint(equalTo: notesCard.leadingAnchor),
            split.topAnchor.constraint(equalTo: stashCard.topAnchor),
            split.bottomAnchor.constraint(equalTo: stashCard.bottomAnchor),
        ])
        bottom.onDrag = { [weak self] _, dy in self?.drag(.bottom, by: dy) }
        left.onDrag = { [weak self] dx, _ in self?.drag(.left, by: dx) }
        right.onDrag = { [weak self] dx, _ in self?.drag(.right, by: dx) }
        top.onDrag = { [weak self] _, dy in self?.drag(.top, by: dy) }
        for handle in [bottom, left, right, top] {
            handle.onEnd = { [weak self] in
                guard let self else { return }
                isOut ? rememberOutFrame() : rememberSize()
            }
        }
        split.onDrag = { [weak self] dx, _ in self?.moveSplit(by: dx) }
        split.onEnd = { [weak self] in self?.rememberSplit() }
    }

    private func drag(_ edge: PanelGeometry.Edge, by delta: CGFloat) {
        guard let screen = panel.screen else { return }
        stash.closePreview(animated: false)
        let resized: CGRect
        if isOut {
            resized = PanelGeometry.resizedOut(panelFrame, edge: edge, by: delta, scale: UIScale.factor,
                                               in: screen.visibleFrame, sideSpace: sideSpace)
        } else {
            let change = switch edge {
            case .left: CGSize(width: -2 * delta, height: 0)
            case .right: CGSize(width: 2 * delta, height: 0)
            case .bottom: CGSize(width: 0, height: delta)
            case .top: CGSize.zero
            }
            resized = PanelGeometry.resized(panelFrame, by: change, scale: UIScale.factor, in: screen.visibleFrame, sideSpace: sideSpace)
        }
        mover.stop()
        panel.setFrame(windowFrame(around: resized), display: true)
    }

    /// Stored at Small text, so it still grows and shrinks with the text size.
    private func rememberSize() {
        guard let screen = panel.screen else { return }
        let scale = UIScale.factor
        let frame = panelFrame
        PanelLayoutMemory.setSize(CGSize(width: frame.width / scale, height: frame.height / scale), on: screen)
        Log.info("Panel resized to \(Int(frame.width)) × \(Int(frame.height)) on \(screen.localizedName)")
    }

    private var currentSplit = PanelGeometry.defaultSplit

    private func moveSplit(by dx: CGFloat) {
        applySplit(PanelGeometry.split(currentSplit, movedBy: dx, across: stashCard.frame.width + notesCard.frame.width))
    }

    /// Stash takes `fraction` of the cards' width, Notes the rest.
    private func applySplit(_ fraction: CGFloat) {
        currentSplit = fraction
        splitConstraint?.isActive = false
        splitConstraint = stashCard.widthAnchor.constraint(equalTo: notesCard.widthAnchor, multiplier: fraction / (1 - fraction))
        splitConstraint?.isActive = true
    }

    private func rememberSplit() {
        PanelLayoutMemory.split = currentSplit
        Log.info("Panel split: Stash \(Int((currentSplit * 100).rounded()))%, Notes \(Int(((1 - currentSplit) * 100).rounded()))%")
    }

    /// Saves the open note, e.g. when Seashell quits.
    func saveNotes() {
        notes.willHide()
    }

    @objc private func closeButtonClicked() {
        close(reason: "close button")
    }

    @objc private func iconClicked() {
        Log.info("Panel: app icon clicked")
        openSettings?()
    }

    /// Under the menu bar: stay open when clicking elsewhere. Taken out:
    /// stay above every other window.
    @objc private func togglePin() {
        if isOut {
            stash.closePreview(animated: false)  // shown for the old level and Spaces
            isOnTop.toggle()
            applyMode()
            if isOnTop { panel.orderFrontRegardless() }
            Log.info(isOnTop ? "Panel window pinned: above other windows" : "Panel window unpinned: other windows can cover it")
        } else {
            isPinned.toggle()
            Log.info(isPinned ? "Panel pinned: clicking elsewhere won’t close it" : "Panel unpinned")
        }
    }

    private func updateButtons() {
        outButton.image = Self.symbol(isOut ? "pip.enter" : "pip.exit", isOut ? "Put Back" : "Take Out")
        outButton.contentTintColor = .secondaryLabelColor
        outButton.toolTip = isOut ? "Put back under the menu bar" : "Take out as a window you can move"
        closeButton.image = Self.symbol("xmark", "Close")
        closeButton.toolTip = isOut ? "Close (opens under the menu bar next time)" : "Close (also when pinned)"
        updatePinButton()
    }

    private func updatePinButton() {
        let pinned = isOut ? isOnTop : isPinned
        pinButton.showPin(pinned, pointSize: 12, weight: .medium)
        if !isOut {
            pinButton.toolTip = pinned ? "Unpin: close when clicking elsewhere"
                                       : "Pin: stay open when clicking elsewhere (Esc or pushing up still close it)"
        }
    }

    /// A symbol sized with the text.
    static func symbol(_ name: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: UIScale.pt(12), weight: .medium))
    }

    private func stopWatchingClicks() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        changeCountAtPressOutside = nil
    }

    private func makePanel() -> SeashellPanel {
        let panel = SeashellPanel(contentRect: NSRect(x: 0, y: 0, width: PanelGeometry.maxWidth, height: PanelGeometry.height),
                                  styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        // Floating first: setting it resets the level to .floating.
        panel.isFloatingPanel = true
        panel.level = PanelController.level
        panel.hidesOnDeactivate = false
        panel.allowsToolTipsWhenApplicationIsInactive = true  // Seashell never is active
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        // Esc closes an open preview first, then gathers piles fanned out,
        // then closes the panel. Not a window taken out, which you could
        // otherwise lose mid-sentence.
        panel.onEscape = { [weak self] in
            guard let self, !self.stash.closePreview(), !self.stash.gatherStacks(), !self.isOut else { return }
            self.close(reason: "Esc")
        }

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true
        backdrop = background

        // Stash (55%) and Notes each on their own card, with a small gap.
        for (card, content) in [(stashCard, stash.view), (notesCard, notes.view)] {
            content.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                content.topAnchor.constraint(equalTo: card.topAnchor),
                content.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])
            card.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(card)
        }
        let inset = Self.cardInset
        NSLayoutConstraint.activate([
            stashCard.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: inset),
            stashCard.topAnchor.constraint(equalTo: background.topAnchor, constant: inset),
            stashCard.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -inset),
            notesCard.leadingAnchor.constraint(equalTo: stashCard.trailingAnchor, constant: inset),
            notesCard.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -inset),
            notesCard.topAnchor.constraint(equalTo: background.topAnchor, constant: inset),
            notesCard.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -inset),
        ])
        applySplit(PanelLayoutMemory.split)
        addDragHandles(to: background)
        panel.onNewNote = { [weak self] in self?.notes.newNote() }
        panel.onSettings = { [weak self] in self?.openSettings?() }
        panel.contentView = makeWindowContent(around: background)
        return panel
    }

    /// The panel, with the app icon on its right edge like a seal, a fifth of
    /// the way down (Settings), and take out, pin and close in a small pill
    /// over the bottom right corner, each about a third outside. They act on the whole panel, not on
    /// Notes. The window around them is see-through, and clicks there go to
    /// whatever is underneath.
    private func makeWindowContent(around background: NSView) -> NSView {
        updateButtons()
        pill.material = .popover
        pill.state = .active
        pill.wantsLayer = true
        pill.layer?.masksToBounds = true
        pill.layer?.cornerRadius = UIScale.pt(Self.pillWidth) / 2
        let buttons = NSStackView(views: [outButton, pinButton, closeButton])
        buttons.orientation = .vertical
        buttons.spacing = 4
        buttons.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(buttons)

        let container = NSView()
        for view in [background, iconButton, pill] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        let side = PanelGeometry.sideColumn
        let scaled: [(NSLayoutConstraint, CGFloat)] = [
            (background.leadingAnchor.constraint(equalTo: container.leadingAnchor), side),
            (container.trailingAnchor.constraint(equalTo: background.trailingAnchor), side),
            (iconButton.trailingAnchor.constraint(equalTo: background.trailingAnchor), Seal.overhang),
            (background.bottomAnchor.constraint(equalTo: pill.bottomAnchor), Self.cornerInset + 4),
            (iconButton.widthAnchor.constraint(equalToConstant: 0), Seal.size),
            (iconButton.heightAnchor.constraint(equalToConstant: 0), Seal.size),
            (pill.widthAnchor.constraint(equalToConstant: 0), Self.pillWidth),
            (pill.heightAnchor.constraint(equalToConstant: 0), 3 * Self.pillButtonSize + 16),
            (outButton.widthAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
            (outButton.heightAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
            (pinButton.widthAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
            (pinButton.heightAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
            (closeButton.widthAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
            (closeButton.heightAnchor.constraint(equalToConstant: 0), Self.pillButtonSize),
        ]
        scaledConstraints = scaled.map { (constraint: $0.0, base: $0.1) }
        for (constraint, base) in scaledConstraints { constraint.constant = UIScale.pt(base) }
        NSLayoutConstraint.activate(scaledConstraints.map(\.constraint) + [
            background.topAnchor.constraint(equalTo: container.topAnchor),
            background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            // A fifth of the way down, like on the shelves, however tall the panel is.
            NSLayoutConstraint(item: iconButton, attribute: .centerY, relatedBy: .equal,
                               toItem: background, attribute: .bottom, multiplier: Seal.shelfPosition, constant: 0),
            pill.centerXAnchor.constraint(equalTo: iconButton.centerXAnchor),
            buttons.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            buttons.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        return container
    }
}

/// The rounded, lightly tinted card each area of the panel sits on. Drawn, so
/// its colors follow light and dark mode.
final class PanelCard: NSView {
    /// Notes' card is washed in `NoteTint`, card and border alike.
    private let isNotes: Bool

    init(isNotes: Bool = false) {
        self.isNotes = isNotes
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.withAlphaComponent(0.55).setFill()
        path.fill()
        if isNotes {
            NoteTint.color.withAlphaComponent(NoteTint.fill.value(in: effectiveAppearance)).setFill()
            path.fill()
        }
        (isNotes ? NoteTint.color.withAlphaComponent(NoteTint.border.value(in: effectiveAppearance)) : .separatorColor).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// The app icon in the pill: just the image, exactly the size it's given
/// (buttons otherwise keep a few hidden points above and below).
final class IconButton: NSButton {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
}

/// A round button for the pill beside the panel: a faint gray circle, echoing
/// the pill's rounded ends, that darkens on hover and while pressed.
final class PillButton: NSButton {
    private var isHovered = false {
        didSet { needsDisplay = true }
    }

    init(target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        self.target = target
        self.action = action
        isBordered = false
        imagePosition = .imageOnly
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // .activeAlways: Seashell is never the active app while the panel is up.
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// Buttons keep a few hidden points above and below for a bezel; this one
    /// has none, so its frame is exactly the size it's given.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func draw(_ dirtyRect: NSRect) {
        let opacity: CGFloat = isHighlighted ? 0.2 : isHovered ? 0.14 : 0.07
        NSColor.labelColor.withAlphaComponent(opacity).setFill()
        let side = min(bounds.width, bounds.height)
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)).fill()
        super.draw(dirtyRect)
    }
}

/// A borderless panel that can take keys (Esc, Space, ⌘⌫, ⌘A)
/// without making Seashell the active app.
final class SeashellPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onNewNote: (() -> Void)?
    var onSettings: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    /// Taken out and unpinned: a click brings it to the front.
    override func sendEvent(_ event: NSEvent) {
        comeForwardIfClicked(event)
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {  // Esc
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }

    /// ⌘N and ⌘,, plus the edit shortcuts every Seashell window gets (EditShortcuts).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.shortcutKey
        if modifiers == .command, key == "n", let onNewNote {
            onNewNote()
            return true
        }
        if modifiers == .command, key == ",", let onSettings {
            onSettings()
            return true
        }
        return EditShortcuts.perform(event, from: self) || super.performKeyEquivalent(with: event)
    }
}
