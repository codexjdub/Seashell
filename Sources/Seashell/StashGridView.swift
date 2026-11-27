import AppKit
import QuickLookThumbnailing
import SeashellCore

/// The grid of items in a shelf. Handles the keyboard (Space, ⌘⌫, ⌘O, ⌘A, ⌘Z),
/// double-click, and selecting what was right-clicked. What those actions do is
/// up to the controller.
@MainActor
final class StashGridView: NSCollectionView {
    var onOpen: (() -> Void)?
    var onDelete: (() -> Void)?
    var onTogglePreview: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onUndo: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?

    // ⌘C, ⌘V and ⌘Z arrive here as the standard copy:, paste: and undo: actions.
    @objc func copy(_ sender: Any?) { onCopy?() }
    @objc func paste(_ sender: Any?) { onPaste?() }
    @objc func undo(_ sender: Any?) { onUndo?() }

    override var acceptsFirstResponder: Bool { true }

    /// Dragging across empty space selects, also in a window that moves by its
    /// background (the panel taken out, a tear-off); otherwise the drag would
    /// move the window instead. The tiles inside follow the grid.
    override var mouseDownCanMoveWindow: Bool { false }

    /// Reloads to show `items`, keeping selected whichever items were selected
    /// before (`old`, what it showed until now): reloading clears the selection.
    /// `byName`: the shelf itself was just renamed, so its items have moved to
    /// a folder of another name.
    func reload(showing items: [StashItem], after old: [StashItem], byName: Bool = false) {
        let key: (StashItem) -> String = byName ? { $0.name } : { $0.url.path(percentEncoded: false) }
        let selected = Set(selectionIndexPaths.compactMap { old.indices.contains($0.item) ? key(old[$0.item]) : nil })
        reloadData()
        let again = items.indices.filter { selected.contains(key(items[$0])) }.map { IndexPath(item: $0, section: 0) }
        selectItems(at: Set(again), scrollPosition: [])
    }

    /// The grab shelf is never the key window: the first click must start a drag.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.keyCode, modifiers) {
        case (49, []): onTogglePreview?()          // Space
        case (51, [.command]): onDelete?()         // ⌘⌫
        case (31, [.command]): onOpen?()           // ⌘O
        default: super.keyDown(with: event)        // ⌘A and arrows are handled by NSCollectionView
        }
    }

    /// Where the second click of a double-click on an item went down: it opens
    /// the item when it's let go there, not when it presses, which may be the
    /// start of a drag.
    private var doubleClickStart: NSPoint?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        doubleClickStart = event.clickCount == 2 && indexPathForItem(at: point) != nil ? point : nil
        super.mouseDown(with: event)
    }

    /// A drag out never gets here (the drag takes the release); one that went
    /// nowhere has moved off.
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard let start = doubleClickStart else { return }
        doubleClickStart = nil
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - start.x, point.y - start.y) <= 4, indexPathForItem(at: point) != nil { onOpen?() }
    }

    // MARK: Hover

    /// The tile under the pointer, lit faintly to show what you'd grab. One
    /// tracking area for the whole grid, since tiles are reused as it scrolls;
    /// always on, since Seashell is never the active app.
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHover()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHover()
    }

    /// Scrolling moves the tiles under a pointer that stays put.
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        updateHover()
    }

    /// Reloading makes the tiles afresh; they're laid out here.
    override func layout() {
        super.layout()
        updateHover()
    }

    /// Lights the tile under the pointer, and only that one. Asks where the
    /// pointer is rather than trusting the last event: a window that closed
    /// with the pointer inside never hears it leave.
    private func updateHover() {
        var hovered: IndexPath?
        if let window, window.isVisible {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if visibleRect.contains(point) { hovered = indexPathForItem(at: point) }
        }
        for item in visibleItems() {
            (item as? StashItemCell)?.isHovered = hovered != nil && indexPath(for: item) == hovered
        }
    }

    /// Right-clicking an item that isn't selected selects just that item first, like Finder.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let indexPath = indexPathForItem(at: convert(event.locationInWindow, from: nil)) else { return nil }
        if !selectionIndexPaths.contains(indexPath) {
            deselectAll(nil)
            selectItems(at: [indexPath], scrollPosition: [])
        }
        return contextMenu?()
    }
}

