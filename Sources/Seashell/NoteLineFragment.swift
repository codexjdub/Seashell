import AppKit

/// What's drawn behind a whole line of a note: set on the line's text by
/// NoteTextView, drawn by NoteLineFragment. Only how it looks.
enum NoteLineLook: Int {
    /// A `>` line: a bar down its left side.
    case quote
    /// Lines of a code block, on one tint with round corners.
    case codeTop, code, codeBottom

    /// Room for the bar beside the words, or for the tint around them.
    @MainActor var paragraphStyle: NSParagraphStyle {
        switch self {
        case .quote: Self.quoteStyle
        case .codeTop: Self.codeTopStyle
        case .code, .codeBottom: Self.codeStyle
        }
    }

    @MainActor private static let quoteStyle = indented(9)
    @MainActor private static let codeStyle = indented(6, tail: -6)
    /// Backticks sit at the top of their line, against the tint's edge without this.
    @MainActor private static let codeTopStyle = indented(6, tail: -6, before: 4)

    private static func indented(_ indent: CGFloat, tail: CGFloat = 0, before: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent
        style.headIndent = indent
        style.tailIndent = tail
        style.paragraphSpacingBefore = before
        return style.copy() as? NSParagraphStyle ?? .default
    }
}

extension NSAttributedString.Key {
    /// A NoteLineLook's raw value, on a whole line.
    static let noteLineLook = NSAttributedString.Key("Seashell.noteLineLook")
    /// `true` on what's under a marker stroke, its `==` too.
    static let noteHighlight = NSAttributedString.Key("Seashell.noteHighlight")
    /// On a just-ticked to-do's words while the strike sweeps through them: which sweep.
    static let noteStriking = NSAttributedString.Key("Seashell.noteStriking")
}

extension NSColor {
    /// The marker stroke: amber, to show on the note yellow.
    fileprivate static let noteMarker = NSColor(name: nil) { NSColor(srgbRed: 1, green: 0.67, blue: 0, alpha: $0.isDark ? 0.4 : 0.42) }
    fileprivate static let noteCode = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.075) : NSColor(white: 0, alpha: 0.055) }
    fileprivate static let noteQuoteBar = NSColor(name: nil) {
        $0.isDark ? NSColor(srgbRed: 0.78, green: 0.71, blue: 0.43, alpha: 0.37) : NSColor(srgbRed: 0.59, green: 0.49, blue: 0.12, alpha: 0.38)
    }
    /// A quote's words: softer than the rest, stronger than the grey marks.
    static let noteQuote = NSColor(name: nil) { $0.isDark ? NSColor(white: 1, alpha: 0.67) : NSColor(white: 0, alpha: 0.62) }
}

extension NSAppearance {
    fileprivate var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// A line of a note as TextKit 2 draws it, however it wraps, with what goes
/// behind its words: a quote's bar, a code block's tint, marker strokes.
final class NoteLineFragment: NSTextLayoutFragment {
    private var words: NSAttributedString? { (textElement as? NSTextParagraph)?.attributedString }

    private var look: NoteLineLook? {
        guard let words, words.length > 0 else { return nil }
        return (words.attribute(.noteLineLook, at: 0, effectiveRange: nil) as? Int).flatMap(NoteLineLook.init)
    }

    /// The text's whole width at this line's height, in the fragment's own
    /// coordinates. The empty line after a note's last line break is laid out
    /// with the line before it, and isn't part of it.
    private var lineRect: CGRect {
        let width = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
        let bottom = textLineFragments.last { $0.characterRange.length > 0 }?.typographicBounds.maxY ?? layoutFragmentFrame.height
        return CGRect(x: -layoutFragmentFrame.minX, y: 0, width: width, height: bottom)
    }

    /// Where it may draw: as far as the bar and the tint go.
    override var renderingSurfaceBounds: CGRect {
        look == nil ? super.renderingSurfaceBounds : super.renderingSurfaceBounds.union(lineRect)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        context.saveGState()
        if let look { draw(look, at: point, in: context) }
        drawMarker(at: point, in: context)
        context.restoreGState()
        super.draw(at: point, in: context)
    }

    private func draw(_ look: NoteLineLook, at point: CGPoint, in context: CGContext) {
        let line = lineRect.offsetBy(dx: point.x, dy: point.y)
        switch look {
        case .quote:
            context.setFillColor(NSColor.noteQuoteBar.cgColor)
            context.fill(CGRect(x: line.minX + 5, y: line.minY, width: 3, height: line.height))
        case .codeTop, .code, .codeBottom:
            // Round only at the block's ends: elsewhere the corners fall outside the line, cut off.
            let radius: CGFloat = 5
            let above = look == .codeTop ? 0 : radius
            let below = look == .codeBottom ? 0 : radius
            let rounded = CGRect(x: line.minX + 3, y: line.minY - above, width: line.width - 6, height: line.height + above + below)
            context.setFillColor(NSColor.noteCode.cgColor)
            context.clip(to: line)
            context.addPath(CGPath(roundedRect: rounded, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
    }

    private func drawMarker(at point: CGPoint, in context: CGContext) {
        guard let words else { return }
        words.enumerateAttribute(.noteHighlight, in: NSRange(location: 0, length: words.length)) { value, range, _ in
            guard value != nil else { return }
            for line in textLineFragments {
                let part = NSIntersectionRange(range, line.characterRange)
                guard part.length > 0 else { continue }
                let from = line.locationForCharacter(at: part.location).x
                let to = line.locationForCharacter(at: NSMaxRange(part)).x
                let bounds = line.typographicBounds
                let stroke = CGRect(x: point.x + bounds.minX + min(from, to), y: point.y + bounds.minY,
                                    width: abs(to - from), height: bounds.height).insetBy(dx: -1, dy: 0.5)
                context.setFillColor(NSColor.noteMarker.cgColor)
                context.addPath(CGPath(roundedRect: stroke, cornerWidth: min(3, stroke.width / 2), cornerHeight: min(3, stroke.height / 2), transform: nil))
                context.fillPath()
            }
        }
    }
}
