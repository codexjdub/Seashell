import AppKit

/// The pin on the taken-out panel, note windows and tear-off shelves: pinned,
/// the window floats above every other window; unpinned, other windows can
/// cover it.
extension NSPanel {
    func setFloating(_ floating: Bool) {
        isFloatingPanel = floating  // resets the level, so it goes first
        level = floating ? .floating : .normal
    }

    /// Unpinned among other windows: a click brings it to the front, ordered
    /// here since Seashell never becomes the active app. Call from `sendEvent(_:)`.
    func comeForwardIfClicked(_ event: NSEvent) {
        if event.type == .leftMouseDown, !isFloatingPanel { orderFrontRegardless() }
    }
}

extension PillButton {
    /// A pin, filled and blue when pinned. `pointSize` is at the smallest text size.
    func showPin(_ pinned: Bool, pointSize: CGFloat, weight: NSFont.Weight = .semibold) {
        image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: pinned ? "Unpin" : "Pin")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: UIScale.pt(pointSize), weight: weight))
        contentTintColor = pinned ? .controlAccentColor : .secondaryLabelColor
        toolTip = pinned ? "Unpin: let other windows cover it" : "Pin: stay above every other window"
    }
}
