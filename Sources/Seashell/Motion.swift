import AppKit
import QuartzCore

/// Helpers for Seashell's small animations: tiles landing and lifting, the
/// copy ring, pearls, the undo pill. With Reduce Motion on, nothing moves:
/// whatever animates elsewhere just appears or changes.
@MainActor
enum Motion {
    static var isReduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// +1 if y grows upward on screen where `layer` sits (its superlayer's
    /// space), -1 if downward, as in a flipped view such as the grid.
    static func upward(for layer: CALayer) -> CGFloat {
        layer.superlayer?.contentsAreFlipped() == true ? -1 : 1
    }

    /// For a view's own layer, whose anchor AppKit keeps at a corner: scaled
    /// by `scale` about its middle, and raised `rise` points.
    static func transform(for layer: CALayer, scale: CGFloat, rise: CGFloat = 0) -> CATransform3D {
        let size = layer.bounds.size
        let dx = (0.5 - layer.anchorPoint.x) * size.width
        let dy = (0.5 - layer.anchorPoint.y) * size.height
        // Applied first to last: to the middle, scaled, back, raised.
        var transform = CATransform3DMakeTranslation(dx, dy + rise * upward(for: layer), 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        return CATransform3DTranslate(transform, -dx, -dy, 0)
    }

    /// Sets `keyPath` on `layer`, easing there from wherever it is now; at
    /// once with Reduce Motion on, or if `animated` is false.
    static func ease(_ layer: CALayer, _ keyPath: String, to value: Any?, duration: CFTimeInterval = 0.15, animated: Bool = true) {
        let from = layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(value, forKeyPath: keyPath)
        CATransaction.commit()
        guard animated, !isReduced else {
            layer.removeAnimation(forKey: keyPath)
            return
        }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = value
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: keyPath)
    }

    /// A point in `view`'s coordinates, in its layer's (for sublayers):
    /// the same unless one is flipped and the other isn't.
    static func layerPoint(_ point: NSPoint, in view: NSView) -> CGPoint {
        guard let layer = view.layer, layer.contentsAreFlipped() != view.isFlipped else { return point }
        return CGPoint(x: point.x, y: view.bounds.height - point.y)
    }

    /// A rect in `view`'s coordinates, in its layer's (see `layerPoint`).
    static func layerRect(_ rect: NSRect, in view: NSView) -> CGRect {
        let corner = layerPoint(NSPoint(x: rect.minX, y: rect.minY), in: view)
        let opposite = layerPoint(NSPoint(x: rect.maxX, y: rect.maxY), in: view)
        return CGRect(x: min(corner.x, opposite.x), y: min(corner.y, opposite.y), width: rect.width, height: rect.height)
    }
}

/// A small pearl: a highlight up and to the left, darkening to the rim, with
/// a slight shadow. The shell holds one while something new has arrived; new
/// arrivals get one on their tile; three float up when a to-do list is done.
final class PearlLayer: CALayer {
    private let face = CAGradientLayer()

    override init() {
        super.init()
        face.type = .radial
        face.startPoint = CGPoint(x: 0.35, y: 0.7)
        face.endPoint = CGPoint(x: 1.05, y: 1.4)
        face.colors = [NSColor.white, NSColor(srgbRed: 0.965, green: 0.933, blue: 0.949, alpha: 1),
                       NSColor(srgbRed: 0.89, green: 0.827, blue: 0.867, alpha: 1),
                       NSColor(srgbRed: 0.788, green: 0.71, blue: 0.769, alpha: 1)].map(\.cgColor)
        face.locations = [0, 0.18, 0.55, 1]
        face.masksToBounds = true
        addSublayer(face)
        shadowColor = NSColor.black.cgColor
        shadowOpacity = 0.35
        shadowRadius = 1
        shadowOffset = CGSize(width: 0, height: -1)
    }

    /// Core Animation's copies for drawing what's on screen mid-animation.
    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Its size across; its position stays where it was.
    var side: CGFloat {
        get { bounds.width }
        set {
            bounds = CGRect(x: 0, y: 0, width: newValue, height: newValue)
            shadowPath = CGPath(ellipseIn: bounds, transform: nil)
            face.frame = bounds
            face.cornerRadius = newValue / 2
        }
    }

    /// Drawn sharp at the screen's backing scale.
    func setScale(_ scale: CGFloat) {
        contentsScale = scale
        face.contentsScale = scale
    }

    /// Grows from nothing with a little bounce, unless Reduce Motion is on.
    @MainActor func pop() {
        guard !Motion.isReduced else { return }
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0
        pop.toValue = 1
        pop.damping = 9
        pop.stiffness = 260
        pop.duration = pop.settlingDuration
        add(pop, forKey: "pop")
    }
}

/// A pearl as a view, for the corner of a tile: laid out like any view, and
/// lets clicks through to the tile.
final class PearlView: NSView {
    let pearl = PearlLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(pearl)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pearl.side = min(bounds.width, bounds.height)
        pearl.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pearl.setScale(window?.backingScaleFactor ?? 2)
    }
}
