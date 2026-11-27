import Foundation

/// The hints an empty shelf shows in the panel, one after another: each time
/// an empty shelf comes into view, the next one, back to the first after the last.
public struct EmptyShelfHints: Sendable {
    public static let all = [
        "Drop files here, or shake while dragging.",
        "Drop files here, or on the menu bar icon.",
        "Right-click files or text in any app: Services ▸ Stash in Seashell.",
        "Press ⌘V to paste what you copied.",
        "⇧⌘5 screenshots can go straight to a shelf: Options ▸ Other Location.",
    ]

    private var index = 0

    public init() {}

    /// The hint to show now.
    public var current: String { Self.all[index] }

    /// On to the next hint.
    public mutating func advance() {
        index = (index + 1) % Self.all.count
    }
}
