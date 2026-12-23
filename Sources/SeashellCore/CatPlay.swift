import Foundation

/// Tells a stroke along the notes cat's back from the pointer passing over it
/// on its way elsewhere. Distances are in points of the cat's drawing, which
/// is 120 wide.
public struct CatStroke: Sendable {
    /// Along its back at least this far...
    public static let distance = 40.0
    /// ...taking at least this long: anything quicker is passing through.
    public static let duration: TimeInterval = 0.25
    /// Still for this long, the stroke is over.
    public static let pause: TimeInterval = 0.6

    public private(set) var isStroking = false
    private var last: (x: Double, y: Double, at: TimeInterval)?
    private var began: TimeInterval = 0
    private var along = 0.0

    public init() {}

    /// The pointer moved to `x`, `y` over the cat at `time` (seconds, on a
    /// clock that doesn't jump); true while that's a stroke. Back and forth
    /// counts as much as one way; up and down doesn't.
    public mutating func moved(x: Double, y: Double, at time: TimeInterval) -> Bool {
        defer { last = (x, y, time) }
        guard let last, time - last.at < Self.pause else {
            isStroking = false
            began = time
            along = 0
            return false
        }
        along += max(0, abs(x - last.x) - abs(y - last.y))
        if along >= Self.distance, time - began >= Self.duration { isStroking = true }
        return isStroking
    }

    /// The pointer left the cat, or stopped.
    public mutating func ended() {
        self = CatStroke()
    }
}

/// The purr felt in the trackpad while the notes cat is stroked, picked by
/// feel from six: light taps in pairs, "prr-prr-prr", for a breath, then a
/// short rest. Single taps, quick and even, felt like a buzz.
public enum CatPurr {
    /// From a pair's first tap to its second, and from there to the next pair.
    public static let quick: TimeInterval = 0.045, gap: TimeInterval = 0.12
    /// Purring, then a short rest, over and over.
    public static let breath: TimeInterval = 1.3, rest: TimeInterval = 0.35
    /// The finger still for this long, the taps stop.
    public static let still: TimeInterval = 0.15

    /// When a breath's taps come, from its start.
    static let taps: [TimeInterval] = (0...).lazy
        .map { Double($0 / 2) * (quick + gap) + ($0.isMultiple(of: 2) ? 0 : quick) }
        .prefix { $0 < breath }

    /// When the purr's tap number `index` comes, from its start.
    public static func tap(_ index: Int) -> TimeInterval {
        Double(index / taps.count) * (breath + rest) + taps[index % taps.count]
    }
}

/// The notes cat after a red dot along the line it lies on: it creeps up,
/// crouches, leaps to where the dot was as it set off, and pats at it. When
/// the dot goes out it looks about, then trots home. Distances are in points
/// of the cat's drawing (120 wide, its middle at 60), `x` from its spot at
/// home, where it faces left.
public struct CatChase: Sendable {
    public enum Phase: Sendable, Equatable {
        /// After the dot, or watching it from as near as it can get.
        case stalking
        case crouching
        case leaping
        /// Paws down where the dot was.
        case landed
        /// The dot went out: where did it go?
        case puzzled
        case trotting
        /// Back where it lives.
        case home
    }

    /// The front paws' middle, facing left.
    static let paws = 38.0
    /// Its middle, which it turns about.
    static let middle = 60.0
    /// It leaps from this far, at most.
    static let leap = 80.0
    /// The dot is under its paws within this.
    static let touching = 16.0
    /// It keeps this far from a dot it can't leap at.
    static let watching = 46.0
    /// How high the dot may be and still be leapt at; the cat is 76 tall.
    static let reach = -8.0...84.0
    static let highestLeap = 12.0
    static let crouchTime = 0.45, leapTime = 0.34, landedTime = 0.6, puzzledTime = 1.1
    static let trot = 130.0

