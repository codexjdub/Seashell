import CoreGraphics
import Testing
@testable import SeashellCore

struct PanelGeometryTests {
    @Test func centeredBelowMenuBar() {
        // A 1512-wide laptop screen, 33 pt menu bar.
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let frame = PanelGeometry.frame(in: visible)
        #expect(frame.width == 1000)
        #expect(frame.height == 320)
        #expect(frame.midX == visible.midX)
        #expect(frame.maxY == visible.maxY - 8)
    }

    @Test func narrowScreenKeepsMargins() {
        let frame = PanelGeometry.frame(in: CGRect(x: 0, y: 0, width: 800, height: 600))
        #expect(frame.minX == 16)
        #expect(frame.maxX == 784)
    }

    @Test func secondDisplayWithNegativeCoordinates() {
        // An external display to the left of and above the main one.
        let visible = CGRect(x: -3440, y: 900, width: 3440, height: 1415)
        let frame = PanelGeometry.frame(in: visible)
        #expect(frame.midX == visible.midX)
        #expect(frame.maxY == visible.maxY - 8)
        #expect(visible.contains(frame))
    }

    @Test func hiddenFrameSitsAboveIt() {
        let frame = CGRect(x: 100, y: 500, width: 1000, height: 320)
        #expect(PanelGeometry.hiddenFrame(for: frame) == CGRect(x: 100, y: 820, width: 1000, height: 320))
    }

    @Test func remembersDraggedSizeScaledByText() {
        let visible = CGRect(x: 47, y: 0, width: 3393, height: 1410)
        let frame = PanelGeometry.frame(in: visible, scale: 1.5, size: CGSize(width: 1200, height: 400))
        #expect(frame.size == CGSize(width: 1800, height: 600))
        #expect(frame.midX == visible.midX)
        #expect(frame.maxY == visible.maxY - 8)
    }

    @Test func draggedSizeNeverBelowMinimum() {
        let visible = CGRect(x: 0, y: 0, width: 3000, height: 1400)
        let frame = PanelGeometry.frame(in: visible, size: CGSize(width: 100, height: 50))
        #expect(frame.size == PanelGeometry.minimumSize)
    }

    @Test func resizingKeepsTopAndCenter() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let start = PanelGeometry.frame(in: visible)
        let bigger = PanelGeometry.resized(start, by: CGSize(width: 100, height: 60), scale: 1, in: visible)
        #expect(bigger.width == start.width + 100)
        #expect(bigger.height == start.height + 60)
        #expect(bigger.maxY == start.maxY)
        #expect(bigger.midX == visible.midX)
    }

    @Test func resizingStopsAtMinimumAndScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let start = PanelGeometry.frame(in: visible)
        let tiny = PanelGeometry.resized(start, by: CGSize(width: -5000, height: -5000), scale: 1, in: visible)
        #expect(tiny.size == PanelGeometry.minimumSize)
        let huge = PanelGeometry.resized(start, by: CGSize(width: 5000, height: 5000), scale: 1, in: visible)
        #expect(huge.width == visible.width - 32)
        #expect(huge.minY == visible.minY + 16)
    }

    @Test func leavesRoomForThePillOnNarrowScreens() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 900)
        let frame = PanelGeometry.frame(in: visible, sideSpace: 40)
        #expect(frame.width == CGFloat(1000 - 2 * (16 + 40)))
        #expect(frame.midX == visible.midX)
        let wider = PanelGeometry.resized(frame, by: CGSize(width: 500, height: 0), scale: 1, in: visible, sideSpace: 40)
        #expect(wider.width == frame.width)
    }

    @Test func splitMovesAndStaysInRange() {
        #expect(PanelGeometry.split(0.55, movedBy: 100, across: 1000) == 0.65)
        #expect(PanelGeometry.split(0.55, movedBy: -1000, across: 1000) == PanelGeometry.splitRange.lowerBound)
        #expect(PanelGeometry.split(0.55, movedBy: 1000, across: 1000) == PanelGeometry.splitRange.upperBound)
    }

    @Test func previewSitsBelowPanel() {
        let visible = CGRect(x: 47, y: 0, width: 3393, height: 1410)
        let panel = PanelGeometry.frame(in: visible)
        let preview = PanelGeometry.previewFrame(below: panel, in: visible)
        #expect(preview.size == CGSize(width: 720, height: 480))
        #expect(preview.midX == panel.midX)
        #expect(preview.maxY == panel.minY - 16)
    }

    @Test func previewShrinksOnShortScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 700)
        let panel = PanelGeometry.frame(in: visible)  // leaves 700 − 8 − 320 below
        let preview = PanelGeometry.previewFrame(below: panel, in: visible)
        #expect(preview.height == panel.minY - 32)
        #expect(preview.minY == 16)
    }

    @Test func previewOverlapsWhenNoRoom() {
        let visible = CGRect(x: 0, y: 0, width: 1000, height: 420)
        let panel = PanelGeometry.frame(in: visible)
        let preview = PanelGeometry.previewFrame(below: panel, in: visible)
        #expect(preview.height == PanelGeometry.previewMinHeight)
        #expect(preview.minY == 16)
        #expect(visible.contains(preview))
    }

    @Test func topEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(PanelGeometry.isAtTopEdge(CGPoint(x: 700, y: 982), screenFrame: screen))
        #expect(PanelGeometry.isAtTopEdge(CGPoint(x: 700, y: 979), screenFrame: screen))
        #expect(!PanelGeometry.isAtTopEdge(CGPoint(x: 700, y: 970), screenFrame: screen))
        #expect(!PanelGeometry.isAtTopEdge(CGPoint(x: 1600, y: 982), screenFrame: screen), "on another screen")
    }

    @Test func springLoadZoneAvoidsCorners() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(PanelGeometry.isInSpringLoadZone(CGPoint(x: 756, y: 982), screenFrame: screen))
        #expect(!PanelGeometry.isInSpringLoadZone(CGPoint(x: 50, y: 982), screenFrame: screen))
        #expect(!PanelGeometry.isInSpringLoadZone(CGPoint(x: 1480, y: 982), screenFrame: screen))
        #expect(!PanelGeometry.isInSpringLoadZone(CGPoint(x: 756, y: 900), screenFrame: screen))
    }
}

