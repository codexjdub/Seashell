import Foundation

/// A damped spring moving one coordinate toward `target`, a frame at a time:
/// motion that sets off at whatever speed things were already going, as the
/// panel does when it takes over from the fingers at the top edge.
public struct Spring: Sendable, Equatable {
    public var position: Double
    /// Per second.
    public var velocity: Double
    public var target: Double
    /// Its natural frequency, in radians a second: higher is quicker.
    public let frequency: Double
    /// 1 comes to rest without passing the target; under 1 passes it a little
    /// first, as if settling.
    public let damping: Double

    public init(position: Double, velocity: Double, target: Double, frequency: Double, damping: Double) {
        self.position = position
        self.velocity = velocity
        self.target = target
        self.frequency = frequency
        self.damping = damping
    }

    /// Close enough, and slow enough, to stop.
    public var isAtRest: Bool {
        abs(position - target) < 0.25 && abs(velocity) < 6
    }

    /// Moves on by `seconds`, in small steps so that a long frame stays steady.
    /// At rest, it's put exactly on the target.
    public mutating func advance(by seconds: Double) {
        let steps = max(1, Int((seconds / 0.002).rounded(.up)))
        let step = seconds / Double(steps)
        for _ in 0..<steps {
            let acceleration = -frequency * frequency * (position - target) - 2 * damping * frequency * velocity
            velocity += acceleration * step
            position += velocity * step
        }
        if isAtRest {
            position = target
            velocity = 0
        }
    }

    /// `position`, once past `target` (going in `direction`, +1 or -1), let
    /// past it by no more than `limit`: a little overshoot shows as it is, a
    /// big one is eased down to about `limit`.
    public static func softLimit(_ position: Double, past target: Double, by limit: Double, direction: Double) -> Double {
        let past = (position - target) * direction
        guard past > 0, limit > 0 else { return position }
        return target + direction * limit * tanh(past / limit)
    }
}

/// A cubic Bézier timing curve, as CAMediaTimingFunction has, for animation
/// done a frame at a time.
public struct TimingCurve: Sendable, Equatable {
    public let x1, y1, x2, y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2)
    }

    public static let linear = TimingCurve(0, 0, 1, 1)
    public static let easeOut = TimingCurve(0, 0, 0.58, 1)
    public static let easeInEaseOut = TimingCurve(0.42, 0, 0.58, 1)

    /// How far along (0 to 1) at `time` (0 to 1).
    public func value(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        func bezier(_ a: Double, _ b: Double, _ u: Double) -> Double {
            3 * a * u * (1 - u) * (1 - u) + 3 * b * u * u * (1 - u) + u * u * u
        }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if bezier(x1, x2, middle) < time { low = middle } else { high = middle }
        }
        return bezier(y1, y2, (low + high) / 2)
    }
}

/// Following a target that moves in uneven steps (scroll events don't come in
/// time with the display): each frame closes most of the gap, so the steps
/// even out, a frame or so behind.
public enum Following {
    /// The lag: how long it takes to close about two thirds of the gap.
    public static let lag = 0.012

    /// Where it is after `seconds`, having been at `position`.
    public static func position(from position: Double, to target: Double, after seconds: Double) -> Double {
        let next = position + (target - position) * (1 - exp(-seconds / lag))
        return abs(target - next) < 0.05 ? target : next
    }
}
