import AppKit

/// The empty part of the Notes header round the cat. Press and hold there and
/// the pointer turns into a red dot for the cat to chase (`NotesCat`), all
/// over the screen, until you let go. The dot is the pointer itself, so it's
/// always on top: the cat's paws land on it and never quite have it.
///
/// Dragging straight away moves a panel that's taken out, as dragging its
/// background anywhere does; holding still a moment first makes the dot. Under
/// the menu bar, where the panel doesn't move, either makes the dot.
final class RedDotArea: NSView {
    /// Hold this long, without moving, for the dot.
    static let hold: TimeInterval = 0.25
    /// Moving further than this is a drag.
    private static let slop: CGFloat = 4

    /// The dot is at this point on screen.
    var onMove: ((NSPoint) -> Void)?
    var onEnd: (() -> Void)?

    private var press: NSEvent?
    private var holding: Task<Void, Never>?
    /// Where the pointer is, in the window.
    private var place = NSPoint.zero
    private(set) var isLit = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Or macOS would move a taken-out panel before the press got here.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control) else { return super.mouseDown(with: event) }
        letGo()
        press = event
        place = event.locationInWindow
        holding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.hold))
            guard !Task.isCancelled else { return }
            self?.light()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press else { return }
        place = event.locationInWindow
        if isLit { return shine() }
        guard hypot(place.x - press.locationInWindow.x, place.y - press.locationInWindow.y) > Self.slop else { return }
        guard let window, window.isMovableByWindowBackground else { return light() }
        letGo()
        window.performDrag(with: press)
    }

    override func mouseUp(with event: NSEvent) {
        letGo()
    }

    /// The dot goes out, if it's lit: the button was let go, or the panel is closing.
    func letGo() {
        holding?.cancel()
        press = nil
        guard isLit else { return }
        isLit = false
        NSCursor.arrow.set()
        onEnd?()
    }

    override func viewDidHide() {
        super.viewDidHide()
        letGo()
    }

    private func light() {
        guard press != nil, !isLit else { return }
        holding?.cancel()
        isLit = true
        shine()
    }

    private func shine() {
        guard let window else { return }
        Self.dot.set()
        onMove?(window.convertPoint(toScreen: place))
    }

    /// A bright red dot with a glow round it.
    private static let dot: NSCursor = {
        let size = NSSize(width: 28, height: 28), middle = NSPoint(x: 14, y: 14)
        let image = NSImage(size: size, flipped: false) { _ in
            let red = NSColor(srgbRed: 1, green: 0.13, blue: 0.13, alpha: 1)
            NSGradient(colors: [red.withAlphaComponent(0.55), red.withAlphaComponent(0.18), red.withAlphaComponent(0)])?
                .draw(fromCenter: middle, radius: 0, toCenter: middle, radius: 14, options: [])
            red.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9.5, y: 9.5, width: 9, height: 9)).fill()
            NSColor(srgbRed: 1, green: 0.72, blue: 0.7, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 12, y: 12, width: 4, height: 4)).fill()
            return true
        }
        return NSCursor(image: image, hotSpot: middle)
    }()
}