/// One item in the grid. Files and folders show a thumbnail and their name.
/// Text shows as a note card with its first lines; a link as a card with its
/// title and site. A cloud badge marks items that are only in iCloud.
@MainActor
final class StashItemCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("StashItemCell")
    // Sizes at the current text size (see UIScale).
    static var iconSize: CGFloat { UIScale.pt(56) }
    static var tileSize: NSSize { NSSize(width: UIScale.pt(92), height: UIScale.pt(104)) }

    // Files and folders
    private let icon = NSImageView()
    // Labels let the mouse through: AppKit makes wrapping labels selectable, and a
    // selectable label would start a text selection instead of dragging the item.
    private let name = PassThroughLabel(wrappingLabelWithString: "")
    // Text
    private let noteCard = CardView(color: NoteTint.color, fill: NoteTint.fill, border: NoteTint.border)
    private let noteText = PassThroughLabel(wrappingLabelWithString: "")
    // Links
    private let linkCard = CardView(color: LinkTint.card, fill: LinkTint.fill, border: LinkTint.border)
    private let linkSymbol = NSImageView()
    private let linkTitle = PassThroughLabel(wrappingLabelWithString: "")
    private let linkSite = PassThroughLabel(labelWithString: "")

    private let cloudBadge = NSImageView()
    private var shownURL: URL?
    private var iconWidth: NSLayoutConstraint?
    private var iconHeight: NSLayoutConstraint?

    override func loadView() {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8

        icon.imageScaling = .scaleProportionallyUpOrDown
        name.alignment = .center
        // The lines are laid out beforehand (TileName), Finder's way. In case
        // one still runs over: truncating line-break modes turn wrapping off in
        // AppKit, so wrap by word and let the last visible line end in "…".
        name.maximumNumberOfLines = 2
        name.lineBreakMode = .byWordWrapping
        name.cell?.truncatesLastVisibleLine = true

        noteText.textColor = .labelColor
        noteText.maximumNumberOfLines = 5  // what fits in one tile at 13 pt
        noteText.lineBreakMode = .byWordWrapping
        noteText.cell?.truncatesLastVisibleLine = true

        linkSymbol.image = NSImage(systemSymbolName: "link", accessibilityDescription: "Link")
        linkSymbol.contentTintColor = LinkTint.symbol
        linkTitle.alignment = .center
        linkTitle.maximumNumberOfLines = 2  // at this size, 3 lines would push the site off the card
        linkTitle.lineBreakMode = .byWordWrapping
        linkTitle.cell?.truncatesLastVisibleLine = true
        linkSite.textColor = .secondaryLabelColor
        linkSite.alignment = .center
        linkSite.lineBreakMode = .byTruncatingMiddle

        cloudBadge.image = NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: "In iCloud only")
        cloudBadge.contentTintColor = .secondaryLabelColor

        Self.add([noteText], to: noteCard)
        Self.add([linkSymbol, linkTitle, linkSite], to: linkCard)
        Self.add([icon, name, noteCard, linkCard, cloudBadge], to: view)
        let iconWidth = icon.widthAnchor.constraint(equalToConstant: Self.iconSize)
        let iconHeight = icon.heightAnchor.constraint(equalToConstant: Self.iconSize)
        self.iconWidth = iconWidth
        self.iconHeight = iconHeight
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconWidth,
            iconHeight,
            name.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),

            // Cards fill the tile, inset so the selection highlight shows around them.
            noteCard.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            noteCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
            noteCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            noteCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            noteText.topAnchor.constraint(equalTo: noteCard.topAnchor, constant: 6),
            noteText.leadingAnchor.constraint(equalTo: noteCard.leadingAnchor, constant: 6),
            noteText.trailingAnchor.constraint(equalTo: noteCard.trailingAnchor, constant: -6),
            noteText.bottomAnchor.constraint(lessThanOrEqualTo: noteCard.bottomAnchor, constant: -6),

            linkCard.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            linkCard.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
            linkCard.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            linkCard.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            linkSymbol.topAnchor.constraint(equalTo: linkCard.topAnchor, constant: 10),
            linkSymbol.centerXAnchor.constraint(equalTo: linkCard.centerXAnchor),
            linkTitle.topAnchor.constraint(equalTo: linkSymbol.bottomAnchor, constant: 6),
            linkTitle.leadingAnchor.constraint(equalTo: linkCard.leadingAnchor, constant: 5),
            linkTitle.trailingAnchor.constraint(equalTo: linkCard.trailingAnchor, constant: -5),
            linkSite.topAnchor.constraint(greaterThanOrEqualTo: linkTitle.bottomAnchor, constant: 2),
            linkSite.bottomAnchor.constraint(equalTo: linkCard.bottomAnchor, constant: -6),
            linkSite.leadingAnchor.constraint(equalTo: linkCard.leadingAnchor, constant: 4),
            linkSite.trailingAnchor.constraint(equalTo: linkCard.trailingAnchor, constant: -4),

            cloudBadge.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            cloudBadge.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            cloudBadge.widthAnchor.constraint(equalToConstant: 16),
            cloudBadge.heightAnchor.constraint(equalToConstant: 16),
        ])
        self.view = view
        imageView = icon
        textField = name
    }

    override var isSelected: Bool {
        didSet { updateBackground() }
    }

    /// Under the pointer (the grid keeps it): a faint grey, alike in Light and Dark Mode.
    var isHovered = false {
        didSet { if isHovered != oldValue { updateBackground() } }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
    }

    private func updateBackground() {
        view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).cgColor
            : isHovered ? NSColor(white: 0.5, alpha: 0.14).cgColor : nil
    }

    /// Fonts and sizes for the current text size; tiles are reconfigured when it changes.
    private func applyTextSize() {
        let tile = Self.tileSize
        iconWidth?.constant = Self.iconSize
        iconHeight?.constant = Self.iconSize
        name.font = UIScale.font(12)
        name.preferredMaxLayoutWidth = tile.width - 8
        noteText.font = UIScale.font(13)  // same as the note editor
        noteText.preferredMaxLayoutWidth = tile.width - 22  // card inset 10, padding 12
        linkSymbol.symbolConfiguration = .init(pointSize: UIScale.pt(18), weight: .medium)
        linkTitle.font = UIScale.font(14, weight: .semibold)
        linkTitle.preferredMaxLayoutWidth = tile.width - 20
        linkSite.font = UIScale.font(13)
    }

    /// `scale`: the backing scale of the screen the grid is on, for thumbnails.
    func configure(with item: StashItem, thumbnails: ThumbnailLoader, scale: CGFloat) {
        applyTextSize()
        shownURL = item.url
        let cloudOnly = item.cloud == .cloudOnly
        cloudBadge.isHidden = !cloudOnly
        let title = item.url.deletingPathExtension().lastPathComponent
        thumbnails.fetchIfOnlyInICloud(item)

        switch item.kind {
        case .text:
            show(.text)
            // Read in the background (file coordination can wait on iCloud); the
            // title stands in until then.
            let showText: @MainActor @Sendable (String?) -> Void = { [weak self] preview in
                guard let self, self.shownURL == item.url else { return }
                self.noteText.stringValue = preview.map { String($0.prefix(400)) } ?? title
                // Hovering shows only what the card can't: the rest of the text,
                // or why it shows just the name.
                if let preview {
                    self.view.toolTip = self.cardCutsShort(preview) ? preview : nil
                } else {
                    self.view.toolTip = cloudOnly ? "\(title) (in iCloud)" : nil
                }
            }
            showText(thumbnails.cachedText(for: item))
            thumbnails.loadText(item, completion: showText)
        case .link:
            show(.link)
            showLinkTitle(title)
            let showLink: @MainActor @Sendable (URL?) -> Void = { [weak self] link in
                guard let self, self.shownURL == item.url else { return }
                self.linkSite.stringValue = link?.host(percentEncoded: false)?.replacingOccurrences(of: "www.", with: "") ?? ""
                self.view.toolTip = link.map { "\(title)\n\($0.absoluteString)" } ?? title
            }
            showLink(thumbnails.cachedLink(for: item))
            thumbnails.loadLink(item, completion: showLink)
        case .file, .folder:
            show(.file)
            let lines = TileName.lines(item.name, fits: nameFits)
            name.stringValue = lines.joined(separator: "\n")
            name.spokenText = item.name  // read whole, not as two broken lines
            view.toolTip = TileName.isShortened(lines, from: item.name) ? item.name : nil
            let size = Self.iconSize
            icon.image = thumbnails.cached(for: item, size: size, scale: scale)
                ?? NSWorkspace.shared.icon(forFile: item.url.path(percentEncoded: false))
            thumbnails.load(item, size: size, scale: scale) { [weak self] image in
                guard let self, self.shownURL == item.url else { return }
                self.icon.image = image
            }
        }
    }

    /// Whether a line of a file's name fits under the tile at the current text
    /// size: its width less the label's insets (4 pt a side) and the text's own
    /// padding (2 pt a side), with a point to spare for rounding.
    private func nameFits(_ line: String) -> Bool {
        let width = (line as NSString).size(withAttributes: [.font: name.font ?? UIScale.font(12)]).width
        return width <= Self.tileSize.width - 8 - 4 - 1
    }

    /// Whether the note card leaves some of `text` out: more lines than it
    /// shows. Measured by a label like the card's, since measuring the text by
    /// hand doesn't wrap quite as a label does.
    private func cardCutsShort(_ text: String) -> Bool {
        let measure = Self.measure
        measure.font = noteText.font
        measure.preferredMaxLayoutWidth = noteText.preferredMaxLayoutWidth
        measure.stringValue = text
        measure.maximumNumberOfLines = 0
        let whole = measure.intrinsicContentSize.height
        measure.maximumNumberOfLines = noteText.maximumNumberOfLines
        return whole > measure.intrinsicContentSize.height + 0.5
    }

    private static let measure: NSTextField = {
        let label = NSTextField(wrappingLabelWithString: "")
        label.lineBreakMode = .byWordWrapping
        return label
    }()

    /// A word too long for the card breaks at a syllable, with a hyphen
    /// ("Light-" / "house"), not wherever the line runs out.
    private func showLinkTitle(_ title: String) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        style.hyphenationFactor = 1
        linkTitle.attributedStringValue = NSAttributedString(string: title, attributes: [
            .font: linkTitle.font ?? UIScale.font(14, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ])
    }

    private func show(_ kind: StashItem.Kind) {
        icon.isHidden = kind == .text || kind == .link
        if icon.isHidden { icon.image = nil }  // a reused tile may still hold another file's thumbnail
        name.isHidden = icon.isHidden
        noteCard.isHidden = kind != .text
        linkCard.isHidden = kind != .link
    }

    /// What a drag shows. macOS builds it from the icon and name by default;
    /// text and links show their card instead.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        let card: NSView? = !noteCard.isHidden ? noteCard : (!linkCard.isHidden ? linkCard : nil)
        guard let card, let rep = card.bitmapImageRepForCachingDisplay(in: card.bounds) else {
            return super.draggingImageComponents
        }
        card.cacheDisplay(in: card.bounds, to: rep)
        let image = NSImage(size: card.bounds.size)
        image.addRepresentation(rep)
        let component = NSDraggingImageComponent(key: .icon)
        component.contents = image
        component.frame = card.frame
        return [component]
    }

    private static func add(_ subviews: [NSView], to parent: NSView) {
        for subview in subviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(subview)
        }
    }
}

