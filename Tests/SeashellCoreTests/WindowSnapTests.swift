import CoreGraphics
import Testing
@testable import SeashellCore

struct WindowSnapTests {
    let snap = WindowSnap()
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 200, height: 150)

    private func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: size) }

    @Test func farFromEverythingItGoesWhereItsPut() {
        #expect(snap.snap(at(300, 300), in: screen, others: []) == at(300, 300))
    }

    @Test func nearTheScreensEdgesItSnapsToThem() {
        #expect(snap.snap(at(8, 300), in: screen, others: []) == at(0, 300))
        #expect(snap.snap(at(795, 300), in: screen, others: []) == at(800, 300))
        #expect(snap.snap(at(300, 645), in: screen, others: []) == at(300, 650), "just below the menu bar")
        #expect(snap.snap(at(-4, -6), in: screen, others: []) == at(0, 0), "into the corner")
    }

    @Test func justOutOfReachItDoesnt() {
        #expect(snap.snap(at(11, 300), in: screen, others: []) == at(11, 300))
    }

    @Test func besideAnotherItKeepsAGapAndLinesUpTheTops() {
        let other = at(300, 300)
        #expect(snap.snap(at(510, 305), in: screen, others: [other]) == at(506, 300))
        #expect(snap.snap(at(91, 296), in: screen, others: [other]) == at(94, 300), "on its left")
    }

    @Test func aboveAnotherItKeepsAGapAndLinesUpTheLefts() {
        let other = at(300, 300)
        #expect(snap.snap(at(304, 459), in: screen, others: [other]) == at(300, 456))
    }

    @Test func notBesideOneFarAboveOrBelow() {
        let other = at(300, 300)
        // Level with its right edge, but well below it: nothing to snap to.
        #expect(snap.snap(at(508, 50), in: screen, others: [other]) == at(508, 50))
    }

    @Test func theNearestPlaceWins() {
        let other = at(220, 300)
        // Beside the other's left side means x 14 (220 − 6 − 200).
        #expect(snap.snap(at(6, 300), in: screen, others: [other]).minX == 0, "6 from the edge, 8 from beside it")
        #expect(snap.snap(at(12, 300), in: screen, others: [other]).minX == 14, "12 from the edge, 2 from beside it")
    }
}
