import AppKit
import SeashellCore

/// Notes in their own windows, opened from a note's right-click menu ("Open in
/// Its Own Window"). Like a torn-off shelf: a small window on every Space,
/// floating above other windows until unpinned, and open until closed; open
/// ones come back after a restart where they were. A note in a window is edited
/// only there: choosing it in the panel's list brings its window forward.
@MainActor
final class NoteWindows {
    private static let key = "noteWindows"

    /// A window opened, closed, or its note renamed: the panel's list marks them.
    var onChange: (() -> Void)?
    /// A note was edited in its window (its file name): the panel's row follows it as typed.
    var onEdited: ((String) -> Void)?
    /// Where a note's row is in the panel (by file name), if it's open and the
    /// row in view: a window closing shrinks back into it.
    var rowFrame: ((String) -> NSRect?)?

    private let store: NotesStore
    /// By the note's file name.
    private var windows: [String: NoteWindow] = [:]

    init(store: NotesStore) {
        self.store = store
    }

    func contains(_ note: Note) -> Bool {
        windows[note.url.lastPathComponent] != nil
    }

    /// Its text as typed so far, if `note` is open in a window.
    func text(of note: Note) -> String? {
        windows[note.url.lastPathComponent]?.text
    }

    /// Opens `note` in its own window by the pointer, or brings its window
    /// forward. Opened from the panel (`below` its frame), it goes under the
    /// panel rather than behind it, growing out of the note's `row` (on screen).
    func open(_ note: Note, below panel: NSRect? = nil, from row: NSRect? = nil) {
        if let window = windows[note.url.lastPathComponent] {
            window.bringForward()
            return
        }
        let window: NoteWindow
        do {
            window = try make(note)
        } catch {
            return Alerts.showError("Couldn’t open “\(note.title)”", error)
        }
        window.show(frame: nil, below: panel, from: row)
        window.bringForward()
        save()
        onChange?()
        Log.info("Note window: \(note.title) opened")
    }

    /// Writes any edits waiting in `note`'s window, so others see the latest text.
    func saveNow(_ note: Note) {
        windows[note.url.lastPathComponent]?.saveNow()
    }

    /// `note` is going to the Trash from the panel: its window saves and closes.
    /// False if its edits couldn't be saved: then it stays open with them, and
    /// the note had better stay too.
    func closeForTrash(_ note: Note) -> Bool {
        windows[note.url.lastPathComponent]?.close(trashingIfEmpty: false) ?? true
    }

    /// The ones open when Seashell quit, where they were and pinned or not.
    func restore() {
        guard let saved = UserDefaults.standard.array(forKey: Self.key) as? [[String: Any]] else { return }
        for entry in saved {
            guard let name = entry["name"] as? String,
                  let note = store.notes.first(where: { $0.url.lastPathComponent == name }),
                  let x = entry["x"] as? Double, let y = entry["y"] as? Double,
                  let width = entry["width"] as? Double, let height = entry["height"] as? Double else { continue }
            do {
                try make(note, pinned: entry["pinned"] as? Bool ?? true)
                    .show(frame: NSRect(x: x, y: y, width: width, height: height))
                Log.info("Note window: \(note.title) restored")
            } catch {
                Log.error("Note window: \(note.title) not restored, it can’t be read: \(error.localizedDescription)")
            }
        }
        onChange?()
    }

    /// Quitting: each window's note saved and renamed to its first line. They stay open for next time.
    func tidyAll() {
        windows.values.forEach { $0.tidy() }
        save()
    }

    /// Throws if the note can't be read.
    private func make(_ note: Note, pinned: Bool = true) throws -> NoteWindow {
        let window = try NoteWindow(note: note, store: store, pinned: pinned)
        window.onStateChange = { [weak self] in self?.save() }
        window.onEdited = { [weak self, weak window] in
            guard let self, let window else { return }
            self.onEdited?(window.name)
        }
        window.closingInto = { [weak self, weak window] in
            guard let self, let window else { return nil }
            return self.rowFrame?(window.name)
        }
        window.onRenamed = { [weak self, weak window] old in
            guard let self, let window else { return }
            self.windows[old] = nil
            self.windows[window.name] = window
            self.save()
            self.onChange?()
        }
        window.onClose = { [weak self, weak window] in
            guard let self, let window else { return }
            self.windows[window.name] = nil
            self.save()
            self.onChange?()
            Log.info("Note window: \(window.name) closed")
        }
        windows[note.url.lastPathComponent] = window
        return window
    }

    /// Names, frames (in screen coordinates) and pins.
    private func save() {
        let entries: [[String: Any]] = windows.values.map { window in
            let frame = window.frame
            return ["name": window.name, "x": Double(frame.minX), "y": Double(frame.minY),
                    "width": Double(frame.width), "height": Double(frame.height), "pinned": window.isPinned]
        }
        UserDefaults.standard.set(entries, forKey: Self.key)
    }
}

