import AppKit
import SeashellCore

/// The note editor, in the panel and in a note's own window. Plain text, kept
/// exactly as typed, with help for lists and to-dos:
///
/// - Click a to-do's `- [ ]` to tick it; done ones show grey and struck through.
/// - Return continues a list (bullets, numbers, to-dos); on an empty item it
///   moves out a level or ends the list.
/// - Tab and ⇧Tab move list lines in and out; ⇧⌘L makes or unmakes to-dos.
/// - ⌥↑ and ⌥↓ move the line, or the selected lines, up and down (instead
///   of jumping to a paragraph's start or end); numbered items keep counting.
///
/// Esc goes to the window (the panel saves and closes) instead of the text
/// view's usual "suggest completions".
final class NoteTextView: NSTextView, NSTextStorageDelegate {
    /// A to-do was ticked with a click; true if every to-do in the note is now done.
    var onTick: ((_ allDone: Bool) -> Void)?
    /// While a click ticks or unticks a to-do: the text changes, but nothing was typed.
    private(set) var isTickingByClick = false

    static func make() -> NoteTextView {
        let editor = NoteTextView()
        editor.textStorage?.delegate = editor
        editor.isRichText = false
        editor.allowsUndo = true
        editor.textContainerInset = NSSize(width: 6, height: 8)
        editor.drawsBackground = false
        // Markdown is typed as is: no curly quotes or long dashes.
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        return editor
    }

    override func cancelOperation(_ sender: Any?) {
        window?.cancelOperation(sender)
    }

