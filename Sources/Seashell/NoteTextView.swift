import AppKit
import SeashellCore

/// The note editor, in the panel and in a note's own window. Plain text, kept
/// exactly as typed, with help for lists and to-dos:
///
/// - Soft Markdown: the title (the first line) a step larger and semibold, `#`
///   headings larger, `**bold**`, `_italic_`, `` `code` ``, `~~struck~~` and
///   `==highlighted==` as they say, a bar beside `>` quotes, code blocks on a
///   tint (NoteLineFragment), and the marks themselves in grey. Only how it looks.
/// - Click a to-do's `- [ ]` to tick it; done ones show grey and struck through.
///   Over a box, the pointer is a hand and the box lights up faintly.
/// - Return continues a list (bullets, numbers, to-dos); on an empty item it
///   moves out a level or ends the list.
/// - Tab and ⇧Tab move list lines in and out; ⇧⌘Return makes or unmakes to-dos.
/// - ⌘Return (Toggle Task, as in Obsidian) ticks the to-do, or gives the line
///   a box; it and ⇧⌘Return are in the right-click menu's Format submenu too,
///   with Move Done to Bottom and Delete Done.
/// - ⌥↑ and ⌥↓ move the line, or the selected lines, up and down (instead
///   of jumping to a paragraph's start or end); numbered items keep counting,
///   and the lines glide into place.
///
/// Esc goes to the window (the panel saves and closes) instead of the text
/// view's usual "suggest completions".
final class NoteTextView: NSTextView, NSTextStorageDelegate, NSTextLayoutManagerDelegate {
    /// A to-do was ticked with a click or ⌘Return: `allDone` if every to-do
    /// in the note is now done, `longList` if they're done and there are
    /// `longList` or more.
    var onTick: ((_ allDone: Bool, _ longList: Bool) -> Void)?
    /// As many to-dos as this or more make a long list, with a bigger finish.
    static let longList = 10
    /// While a click or ⌘Return ticks or unticks to-dos, or the Format menu
    /// moves or deletes done ones: the text changes, but nothing was typed.
    private(set) var isTicking = false

    static func make() -> NoteTextView {
        let editor = NoteTextView()
        editor.textStorage?.delegate = editor
        editor.textLayoutManager?.delegate = editor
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

    /// The font of plain lines; the title, headings and code are sized from it.
    var baseFont = NSFont.systemFont(ofSize: 13) {
        didSet {
            font = baseFont  // all of the text, and what's typed next
            restyleAll()
        }
    }

    /// How each line looks (soft Markdown, the title, done to-dos). Only how it
    /// looks: the file stays plain text. Each change (typing, pasting, undo,
    /// loading a note) restyles just the lines it touched, and those of a code
    /// block it made or broke, once the text has taken it in: restyling any
    /// earlier (in willProcessEditing) widens the edit to the whole line, and
    /// the cursor jumps to the line's end after every key.
    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { restyle(edited: editedRange, delta: delta) }
    }

    /// The note's code blocks, as of its last change.
    private var code = CodeBlocks(in: "")

    /// The lines an edit touched restyled, with any code blocks that came or
    /// went, and, if it was at or above the title, the lines from the top
    /// through the next line with words after both: the change may have made
    /// another line the title, and the one that was is then that next line,
    /// however many blank lines come between.
    private func restyle(edited: NSRange, delta: Int) {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let before = code
        code = CodeBlocks(in: text)
        let changed = code.linesToRestyle(in: text, from: before, edited: edited, delta: delta)
        let lines = changed[0]
        let title = SoftMarkdown.titleLine(in: text)
        var range = lines
        let titleEnd = title.map { NSMaxRange(text.lineRange(for: $0)) } ?? text.length
        if lines.location <= titleEnd {
            let after = max(titleEnd, NSMaxRange(lines))
            let next = SoftMarkdown.lineWithWords(in: text, from: after).map { NSMaxRange(text.lineRange(for: $0)) } ?? text.length
            range = NSUnionRange(lines, NSRange(location: 0, length: next))
        }
        style(lines: range, title: title)
        for block in changed.dropFirst() { style(lines: block, title: title) }
    }

    /// Every line restyled.
    private func restyleAll() {
        restyle(lines: NSRange(location: 0, length: textStorage?.length ?? 0))
    }