/// The faint yellow notes are drawn in, alike on Stash's note cards and the
/// Notes card. Opacities of `color`, washed over the card underneath; Light
/// Mode needs a little more to show.
@MainActor
enum NoteTint {
    static let color = NSColor.systemYellow
    static let fill = Opacity(light: 0.10, dark: 0.06)
    static let border = Opacity(light: 0.30, dark: 0.22)
    /// The selected note in the Notes list, and one under the pointer.
    static let selection = Opacity(light: 0.22, dark: 0.16)
    static let hover = Opacity(light: 0.11, dark: 0.08)
}

/// Link cards are neutral, with only the link symbol in blue: a blue card
/// would look selected.
@MainActor
enum LinkTint {
    static let card = NSColor.labelColor
    static let fill = Opacity(light: 0.04, dark: 0.06)
    static let border = Opacity(light: 0.14, dark: 0.18)
    static let symbol = NSColor.systemBlue
}

/// An opacity that can differ between Light and Dark Mode.
struct Opacity {
    let light: CGFloat
    let dark: CGFloat

    init(light: CGFloat, dark: CGFloat) {
        self.light = light
        self.dark = dark
    }

    init(_ both: CGFloat) {
        self.init(light: both, dark: both)
    }

    func value(in appearance: NSAppearance) -> CGFloat {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
    }
}

