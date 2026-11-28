import CoreGraphics

/// Where a window being moved snaps: to the screen's edges, and beside
/// other windows (`gap` apart, their tops or bottoms, lefts or rights lined
/// up), when it comes within `distance` of one. Further off it goes where
/// it's put. Screen coordinates, y up, as AppKit's.
public struct WindowSnap: Sendable {
    public var distance: CGFloat = 10
    public var gap: CGFloat = 6

    public init() {}

    /// `frame` where it's being put, snapped; `screen` is the visible part of
    /// its screen (below the menu bar, above the Dock).
    public func snap(_ frame: CGRect, in screen: CGRect, others: [CGRect]) -> CGRect {
        var snapped = frame
        snapped.origin.x = nearest(frame.minX, among: xCandidates(frame, screen, others)) ?? frame.minX
        snapped.origin.y = nearest(frame.minY, among: yCandidates(snapped, screen, others)) ?? frame.minY
        // Snapping up and down may have put it beside one it wasn't by before.
        if let x = nearest(snapped.minX, among: xCandidates(snapped, screen, others)) { snapped.origin.x = x }
        return snapped
    }

    /// Whether `a` and `b` overlap along one axis, or nearly: within `distance` plus `gap`.
    private func near(_ aMin: CGFloat, _ aMax: CGFloat, _ bMin: CGFloat, _ bMax: CGFloat) -> Bool {
        aMin < bMax + gap + distance && aMax > bMin - gap - distance
    }

    /// Places for its left edge.
    private func xCandidates(_ frame: CGRect, _ screen: CGRect, _ others: [CGRect]) -> [CGFloat] {
        var places = [screen.minX, screen.maxX - frame.width]
        for other in others {
            // Side by side: beside it.
            if near(frame.minY, frame.maxY, other.minY, other.maxY) {
                places += [other.maxX + gap, other.minX - gap - frame.width]
            }
            // One above the other: lefts or rights lined up.
            if near(frame.minX, frame.maxX, other.minX, other.maxX), near(frame.minY, frame.maxY, other.minY, other.maxY) {
                places += [other.minX, other.maxX - frame.width]
            }
        }
        return places
    }

    /// Places for its bottom edge.
    private func yCandidates(_ frame: CGRect, _ screen: CGRect, _ others: [CGRect]) -> [CGFloat] {
        var places = [screen.minY, screen.maxY - frame.height]
        for other in others {
            // One above the other: above or below it.
            if near(frame.minX, frame.maxX, other.minX, other.maxX) {
                places += [other.maxY + gap, other.minY - gap - frame.height]
            }
            // Side by side: tops or bottoms lined up.
            if near(frame.minY, frame.maxY, other.minY, other.maxY), near(frame.minX, frame.maxX, other.minX, other.maxX) {
                places += [other.maxY - frame.height, other.minY]
            }
        }
        return places
    }

    private func nearest(_ value: CGFloat, among places: [CGFloat]) -> CGFloat? {
        places.filter { abs($0 - value) <= distance }.min { abs($0 - value) < abs($1 - value) }
    }
}
