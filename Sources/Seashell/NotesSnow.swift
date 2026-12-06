import AppKit

/// Snow over the Notes header in snow season (`CatLook.snows`): a short
/// flurry as the panel opens after it has been closed for an hour or more,
/// from the panel's top edge down to the line the cat sits on, where it
/// leaves a little drift. In between, the panel opens on that drift, with
/// nothing falling. Each flake's fall is worked out as the flurry starts and
/// handed to Core Animation, which grows the drift as they land too, so
/// nothing runs once it's down. With Reduce Motion nothing falls: the drift
/// is just there. White, with a soft blue-gray shade on a light card so it
/// shows.
@MainActor
final class NotesSnow: NSView {
    /// How long new flakes keep starting to fall.
    static let flurry: Double = 2.2
    /// How long the panel stays closed before it snows again as it opens.
    static let restAfter: Duration = .seconds(60 * 60)
    /// Flakes for each point of width.
    private static let density: CGFloat = 0.17
    /// How deep the drift gets, at most.
    private static let deepest: CGFloat = 4.5
    /// The shade on a light card: a halo round each flake, the drift's top edge.
    private static let shade = CGColor(red: 0.42, green: 0.52, blue: 0.66, alpha: 1)

    private let drift = CAShapeLayer()
    /// The drift's top edge, on a light card.
    private let driftEdge = CAShapeLayer()
    private let flakes = CALayer()
    /// Where flakes land, across the width (0 to 1), and when, in seconds
    /// after the flurry starts.
    private var landings: [(x: CGFloat, at: Double)] = []
    /// The size the flurry was worked out for.
    private var fallenOn: CGSize?
    /// A flurry asked for before the view had a size.
    private var isWaiting = false
    /// When the panel last closed; time asleep counts.
    private var closedAt: ContinuousClock.Instant?
    private var cleanup: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        driftEdge.fillColor = nil
        driftEdge.lineWidth = 0.7
        driftEdge.lineJoin = .round
        for sublayer in [drift, driftEdge, flakes] { layer?.addSublayer(sublayer) }
        recolor()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Not there for the pointer: clicks go to what's under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// A flake of `radius`: white, with a soft halo `halo` wide on a light
    /// card. The cat's own flake is one too.
    static func flake(radius: CGFloat, light: Bool, halo: CGFloat = 0.8) -> CALayer {
        let flake = CALayer()
        flake.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        flake.cornerRadius = radius
        flake.backgroundColor = .white
        flake.shadowColor = shade
        flake.shadowOffset = .zero
        flake.shadowRadius = halo
        flake.shadowPath = CGPath(ellipseIn: flake.bounds, transform: nil)
        flake.shadowOpacity = light ? 0.9 : 0
        return flake
    }