/// A rounded, tinted card. Drawn rather than layer-styled, so it can be
/// captured for a drag image and follows light and dark mode.
final class CardView: NSView {
    private let color: NSColor
    private let fill: Opacity
    private let border: Opacity

    init(color: NSColor, fill: Opacity = Opacity(0.18), border: Opacity = Opacity(0.45)) {
        self.color = color
        self.fill = fill
        self.border = border
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Clicks and drags go to the tile underneath, which the grid handles.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        color.withAlphaComponent(fill.value(in: effectiveAppearance)).setFill()
        path.fill()
        color.withAlphaComponent(border.value(in: effectiveAppearance)).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// What tiles show that has to be read from disk: Quick Look thumbnails, and
/// the text or address of text and link items. Loaded in the background and
/// cached per file, modification date and whether it's on this Mac yet
/// (thumbnails per size and scale too). One for every grid: the panel, the grab
/// shelf and tear-offs show the same items.
@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let thumbnails = Loads<NSImage>()
    private let texts = Loads<NSString>()
    private let links = Loads<NSURL>()

    /// Text and link items only in iCloud are fetched once a tile shows them,
    /// so the card shows their words or address rather than the file's name.
    /// Only small ones (snippets and links are a few hundred bytes), once each;
    /// the tile redraws when the download lands, as for any item that changes.
    func fetchIfOnlyInICloud(_ item: StashItem) {
        guard item.cloud == .cloudOnly, item.kind == .text || item.kind == .link,
              fetching.insert(item.url).inserted else { return }
        let url = item.url
        Task.detached(priority: .utility) {
            // The size iCloud reports for a file not yet downloaded.
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 1_000_000 else { return }
            try? CloudStatus.startDownloading(url)
        }
    }

    private var fetching: Set<URL> = []

    func cachedText(for item: StashItem) -> String? {
        texts.cached(key(for: item)) as String?
    }

    /// Nil if it can't be read (too big, not text, or only in iCloud).
    func loadText(_ item: StashItem, completion: @escaping @MainActor (String?) -> Void) {
        let url = item.url
        texts.load(key(for: item), completion: { completion($0 as String?) }) {
            await Task.detached { ItemContent.preview(of: url, maxCharacters: 1000) }.value.map { $0 as NSString }
        }
    }

    func cachedLink(for item: StashItem) -> URL? {
        links.cached(key(for: item)) as URL?
    }

    func loadLink(_ item: StashItem, completion: @escaping @MainActor (URL?) -> Void) {
        let url = item.url
        links.load(key(for: item), completion: { completion($0 as URL?) }) {
            await Task.detached { ItemContent.link(of: url) }.value.map { $0 as NSURL }
        }
    }

    /// A download doesn't change the modification date, but what Quick Look
    /// can show for it does.
    private func key(for item: StashItem) -> String {
        let here = item.cloud == .local || item.cloud == .downloaded
        return "\(item.url.path(percentEncoded: false))|\(item.modified?.timeIntervalSince1970 ?? 0)|\(here ? "here" : "cloud")"
    }

    func cached(for item: StashItem, size: CGFloat, scale: CGFloat) -> NSImage? {
        thumbnails.cached(thumbnailKey(for: item, size: size, scale: scale))
    }

    /// Calls `completion` only with a thumbnail, never for one that failed.
    func load(_ item: StashItem, size: CGFloat, scale: CGFloat, completion: @escaping @MainActor (NSImage) -> Void) {
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: size, height: size),
                                                   scale: scale, representationTypes: .all)
        thumbnails.load(thumbnailKey(for: item, size: size, scale: scale), completion: { $0.map(completion) }) {
            let image = await withCheckedContinuation { continuation in
                // Called on a background queue; @Sendable keeps Swift from treating it as main-thread-only.
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { @Sendable representation, _ in
                    continuation.resume(returning: representation?.cgImage)
                }
            }
            return image.map { NSImage(cgImage: $0, size: NSSize(width: size, height: size)) }
        }
    }

    /// A thumbnail made for one icon size or screen doesn't do for another.
    private func thumbnailKey(for item: StashItem, size: CGFloat, scale: CGFloat) -> String {
        "\(key(for: item))|\(size)@\(scale)x"
    }
}

