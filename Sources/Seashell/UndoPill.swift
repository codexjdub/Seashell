import AppKit
import SeashellCore

/// A pill at the bottom of a shelf saying what just happened to some items
/// ("Moved 2 items to “Work”"), with an Undo button that takes that back
/// (what ⌘Z does, unless something newer was done elsewhere since).
/// It goes after 4 seconds, when hidden (its shelf goes away, something else
/// is done) or when it says something new. It rises into place; with Reduce
/// Motion on, it just appears.
@MainActor
final class UndoPill: NSView {
    private static let shownFor: Duration = .seconds(4)
    private static let rise: CGFloat = 8

    private let label = NSTextField(labelWithString: "")
    private lazy var button = NSButton(title: "Undo", target: self, action: #selector(undoClicked))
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
        for view in [label, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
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
