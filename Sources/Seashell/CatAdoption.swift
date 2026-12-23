import AppKit
import SeashellCore

/// Adopting the notes cat: it waits in a box while you pick its coat and type
/// a name, then hops out. A sheet on the Settings window, shown the first time
/// "Show a cat by your notes" is turned on, and by "Coat and Name…" whenever
/// you like after that.
@MainActor
final class CatAdoption: NSObject, NSTextFieldDelegate {
    private let isFirst: Bool
    private var coat: CatCoat
    private let done: (_ coat: CatCoat, _ name: String) -> Void
    private let window = CatAdoptionWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
    private let cat = NotesCat(isPortrait: true)
    private let nameField = NSTextField()
    private var choices: [CoatButton] = []
    private var buttons: [NSButton] = []
    private weak var parent: NSWindow?

    /// `isFirst`: it isn't adopted yet, so it's called adopting. `done` runs
    /// as you adopt it (or press Done), and not at all if you don't.
    init(isFirst: Bool, coat: CatCoat, name: String, done: @escaping (_ coat: CatCoat, _ name: String) -> Void) {
        self.isFirst = isFirst
        self.coat = coat
        self.done = done
        super.init()
        nameField.stringValue = name
        build()
    }

    /// Slides out of `parent`. `closed` runs once it's gone, however it went.
    func show(on parent: NSWindow, closed: @escaping () -> Void) {
        self.parent = parent
        window.onCancel = { [weak self] in self?.close() }
        parent.beginSheet(window) { [weak self] _ in
            self?.cat.hidden()
            closed()
        }
        cat.shown()
        cat.sitInBox()
        window.makeFirstResponder(nameField)
    }

    // MARK: Choosing

    @objc private func coatChosen(_ sender: CoatButton) {
        coat = sender.coat
        refresh()
    }

    private func refresh() {
        for choice in choices { choice.state = choice.coat == coat ? .on : .off }
        cat.coat = coat
    }

    /// No longer than a name can be, but left alone while an input method is composing.
    func controlTextDidChange(_ notification: Notification) {
        guard (nameField.currentEditor() as? NSTextView)?.hasMarkedText() != true,
              nameField.stringValue.count > CatName.longest else { return }
        nameField.stringValue = String(nameField.stringValue.prefix(CatName.longest))
    }

