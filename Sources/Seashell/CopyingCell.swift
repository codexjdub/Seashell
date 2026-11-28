import AppKit
import SeashellCore

/// A file or folder still copying into the shelf (see `IncomingCopies`): its
/// Finder icon, dimmed, with a ring that fills as it copies, and its name. It
/// can't be selected or dragged; once it lands, its item's tile takes over.
@MainActor
final class CopyingCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("CopyingCell")

    private let icon = NSImageView()
    private let ring = ProgressRing()
    private let name = PassThroughLabel(wrappingLabelWithString: "")
    private var iconSize: [NSLayoutConstraint] = []
    private var ringSize: [NSLayoutConstraint] = []
    /// The copy it shows.
    private(set) var copyID: UUID?
    private var nameShortened = false

    override func loadView() {
        let view = NSView()
        view.wantsLayer = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.alphaValue = 0.4
        name.alignment = .center
        name.textColor = .secondaryLabelColor
        name.maximumNumberOfLines = 2
        name.lineBreakMode = .byWordWrapping
        name.cell?.truncatesLastVisibleLine = true
        for subview in [icon, ring, name] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        iconSize = [icon.widthAnchor.constraint(equalToConstant: 56), icon.heightAnchor.constraint(equalToConstant: 56)]
        ringSize = [ring.widthAnchor.constraint(equalToConstant: 30), ring.heightAnchor.constraint(equalToConstant: 30)]
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            ring.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            ring.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            name.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
        ] + iconSize + ringSize)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.progressIndicator)
        self.view = view
    }

    /// `appearing`: it's new in the grid, and fades in.
    func show(_ copy: IncomingCopy, appearing: Bool) {
        let side = StashItemCell.iconSize
        iconSize.forEach { $0.constant = side }
        ringSize.forEach { $0.constant = (side * 0.54).rounded() }
        name.font = UIScale.font(12)
        name.preferredMaxLayoutWidth = StashItemCell.tileSize.width - 8
        if copyID != copy.id {
            copyID = copy.id
            icon.image = NSWorkspace.shared.icon(forFile: copy.source.path(percentEncoded: false))
            let lines = TileName.lines(copy.name, fits: nameFits)
            name.stringValue = lines.joined(separator: "\n")
            nameShortened = TileName.isShortened(lines, from: copy.name)
            ring.show(copy.fraction, animated: false)
        }
        update(copy)
        if appearing, let layer = view.layer {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.25
            layer.add(fade, forKey: "appear")
        }
    }

    /// How far along it is now.
    func update(_ copy: IncomingCopy) {
        ring.show(copy.fraction, animated: true)
        let percent = Int((copy.fraction * 100).rounded(.down))
        view.setAccessibilityLabel("Copying \(copy.name)")
        view.setAccessibilityValue("\(percent)%")
        // Only what the tile doesn't show: the sizes, and the whole name if it's cut short.
        let sizes = "\(copy.copied.formatted(.byteCount(style: .file))) of \(copy.total.formatted(.byteCount(style: .file)))"
        view.toolTip = (nameShortened ? copy.name + "\n" : "") + "Copying in: " + sizes
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        view.layer?.removeAnimation(forKey: "appear")
    }

    /// As `StashItemCell` measures a line of a name.
    private func nameFits(_ line: String) -> Bool {
        let width = (line as NSString).size(withAttributes: [.font: name.font ?? UIScale.font(12)]).width
        return width <= StashItemCell.tileSize.width - 8 - 4 - 1
    }
}

/// A ring that fills clockwise from the top: the accent color over a faint
/// track, on a disc that keeps it clear of the icon behind.
final class ProgressRing: NSView {
    private let disc = CAShapeLayer()
    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for ring in [track, fill] {
            ring.fillColor = nil
            ring.lineCap = .round
        }
        fill.strokeEnd = 0
        [disc, track, fill].forEach { layer?.addSublayer($0) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lineWidth = max(2.5, (bounds.width * 0.11).rounded())
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = (min(bounds.width, bounds.height) - lineWidth) / 2
        let circle = CGMutablePath()
        // From the top, clockwise (y grows upward here).
        circle.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for layer in [disc, track, fill] { layer.frame = bounds }
        disc.path = CGPath(ellipseIn: bounds, transform: nil)
        track.path = circle
        fill.path = circle
        track.lineWidth = lineWidth
        fill.lineWidth = lineWidth
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disc.fillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.75).cgColor
            track.strokeColor = NSColor.tertiaryLabelColor.cgColor
            fill.strokeColor = NSColor.controlAccentColor.cgColor
        }
    }

    /// `fraction` of the way round; `animated`, it moves there over the time
    /// until the next measure (a quarter second), unless Reduce Motion is on.
    func show(_ fraction: Double, animated: Bool) {
        CATransaction.begin()
        if animated, !Motion.isReduced {
            CATransaction.setAnimationDuration(0.25)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear))
        } else {
            CATransaction.setDisableActions(true)
        }
        fill.strokeEnd = fraction
        CATransaction.commit()
    }
}
