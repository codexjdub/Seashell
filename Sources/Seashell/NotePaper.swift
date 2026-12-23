import AppKit
import SeashellCore

@MainActor
extension NoteColor {
    /// What its rows, editor and window are washed in (NoteTint's opacities).
    var tint: NSColor {
        switch self {
        case .yellow: NoteTint.color
        case .pink: .systemPink
        case .purple: .systemPurple
        case .blue: .systemBlue
        case .green: .systemGreen
        case .gray: .systemGray
        }
    }

    /// Fills `path` as paper of this color: the window's own color washed in
    /// the tint, covering the Notes card's yellow, which would muddy it.
    func fill(_ path: NSBezierPath, _ opacity: Opacity, in appearance: NSAppearance) {
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        tint.withAlphaComponent(opacity.value(in: appearance)).setFill()
        path.fill()
    }

    /// Its dot in the Color menu.
    var dot: NSImage {
        let tint = tint
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            tint.setFill()
            circle.fill()
            NSColor.labelColor.withAlphaComponent(0.2).setStroke()
            circle.stroke()
            return true
        }
    }
}

/// What a note is written on, in its color: a note window's background, or a
/// sheet behind the panel's editor. The panel's Notes card is yellow already,
/// so there a yellow note has no sheet. A new color fades in, unless Reduce
/// Motion is on.
final class NotePaperView: NSView {
    private let showsYellow: Bool
    private let cornerRadius: CGFloat

    var color = NoteColor.yellow {
        didSet {
            guard color != oldValue else { return }
            needsDisplay = true
            guard window?.isVisible == true, !Motion.isReduced else { return }
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            layer?.add(fade, forKey: "color")
        }
    }

    init(showsYellow: Bool, cornerRadius: CGFloat = 0) {
        self.showsYellow = showsYellow
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        guard showsYellow || color != .yellow else { return }
        color.fill(NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius),
                   NoteTint.selection, in: effectiveAppearance)
    }
}
