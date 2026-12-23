import Foundation
import Testing
@testable import SeashellCore

struct CatCoatTests {
    @Test func namesAreTidied() {
        #expect(CatName.tidy("  Miso \n") == "Miso")
        #expect(CatName.tidy("Sir\n  Pounce  a Lot") == "Sir Pounce a Lot")
        #expect(CatName.tidy(" \t\n") == "")
        #expect(CatName.tidy(String(repeating: "a", count: 60)).count == CatName.longest)
        // Cut at a space, no space is left at the end.
        #expect(CatName.tidy(String(repeating: "a", count: CatName.longest - 1) + " b").count == CatName.longest - 1)
        #expect(CatName.tidy("🐈‍⬛ 小雪") == "🐈‍⬛ 小雪")
    }

    @Test func coatsHaveNamesOfTheirOwn() {
        #expect(Set(CatCoat.allCases.map(\.name)).count == CatCoat.allCases.count)
        #expect(CatCoat(rawValue: CatCoat.standard.rawValue) == .grayTabby)
    }
}

struct CatStrokeTests {
    /// Moves from `from` to `to` in `seconds`, 60 times a second; whether it was ever a stroke.
    private func strokes(from: (Double, Double), to: (Double, Double), in seconds: Double) -> Bool {
        var stroke = CatStroke()
        let steps = max(1, Int(seconds * 60))
        return (0...steps).map { step in
            let part = Double(step) / Double(steps)
            return stroke.moved(x: from.0 + (to.0 - from.0) * part, y: from.1 + (to.1 - from.1) * part, at: seconds * part)
        }.contains(true)
    }

    @Test func alongItsBackIsAStroke() {
        #expect(strokes(from: (45, 30), to: (105, 40), in: 0.6))
        #expect(strokes(from: (105, 40), to: (45, 30), in: 0.6))
    }

    @Test func passingThroughIsNot() {
        #expect(!strokes(from: (0, 40), to: (120, 40), in: 0.15))
        // Up or down across it, however slowly.
        #expect(!strokes(from: (60, 76), to: (66, 0), in: 1))
    }

    @Test func aLittleWayIsNot() {
        #expect(!strokes(from: (50, 40), to: (80, 40), in: 1))
    }

    @Test func backAndForthCounts() {
        var stroke = CatStroke()
        let xs = [50.0, 65, 80, 65, 50, 65]
        let last = xs.enumerated().map { stroke.moved(x: $1, y: 40, at: Double($0) * 0.1) }.last
        #expect(last == true)
    }

    @Test func aPauseEndsIt() {
        var stroke = CatStroke()
        for step in 0...10 { _ = stroke.moved(x: 40 + Double(step) * 6, y: 40, at: Double(step) * 0.05) }
        #expect(stroke.isStroking)
        let after = stroke.moved(x: 101, y: 40, at: 0.5 + CatStroke.pause)
        #expect(!after)
    }

    @Test func leavingEndsIt() {
        var stroke = CatStroke()
        for step in 0...10 { _ = stroke.moved(x: 40 + Double(step) * 6, y: 40, at: Double(step) * 0.05) }
        stroke.ended()
        let after = stroke.moved(x: 100, y: 40, at: 0.55)
        #expect(!after && !stroke.isStroking)
    }
}

struct CatPurrTests {
    @Test func rollsInPairs() {
        let times = (0..<8).map(CatPurr.tap)
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
        #expect(times[0] == 0)
        for (index, gap) in gaps.enumerated() {
            #expect(abs(gap - (index.isMultiple(of: 2) ? CatPurr.quick : CatPurr.gap)) < 0.0001)
        }
    }

    @Test func restsBetweenBreaths() {
        let count = CatPurr.taps.count
        #expect(count == 16 && CatPurr.tap(count - 1) < CatPurr.breath)
        // The next breath is the same again, after the rest.
        for index in 0..<count {
            #expect(abs(CatPurr.tap(index + count) - CatPurr.tap(index) - CatPurr.breath - CatPurr.rest) < 0.0001)
        }
        #expect(CatPurr.tap(count) - CatPurr.tap(count - 1) >= CatPurr.rest)
    }
}

struct CatChaseTests {
    private static let frame = 1.0 / 60

    /// Runs `chase` for `seconds`; the phases it went through, and how far left, right and high it got.
    @discardableResult
    private func run(_ chase: inout CatChase, _ seconds: Double) -> (phases: [CatChase.Phase], left: Double, right: Double, high: Double) {
        var phases = [chase.phase], left = chase.x, right = chase.x, high = chase.height
        for _ in 0..<Int(seconds / Self.frame) {
            chase.advance(by: Self.frame)
            if phases.last != chase.phase { phases.append(chase.phase) }
            left = min(left, chase.x)
            right = max(right, chase.x)
            high = max(high, chase.height)
        }
        return (phases, left, right, high)
    }

