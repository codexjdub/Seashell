import Foundation
import Testing
@testable import SeashellCore

struct SpringTests {
    /// Runs `spring` a frame at a time at 100 Hz until it rests; the frames
    /// it took and the farthest it went past the target.
    private func run(_ spring: inout Spring, frames limit: Int = 1000) -> (frames: Int, overshoot: Double) {
        let direction = spring.target >= spring.position ? 1.0 : -1.0
        var overshoot = 0.0
        for frame in 1...limit {
            spring.advance(by: 0.01)
            overshoot = max(overshoot, (spring.position - spring.target) * direction)
            if spring.isAtRest { return (frame, overshoot) }
        }
        return (limit, overshoot)
    }

    @Test func comesToRestOnTheTarget() {
        var spring = Spring(position: 0, velocity: 0, target: 272, frequency: 17, damping: 0.72)
        let result = run(&spring)
        #expect(result.frames < 100, "under a second")
        #expect(spring.position == 272)
        #expect(spring.velocity == 0)
    }

    @Test func underDampedPassesALittleAndCriticalDoesnt() {
        var settling = Spring(position: 0, velocity: 0, target: 100, frequency: 17, damping: 0.72)
        #expect(run(&settling).overshoot > 0.5)
        var critical = Spring(position: 0, velocity: 0, target: 100, frequency: 26, damping: 1)
        #expect(run(&critical).overshoot < 0.01)
    }

    @Test func setsOffAtTheSpeedItsGiven() {
        // The fingers were pulling down at 800 pt/s when the panel took over.
        var moving = Spring(position: 0, velocity: -800, target: -272, frequency: 17, damping: 0.72)
        var still = Spring(position: 0, velocity: 0, target: -272, frequency: 17, damping: 0.72)
        moving.advance(by: 0.01)
        still.advance(by: 0.01)
        #expect(moving.position < -7, "about 8 pt in its first frame")
        #expect(moving.position < still.position)
    }

    @Test func aLongFrameStaysSteady() {
        var spring = Spring(position: 0, velocity: 3000, target: 300, frequency: 26, damping: 1)
        spring.advance(by: 0.05)
        #expect(spring.position.isFinite && spring.velocity.isFinite)
        #expect(spring.position > 0 && spring.position < 400)
    }

    @Test func softLimitLetsALittleThroughAndEasesTheRest() {
        // Pulling down (y falling) to 100: past it is below 100.
        #expect(Spring.softLimit(120, past: 100, by: 4, direction: -1) == 120, "not past yet")
        #expect(abs(Spring.softLimit(99.5, past: 100, by: 4, direction: -1) - 99.5) < 0.02)
        let far = Spring.softLimit(60, past: 100, by: 4, direction: -1)
        #expect(far >= 96 && far < 96.1)
        #expect(Spring.softLimit(130, past: 100, by: 4, direction: 1) <= 104)
    }

    @Test func timingCurvesRunFromStartToEnd() {
        let open = TimingCurve(0.25, 0.8, 0.4, 1)
        for curve in [open, .linear, .easeOut, .easeInEaseOut] {
            #expect(curve.value(at: 0) == 0)
            #expect(curve.value(at: 1) == 1)
            let values = stride(from: 0.0, through: 1, by: 0.05).map(curve.value(at:))
            #expect(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 }, "never goes back")
        }
        #expect(abs(TimingCurve.linear.value(at: 0.3) - 0.3) < 1e-6)
        #expect(open.value(at: 0.5) > 0.85, "most of the way by halfway")
    }

    @Test func followingEvensOutAndArrives() {
        var position = 0.0
        position = Following.position(from: position, to: 10, after: 0.01)
        #expect(position > 5 && position < 10, "most of the gap in one frame")
        for _ in 0..<20 { position = Following.position(from: position, to: 10, after: 0.01) }
        #expect(position == 10)
    }
}
