import AppKit
import QuartzCore
import SeashellCore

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

/// A soft tap under the finger on a Force Touch trackpad, at moments that
/// settle something: the panel giving in to a pull, a tear-off snapping into
/// place, a tab springing open, a drop landing; and the notes cat's purr. Felt
/// only while a finger is on the trackpad, and not at all if the trackpad's
/// "Force Click and haptic feedback" is off; nothing on other mice and
/// trackpads.
@MainActor
enum Haptics {
    enum Tap {
        /// The panel opens or closes under the fingers.
        case gaveIn
        /// A tear-off lines up with an edge or another tear-off; a tab springs open.
        case linedUp
        /// Something landed on a shelf.
        case landed
        /// The notes cat, stroked: one of the many taps of its purr.
        case purred
    }

    static func tap(_ tap: Tap) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = switch tap {
        case .gaveIn: .levelChange
        case .linedUp, .purred: .alignment
        case .landed: .generic
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// The notes cat's purr in the trackpad (`CatPurr`), for as long as the finger
/// keeps moving. On a clock of its own: tapped as each move of the pointer
/// came in, the rhythm was uneven.
@MainActor
final class PurrTaps {
    private var timer: (any DispatchSourceTimer)?
    private var began: TimeInterval = 0
    private var moved: TimeInterval = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// The finger moved along its back.
    func stroke() {
        moved = now
        guard timer == nil else { return }
        began = now
        wait(for: 0)
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func wait(for index: Int) {
        // Strict: macOS may otherwise put a timer off by more than a pair's gap.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now() + max(0, began + CatPurr.tap(index) - now), leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tap(index) }
        }
        self.timer = timer
        timer.resume()
    }

    private func tap(_ index: Int) {
        guard now - moved < CatPurr.still else { return stop() }
        Haptics.tap(.purred)
        wait(for: index + 1)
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
        removeAnimation(forKey: "popOff")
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

extension PearlLayer {
    /// Shrinks away and fades (0.2 s), then `done`; at once with Reduce Motion on.
    @MainActor func popOff(then done: @escaping @MainActor () -> Void) {
        guard !Motion.isReduced else { return done() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1
        shrink.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [shrink, fade]
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(name: .easeIn)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        add(group, forKey: "popOff")
        CATransaction.commit()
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

/// A window flying off somewhere and shrinking away (the drop shelf going
/// into the menu bar icon): a picture of it flies, so its own layout never
/// has to fit a tiny frame, and the window itself goes at once.
@MainActor
enum Flight {
    /// `window`'s picture, over a backdrop like its own (`background`: its
    /// rounded material, in the window's coordinates), shrinks into the middle
    /// of `target` (screen coordinates) as it fades, easing in. `landed` is
    /// called once it's there.
    static func shrink(_ window: NSWindow, into target: NSRect, background: (frame: NSRect, material: NSVisualEffectView.Material, cornerRadius: CGFloat),
                       duration: TimeInterval = 0.4, landed: (@MainActor @Sendable () -> Void)? = nil) {
        guard let content = window.contentView, let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            return window.orderOut(nil)
        }
        content.cacheDisplay(in: content.bounds, to: rep)
        let picture = NSImage(size: content.bounds.size)
        picture.addRepresentation(rep)

        let ghost = NSPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ghost.isReleasedWhenClosed = false
        ghost.isOpaque = false
        ghost.backgroundColor = .clear
        ghost.hasShadow = window.hasShadow
        ghost.level = window.level
        ghost.ignoresMouseEvents = true
        ghost.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        ghost.appearance = window.appearance
        let container = NSView(frame: content.bounds)
        // Margins flexible too, so everything shrinks in proportion.
        let shrinking: NSView.AutoresizingMask = [.width, .height, .minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        let backdrop = NSVisualEffectView(frame: background.frame)
        backdrop.material = background.material
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = background.cornerRadius
        backdrop.layer?.masksToBounds = true
        backdrop.autoresizingMask = shrinking
        let image = NSImageView(frame: content.bounds)
        image.image = picture
        image.imageScaling = .scaleAxesIndependently
        image.autoresizingMask = [.width, .height]
        container.addSubview(backdrop)
        container.addSubview(image)
        ghost.contentView = container

        // As tall as the target, the shelf's shape kept.
        let scale = min(1, target.height / max(window.frame.height, 1))
        let size = NSSize(width: window.frame.width * scale, height: window.frame.height * scale)
        let end = NSRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        ghost.order(.above, relativeTo: window.windowNumber)
        window.orderOut(nil)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.85, 0.35)
            ghost.animator().setFrame(end, display: true)
            ghost.animator().alphaValue = 0.15
        }, completionHandler: {
            MainActor.assumeIsolated {
                ghost.orderOut(nil)
                landed?()
            }
        })
    }
}
