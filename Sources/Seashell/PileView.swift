import AppKit
import SeashellCore

/// A stack's picture on its tile: up to three of its items' thumbnails
/// fanned, the first on top, and how many it holds in a badge. Open (its
/// items fanned out after it), the cards spread a little wider.
@MainActor
final class PileView: NSView {
    /// Top card first.
    private let cards = (0..<3).map { _ in CALayer() }
    private let badge = PileBadge()
    private var shown = 0

    var isOpen = false {
        didSet { if isOpen != oldValue { layoutCards(animated: true) } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for card in cards.reversed() {
            card.contentsGravity = .resizeAspect
            card.shadowColor = NSColor.black.cgColor
            card.shadowOpacity = 0.18
            card.shadowRadius = 1.5
            card.shadowOffset = CGSize(width: 0, height: -1)
            layer?.addSublayer(card)
        }
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: topAnchor, constant: -2),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `pictures`: the first items' thumbnails (nil for one not loaded yet);
    /// `count`: how many the stack holds.
    func show(_ pictures: [NSImage?], count: Int) {
        shown = min(3, pictures.count)
        for (index, card) in cards.enumerated() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            card.contents = index < pictures.count ? pictures[index] : nil
            card.isHidden = index >= shown
            CATransaction.commit()
        }
        badge.count = count
        needsLayout = true
    }

    /// One card's picture, once its thumbnail has loaded.
    func show(_ picture: NSImage, at index: Int) {
        guard cards.indices.contains(index) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cards[index].contents = picture
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        layoutCards(animated: false)
    }

    /// Each card a little smaller than the tile's picture, turned and set
    /// aside: the second to the left, the third to the right.
    private func layoutCards(animated: Bool) {
        let side = bounds.width * 0.8
        let angles: [CGFloat] = isOpen ? [0, 14, -13] : [0, 7, -6]
        let shifts: [CGFloat] = isOpen ? [0, -9, 9] : [0, -4, 4]
        let up = Motion.upward(for: cards[0])
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || Motion.isReduced)
        CATransaction.setAnimationDuration(0.22)
        for (index, card) in cards.enumerated() {
            card.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            card.position = CGPoint(x: bounds.midX + shifts[index], y: bounds.midY - up * 1)
            card.setAffineTransform(CGAffineTransform(rotationAngle: angles[index] * .pi / 180 * up))
        }
        CATransaction.commit()
    }
}

/// How many a stack holds, white on the accent color.
@MainActor
private final class PileBadge: NSView {
    private let label = NSTextField(labelWithString: "")

    var count = 0 {
        didSet {
            label.stringValue = "\(count)"
            label.font = UIScale.font(10, weight: .semibold)
            invalidateIntrinsicContentSize()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        let text = label.intrinsicContentSize
        let height = max(UIScale.pt(16), text.height + 2)
        return NSSize(width: max(height, text.width + UIScale.pt(9)), height: height)
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
