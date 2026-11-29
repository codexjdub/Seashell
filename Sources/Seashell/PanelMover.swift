import AppKit
import SeashellCore

/// Moves the panel up and down once a frame, in time with its display: after
/// the fingers in a pull or push at the top edge, and in its slides. Moved as
/// each scroll came in, or by AppKit's window animation, it went in uneven
/// steps. It only moves the window (and fades it), so nothing in the panel is
/// redrawn as it goes. Starting a motion replaces the one under way, from
/// where the panel is and at the speed it's going.
@MainActor
final class PanelMover: NSObject {
    /// How a spring moves (see Spring).
    struct Springiness {
        let frequency: Double
        let damping: Double
    }

    /// A fade alongside a motion, from the alpha the window has.
    struct Fade {
        let to: CGFloat
        let duration: Double
        let timing: TimingCurve
    }

    /// One leg of a slide, from where the last one ended.
    struct Leg {
        let to: CGFloat
        let duration: Double
        let timing: TimingCurve
    }

    private enum Motion {
        case idle
        case following(target: Double)
        /// `settle`: how far past its target it may show (see Spring.softLimit).
        case spring(Spring, settle: Double?, direction: Double)
        case slide(legs: [(from: Double, leg: Leg)], elapsed: Double)
    }

    private let window: NSWindow
    private var motion = Motion.idle
    private var fade: (from: CGFloat, fade: Fade, elapsed: Double)?
    private var then: (() -> Void)?
    private var link: CADisplayLink?
    private var linkDisplay: CGDirectDisplayID?
    private var lastFrame: CFTimeInterval?
    /// Where the window's bottom edge is, as last set.
    private var y = 0.0
    /// How fast that's moving, per second.
    private var velocity = 0.0

    init(window: NSWindow) {
        self.window = window
    }

    var isMoving: Bool {
        if case .idle = motion { false } else { true }
    }

    /// After the fingers: its bottom edge to `target`, closing most of the gap each frame.
    func follow(toY target: CGFloat, on screen: NSScreen?) {
        if case .following = motion {} else { begin(then: nil) }
        motion = .following(target: Double(target))
        run(on: screen)
    }

    /// Springs its bottom edge to `target`, setting off at the speed it's
    /// going. `settle`: it may pass `target` by about this much, no more.
    func spring(toY target: CGFloat, _ springiness: Springiness, settle: CGFloat? = nil, fade: Fade? = nil,
                on screen: NSScreen?, then: (() -> Void)? = nil) {
        begin(then: then)
        let spring = Spring(position: y, velocity: velocity, target: Double(target),
                            frequency: springiness.frequency, damping: springiness.damping)
        motion = .spring(spring, settle: settle.map { Double($0) }, direction: Double(target) >= y ? 1 : -1)
        start(fade)
        run(on: screen)
    }

    /// Slides its bottom edge along `legs`, as AppKit's window animation
    /// would with the same timings, but a frame at a time.
    func slide(_ legs: [Leg], fade: Fade? = nil, on screen: NSScreen?, then: (() -> Void)? = nil) {
        begin(then: then)
        var from = y
        motion = .slide(legs: legs.map { leg in
            defer { from = Double(leg.to) }
            return (from: from, leg: leg)
        }, elapsed: 0)
        start(fade)
        run(on: screen)
    }

    /// Whatever it's doing stops where it is; what was to follow doesn't happen.
    func stop() {
        motion = .idle
        fade = nil
        then = nil
        link?.invalidate()
        link = nil
        linkDisplay = nil
        lastFrame = nil
    }

    // MARK: Frame by frame

    /// A new motion: from where the window is, unless one is under way (its
    /// speed carries on into this one).
    private func begin(then: (() -> Void)?) {
        if !isMoving {
            y = Double(window.frame.minY)
            velocity = 0
        }
        fade = nil
        self.then = then
    }

    private func start(_ fade: Fade?) {
        self.fade = fade.map { (window.alphaValue, $0, 0) }
    }

    private func run(on screen: NSScreen?) {
        guard let screen = screen ?? window.screen ?? NSScreen.main else { return }
        if link != nil, linkDisplay == screen.displayID { return }
        link?.invalidate()
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        linkDisplay = screen.displayID
        lastFrame = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let seconds = lastFrame.map { min(max(link.timestamp - $0, 0.001), 0.05) }
            ?? min(max(link.targetTimestamp - link.timestamp, 0.004), 0.05)
        lastFrame = link.timestamp
        var shown = y
        var finished = false
        switch motion {
        case .idle:
            return stop()
        case .following(let target):
            shown = Following.position(from: y, to: target, after: seconds)
            if shown == target, abs(velocity) < 1 {
                // Caught up with fingers that have stopped: no frames until they move.
                self.link?.invalidate()
                self.link = nil
                linkDisplay = nil
                lastFrame = nil
            }
        case .spring(var spring, let settle, let direction):
            spring.advance(by: seconds)
            motion = .spring(spring, settle: settle, direction: direction)
            shown = settle.map { Spring.softLimit(spring.position, past: spring.target, by: $0, direction: direction) }
                ?? spring.position
            finished = spring.isAtRest
        case .slide(let legs, let elapsed):
            let time = elapsed + seconds
            motion = .slide(legs: legs, elapsed: time)
            var start = 0.0
            shown = legs.last.map { Double($0.leg.to) } ?? y
            finished = true
            for (from, leg) in legs {
                if time < start + leg.duration {
                    shown = from + (Double(leg.to) - from) * leg.timing.value(at: (time - start) / leg.duration)
                    finished = false
                    break
                }
                start += leg.duration
            }
        }
        if let fading = fade {
            let time = fading.elapsed + seconds
            let done = time >= fading.fade.duration || finished
            let progress = CGFloat(fading.fade.timing.value(at: time / fading.fade.duration))
            window.alphaValue = done ? fading.fade.to : fading.from + (fading.fade.to - fading.from) * progress
            fade = done ? nil : (fading.from, fading.fade, time)
        }
        velocity = 0.5 * velocity + 0.5 * (shown - y) / seconds
        y = shown
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: shown))
        if finished {
            let then = self.then
            stop()
            velocity = 0
            then?()
        }
    }
}
