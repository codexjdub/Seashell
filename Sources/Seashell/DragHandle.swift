import AppKit
import SeashellCore

/// An invisible strip you drag to resize something: the panel's edges, the
/// gap between its cards, or a tear-off shelf's edges and corners. Shows a
/// resize pointer and reports how far you drag.
@MainActor
final class DragHandle: NSView {
    enum Direction {
        case horizontal
        case vertical
        /// A window's edge or corner, with the pointer macOS shows there.
        case frame(NSCursor.FrameResizePosition)
    }

    /// Movement since the last call, in points; y grows downward.
    var onDrag: ((_ dx: CGFloat, _ dy: CGFloat) -> Void)?
    var onEnd: (() -> Void)?

    private let direction: Direction

    init(_ direction: Direction) {
        self.direction = direction
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // .activeAlways: Seashell is never the active app while the panel is up.
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        switch direction {
        case .horizontal: NSCursor.columnResize.set()
        case .vertical: NSCursor.rowResize.set()
        case .frame(let position): NSCursor.frameResize(position: position, directions: .all).set()
        }
    }

    /// Floating shelves are rarely the key window: the first drag resizes.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// In a window that moves by its background, dragging here resizes instead.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event.deltaX, event.deltaY)
    }

    override func mouseUp(with event: NSEvent) {
        onEnd?()
    }
}

/// Where the panel's dragged sizes (per display, measured at Small text), the
/// Stash / Notes split and the window it becomes when taken out are
/// remembered on this Mac.
@MainActor
enum PanelLayoutMemory {
    private static let sizesKey = "panelSizes"
    private static let splitKey = "panelSplit"

    static func size(on screen: NSScreen) -> CGSize? {
        guard let sizes = UserDefaults.standard.dictionary(forKey: sizesKey) as? [String: [Double]],
              let size = sizes[screen.localizedName], size.count == 2 else { return nil }
        return CGSize(width: size[0], height: size[1])
    }

    static func setSize(_ size: CGSize, on screen: NSScreen) {
        var sizes = UserDefaults.standard.dictionary(forKey: sizesKey) as? [String: [Double]] ?? [:]
        sizes[screen.localizedName] = [Double(size.width), Double(size.height)]
        UserDefaults.standard.set(sizes, forKey: sizesKey)
    }

    private static let outKey = "panelOut"
    private static let outFrameKey = "panelOutFrame"
    private static let outOnTopKey = "panelOutOnTop"

    /// Taken out as a window, until it's closed or put back.
    static var isOut: Bool {
        get { UserDefaults.standard.bool(forKey: outKey) }
        set { UserDefaults.standard.set(newValue, forKey: outKey) }
    }

    /// Taken out: its top left corner on screen, and its size measured at Small text.
    static var outFrame: (topLeft: CGPoint, size: CGSize)? {
        get {
            guard let values = UserDefaults.standard.array(forKey: outFrameKey) as? [Double], values.count == 4 else { return nil }
            return (CGPoint(x: values[0], y: values[1]), CGSize(width: values[2], height: values[3]))
        }
        set {
            guard let newValue else { return UserDefaults.standard.removeObject(forKey: outFrameKey) }
            UserDefaults.standard.set([newValue.topLeft.x, newValue.topLeft.y, newValue.size.width, newValue.size.height].map(Double.init),
                                      forKey: outFrameKey)
        }
    }

    /// Taken out and pinned: above every other window.
    static var outOnTop: Bool {
        get { UserDefaults.standard.bool(forKey: outOnTopKey) }
        set { UserDefaults.standard.set(newValue, forKey: outOnTopKey) }
    }

    static var split: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: splitKey)
            return stored == 0 ? PanelGeometry.defaultSplit : CGFloat(stored)
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: splitKey) }
    }
}