/// One note in its own window: its title along the top, then the same editor
/// as the panel's (to-dos, lists, ⌘Z). Saves 1 s after you stop typing; renamed
/// to its first line when you click away; closing an emptied one sends it to the
/// Trash, as leaving it in the panel does.
@MainActor
final class NoteWindow: NSObject, NSWindowDelegate, NSTextViewDelegate {
    /// The note's file name, which NoteWindows knows the window by.
    private(set) var name: String
    var frame: NSRect { window.frame }
    /// Above every other window; unpinned, other windows can cover it.
    private(set) var isPinned: Bool {
        didSet {
            window.setFloating(isPinned)
            pinButton.showPin(isPinned, pointSize: 9)
        }
    }

    /// The note was renamed (to its first line, or saved as a separate copy): its old file name.
    var onRenamed: ((String) -> Void)?
    var onClose: (() -> Void)?
    /// Moved, resized, pinned or unpinned: what's kept for next time changed.
    var onStateChange: (() -> Void)?
    /// Typed in, or a to-do ticked.
    var onEdited: (() -> Void)?
    /// Where closing shrinks it to (on screen); nil to fade out where it is.
    var closingInto: (() -> NSRect?)?
    /// Its text as typed so far.
    var text: String { editor.text }

    private static let size = NSSize(width: 280, height: 260)
    private static let titleBarHeight: CGFloat = 28

    private let store: NotesStore
    private let editor: NoteEditor
    private let title = NSTextField(labelWithString: "")
    private lazy var pinButton = PillButton(target: self, action: #selector(togglePin))
    private var pinSize: [NSLayoutConstraint] = []
    private var isClosing = false
    private lazy var window = makeWindow()

    /// Throws if the note can't be read: shown blank, closing the window would
    /// send it to the Trash.
    init(note: Note, store: NotesStore, pinned: Bool) throws {
        self.store = store
        editor = NoteEditor(store: store)
        name = note.url.lastPathComponent
        isPinned = pinned
        super.init()
        try editor.load(note)
        title.stringValue = note.title
        editor.onSave = { [weak self] _ in self?.noteChanged() }
        observeChanges { [weak self] in self?.followStore() }
        observeChanges { [weak self] in self?.applyTextSize() }
    }

    /// At `frame` (kept on a screen), or by the pointer: just below `panel`
    /// if the pointer is on it, since the panel would cover it. Growing out
    /// of `origin` (on screen) if given, unless Reduce Motion is on.
    func show(frame: NSRect?, below panel: NSRect? = nil, from origin: NSRect? = nil) {
        var target = frame ?? NSRect(origin: .zero, size: NSSize(width: UIScale.pt(Self.size.width),
                                                                 height: UIScale.pt(Self.size.height)))
        if frame == nil {
            let pointer = NSEvent.mouseLocation
            target.origin = NSPoint(x: pointer.x + 12, y: pointer.y - target.height - 12)
            if let panel, panel.contains(pointer) {
                target.origin = NSPoint(x: pointer.x - target.width / 2, y: panel.minY - target.height - 8)
            }
        }
        let screen = NSScreen.screens.first { $0.visibleFrame.intersects(target) } ?? NSScreen.containing(NSEvent.mouseLocation)
        if let visible = screen?.visibleFrame {
            target.size.width = min(target.width, visible.width)
            target.size.height = min(target.height, visible.height)
            target.origin.x = min(max(target.minX, visible.minX), visible.maxX - target.width)
            target.origin.y = min(max(target.minY, visible.minY), visible.maxY - target.height)
        }
        guard let origin, !Motion.isReduced else {
            window.setFrame(target, display: true)
            window.orderFrontRegardless()
            return
        }
        window.setFrame(origin, display: false)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            window.animator().setFrame(target, display: true)
            window.animator().alphaValue = 1
        }
    }

    func bringForward() {
        window.comeForward()
        window.makeKey()
        window.makeFirstResponder(editor.textView)
    }

    // MARK: Saving

    /// Writes pending edits. False if they couldn't be saved.
    @discardableResult
    func saveNow() -> Bool {
        editor.saveNow()
    }

    /// Saved, and renamed to its first line: when you click away, and on quit.
    func tidy() {
        guard editor.saveNow(), !editor.isBlank else { return }
        do {
            try editor.renameToFirstLine()
            noteChanged()
        } catch {
            Log.error("Couldn’t rename note \(title.stringValue): \(error.localizedDescription)")
        }
        store.reload()
    }