    private var isLight: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }

    // MARK: Falling

    /// The panel opened in snow season: a new flurry if it was closed for
    /// `restAfter` or there's no drift yet (just started, or the cat was
    /// away); otherwise the drift from before is still there. True if snow
    /// is falling.
    func opened() -> Bool {
        if !landings.isEmpty, let closedAt, ContinuousClock.now - closedAt < Self.restAfter { return false }
        fall()
        return true
    }

    /// The panel closed: what was still falling is down at once, and the
    /// drift stays for next time.
    func closed() {
        closedAt = .now
        isWaiting = false
        settle()
    }

    /// Starts a flurry, clearing away any snow from before.
    private func fall() {
        clear()
        isWaiting = true
        startIfSized()
    }

    /// What has fallen is down at once, as a drift across the width it has now.
    private func settle() {
        guard !landings.isEmpty else { return }
        fallenOn = bounds.size
        cleanup?.cancel()
        instantly {
            flakes.sublayers?.forEach { $0.removeFromSuperlayer() }
            let final = driftPaths(upTo: .infinity)
            for (shape, path) in [(drift, final.fill), (driftEdge, final.edge)] {
                shape.removeAllAnimations()
                shape.path = path
            }
        }
    }

    /// Snow gone: out of season, or the cat going.
    func clear() {
        isWaiting = false
        cleanup?.cancel()
        landings = []
        fallenOn = nil
        instantly {
            flakes.sublayers?.forEach { $0.removeFromSuperlayer() }
            for shape in [drift, driftEdge] {
                shape.removeAllAnimations()
                shape.path = nil
            }
        }
    }

    private func startIfSized() {
        guard isWaiting, bounds.width > 40, bounds.height > 20 else { return }
        isWaiting = false
        fallenOn = bounds.size
        let width = bounds.width, top = bounds.height
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start = CACurrentMediaTime()
        let light = isLight
        var longest: Double = 0
        instantly {
            for _ in 0..<Int(width * Self.density) {
                let begin = Double.random(in: 0...Self.flurry)
                let radius = CGFloat.random(in: 0.9...2)
                let speed = CGFloat.random(in: 14...26)
                let (sway, rate, phase) = (CGFloat.random(in: 2...6), CGFloat.random(in: 0.8...1.6), CGFloat.random(in: 0...(2 * .pi)))
                let x0 = CGFloat.random(in: 4...(width - 4))
                let from = top + radius + 1
                // About where the drift's top is.
                let duration = Double((from - 1.5) / speed)
                let x = { (t: CGFloat) in x0 + sin(t * rate + phase) * sway }
                landings.append((x: x(CGFloat(duration)) / width, at: begin + duration))
                longest = max(longest, begin + duration)
                guard !still else { continue }
                let steps = max(2, Int(duration * 12))
                let move = CAKeyframeAnimation(keyPath: "position")
                move.values = (0...steps).map { step in
                    let t = CGFloat(step) / CGFloat(steps) * CGFloat(duration)
                    return NSValue(point: CGPoint(x: x(t), y: from - speed * t))
                }
                move.calculationMode = .cubic
                // It melts into the drift as it lands.
                let alpha = Float.random(in: 0.75...1)
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [alpha, alpha, 0]
                fade.keyTimes = [0, NSNumber(value: max(0, 1 - 0.2 / duration)), 1]
                let falling = CAAnimationGroup()
                falling.animations = [move, fade]
                falling.duration = duration
                falling.beginTime = start + begin
                falling.fillMode = .backwards
                let flake = Self.flake(radius: radius, light: light)
                flake.opacity = 0
                flake.add(falling, forKey: "fall")
                flakes.addSublayer(flake)
            }
            let final = driftPaths(upTo: .infinity)
            drift.path = final.fill
            driftEdge.path = final.edge
            guard !still, longest > 0 else { return }
            let times = (0...12).map { longest * Double($0) / 12 }
            let paths = times.map { driftPaths(upTo: $0) }
            for (shape, values) in [(drift, paths.map(\.fill)), (driftEdge, paths.map(\.edge))] {
                let grow = CAKeyframeAnimation(keyPath: "path")
                grow.values = values
                grow.duration = longest
                grow.beginTime = start
                grow.fillMode = .backwards
                shape.add(grow, forKey: "grow")
            }
        }
        cleanup = Task { [weak self] in
            try? await Task.sleep(for: .seconds(longest + 0.3))
            guard !Task.isCancelled, let self else { return }
            self.instantly { self.flakes.sublayers?.forEach { $0.removeFromSuperlayer() } }
        }
    }

    /// The drift with the flakes landed by `time`: a bump where each one
    /// landed, deepening more slowly as it fills up, thinning to nothing at
    /// the ends. Always the same number of points, so one grows into the next.
    private func driftPaths(upTo time: Double) -> (fill: CGPath, edge: CGPath) {
        let width = bounds.width
        let count = max(2, Int(width / 3) + 1)
        let landed = landings.filter { $0.at <= time }
        let base = CGFloat(landed.count) / CGFloat(max(1, landings.count))
        let fill = CGMutablePath(), edge = CGMutablePath()
        fill.move(to: .zero)
        for index in 0..<count {
            let x = CGFloat(index) / CGFloat(count - 1) * width
            let bumps = landed.reduce(CGFloat(0)) { sum, flake in
                let distance = (x - flake.x * width) / 7
                return sum + 1.2 * exp(-distance * distance)
            }
            let end = min(1, min(x, width - x) / 12)
            let depth = Self.deepest * tanh((base + bumps) / Self.deepest) * end * end * (3 - 2 * end)
            let point = CGPoint(x: x, y: depth)
            fill.addLine(to: point)
            index == 0 ? edge.move(to: point) : edge.addLine(to: point)
        }
        fill.addLine(to: CGPoint(x: width, y: 0))
        fill.closeSubpath()
        return (fill, edge)
    }

    // MARK: Fitting in

    override func layout() {
        super.layout()
        startIfSized()
        // Resized mid-flurry or after (the text size, the split).
        if let fallenOn, fallenOn != bounds.size { settle() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        instantly { [drift, driftEdge].forEach { $0.contentsScale = scale } }
    }

    private func recolor() {
        let light = isLight
        instantly {
            drift.fillColor = CGColor(gray: 1, alpha: light ? 1 : 0.92)
            driftEdge.strokeColor = light ? Self.shade.copy(alpha: 0.55) : nil
            for flake in flakes.sublayers ?? [] { flake.shadowOpacity = light ? 0.9 : 0 }
        }
    }

    private func instantly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