    @Test func creepsUpCrouchesLeapsAndLands() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -200, y: 30)
        let went = run(&chase, 4)
        #expect(went.phases.starts(with: [.stalking, .crouching, .leaping, .landed]))
        // Its paws end up on the dot, still under them.
        #expect(abs(chase.x + CatChase.paws - -200) <= CatChase.touching)
        #expect(went.high > 8 && went.high <= CatChase.highestLeap)
        #expect(!chase.facesRight)
    }

    @Test func isQuickOffTheMark() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -300, y: 30)
        let went = run(&chase, 2.6)
        #expect(went.phases.contains(.leaping))
    }

    @Test func keepsToItsRoom() {
        var chase = CatChase(room: 90)
        chase.dot(atX: -1000, y: 30)
        let went = run(&chase, 8)
        #expect(went.left == -90)
        chase.dot(atX: 1000, y: 30)
        let back = run(&chase, 8)
        #expect(back.right == 0)
        #expect(chase.facesRight)
    }

    @Test func noRoomToGoStaysHome() {
        var chase = CatChase(room: 0)
        chase.dot(atX: -100, y: 30)
        let went = run(&chase, 3)
        #expect(went.left == 0 && went.high == 0 && !went.phases.contains(.leaping))
    }

    @Test func onlyWatchesADotBelow() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -200, y: -120)
        let went = run(&chase, 6)
        #expect(went.phases == [.stalking])
        // It keeps up with it, a little way off.
        #expect(abs(abs(chase.x + CatChase.paws - -200) - CatChase.watching) < 5)
    }

    @Test func turnsAfterADotBehindIt() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -250, y: 20)
        run(&chase, 5)
        let far = chase.x
        chase.dot(atX: -60, y: 20)
        run(&chase, 4)
        #expect(chase.facesRight && chase.x > far)
    }

    @Test func aDotUnderItsPawsIsPattedAgainAndAgain() {
        var chase = CatChase(room: 400)
        chase.dot(atX: CatChase.paws, y: 5)
        let went = run(&chase, 3)
        #expect(went.phases.filter { $0 == .landed }.count >= 3)
        #expect(chase.x == 0)
    }

    @Test func looksAboutThenTrotsHome() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -200, y: 30)
        run(&chase, 4)
        chase.dotWentOut()
        let went = run(&chase, 6)
        #expect(went.phases == [.puzzled, .trotting, .home])
        #expect(chase.x == 0 && chase.height == 0 && !chase.facesRight)
    }

    @Test func aDotGoneMidLeapLetsItLand() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -30, y: 30)
        while chase.phase != .leaping { chase.advance(by: Self.frame) }
        chase.advance(by: Self.frame)
        chase.dotWentOut()
        #expect(chase.phase == .leaping)
        let went = run(&chase, 5)
        #expect(went.phases == [.leaping, .puzzled, .trotting, .home])
    }

    @Test func aDotFlickedAwayAsItCrouchesIsNotLeaptAt() {
        var chase = CatChase(room: 800)
        chase.dot(atX: -30, y: 30)
        while chase.phase != .crouching { chase.advance(by: Self.frame) }
        chase.dot(atX: -600, y: 30)
        chase.advance(by: Self.frame)
        #expect(chase.phase == .stalking)
        // However the dot jumps about, it never leaps further than it can.
        var generator = SystemRandomNumberGenerator()
        for step in 0..<6000 {
            if step.isMultiple(of: 20) { chase.dot(atX: .random(in: -700...100, using: &generator), y: 30) }
            let from = chase.x
            chase.advance(by: Self.frame)
            #expect(abs(chase.x - from) <= CatChase.leap * 1.25 * Self.frame / CatChase.leapTime + 0.001)
            #expect((-800...0).contains(chase.x))
        }
    }

    @Test func aNewDotOnTheWayHomeStartsAgain() {
        var chase = CatChase(room: 400)
        chase.dot(atX: -200, y: 30)
        run(&chase, 4)
        chase.dotWentOut()
        run(&chase, CatChase.puzzledTime + 0.3)
        #expect(chase.phase == .trotting)
        let from = chase.x
        chase.dot(atX: -200, y: 30)
        #expect(chase.phase == .stalking && chase.x == from)
    }
}
