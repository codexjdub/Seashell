import AppKit
import SeashellCore

/// The notes cat on the Settings window's Notes page, its name below it: lying
/// on a ledge while it's turned on, waiting in its box while it isn't. It can
/// be petted and stroked here too.
@MainActor
final class CatPortrait: NSView {
    private let cat = NotesCat(isPortrait: true)
    private let nameLabel = NSTextField(labelWithString: "")
    private var isOut = false

    /// The page is on screen; otherwise the cat keeps still.
    var isShowing = false {
        didSet { if isShowing != oldValue { settle() } }
    }

    /// `width`: the ledge's. The cat is a little narrower.
    init(width: CGFloat) {
        super.init(frame: .zero)
        let ledge = NSBox()
        ledge.boxType = .separator
        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [ledge, cat, nameLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let catWidth = width - 8
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            cat.topAnchor.constraint(equalTo: topAnchor),
            cat.centerXAnchor.constraint(equalTo: centerXAnchor),
            cat.widthAnchor.constraint(equalToConstant: catWidth),
            cat.heightAnchor.constraint(equalToConstant: catWidth / NotesCat.aspect),
            ledge.leadingAnchor.constraint(equalTo: leadingAnchor),
            ledge.trailingAnchor.constraint(equalTo: trailingAnchor),
            ledge.centerYAnchor.constraint(equalTo: cat.bottomAnchor),
            nameLabel.topAnchor.constraint(equalTo: cat.bottomAnchor, constant: 8),
            nameLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            nameLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `hops`: turned on, it hops out of its box; otherwise it's just out.
    func show(coat: CatCoat, name: String, isOut: Bool, hops: Bool) {
        cat.coat = coat
        nameLabel.stringValue = name
        // It may be cut short.
        nameLabel.toolTip = name
        guard isOut != self.isOut else { return }
        self.isOut = isOut
        if isOut, hops, isShowing { cat.hopOut() } else { settle() }
    }

    /// As it should be right now, whatever it was in the middle of.
    private func settle() {
        cat.hidden()
        guard isShowing else { return }
        cat.shown()
        if !isOut { cat.sitInBox() }
    }
}