    /// Saved and renamed, then closed; an emptied note goes to the Trash. If it
    /// can't be saved, it stays open with its text, and this returns false.
    @discardableResult
    func close(trashingIfEmpty: Bool = true) -> Bool {
        guard !isClosing else { return true }
        guard editor.saveNow() else { return false }
        if trashingIfEmpty, editor.isBlank, let note = editor.note {
            do {
                try store.library.delete(note)
            } catch {
                Alerts.showError("Couldn’t move “\(note.title)” to the Trash", error)
            }
            store.reload()
        } else if trashingIfEmpty {
            tidy()
        }
        dismiss()
        return true
    }

    /// Shrinks back into its row in the panel if that's in view, or fades;
    /// at once with Reduce Motion on.
    private func dismiss() {
        isClosing = true
        editor.discardEdits()
        let row = closingInto?()
        onClose?()
        guard !Motion.isReduced else { return window.orderOut(nil) }
        let window = window
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = row == nil ? 0.15 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if let row { window.animator().setFrame(row, display: true) }
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    /// After a save, rename or reload: its title, and its name for NoteWindows
    /// if the file is now another (renamed, or a separate copy).
    private func noteChanged() {
        guard let note = editor.note else { return }
        title.stringValue = note.title
        let old = name
        name = note.url.lastPathComponent
        if name != old { onRenamed?(old) }
    }

    /// Another Mac's (or app's) edits show up when there are none waiting here.
    /// Deleted or renamed elsewhere (which can't be told apart), the window
    /// closes, unless edits are waiting: then it stays, and saving them brings
    /// the file back.
    private func followStore() {
        let notes = store.notes  // read first: that's what keeps this running on changes
        guard !isClosing else { return }
        let shown = title.stringValue
        switch editor.follow(notes) {
        case .none:
            break
        case .changed:
            Log.info("Note window: \(shown) changed elsewhere; showing the new version")
            noteChanged()
        case .gone:
            Log.info("Note window: \(shown) was renamed or deleted elsewhere")
            dismiss()
        }
    }

    // MARK: Editor and window

    func textDidChange(_ notification: Notification) {
        editor.textChanged()
        title.stringValue = editor.isBlank ? (editor.note?.title ?? title.stringValue) : NoteNaming.title(for: editor.text)
        onEdited?()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !isClosing else { return }
        tidy()
    }

    /// The close button and ⌘W.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        return false
    }

    func windowDidMove(_ notification: Notification) {
        onStateChange?()
    }

    func windowDidResize(_ notification: Notification) {
        onStateChange?()
    }

    @objc private func togglePin() {
        isPinned.toggle()
        if isPinned { window.orderFrontRegardless() }
        onStateChange?()
        Log.info("Note window: \(name) \(isPinned ? "pinned: above other windows" : "unpinned: other windows can cover it")")
    }

    private func applyTextSize() {
        _ = TextSizeSetting.shared.size
        title.font = UIScale.font(12, weight: .semibold)
        editor.textView.baseFont = UIScale.font(13)
        pinSize.forEach { $0.constant = UIScale.pt(16) }
        pinButton.showPin(isPinned, pointSize: 9)
    }

    private func makeWindow() -> NSPanel {
        let window = NoteWindowPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                                     styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.setFloating(isPinned)
        window.hidesOnDeactivate = false
        window.allowsToolTipsWhenApplicationIsInactive = true  // Seashell never is active
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 180, height: 120)
        window.delegate = self

        let card = NoteCardView()
        editor.textView.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = editor.textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail
        title.alignment = .center

        for view in [title, pinButton, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(view)
        }
        pinSize = [pinButton.widthAnchor.constraint(equalToConstant: UIScale.pt(16)),
                   pinButton.heightAnchor.constraint(equalToConstant: UIScale.pt(16))]
        NSLayoutConstraint.activate(pinSize + [
            // In the title bar, clear of the close button and the pin.
            title.centerYAnchor.constraint(equalTo: card.topAnchor, constant: Self.titleBarHeight / 2),
            title.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 44),
            title.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -44),
            pinButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            pinButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: Self.titleBarHeight),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -6),
        ])
        window.contentView = card
        return window
    }
}

/// A note window's background: the window's own color washed in the note yellow.
private final class NoteCardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NoteTint.color.withAlphaComponent(NoteTint.selection.value(in: effectiveAppearance)).setFill()
        bounds.fill()
    }
}

/// A note window takes the keyboard without making Seashell the active app,
/// like the panel. Its own edit shortcuts, since there's no Edit menu.
private final class NoteWindowPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc does nothing here (the panel uses it to close).
    override func cancelOperation(_ sender: Any?) {}

    override func sendEvent(_ event: NSEvent) {
        comeForwardIfClicked(event)
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if modifiers == .command, event.shortcutKey == "w" {
            performClose(nil)
            return true
        }
        return EditShortcuts.perform(event, from: self) || super.performKeyEquivalent(with: event)
    }
}