    /// Done to-dos in grey with a line through their words. Only how they look:
    /// the file stays plain text. Each change (typing, pasting, undo, loading a
    /// note) restyles just the lines it touched, once the text has taken it in:
    /// restyling any earlier (in willProcessEditing) widens the edit to the whole
    /// line, and the cursor jumps to the line's end after every key.
    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        Self.styleToDos(in: textStorage, lines: (textStorage.string as NSString).lineRange(for: editedRange))
    }

    /// Done to-dos among whole `lines` grey and struck through, the rest as usual.
    nonisolated private static func styleToDos(in textStorage: NSTextStorage, lines: NSRange) {
        let text = textStorage.string
        textStorage.removeAttribute(.strikethroughStyle, range: lines)
        textStorage.addAttribute(.foregroundColor, value: NSColor.textColor, range: lines)
        for item in Checklist.items(in: text, range: lines) where item.isDone {
            textStorage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: item.line)
            textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: item.words)
        }
    }

    // MARK: To-dos and lists

    /// A click on a to-do's `- [ ]` ticks or unticks it.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           let item = checklistItem(at: event) {
            window?.makeFirstResponder(self)
            isTickingByClick = true
            apply(Checklist.toggle(item))
            isTickingByClick = false
            if !item.isDone {
                let allDone = Checklist.items(in: string).allSatisfy(\.isDone)
                drawStrike(through: item)
                if allDone { sendPearls(from: item) }
                onTick?(allDone)
            }
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: Ticking, shown

    /// A to-do ticked with a click: its line is drawn through it left to
    /// right, then the text's own takes over. Ticked any other way (typing
    /// `- [x]`, a note opening), or with Reduce Motion on, it's there at once.
    private func drawStrike(through item: Checklist.Item) {
        guard !Motion.isReduced, item.words.length > 0, let layer, let storage = textStorage,
              NSMaxRange(item.words) <= storage.length else { return }
        let font = storage.attribute(.font, at: item.words.location, effectiveRange: nil) as? NSFont ?? self.font ?? .systemFont(ofSize: 13)
        let path = CGMutablePath()
        for line in lineRects(of: item.words) {
            // Where AppKit draws it: half the x-height above the baseline.
            let y = line.maxY - (-font.descender).rounded() - font.xHeight / 2
            path.move(to: Motion.layerPoint(NSPoint(x: line.minX, y: y), in: self))
            path.addLine(to: Motion.layerPoint(NSPoint(x: line.maxX, y: y), in: self))
        }
        guard !path.isEmpty else { return }
        storage.removeAttribute(.strikethroughStyle, range: item.words)
        let stroke = CAShapeLayer()
        stroke.frame = layer.bounds
        stroke.path = path
        stroke.fillColor = nil
        stroke.lineWidth = max(1, font.underlineThickness)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            stroke.strokeColor = NSColor.secondaryLabelColor.cgColor
        }
        stroke.zPosition = 1
        layer.addSublayer(stroke)
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.25
        draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                stroke.removeFromSuperlayer()
                // The text's own line, wherever the to-dos are by now.
                guard let storage = self?.textStorage else { return }
                Self.styleToDos(in: storage, lines: NSRange(location: 0, length: storage.length))
            }
        }
        stroke.add(draw, forKey: "draw")
        CATransaction.commit()
    }

    /// The last to-do ticked: three tiny pearls float up from its box.
    private func sendPearls(from item: Checklist.Item) {
        guard !Motion.isReduced, let layer, let box = lineRects(of: item.box).first else { return }
        let start = Motion.layerPoint(NSPoint(x: box.midX, y: box.midY), in: self)
        let up: CGFloat = layer.contentsAreFlipped() ? -1 : 1
        let scale = window?.backingScaleFactor ?? 2
        for (index, drift) in [CGFloat(-6), 0, 6].enumerated() {
            let pearl = PearlLayer()
            pearl.side = 5
            pearl.setScale(scale)
            pearl.position = start
            pearl.opacity = 0
            pearl.zPosition = 1
            layer.addSublayer(pearl)
            let rise = CABasicAnimation(keyPath: "position")
            rise.fromValue = NSValue(point: start)
            rise.toValue = NSValue(point: CGPoint(x: start.x + drift, y: start.y + 30 * up))
            rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.6, 1]
            let group = CAAnimationGroup()
            group.animations = [rise, fade]
            group.duration = 0.7
            group.beginTime = CACurrentMediaTime() + Double(index) * 0.07
            group.fillMode = .backwards
            CATransaction.begin()
            CATransaction.setCompletionBlock { pearl.removeFromSuperlayer() }
            pearl.add(group, forKey: "float")
            CATransaction.commit()
        }
    }

    /// The text in `range`, one rect per line it's laid out on (view coordinates).
    private func lineRects(of range: NSRange) -> [NSRect] {
        guard let window else { return [] }
        var rects: [NSRect] = []
        var rest = range
        while rest.length > 0 {
            var covered = NSRange()
            let onScreen = firstRect(forCharacterRange: rest, actualRange: &covered)
            guard covered.length > 0, onScreen != .zero else { break }
            rects.append(convert(window.convertFromScreen(onScreen), from: nil))
            let end = NSMaxRange(covered)
            guard end > rest.location else { break }
            rest = NSRange(location: end, length: NSMaxRange(rest) - end)
        }
        return rects
    }

    /// The to-do whose marker is under the pointer. Checked against where the
    /// marker is drawn, since a click past the end of a line lands on it too.
    private func checklistItem(at event: NSEvent) -> Checklist.Item? {
        guard let window else { return nil }
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        guard let item = Checklist.item(at: index, in: string) else { return nil }
        let marker = firstRect(forCharacterRange: item.marker, actualRange: nil).insetBy(dx: -2, dy: 0)
        return marker.contains(window.convertPoint(toScreen: event.locationInWindow)) ? item : nil
    }

    /// Return on a list item or to-do starts the next one.
    override func insertNewline(_ sender: Any?) {
        if !hasMarkedText(), let edit = MarkdownList.newline(in: string, selection: selectedRange()) {
            apply(edit)
        } else {
            super.insertNewline(sender)
        }
    }

    /// Tab moves a list line, or several selected lines, in a level; otherwise it types a tab.
    override func insertTab(_ sender: Any?) {
        if !hasMarkedText(), let edit = MarkdownList.indent(in: string, selection: selectedRange()) {
            apply(edit)
        } else {
            super.insertTab(sender)
        }
    }

    /// ⇧Tab moves the line, or the selected lines, out a level.
    override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(), let edit = MarkdownList.outdent(in: string, selection: selectedRange()) {
            apply(edit)
        } else {
            super.insertBacktab(sender)
        }
    }

    /// ⌥↑ and ⌥↓ move the line, or the selected lines, up and down; at the
    /// top or bottom, nothing happens. Each move is its own ⌘Z.
    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .option, !hasMarkedText(), event.keyCode == 126 || event.keyCode == 125 else {
            super.keyDown(with: event)
            return
        }
        let before = selectedRange()
        guard let edit = MarkdownList.moveLines(in: string, selection: before, up: event.keyCode == 126) else { return }
        breakUndoCoalescing()  // not part of the typing before it
        keepSelectionThroughUndo(before: before, after: edit.selection ?? before)
        apply(edit)
        scrollRangeToVisible(selectedRange())
    }

    /// ⌘Z puts the cursor back where it was before the next change, and ⇧⌘Z
    /// where it went; the text view alone leaves it at the end of the change.
    /// Registered before the change, so undoing runs it after the text is back;
    /// redoing runs it first, so it waits for the text to change again.
    private func keepSelectionThroughUndo(before: NSRange, after: NSRange) {
        undoManager?.registerUndo(withTarget: self) { view in
            view.select(before)
            view.undoManager?.registerUndo(withTarget: view) { view in
                view.keepSelectionThroughUndo(before: before, after: after)
                Task { @MainActor in view.select(after) }
            }
        }
    }

    private func select(_ range: NSRange) {
        let length = (string as NSString).length
        let location = min(range.location, length)
        setSelectedRange(NSRange(location: location, length: min(range.length, length - location)))
    }

    /// ⇧⌘L: the line, or the selected lines, become to-dos, or plain lines again.
    @objc func toggleChecklist(_ sender: Any?) {
        apply(Checklist.toggleLines(in: string, selection: selectedRange()))
    }

    /// Makes the change as typing would: ⌘Z takes it back, and it's saved.
    private func apply(_ edit: NoteEdit) {
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        if let selection = edit.selection { setSelectedRange(selection) }
    }
}