    @objc private func adopt() {
        done(coat, CatName.tidy(nameField.stringValue))
        guard isFirst else { return close() }
        for control in buttons + choices + [nameField] as [NSControl] { control.isEnabled = false }
        cat.hopOut()
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            close()
        }
    }

    @objc private func cancel() {
        close()
    }

    private func close() {
        guard window.sheetParent != nil else { return }
        parent?.endSheet(window)
    }

    // MARK: Building

    private func build() {
        let title = NSTextField(labelWithString: isFirst ? "There’s someone in this box" : "Coat and name")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let text = NSTextField(labelWithString: isFirst ? "Pick a coat and give it a name. You can change both later." : "A new look, the same cat.")
        text.textColor = .secondaryLabelColor

        cat.name = ""
        nameField.placeholderString = "Name"
        nameField.alignment = .center
        nameField.delegate = self
        nameField.setAccessibilityLabel("The cat’s name")

        let coats = NSView()
        choices = CatCoat.allCases.map { CoatButton(coat: $0, target: self, action: #selector(coatChosen)) }
        let size = CoatButton.size, gap: CGFloat = 8
        for (index, choice) in choices.enumerated() {
            choice.translatesAutoresizingMaskIntoConstraints = false
            coats.addSubview(choice)
            NSLayoutConstraint.activate([
                choice.leadingAnchor.constraint(equalTo: coats.leadingAnchor, constant: CGFloat(index % CoatButton.perRow) * (size.width + gap)),
                choice.topAnchor.constraint(equalTo: coats.topAnchor, constant: CGFloat(index / CoatButton.perRow) * (size.height + gap)),
            ])
        }

        let cancel = NSButton(title: isFirst ? "Not Now" : "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        let adopt = NSButton(title: isFirst ? "Adopt" : "Done", target: self, action: #selector(adopt))
        adopt.keyEquivalent = "\r"
        buttons = [cancel, adopt]

        let content = NSView()
        for view in [title, text, cat, nameField, coats, cancel, adopt] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let catWidth: CGFloat = 184
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            text.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            text.leadingAnchor.constraint(equalTo: title.leadingAnchor),

            coats.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 18),
            coats.leadingAnchor.constraint(equalTo: cat.trailingAnchor, constant: 28),
            coats.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            coats.widthAnchor.constraint(equalToConstant: 3 * size.width + 2 * gap),
            coats.heightAnchor.constraint(equalToConstant: 2 * size.height + gap),

            cat.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            cat.widthAnchor.constraint(equalToConstant: catWidth),
            cat.heightAnchor.constraint(equalToConstant: catWidth / NotesCat.aspect),
            cat.topAnchor.constraint(equalTo: coats.topAnchor, constant: 18),
            nameField.topAnchor.constraint(equalTo: cat.bottomAnchor, constant: 14),
            nameField.centerXAnchor.constraint(equalTo: cat.centerXAnchor),
            nameField.widthAnchor.constraint(equalToConstant: 160),

            adopt.topAnchor.constraint(equalTo: coats.bottomAnchor, constant: 20),
            adopt.trailingAnchor.constraint(equalTo: coats.trailingAnchor),
            adopt.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            cancel.trailingAnchor.constraint(equalTo: adopt.leadingAnchor, constant: -8),
            cancel.centerYAnchor.constraint(equalTo: adopt.centerYAnchor),
        ])
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.isReleasedWhenClosed = false
        refresh()
    }
}

/// Esc cancels, from the name field too.
private final class CatAdoptionWindow: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// One coat to choose: the cat in it, over its name. A radio button in all but looks.
private final class CoatButton: NSButton {
    static let size = NSSize(width: 104, height: 92)
    static let perRow = 3
    private static let radius: CGFloat = 10

    let coat: CatCoat
    private let cat = NotesCat(isPortrait: true)

    init(coat: CatCoat, target: AnyObject, action: Selector) {
        self.coat = coat
        super.init(frame: .zero)
        setButtonType(.radio)
        self.target = target
        self.action = action
        title = coat.name
        cat.coat = coat
        let label = NSTextField(labelWithString: coat.name)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.setAccessibilityElement(false)
        for view in [cat, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let width: CGFloat = 80
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
            cat.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            cat.centerXAnchor.constraint(equalTo: centerXAnchor),
            cat.widthAnchor.constraint(equalToConstant: width),
            cat.heightAnchor.constraint(equalToConstant: width / NotesCat.aspect),
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Its cat and label are only a picture.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    /// The arrow keys go from coat to coat, choosing each.
    override func keyDown(with event: NSEvent) {
        let step: Int? = switch event.specialKey {
        case .leftArrow: -1
        case .rightArrow: 1
        case .upArrow: -Self.perRow
        case .downArrow: Self.perRow
        default: nil
        }
        let coats = superview?.subviews.compactMap { $0 as? CoatButton } ?? []
        guard let step, let next = coats.firstIndex(of: self).map({ $0 + step }), coats.indices.contains(next) else {
            return super.keyDown(with: event)
        }
        window?.makeFirstResponder(coats[next])
        coats[next].performClick(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        let chosen = state == .on
        let width: CGFloat = chosen ? 2 : 1
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: Self.radius, yRadius: Self.radius)
        NSColor.controlBackgroundColor.setFill()
        shape.fill()
        if chosen {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            shape.fill()
        } else if isHighlighted {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            shape.fill()
        }
        (chosen ? NSColor.controlAccentColor : .separatorColor).setStroke()
        shape.lineWidth = width
        shape.stroke()
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius).fill()
    }
}
