import Foundation
import Testing
@testable import SeashellCore

struct EdgeScrollDetectorTests {
    typealias Update = EdgeScrollDetector.Update

    /// Feeds scroll steps, `interval` seconds apart. Returns every update.
    static func scroll(_ detector: inout EdgeScrollDetector, steps: [Double], precise: Bool,
                       interval: TimeInterval = 0.02, start: TimeInterval = 0) -> [Update] {
        steps.enumerated().compactMap { index, amount in
            detector.add(downward: amount, precise: precise, at: start + Double(index) * interval)
        }
    }

    /// A trackpad gesture with phases: the fingers start, move `steps`, and
    /// lift unless `lifts` is false. Returns every update.
    static func swipe(_ detector: inout EdgeScrollDetector, steps: [Double], interval: TimeInterval = 0.02,
                      start: TimeInterval = 0, lifts: Bool = true) -> [Update] {
        var updates: [Update?] = [detector.add(downward: 0, precise: true, phase: .began, at: start)]
        for (index, amount) in steps.enumerated() {
            updates.append(detector.add(downward: amount, precise: true, phase: .changed, at: start + Double(index + 1) * interval))
        }
        if lifts {
            updates.append(detector.add(downward: 0, precise: true, phase: .ended, at: start + Double(steps.count + 1) * interval))
        }
        return updates.compactMap { $0 }
    }

    static func done(_ updates: [Update]) -> [EdgeScrollDetector.Gesture] {
        updates.compactMap { if case .done(let gesture) = $0 { gesture } else { nil } }
    }

    // MARK: A trackpad, with phases

    @Test func aPullFollowsTheFingersThenOpens() {
        var detector = EdgeScrollDetector()
        #expect(Self.swipe(&detector, steps: [10, 10, 10, 10]) == [
            .partway(.pullDown, 0.25), .partway(.pullDown, 0.5), .partway(.pullDown, 0.75), .done(.pullDown),
        ])
    }

    @Test func liftingShortStopsIt() {
        var detector = EdgeScrollDetector()
        #expect(Self.swipe(&detector, steps: [10, 10, 10]).last == .stopped)
        #expect(!detector.isPartway)
    }

    @Test func aSlowPullStillOpens() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.swipe(&detector, steps: [10, 10, 10, 10, 10], interval: 0.3)) == [.pullDown])
    }

    @Test func aPushFollowsTheFingersThenCloses() {
        var detector = EdgeScrollDetector()
        #expect(Self.swipe(&detector, steps: [-20, -25]) == [.partway(.pushUp, 0.5), .done(.pushUp)])
    }

    @Test func goingOnAfterItOpensDoesNothingMore() {
        var detector = EdgeScrollDetector()
        // Long past the cooldown, and back up: still the same gesture.
        let updates = Self.swipe(&detector, steps: [20, 20] + Array(repeating: 10, count: 10) + [-30, -30], interval: 0.1)
        #expect(updates == [.partway(.pullDown, 0.5), .done(.pullDown)])
    }

    @Test func turningBackFollowsTheOtherWay() {
        var detector = EdgeScrollDetector()
        let updates = Self.swipe(&detector, steps: [30, -10], lifts: false)
        #expect(updates == [.partway(.pullDown, 0.75), .partway(.pushUp, 0.25)])
    }

    @Test func theNextGestureWorksAfterTheCooldown() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.swipe(&detector, steps: [20, 20])) == [.pullDown])
        #expect(Self.done(Self.swipe(&detector, steps: [-20, -20], start: 1)) == [.pushUp])
    }

    @Test func aGestureThatGoesStillStopsInTheEnd() {
        var detector = EdgeScrollDetector()
        _ = Self.swipe(&detector, steps: [10], lifts: false)
        #expect(detector.tick(at: 1) == nil, "resting fingers")
        #expect(detector.tick(at: 2.1) == .stopped)
    }

    @Test func leavingTheEdgeStopsIt() {
        var detector = EdgeScrollDetector()
        _ = Self.swipe(&detector, steps: [10], lifts: false)
        #expect(detector.cancel() == .stopped)
        #expect(detector.cancel() == nil)
    }

    // MARK: Without phases: a mouse wheel, or a device that doesn't say

    @Test func trackpadPullDown() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: [10, 10, 10, 10], precise: true)) == [.pullDown])
    }

    @Test func shortTrackpadSwipeDoesNothing() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: [10, 10, 10], precise: true)).isEmpty)
    }

    @Test func slowScrollWithoutPhasesDoesNothing() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: [10, 10, 10, 10, 10], precise: true, interval: 0.3)).isEmpty)
    }

    @Test func wheelNeedsTwoClicksAndTheFirstPeeks() {
        var detector = EdgeScrollDetector()
        #expect(Self.scroll(&detector, steps: [0.1], precise: false) == [.partway(.pullDown, 0.5)])
        detector = EdgeScrollDetector()
        #expect(Self.scroll(&detector, steps: [0.1, 0.1], precise: false) == [.partway(.pullDown, 0.5), .done(.pullDown)])
    }

    @Test func aWheelGoneQuietStops() {
        var detector = EdgeScrollDetector()
        _ = Self.scroll(&detector, steps: [0.1], precise: false)
        #expect(detector.tick(at: 0.3) == nil)
        #expect(detector.tick(at: 0.6) == .stopped)
        #expect(detector.tick(at: 0.7) == nil, "once")
    }

    @Test func changingDirectionStartsOver() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: [30, -30, 30], precise: true)).isEmpty)
    }

    @Test func oneLongSwipeFiresOnce() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: Array(repeating: 10, count: 20), precise: true)) == [.pullDown])
    }

    @Test func worksAgainAfterCooldown() {
        var detector = EdgeScrollDetector()
        #expect(Self.done(Self.scroll(&detector, steps: [20, 20], precise: true)) == [.pullDown])
        #expect(Self.done(Self.scroll(&detector, steps: [-20, -20], precise: true, start: 1)) == [.pushUp])
    }

    @Test func physicalDirectionIgnoresNaturalScrolling() {
        // Fingers moving down: natural scrolling reports +deltaY, classic scrolling −deltaY.
        #expect(EdgeScrollDetector.downward(deltaY: 12, invertedFromDevice: true) == 12)
        #expect(EdgeScrollDetector.downward(deltaY: -12, invertedFromDevice: false) == 12)
    }
}