    /// How far left of home it can go.
    public let room: Double
    public private(set) var phase = Phase.stalking
    /// From home: 0 there, less to its left.
    public private(set) var x = 0.0
    /// Off the line it lies on.
    public private(set) var height = 0.0
    public private(set) var facesRight = false
    /// Where the dot is, from home's left edge and up from the line; nil once it's out.
    private var dot: (x: Double, y: Double)?
    private var elapsed = 0.0
    private var leapt: (from: Double, to: Double) = (0, 0)

    public init(room: Double) {
        self.room = max(0, room)
    }

    /// The dot is at `x`, `y`.
    public mutating func dot(atX x: Double, y: Double) {
        dot = (x, y)
        if phase == .puzzled || phase == .trotting || phase == .home { enter(.stalking) }
    }

    /// The dot went out. In the air, it lands first.
    public mutating func dotWentOut() {
        dot = nil
        if phase != .leaping, phase != .trotting, phase != .home { enter(.puzzled) }
    }

    /// `seconds` later.
    public mutating func advance(by seconds: Double) {
        elapsed += seconds
        switch phase {
        case .stalking: stalk(for: seconds)
        case .crouching:
            // Gone out of reach, or behind it, as it crouched: after it again.
            guard let dot, canLeap(at: dot), (-Self.touching...Self.leap * 1.25).contains(ahead(dot.x)) else { return enter(.stalking) }
            if elapsed >= Self.crouchTime {
                leapt = (x, place(pawsAt: dot.x))
                enter(.leaping)
            }
        case .leaping:
            let part = min(1, elapsed / Self.leapTime)
            x = leapt.from + (leapt.to - leapt.from) * part
            height = Self.highestLeap * 4 * part * (1 - part)
            if part >= 1 {
                height = 0
                enter(dot == nil ? .puzzled : .landed)
            }
        case .landed:
            if elapsed >= Self.landedTime { enter(.stalking) }
        case .puzzled:
            if elapsed >= Self.puzzledTime { enter(.trotting) }
        case .trotting:
            facesRight = x < 0
            x = min(0, x + Self.trot * seconds)
            height = x < 0 ? 5 * abs(sin(elapsed * .pi / 0.26)) : 0
            if x >= 0 {
                facesRight = false
                enter(.home)
            }
        case .home: break
        }
    }

    // MARK: Going after it

    private mutating func stalk(for seconds: Double) {
        guard let dot else { return enter(.puzzled) }
        turn(toward: dot.x)
        let away = abs(dot.x - pawsAt)
        if Self.reach.contains(dot.y) {
            // Under its paws: a pat, and another in a moment.
            if away <= Self.touching { return enter(.landed) }
            if away <= Self.leap {
                // As near as it can go already: it can only watch.
                if canLeap(at: dot) { enter(.crouching) }
                return
            }
        } else if away <= Self.watching {
            return
        }
        let goal = place(pawsAt: dot.x), far = abs(goal - x)
        let step = min(far, min(220, max(60, away * 0.9)) * seconds)
        x += goal < x ? -step : step
    }

    /// Whether a leap would get it anywhere.
    private func canLeap(at dot: (x: Double, y: Double)) -> Bool {
        Self.reach.contains(dot.y) && abs(place(pawsAt: dot.x) - x) > 6
    }

    /// Turns once the dot is well past its middle, so it doesn't dither.
    private mutating func turn(toward dotX: Double) {
        let past = dotX - (x + Self.middle)
        if past > 14 { facesRight = true } else if past < -14 { facesRight = false }
    }

    /// How far in front of its paws `target` is; less than 0 behind them.
    private func ahead(_ target: Double) -> Double { facesRight ? target - pawsAt : pawsAt - target }

    /// Where its front paws are now.
    private var pawsAt: Double { x + (facesRight ? 2 * Self.middle - Self.paws : Self.paws) }

    /// Where it would be with its paws at `target`, as far as it can go.
    private func place(pawsAt target: Double) -> Double {
        min(0, max(-room, target - (pawsAt - x)))
    }

    private mutating func enter(_ next: Phase) {
        phase = next
        elapsed = 0
    }
}