struct PanelTakenOutTests {
    private let visible = CGRect(x: 0, y: 0, width: 1512, height: 949)

    @Test func outFrameKeepsItsSpotAndScalesWithText() {
        let frame = PanelGeometry.outFrame(size: CGSize(width: 800, height: 300), topLeft: CGPoint(x: 100, y: 900),
                                           scale: 1.25, in: visible)
        #expect(frame == CGRect(x: 100, y: 525, width: 1000, height: 375))
    }

    @Test func outFrameComesBackOnScreen() {
        // Left where a display that's now gone used to be.
        let frame = PanelGeometry.outFrame(size: CGSize(width: 800, height: 300), topLeft: CGPoint(x: 2400, y: -200),
                                           scale: 1, in: visible, sideSpace: 16)
        #expect(frame == CGRect(x: 1512 - 16 - 800, y: 0, width: 800, height: 300))
    }

    @Test func outFrameShrinksToFitTheScreen() {
        let frame = PanelGeometry.outFrame(size: CGSize(width: 3000, height: 2000), topLeft: CGPoint(x: 0, y: 949),
                                           scale: 1, in: visible, sideSpace: 16)
        #expect(frame == CGRect(x: 16, y: 0, width: 1512 - 32, height: 949))
    }

    @Test func eachEdgeMovesOnlyItself() {
        let frame = CGRect(x: 200, y: 300, width: 900, height: 320)
        #expect(PanelGeometry.resizedOut(frame, edge: .left, by: -50, scale: 1, in: visible)
                == CGRect(x: 150, y: 300, width: 950, height: 320))
        #expect(PanelGeometry.resizedOut(frame, edge: .right, by: 50, scale: 1, in: visible)
                == CGRect(x: 200, y: 300, width: 950, height: 320))
        // Dragging the top edge up (y grows downward) makes it taller upward.
        #expect(PanelGeometry.resizedOut(frame, edge: .top, by: -40, scale: 1, in: visible)
                == CGRect(x: 200, y: 300, width: 900, height: 360))
        #expect(PanelGeometry.resizedOut(frame, edge: .bottom, by: 40, scale: 1, in: visible)
                == CGRect(x: 200, y: 260, width: 900, height: 360))
    }

    @Test func resizingStopsAtTheMinimumAndTheScreen() {
        let frame = CGRect(x: 200, y: 300, width: 900, height: 320)
        let narrow = PanelGeometry.resizedOut(frame, edge: .left, by: 800, scale: 1, in: visible)
        #expect(narrow.maxX == frame.maxX && narrow.width == PanelGeometry.minimumSize.width)
        let short = PanelGeometry.resizedOut(frame, edge: .top, by: 500, scale: 1, in: visible)
        #expect(short.minY == frame.minY && short.height == PanelGeometry.minimumSize.height)
        let wide = PanelGeometry.resizedOut(frame, edge: .right, by: 2000, scale: 1, in: visible, sideSpace: 16)
        #expect(wide.maxX == visible.maxX - 16)
        let tall = PanelGeometry.resizedOut(frame, edge: .bottom, by: 2000, scale: 1, in: visible)
        #expect(tall.minY == 0)
    }

    @Test func partlyOffScreenItCanStillShrink() {
        // Dragged partway off the right side: the right edge can come in, not go further out.
        let frame = CGRect(x: 1000, y: 300, width: 900, height: 320)
        #expect(PanelGeometry.resizedOut(frame, edge: .right, by: -100, scale: 1, in: visible).maxX == 1800)
        #expect(PanelGeometry.resizedOut(frame, edge: .right, by: 100, scale: 1, in: visible).maxX == 1900)
    }
}
