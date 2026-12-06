import AppKit

/// Stars over the Notes header from midnight to five (`CatLook.isLateNight`),
/// while the cat is there: small four-pointed sparkles and dots in the space
/// between "Notes" and the cat, each twinkling at its own pace. The same sky
/// every night, spread to the width there is. With Reduce Motion they shine
/// without twinkling. Pale gold on a dark card, a deeper gold on a light one.
@MainActor
final class NotesStars: NSView {
    /// One star for about this many points of width.
    private static let spacing: CGFloat = 44

    private let sky = CALayer()
    private var isLit = false
    /// The size the stars were laid out for.
    private var laidOutFor: CGSize?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(sky)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Not there for the pointer: clicks go to what's under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Lit late at night with the panel open; out otherwise.
    func show(_ lit: Bool) {
        guard lit != isLit else { return }
        isLit = lit
        laidOutFor = nil
        if lit {
            needsLayout = true
        } else {
            instantly { sky.sublayers?.forEach { $0.removeFromSuperlayer() } }
        }
    }

    override func layout() {
        super.layout()
        guard isLit, laidOutFor != bounds.size else { return }
        laidOutFor = bounds.size
        placeStars()
    }

    private func placeStars() {
        let size = bounds.size
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let color = starColor
        let scale = window?.backingScaleFactor ?? 2
        let now = CACurrentMediaTime()
        instantly {
            sky.sublayers?.forEach { $0.removeFromSuperlayer() }
            sky.frame = bounds
            guard size.width > 30, size.height > 20 else { return }
            let count = min(16, max(3, Int(size.width / Self.spacing)))
            // The same stars each night: a fixed seed.
            var seed: UInt64 = 0x57A2_5EA5
            func random() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(seed >> 11) / CGFloat(1 << 53)
            }
            for index in 0..<count {
                let x = (CGFloat(index) + 0.5 + (random() - 0.5) * 0.7) / CGFloat(count) * size.width
                // On the card (its top edge is a little below the view's),
                // clear of the line the cat lies on.
                let y = size.height * (0.36 + random() * 0.4)
                let sparkle = random() < 0.5
                let radius = sparkle ? 3.2 + random() * 1.6 : 1.1 + random() * 0.4
                let star = CAShapeLayer()
                star.path = sparkle ? Self.sparkle(radius: radius) : CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
                star.fillColor = color
                star.contentsScale = scale
                star.position = CGPoint(x: x, y: y)
                star.opacity = still ? 0.9 : 0.45
                sky.addSublayer(star)
                guard !still else { continue }
                let pace = 1.8 + Double(random()) * 1.8
                let twinkle = CAKeyframeAnimation(keyPath: "opacity")
                twinkle.values = [0.45, 1, 0.45]
                let grow = CAKeyframeAnimation(keyPath: "transform.scale")
                grow.values = sparkle ? [0.8, 1.1, 0.8] : [1, 1, 1]
                let group = CAAnimationGroup()
                group.animations = [twinkle, grow]
                group.duration = pace
                group.repeatCount = .infinity
                group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                group.beginTime = now - Double(random()) * pace
                star.add(group, forKey: "twinkle")
            }
        }
    }

    /// Four points, curving in between, `radius` from the middle to a tip.
    private static func sparkle(radius r: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let k = r * 0.16
        path.move(to: CGPoint(x: 0, y: r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: k, y: k))
        path.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: k, y: -k))
        path.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -k, y: -k))
        path.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: -k, y: k))
        path.closeSubpath()
        return path
    }

    private var starColor: CGColor {
        effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            ? CGColor(srgbRed: 0.85, green: 0.58, blue: 0.04, alpha: 1)
            : CGColor(srgbRed: 1, green: 0.93, blue: 0.68, alpha: 1)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        let color = starColor
        instantly { sky.sublayers?.forEach { ($0 as? CAShapeLayer)?.fillColor = color } }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        instantly { sky.sublayers?.forEach { $0.contentsScale = scale } }
    }

    private func instantly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