    /// Whole `lines` restyled, as one change to how they look.
    private func restyle(lines: NSRange) {
        guard let storage = textStorage else { return }
        storage.beginEditing()
        style(lines: lines, title: SoftMarkdown.titleLine(in: storage.string as NSString))
        storage.endEditing()
    }

    /// Sizes for `#` to `######` headings, and the title, from the plain font's.
    private static let headingScales: [CGFloat] = [1.38, 1.23, 1.12, 1, 1, 1]
    private static let titleScale: CGFloat = 1.15

    /// Styles whole `lines`; `title` is the title line, without its line break.
    private func style(lines: NSRange, title: NSRange?) {
        guard let storage = textStorage else { return }
        let text = storage.string as NSString
        let base = baseFont.pointSize
        text.enumerateSubstrings(in: lines, options: [.byLines, .substringNotRequired]) { [self] _, line, whole, _ in
            storage.removeAttribute(.strikethroughStyle, range: whole)
            storage.removeAttribute(.noteHighlight, range: whole)
            storage.removeAttribute(.noteStriking, range: whole)
            if let block = code.block(at: line.location) { return styleCode(line, whole, in: block) }
            let look = SoftMarkdown.line(text.substring(with: line))
            show(look.isQuote ? .quote : nil, behind: whole)
            let isTitle = line == title
            let size = base * (look.heading.map { Self.headingScales[$0 - 1] } ?? (isTitle ? Self.titleScale : 1))
            let strong = look.heading != nil || isTitle
            storage.addAttributes([.font: Self.font(size: size, bold: strong),
                                   .foregroundColor: look.isQuote ? NSColor.noteQuote : NSColor.textColor], range: whole)
            for run in look.runs {
                let range = NSRange(location: line.location + run.range.location, length: run.range.length)
                let style = run.style
                if !style.isDisjoint(with: [.bold, .italic, .code]) {
                    storage.addAttribute(.font, value: Self.font(size: size, bold: strong || style.contains(.bold),
                                                                 italic: style.contains(.italic), code: style.contains(.code)),
                                         range: range)
                }
                if style.contains(.mark) { storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range) }
                if style.contains(.strike) { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                if style.contains(.highlight) { storage.addAttribute(.noteHighlight, value: true, range: range) }
            }
        }
        // Done to-dos grey, and their words struck through.
        for item in Checklist.items(in: storage.string, range: lines, code: code) where item.isDone {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: item.line)
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: item.words)
        }
    }

    /// A line of a code block: monospaced, as typed, its ``` in grey.
    private func styleCode(_ line: NSRange, _ whole: NSRange, in block: NSRange) {
        let isFence = CodeBlocks.isFence(line, of: block)
        textStorage?.addAttributes([.font: Self.font(size: baseFont.pointSize, bold: false, code: true),
                                    .foregroundColor: isFence ? NSColor.secondaryLabelColor : NSColor.textColor], range: whole)
        show(line.location == block.location ? .codeTop : isFence ? .codeBottom : .code, behind: whole)
    }

    /// What NoteLineFragment draws behind a whole line, and the room beside its words for it.
    private func show(_ look: NoteLineLook?, behind line: NSRange) {
        guard let look else {
            textStorage?.removeAttribute(.noteLineLook, range: line)
            textStorage?.removeAttribute(.paragraphStyle, range: line)
            return
        }
        textStorage?.addAttributes([.noteLineLook: look.rawValue, .paragraphStyle: look.paragraphStyle], range: line)
    }

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                                       in textElement: NSTextElement) -> NSTextLayoutFragment {
        NoteLineFragment(textElement: textElement, range: textElement.elementRange)
    }

    /// The system font at `size`, semibold if `bold`; code in the monospaced
    /// one, a little smaller so it looks the same size.
    private static func font(size: CGFloat, bold: Bool, italic: Bool = false, code: Bool = false) -> NSFont {
        let weight: NSFont.Weight = bold ? .semibold : .regular
        let font = code ? NSFont.monospacedSystemFont(ofSize: (size * 0.92).rounded(), weight: weight)
                        : NSFont.systemFont(ofSize: size, weight: weight)
        guard italic else { return font }
        // Adding to the traits it has keeps the weight.
        let traits = font.fontDescriptor.symbolicTraits.union(.italic)
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: font.pointSize) ?? font
    }

    // MARK: To-dos and lists

    /// A click on a to-do's `- [ ]` ticks or unticks it.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1, event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty,
           let item = checklistItem(at: event) {
            window?.makeFirstResponder(self)
            isTicking = true
            apply(Checklist.toggle(item))
            isTicking = false
            if !item.isDone { showTicked([item]) }
            return
        }
        super.mouseDown(with: event)
    }

    /// ⌘Return, Toggle Task: ticks or unticks the to-do, or the selected ones,
    /// as a click does; a line without a box gets one (Checklist.toggleTask).
    @objc func toggleTask(_ sender: Any?) {
        guard !hasMarkedText() else { return }
        let toggle = Checklist.toggleTask(in: string, selection: selectedRange())
        isTicking = toggle.ticks
        apply(toggle.edit)
        isTicking = false
        showTicked(toggle.ticking)
    }

    /// Just ticked, by a click or ⌘Return: the strike sweeps through each, and
    /// a bell; if that leaves none open, pearls and the chime instead (more
    /// pearls for a long list). Then `onTick`.
    private func showTicked(_ items: [Checklist.Item]) {
        guard let last = items.last else { return }
        let all = Checklist.items(in: string)
        let allDone = all.allSatisfy(\.isDone)
        let longList = allDone && all.count >= Self.longList
        items.forEach(drawStrike(through:))
        if allDone { sendPearls(from: last, many: longList) }
        Sounds.play(allDone ? .allDone : .ticked)
        onTick?(allDone, longList)
    }

    // MARK: Ticking, shown

    /// A to-do ticked with a click: its line is drawn through it left to
    /// right, then the text's own takes over. Ticked any other way (typing
    /// `- [x]`, a note opening), or with Reduce Motion on, it's there at once.
    private func drawStrike(through item: Checklist.Item) {
        guard !Motion.isReduced, item.words.length > 0, let layer, let storage = textStorage,
              NSMaxRange(item.words) <= storage.length else { return }
        let font = storage.attribute(.font, at: item.words.location, effectiveRange: nil) as? NSFont ?? baseFont
        let path = CGMutablePath()
        for line in lineRects(of: item.words) {
            // Where AppKit draws it: half the x-height above the baseline.
            let y = line.maxY - (-font.descender).rounded() - font.xHeight / 2
            path.move(to: Motion.layerPoint(NSPoint(x: line.minX, y: y), in: self))
            path.addLine(to: Motion.layerPoint(NSPoint(x: line.maxX, y: y), in: self))
        }
        guard !path.isEmpty else { return }
        storage.removeAttribute(.strikethroughStyle, range: item.words)
        let sweep = UUID()
        storage.addAttribute(.noteStriking, value: sweep, range: item.words)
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
                self?.endStrike(sweep)
            }
        }
        stroke.add(draw, forKey: "draw")
        CATransaction.commit()
    }

    /// The text's own line takes over from `sweep`, wherever its words are by
    /// now (nowhere, if an edit has restyled their line already). Just their
    /// lines: restyling all of a long note shows as a hitch, once for each
    /// to-do ticked.
    private func endStrike(_ sweep: UUID) {
        guard let storage = textStorage else { return }
        var struck: [NSRange] = []
        storage.enumerateAttribute(.noteStriking, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value as? UUID == sweep { struck.append(range) }
        }
        for words in struck { restyle(lines: (storage.string as NSString).lineRange(for: words)) }
    }

    /// The last to-do ticked: three tiny pearls float up from its box; with
    /// `many`, nine fan out higher.
    private func sendPearls(from item: Checklist.Item, many: Bool = false) {
        guard !Motion.isReduced, let layer, let box = lineRects(of: item.box).first else { return }
        let start = Motion.layerPoint(NSPoint(x: box.midX, y: box.midY), in: self)
        let up: CGFloat = layer.contentsAreFlipped() ? -1 : 1
        let scale = window?.backingScaleFactor ?? 2
        let drifts: [CGFloat] = many ? [-24, -18, -12, -6, 0, 6, 12, 18, 24] : [-6, 0, 6]
        for (index, drift) in drifts.enumerated() {
            // A fan: higher in the middle.
            let height: CGFloat = many ? 46 - abs(drift) * 0.6 : 30
            let pearl = PearlLayer()
            pearl.side = many && index.isMultiple(of: 2) ? 6 : 5
            pearl.setScale(scale)
            pearl.position = start
            pearl.opacity = 0
            pearl.zPosition = 1
            layer.addSublayer(pearl)
            let rise = CABasicAnimation(keyPath: "position")
            rise.fromValue = NSValue(point: start)
            rise.toValue = NSValue(point: CGPoint(x: start.x + drift, y: start.y + height * up))
            rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.6, 1]
            let group = CAAnimationGroup()
            group.animations = [rise, fade]
            group.duration = many ? 0.95 : 0.7
            group.beginTime = CACurrentMediaTime() + Double(index) * (many ? 0.045 : 0.07)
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

    // MARK: Boxes under the pointer

    private var hoverArea: NSTrackingArea?
    /// The box under the pointer, lit faintly: `[ ]` or `[x]`.
    private var hoveredBox: NSRange?
    private lazy var boxLight: CALayer = {
        let light = CALayer()
        light.cornerRadius = 3
        light.opacity = 0
        light.zPosition = 1
        return light
    }()

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        light(checklistItem(at: event)?.box)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard hoveredBox != nil else { return }
        light(nil)
        NSCursor.arrow.set()  // out of the text too
    }

    /// Over a box, the pointer is a hand and the box lights up; off it, the
    /// pointer is the text's again.
    private func light(_ box: NSRange?) {
        guard box != hoveredBox else {
            if box != nil { NSCursor.pointingHand.set() }  // the text view may have set its own meanwhile
            return
        }
        hoveredBox = box
        (box == nil ? NSCursor.iBeam : NSCursor.pointingHand).set()
        guard let box, let layer, let rect = lineRects(of: box).first else {
            Motion.ease(boxLight, "opacity", to: Float(0), duration: 0.12)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        boxLight.frame = Motion.layerRect(rect.insetBy(dx: -2, dy: 0), in: self)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            boxLight.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor
        }
        if boxLight.superlayer !== layer { layer.addSublayer(boxLight) }
        CATransaction.commit()
        Motion.ease(boxLight, "opacity", to: Float(1), duration: 0.12)
    }

    /// The text changed under the light: it goes until the pointer moves again.
    private func unlightBox() {
        guard hoveredBox != nil else { return }
        hoveredBox = nil
        Motion.ease(boxLight, "opacity", to: Float(0), animated: false)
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
        let up = event.keyCode == 126
        guard let edit = MarkdownList.moveLines(in: string, selection: before, up: up) else { return }
        breakUndoCoalescing()  // not part of the typing before it
        keepSelectionThroughUndo(before: before, after: edit.selection ?? before)
        // Held down, the lines just move: one glide at a time.
        let glide = event.isARepeat ? nil : Glide(moving: edit.range, up: up, in: self)
        apply(edit)
        glide?.run(in: self)
        scrollRangeToVisible(selectedRange())
    }

    // MARK: Lines gliding

    /// The lines that ⌥↑ or ⌥↓ swapped, sliding from where they were to where
    /// they are now: pictures of them as they were, over the text, which is
    /// hidden there meanwhile. Not with Reduce Motion on, or off screen.
    @MainActor
    private struct Glide {
        let range: NSRange
        let pictures: [(image: CGImage, from: NSRect, to: NSRect)]

        /// Before the move of whole lines `range` (the moving ones and the one they pass).
        init?(moving range: NSRange, up: Bool, in view: NoteTextView) {
            guard !Motion.isReduced, view.layer != nil else { return nil }
            let text = view.string as NSString
            let passed = text.lineRange(for: NSRange(location: up ? range.location : NSMaxRange(range) - 1, length: 0))
            let moving = up ? NSRange(location: NSMaxRange(passed), length: NSMaxRange(range) - NSMaxRange(passed))
                            : NSRange(location: range.location, length: passed.location - range.location)
            guard let movingFrame = view.frame(ofLines: moving), let passedFrame = view.frame(ofLines: passed),
                  view.visibleRect.intersects(movingFrame.union(passedFrame)) else { return nil }
            // Swapped: the first of the two takes the top, the other follows it.
            let top = min(movingFrame.minY, passedFrame.minY)
            let movingTo = up ? top : top + passedFrame.height
            let passedTo = up ? top + movingFrame.height : top
            var pictures: [(CGImage, NSRect, NSRect)] = []
            for (frame, y) in [(movingFrame, movingTo), (passedFrame, passedTo)] {
                guard let picture = view.picture(of: frame) else { return nil }
                pictures.append((picture, frame, NSRect(x: frame.minX, y: y, width: frame.width, height: frame.height)))
            }
            self.range = range
            self.pictures = pictures
        }

        /// After the move: the text there hidden, and the pictures sliding into place.
        func run(in view: NoteTextView) {
            guard let layer = view.layer, let hidden = view.textRange(for: range) else { return }
            view.endGlide()
            view.textLayoutManager?.addRenderingAttribute(.foregroundColor, value: NSColor.clear, for: hidden)
            let layers = pictures.map { picture in
                let slide = CALayer()
                slide.contents = picture.image
                slide.contentsScale = view.window?.backingScaleFactor ?? 2
                slide.zPosition = 1
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                slide.frame = Motion.layerRect(picture.to, in: view)
                layer.addSublayer(slide)
                CATransaction.commit()
                let from = Motion.layerRect(picture.from, in: view)
                let move = CABasicAnimation(keyPath: "position")
                move.fromValue = NSValue(point: NSPoint(x: from.midX, y: from.midY))
                move.toValue = NSValue(point: NSPoint(x: slide.frame.midX, y: slide.frame.midY))
                move.duration = 0.15
                move.timingFunction = CAMediaTimingFunction(name: .easeOut)
                slide.add(move, forKey: "glide")
                return slide
            }
            view.gliding = (layers, hidden)
            Task { @MainActor [weak view] in
                try? await Task.sleep(for: .seconds(0.15))
                guard let view, let gliding = view.gliding, gliding.layers.first === layers.first else { return }
                view.endGlide()
            }
        }
    }

    /// The pictures sliding, and the text hidden under them.
    private var gliding: (layers: [CALayer], hidden: NSTextRange)?

    /// Any glide still running ends: the text shows where it is.
    private func endGlide() {
        guard let gliding else { return }
        self.gliding = nil
        gliding.layers.forEach { $0.removeFromSuperlayer() }
        textLayoutManager?.removeRenderingAttribute(.foregroundColor, for: gliding.hidden)
        redrawLines()
    }

    /// TextKit 2 draws each paragraph in a view of its own, and taking a
    /// rendering attribute off doesn't redraw them: without this, lines that
    /// were hidden stay blank until something else redraws them.
    private func redrawLines() {
        func redraw(_ view: NSView) {
            view.needsDisplay = true
            view.subviews.forEach(redraw)
        }
        subviews.forEach(redraw)
    }

    override func didChangeText() {
        endGlide()
        unlightBox()
        super.didChangeText()
    }

    /// `range` as TextKit 2 counts it.
    private func textRange(for range: NSRange) -> NSTextRange? {
        guard let content = textLayoutManager?.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    /// Where whole lines `range` are laid out, however they wrap, the text
    /// view's width across (view coordinates).
    private func frame(ofLines range: NSRange) -> NSRect? {
        guard let layoutManager = textLayoutManager, let lines = textRange(for: range) else { return nil }
        layoutManager.ensureLayout(for: lines)
        var frame = NSRect.null
        layoutManager.enumerateTextLayoutFragments(from: lines.location, options: []) { fragment in
            guard fragment.rangeInElement.location.compare(lines.endLocation) == .orderedAscending else { return false }
            frame = frame.union(fragment.layoutFragmentFrame)
            return true
        }
        guard !frame.isNull else { return nil }
        return NSRect(x: 0, y: frame.minY + textContainerOrigin.y, width: bounds.width, height: frame.height)
    }

    // MARK: Its place

    /// Where it's scrolled to: the line at the top, by where it starts, and how
    /// far below that line's top. Not a height: lines not laid out yet only
    /// have an estimated one, so the same height can be another place.
    struct Place {
        let line: Int
        let below: CGFloat
    }

    /// Where it's scrolled to now; nil at the very top.
    var place: Place? {
        let top = visibleRect.minY - textContainerOrigin.y
        guard visibleRect.minY > 0, let layoutManager = textLayoutManager, let content = layoutManager.textContentManager,
              let fragment = layoutManager.textLayoutFragment(for: CGPoint(x: 0, y: max(0, top))) else { return nil }
        return Place(line: content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location),
                     below: top - fragment.layoutFragmentFrame.minY)
    }

    /// Scrolls to `place`, or to the top, laying out only what's around it.
    func scroll(to place: Place?) {
        guard let place else { return scroll(.zero) }
        let text = string as NSString
        let line = text.lineRange(for: NSRange(location: min(place.line, text.length), length: 0))
        // Makes the view tall enough to scroll that far: just loaded, it may
        // still be as short as the note before.
        scrollRangeToVisible(NSRange(location: line.location, length: 0))
        // Twice: getting there lays out the lines around it, which moves it a little.
        for _ in 0..<2 {
            enclosingScrollView?.layoutSubtreeIfNeeded()
            guard let frame = frame(ofLines: line) else { return }
            scroll(NSPoint(x: 0, y: frame.minY + place.below))
        }
    }

    /// What's drawn in `rect`, as a picture.
    private func picture(of rect: NSRect) -> CGImage? {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: bitmap)
        return bitmap.cgImage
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

    /// ⇧⌘Return: the line, or the selected lines, become to-dos, or plain lines again.
    @objc func toggleChecklist(_ sender: Any?) {
        apply(Checklist.toggleLines(in: string, selection: selectedRange()))
    }

    /// Done to-dos to the bottom of their lists. One ⌘Z takes it back.
    @objc func moveDoneToBottom(_ sender: Any?) {
        tidy(Checklist.moveDoneToBottom(in: string, selection: selectedRange()))
    }

    /// Done to-dos gone, with what's under them. One ⌘Z brings them back.
    @objc func deleteDone(_ sender: Any?) {
        tidy(Checklist.deleteDone(in: string, selection: selectedRange()))
    }

    private func tidy(_ edit: NoteEdit?) {
        guard !hasMarkedText(), let edit else { return }
        breakUndoCoalescing()  // not part of the typing before it
        keepSelectionThroughUndo(before: selectedRange(), after: edit.selection ?? selectedRange())
        isTicking = true
        apply(edit)
        isTicking = false
    }

    // MARK: Right-click menu

    private static let formatPart = NSUserInterfaceItemIdentifier("Seashell.Format")

    /// The text view's own menu, with a Format submenu after Paste: Toggle
    /// Task ⌘↩ and To-do List ⇧⌘↩, then Move Done to Bottom and Delete Done,
    /// each dimmed while there's nothing for it to do. A menu bar app has no
    /// Format menu of its own, so this is where they're shown.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        // It may be the same menu as last time.
        for item in menu.items where item.identifier == Self.formatPart { menu.removeItem(item) }
        let task = NSMenuItem(title: "Toggle Task", action: #selector(toggleTask(_:)), keyEquivalent: "\r")
        task.keyEquivalentModifierMask = .command
        let list = NSMenuItem(title: "To-do List", action: #selector(toggleChecklist(_:)), keyEquivalent: "\r")
        list.keyEquivalentModifierMask = [.command, .shift]
        let format = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        format.submenu = NSMenu(title: "Format")
        let move = NSMenuItem(title: "Move Done to Bottom", action: #selector(moveDoneToBottom(_:)), keyEquivalent: "")
        move.isEnabled = Checklist.moveDoneToBottom(in: string, selection: selectedRange()) != nil
        let delete = NSMenuItem(title: "Delete Done", action: #selector(deleteDone(_:)), keyEquivalent: "")
        delete.isEnabled = Checklist.deleteDone(in: string, selection: selectedRange()) != nil
        format.submenu?.autoenablesItems = false
        for item in [task, list, .separator(), move, delete] {
            item.target = self
            format.submenu?.addItem(item)
        }
        let line = NSMenuItem.separator()
        let index = menu.items.firstIndex { $0.action == #selector(NSText.paste(_:)) }.map { $0 + 1 } ?? menu.items.count
        for (offset, item) in [line, format].enumerated() {
            item.identifier = Self.formatPart
            menu.insertItem(item, at: index + offset)
        }
        return menu
    }

    /// Makes the change as typing would: ⌘Z takes it back, and it's saved. One
    /// that changes nothing (⌘Return in a code block) isn't made.
    private func apply(_ edit: NoteEdit) {
        guard (string as NSString).substring(with: edit.range) != edit.replacement || edit.range.length == 0 else { return }
        guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        if let selection = edit.selection { setSelectedRange(selection) }
    }
}

/// Edit shortcuts for Seashell's own windows. A menu bar app has no Edit menu,
/// which is where text views normally get ⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z from, so they're
/// sent by hand to whatever has focus; plus ⌘Return and ⇧⌘Return for to-dos and ⌘+ / ⌘− / ⌘0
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
        case (.command, "\r"), (.command, "\u{3}"): #selector(NoteTextView.toggleTask(_:))  // Return, or Enter on a number pad
        case ([.command, .shift], "\r"), ([.command, .shift], "\u{3}"): #selector(NoteTextView.toggleChecklist(_:))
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
