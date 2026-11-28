import Foundation

/// Recognises a pull down or push up made by scrolling with the pointer at the
/// top edge of the screen, and how far along one is, so the panel can follow.
/// Feed it scroll events; it answers with each step.
///
/// A trackpad gesture counts from the moment the fingers start to when they
/// lift, however slowly they go: 40 pt of travel opens (or closes), and
/// lifting them short of that stops it. A mouse wheel, or a device that
/// doesn't say when the fingers lift, needs its clicks or travel within half
/// a second.
public struct EdgeScrollDetector: Sendable {
    public enum Gesture: Sendable, Equatable {
        case pullDown
        case pushUp
    }

    /// What a scroll at the top edge did.
    public enum Update: Sendable, Equatable {
        /// Part of the way: the fraction of the distance so far (under 1).
        case partway(Gesture, Double)
        /// The whole way: open, or close.
        case done(Gesture)
        /// Stopped short (the fingers lifted, the wheel went quiet, the
        /// pointer left the edge): back to how it was.
        case stopped
    }

    /// A trackpad gesture's phase as macOS reports it; `none` for a mouse wheel
    /// and other devices that don't say.
    public enum Phase: Sendable, Equatable {
        case none
        case began
        case changed
        case ended
    }

    /// Trackpad: points of finger travel in one direction…
    public var trackpadDistance = 40.0
    /// …or mouse wheel: clicks in one direction…
    public var wheelClicks = 2
    /// …within this many seconds, where the fingers' lifting can't be told.
    public var window: TimeInterval = 0.5
    /// After a gesture, ignore scrolling for this long, so one swipe can't open and close.
    public var cooldown: TimeInterval = 0.6
    /// A trackpad gesture that went partway and then heard nothing for this
    /// long stops, should its end go missing.
    public var stillness: TimeInterval = 2

    private struct Sample: Sendable {
        let time: TimeInterval
        let amount: Double
        let precise: Bool
    }

    private var samples: [Sample] = []
    /// The travel of the trackpad gesture under way.
    private var travel = 0.0
    private var direction = 0
    private var quietUntil: TimeInterval = -.infinity
    /// This trackpad gesture already opened or closed: the rest of it doesn't count.
    private var spent = false
    /// Whether the steps so far came with phases.
    private var phased = false
    private var lastTime: TimeInterval = -.infinity
    /// It has said `partway` and not yet `done` or `stopped`.
    public private(set) var isPartway = false

    public init() {}

    public mutating func reset() {
        samples = []
        travel = 0
        direction = 0
        isPartway = false
    }

    /// Stops what's under way (the pointer left the edge): `stopped` if it was partway.
    public mutating func cancel() -> Update? {
        let was = isPartway
        reset()
        return was ? .stopped : nil
    }

    /// The physical direction of a scroll event: positive when fingers move down
    /// the trackpad or the wheel rolls toward you, whatever the natural-scrolling setting.
    public static func downward(deltaY: Double, invertedFromDevice: Bool) -> Double {
        invertedFromDevice ? deltaY : -deltaY
    }

    /// `downward` is from `downward(deltaY:invertedFromDevice:)`; `precise` is
    /// true for trackpads (and other devices with smooth, point-based deltas).
    public mutating func add(downward: Double, precise: Bool, phase: Phase = .none, at time: TimeInterval) -> Update? {
        switch phase {
        case .began:
            let was = isPartway
            reset()
            spent = false
            if was, downward == 0 { return .stopped }
        case .ended:
            spent = false
            return cancel()
        case .none, .changed:
            break
        }
        guard downward != 0, time >= quietUntil, !spent else { return nil }
        let newDirection = downward > 0 ? 1 : -1
        if newDirection != direction {
            reset()
            direction = newDirection
        }
        lastTime = time
        phased = precise && phase != .none
        let gesture: Gesture = direction > 0 ? .pullDown : .pushUp

        let fraction: Double
        if phased {
            travel += abs(downward)
            fraction = travel / trackpadDistance
        } else {
            samples.append(Sample(time: time, amount: abs(downward), precise: precise))
            samples.removeAll { time - $0.time > window }
            fraction = precise
                ? samples.filter(\.precise).reduce(0) { $0 + $1.amount } / trackpadDistance
                : Double(samples.filter { !$0.precise }.count) / Double(wheelClicks)
        }
        guard fraction >= 1 else {
            isPartway = true
            return .partway(gesture, fraction)
        }
        reset()
        quietUntil = time + cooldown
        spent = phased
        return .done(gesture)
    }

    /// Asked now and then while partway: `stopped` once the wheel (or a
    /// device without phases) has been quiet for `window`, or a trackpad
    /// gesture for `stillness`.
    public mutating func tick(at time: TimeInterval) -> Update? {
        guard isPartway, time - lastTime > (phased ? stillness : window) else { return nil }
        return cancel()
    }
}
