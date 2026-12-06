import AppKit
import SeashellCore

/// A pill at the bottom of a shelf saying what just happened to some items
/// ("Moved 2 items to “Work”"), with an Undo button that takes that back
/// (what ⌘Z does, unless something newer was done elsewhere since).
/// It goes after 4 seconds, when hidden (its shelf goes away, something else
/// is done) or when it says something new; a thin ring after Undo runs down
/// as those seconds go. It rises into place; with Reduce Motion on, it just
/// appears.
@MainActor
final class UndoPill: NSView {
    private static let shownFor: Duration = .seconds(4)
    private static let rise: CGFloat = 8

    private let label = NSTextField(labelWithString: "")
    private lazy var button = NSButton(title: "Undo", target: self, action: #selector(undoClicked))
    private let ring = CountdownRing()
    private var ringSize: NSLayoutConstraint?
    private var onUndo: (() -> Void)?
    /// Called once it goes, however it goes.
    private var onGone: (() -> Void)?
    private var hideLater: Task<Void, Never>?
    /// Counts what it has said, so a late `hide(ifStill:)` leaves something newer.
    private(set) var shown = 0
    /// Its distance from the bottom of what it sits in, to rise from.
    private var bottom: NSLayoutConstraint?
    private var bottomInset: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        layer?.borderWidth = 0.5

        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.isBordered = false
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [label, button, ring] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let ringSize = ring.widthAnchor.constraint(equalToConstant: 11)
        self.ringSize = ringSize
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            ring.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 5),
            ring.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13),
            ring.centerYAnchor.constraint(equalTo: centerYAnchor),
            ringSize,
            ring.heightAnchor.constraint(equalTo: ring.widthAnchor),
            heightAnchor.constraint(equalTo: label.heightAnchor, constant: 14),
        ])
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Into `parent`, centered at the bottom of `area`, `inset` points up from it.
    func place(in parent: NSView, over area: NSView, inset: CGFloat) {
        translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(self)
        bottomInset = inset
        let bottom = bottomAnchor.constraint(equalTo: area.bottomAnchor, constant: -inset)
        self.bottom = bottom
        NSLayoutConstraint.activate([
            bottom,
            centerXAnchor.constraint(equalTo: area.centerXAnchor),
            widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor, constant: -24),
        ])
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    /// Shows `text`, replacing whatever it said (which counts as going). Undo
    /// calls `undo`, which hides the pill once done; `gone` is called once it
    /// goes.
    func show(_ text: String, undo: @escaping () -> Void, gone: (() -> Void)? = nil) {
        let previous = onGone
        onGone = nil
        previous?()
        shown += 1
        onUndo = undo
        onGone = gone
        label.font = UIScale.font(13)
        label.stringValue = text
        button.attributedTitle = NSAttributedString(string: "Undo", attributes: [
            .font: UIScale.font(13, weight: .semibold), .foregroundColor: NSColor.controlAccentColor,
        ])
        ringSize?.constant = UIScale.pt(11)
        ring.isHidden = false
        ring.start(Self.shownFor)
        let wasHidden = isHidden
        isHidden = false
        if wasHidden {
            alphaValue = 0
            bottom?.constant = -bottomInset + (Motion.isReduced ? 0 : Self.rise)
            superview?.layoutSubtreeIfNeeded()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Motion.isReduced ? 0 : 0.25
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1)
                context.allowsImplicitAnimation = true
                animator().alphaValue = 1
                bottom?.animator().constant = -bottomInset
                superview?.layoutSubtreeIfNeeded()
            }
        } else if alphaValue < 1 {
            // Shown again while it faded out: back in from where the fade got to.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                animator().alphaValue = 1
            }
        }
        hideLater?.cancel()
        hideLater = Task { [weak self] in
            try? await Task.sleep(for: Self.shownFor)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// Undo is under way: it stays until hidden, rather than going by itself.
    func stay() {
        hideLater?.cancel()
        hideLater = nil
        ring.isHidden = true
    }

    /// Hides it if it still says what it did when `shown` was `number`.
    func hide(ifStill number: Int) {
        if shown == number { hide() }
    }

    /// Goes, fading unless `animated` is false or Reduce Motion is on.
    func hide(animated: Bool = true) {
        hideLater?.cancel()
        hideLater = nil
        onUndo = nil
        let gone = onGone
        onGone = nil
        gone?()
        guard !isHidden else { return }
        guard animated, !Motion.isReduced else {
            isHidden = true
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Shown again while it faded: it stays.
                guard let self, self.onUndo == nil else { return }
                self.isHidden = true
            }
        })
    }

    @objc private func undoClicked() {
        let undo = onUndo
        onUndo = nil  // a second click doesn't take back something older
        stay()
        undo?()
    }
}

/// How long the pill has left: a thin ring in the accent color, from twelve
/// o'clock round, that runs back to twelve as the seconds go, over a faint
/// track.
@MainActor
private final class CountdownRing: NSView {
    private let track = CAShapeLayer()
    private let left = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for ring in [track, left] {
            ring.fillColor = nil
            ring.lineWidth = 1.5
            layer?.addSublayer(ring)
        }
        left.lineCap = .round
        left.strokeEnd = 0
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        track.strokeColor = NSColor.separatorColor.cgColor
        left.strokeColor = NSColor.controlAccentColor.cgColor
    }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max(0, min(bounds.width, bounds.height) / 2 - 1)
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for ring in [track, left] {
            ring.frame = bounds
            ring.path = path
        }
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        [track, left].forEach { $0.contentsScale = scale }
    }

    /// Full, running down to nothing over `time`.
    func start(_ time: Duration) {
        let run = CABasicAnimation(keyPath: "strokeEnd")
        run.fromValue = 1
        run.toValue = 0
        run.duration = Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18
        left.add(run, forKey: "countdown")
    }
}