/// Edit shortcuts for Seashell's own windows. A menu bar app has no Edit menu,
/// which is where text views normally get ⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z from, so they're
/// sent by hand to whatever has focus; plus ⇧⌘L for to-dos and ⌘+ / ⌘− / ⌘0
/// for the text size.
@MainActor
enum EditShortcuts {
    /// True if `event` was one of them and something took it.
    static func perform(_ event: NSEvent, from sender: Any) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.shortcutKey
        // Text size: ⌘+ (also ⌘= and ⇧⌘=), ⌘−, ⌘0.
        let setting = TextSizeSetting.shared
        switch (modifiers, key) {
        case (.command, "="), (.command, "+"), ([.command, .shift], "+"), ([.command, .shift], "="):
            setting.size = setting.size.larger
            return true
        case (.command, "-"):
            setting.size = setting.size.smaller
            return true
        case (.command, "0"):
            setting.size = .standard
            return true
        default:
            break
        }
        let action: Selector? = switch (modifiers, key) {
        case (.command, "x"): #selector(NSText.cut(_:))
        case (.command, "c"): #selector(NSText.copy(_:))
        case (.command, "v"): #selector(NSText.paste(_:))
        case (.command, "a"): #selector(NSText.selectAll(_:))
        case (.command, "z"): Selector(("undo:"))
        case ([.command, .shift], "z"): Selector(("redo:"))
        case ([.command, .shift], "l"): #selector(NoteTextView.toggleChecklist(_:))
        default: nil
        }
        guard let action else { return false }
        return NSApp.sendAction(action, to: nil, from: sender)
    }
}

extension NSEvent {
    /// The key, lowercased, as it types with ⌘ held: what a shortcut is matched
    /// against, as menus do. A layout's ⌘ keys can differ from its plain ones:
    /// Russian types "с" on the C key, but "c" with ⌘.
    var shortcutKey: String? {
        (characters(byApplyingModifiers: .command) ?? charactersIgnoringModifiers)?.lowercased()
    }
}