/// Cached values, and the loads still on their way: asked again for one that's
/// coming (a grid reloading while thumbnails are made), it waits for that load
/// instead of starting another.
@MainActor
private final class Loads<Value: AnyObject> {
    private let cache = NSCache<NSString, Value>()
    /// Keys whose load brought nothing (text only in iCloud, a file Quick Look
    /// can't draw): not tried again on every reload. A download or an edit
    /// changes the key, and that one is tried.
    private var failed: Set<String> = []
    private var waiting: [String: [@MainActor (Value?) -> Void]] = [:]

    func cached(_ key: String) -> Value? {
        cache.object(forKey: key as NSString)
    }

    /// Calls `completion` with what `load` brings (nil if it couldn't), unless
    /// it's cached already or brought nothing before.
    func load(_ key: String, completion: @escaping @MainActor (Value?) -> Void,
              _ load: @escaping @MainActor () async -> Value?) {
        guard cached(key) == nil, !failed.contains(key) else { return }
        guard waiting[key] == nil else {
            waiting[key]?.append(completion)
            return
        }
        waiting[key] = [completion]
        Task {
            let value = await load()
            if let value {
                cache.setObject(value, forKey: key as NSString)
            } else {
                failed.insert(key)
            }
            waiting.removeValue(forKey: key)?.forEach { $0(value) }
        }
    }
}
