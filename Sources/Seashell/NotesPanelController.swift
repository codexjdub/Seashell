import AppKit
import SeashellCore

/// Notes inside the pull-down panel: a list of notes beside a plain-text editor.
///
/// - The first line is the title; the file is renamed to match when you leave
///   the note (switch notes, close the panel, quit).
/// - Saves 1 s after you stop typing, and whenever you leave the note.
/// - A new note shows as a selected "New Note" row at once, but has no file until
///   you type; left empty it just disappears. An existing note left empty goes to the Trash.
/// - Rows show live titles: the open note's row follows its first line as you type.
/// - Follows the folder: another Mac's edits show up when you have none pending.
/// - A note can have a color (right-click → Color): its row, the sheet behind
///   the editor and its own window are washed in it.
/// - Pinned notes stay at the top of the list (right-click → Pin). Notes stay
///   where they're dragged to; new ones go on top (NotesLibrary.arranged).
/// - Right-clicking a note shows its menu without opening it.
/// - A note can open in its own window (right-click); it's then edited only
///   there, and choosing it here brings that window forward.
/// - To-dos (`- [ ]`): click the box to tick it; done ones show grey and struck
///   through. Return continues the list, ⇧⌘Return makes or unmakes to-dos.
/// - Rows peek at the words after the title, and a note with to-dos has a
///   ring that fills as they're ticked, a check once they're all done.
/// - The panel opens on the note you had open last, after a restart too. Each
///   note is shown again where it was left (cursor and scroll), for as long
///   as Seashell runs.
/// - A new note's row slides in and glows; a note moved to the Trash folds
///   away; a pinned one moves to the top and its pin drops in; a dragged one
///   slides into its new place.
@MainActor
final class NotesPanelController: NSViewController {
    /// Called when a note dragged out of the list was taken by a drop elsewhere.
    var onDraggedOut: ((NSPoint) -> Void)?

    private let store: NotesStore
    private let windows: NoteWindows
    private let table = NotesTableView()
    /// The note in the editor (nil while it's a new note with no file yet), and its saving.
    private let editor: NoteEditor
    /// Behind the editor, in the open note's color.
    private let paper = NotePaperView(showsYellow: false, cornerRadius: 7)
    private let placeholder = PassThroughLabel(labelWithString: "Type to start a note")
    private var notes: [Note] = []
    /// A new note is in the editor that has no file yet; it has its own row.
    private var isDraft = false

    private enum Row {
        case draft
        case note(Note)

        var key: RowKey {
            switch self {
            case .draft: .draft
            case .note(let note): .note(note.url.lastPathComponent)
            }
        }

        var color: NoteColor {
            switch self {
            case .draft: .yellow
            case .note(let note): note.color
            }
        }
    }

    /// A row as the table knows it, from one reload to the next: the new note, or a note's file name.
    private enum RowKey: Hashable {
        case draft
        case note(String)
    }

    /// The rows the table shows now.
    private var shownRows: [RowKey] = []
    /// A row about to move (a note pinned or unpinned) or go (moved to the
    /// Trash), for the reload that sees it happen to animate; a moment later
    /// it's too late, and nothing animates.
    private struct Pending {
        let key: RowKey
        let since = CACurrentMediaTime()
        var isFresh: Bool { CACurrentMediaTime() - since < 2 }
    }
    private var pendingMove: Pending?
    private var pendingRemoval: Pending?
    /// When the new note's row slid in: it glows, fading over `glowLength`.
    private var glowStart: CFTimeInterval?
    private static let glowLength: CFTimeInterval = 2
    /// Peeks and to-dos of notes, by file name, as of the version they were read from.
    private var glances: [String: (modified: Date, glance: NoteGlance)] = [:]
    /// Where each note was left, by file name: shown there again, while Seashell runs.
    private var leftOff: [String: LeftOff] = [:]
    private struct LeftOff {
        let selection: NSRange
        let place: NoteTextView.Place?
    }
    /// The empty note's tips, and whether the one showing has been seen.
    private var tips = NoteTips()
    private var tipSeen = false

    private var rows: [Row] {
        (isDraft ? [.draft] : []) + notes.map(Row.note)
    }
    /// The note to show again when the panel opens, kept on this Mac across
    /// restarts.
    private var lastNoteName: String? {
        get { UserDefaults.standard.string(forKey: Self.lastNoteKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.lastNoteKey) }
    }
    private static let lastNoteKey = "lastNote"
    private var isSelectingProgrammatically = false
    /// While a note is dragged out of the list, the list holds still (reloading
    /// it would change the rows under the drag); it catches up when the drag ends.
    private var isDraggingOut = false
    /// The note being dragged, for a drag within the list to move it.
    private var draggedNote: Note?
    /// The drag ended in the list, moving the note: it wasn't dragged out.
    private var movedInList = false
    private var listIsStale = false
    private let headerTitle = NSTextField(labelWithString: "Notes")
    private var headerHeight: NSLayoutConstraint?
    private var listWidth: NSLayoutConstraint?
    /// Lying on the header, right of "Notes", if Settings shows it.
    private let cat = NotesCat()
    /// The header's empty part round the cat, for a red dot to chase.
    private let redDot = RedDotArea()
    /// In snow season, snow over the header, behind everything else, while
    /// the cat is there: a flurry as the panel opens after an hour closed.
    private let snow = NotesSnow()
    /// Midnight to five, stars between "Notes" and the cat, behind everything.
    private let stars = NotesStars()
    /// Between `willShow` and `willHide`.
    private var isOpen = false

    /// Something happened on the shelves that the cat reacts to.
    func catReact(_ reaction: NotesCat.Reaction) {
        cat.react(reaction)
    }
    private var header: NSStackView?
    /// From the card's top to the header, and from the header to the list.
    private static let headerTop: CGFloat = 12, listGap: CGFloat = 8
    private var catSize: [NSLayoutConstraint] = []
    private var catTrailing: NSLayoutConstraint?

    init(store: NotesStore, windows: NoteWindows) {
        self.store = store
        self.windows = windows
        editor = NoteEditor(store: store)
        super.init(nibName: nil, bundle: nil)
        editor.onSave = { [weak self] in self?.saved($0) }
        windows.onChange = { [weak self] in self?.reloadList() }
        windows.onEdited = { [weak self] name in self?.refreshRow(named: name) }
        windows.rowFrame = { [weak self] name in self?.screenFrame(ofRow: .note(name)) }
        // At midnight today's times become "Yesterday", while the panel stays open too.
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadList() }
        }
    }

    private var dayObserver: (any NSObjectProtocol)?

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Layout

    override func loadView() {
        let root = NSView()

        let add = NSButton(image: NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "New note")!,
                           target: self, action: #selector(newNote))
        add.bezelStyle = .accessoryBarAction
        add.toolTip = "New note (⌘N)"
        let header = NSStackView(views: [headerTitle, add])
        header.orientation = .horizontal
        header.spacing = 8
        self.header = header

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([.string])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.onDelete = { [weak self] in self?.deleteSelectedNote() }
        // Filled for the right-clicked row as it opens (menuNeedsUpdate).
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        let listScroll = NSScrollView()
        listScroll.documentView = table
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true

        editor.textView.delegate = self
        let editorScroll = NSScrollView()
        editorScroll.documentView = editor.textView
        editorScroll.drawsBackground = false
        editorScroll.hasVerticalScroller = true
        editorScroll.autohidesScrollers = true

        placeholder.textColor = .tertiaryLabelColor
        placeholder.maximumNumberOfLines = 0
        placeholder.lineBreakMode = .byWordWrapping

        let divider = NSBox()
        divider.boxType = .separator
        // A separator wants to stay a few points tall; tied to the list, it would squash it.
        divider.setContentHuggingPriority(.defaultLow, for: .vertical)

        editor.textView.onTick = { [weak self] allDone, longList in
            self?.cat.react(.ticked(allDone: allDone, longList: longList))
        }

        redDot.onMove = { [weak self] point in
            guard let self else { return }
            self.cat.dotMoved(to: point, room: self.cat.frame.minX - (self.header?.frame.maxX ?? 0) - 8)
        }
        redDot.onEnd = { [weak self] in self?.cat.dotWentOut() }

        for subview in [stars, snow, redDot, paper, header, listScroll, divider, editorScroll, placeholder, cat] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(subview)
        }
        // Without a height the header stretches and squashes the list and editor.
        let headerHeight = header.heightAnchor.constraint(equalToConstant: 28)
        let listWidth = listScroll.widthAnchor.constraint(equalToConstant: 150)
        self.headerHeight = headerHeight
        self.listWidth = listWidth
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.headerTop),
            headerHeight,
            header.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12),
            listScroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Self.listGap),
            listScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 8),
            listScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            listWidth,
            divider.leadingAnchor.constraint(equalTo: listScroll.trailingAnchor, constant: 4),
            divider.topAnchor.constraint(equalTo: listScroll.topAnchor),
            divider.bottomAnchor.constraint(equalTo: listScroll.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            editorScroll.topAnchor.constraint(equalTo: listScroll.topAnchor),
            editorScroll.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 4),
            editorScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            editorScroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            paper.topAnchor.constraint(equalTo: editorScroll.topAnchor),
            paper.leadingAnchor.constraint(equalTo: editorScroll.leadingAnchor),
            paper.trailingAnchor.constraint(equalTo: editorScroll.trailingAnchor, constant: 4),
            paper.bottomAnchor.constraint(equalTo: editorScroll.bottomAnchor, constant: 4),
            placeholder.topAnchor.constraint(equalTo: editorScroll.topAnchor, constant: 8),
            placeholder.leadingAnchor.constraint(equalTo: editorScroll.leadingAnchor, constant: 11),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: editorScroll.trailingAnchor, constant: -11),
        ])
        // Its paws on the line where the list and editor start; far enough
        // from the right edge to stay clear of the shell on the panel's edge.
        let catTrailing = cat.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        self.catTrailing = catTrailing
        catSize = [cat.heightAnchor.constraint(equalToConstant: 0), cat.widthAnchor.constraint(equalToConstant: 0)]
        NSLayoutConstraint.activate(catSize + [catTrailing, cat.bottomAnchor.constraint(equalTo: listScroll.topAnchor, constant: 1)])
        // From the panel's top edge, which cuts the flakes off, down to the
        // list's top, where they settle.
        NSLayoutConstraint.activate([
            snow.topAnchor.constraint(equalTo: root.topAnchor, constant: -PanelController.cardInset),
            snow.bottomAnchor.constraint(equalTo: listScroll.topAnchor),
            snow.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            snow.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        // The same height, from just past "Notes" and its button to the cat.
        let starsEnd = stars.trailingAnchor.constraint(equalTo: cat.leadingAnchor, constant: -4)
        starsEnd.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stars.topAnchor.constraint(equalTo: snow.topAnchor),
            stars.bottomAnchor.constraint(equalTo: snow.bottomAnchor),
            stars.leadingAnchor.constraint(equalTo: header.trailingAnchor, constant: 8),
            starsEnd,
            stars.widthAnchor.constraint(greaterThanOrEqualToConstant: 0),
        ])
        // All of the header but "Notes" and its button; the cat is in front.
        NSLayoutConstraint.activate([
            redDot.topAnchor.constraint(equalTo: root.topAnchor),
            redDot.bottomAnchor.constraint(equalTo: listScroll.topAnchor),
            redDot.leadingAnchor.constraint(equalTo: header.trailingAnchor, constant: 4),
            redDot.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        cat.onLookChanged = { [weak self] in self?.updateStars() }
        view = root
        observeChanges { [weak self] in self?.refresh() }
        observeChanges { [weak self] in self?.applyTextSize() }
        observeChanges { [weak self] in self?.updateCat() }
        observeChanges { [weak self] in
            self?.cat.coat = AppSettings.shared.catCoat
            self?.cat.name = AppSettings.shared.catName
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateCat()
    }

    /// Shown if Settings says so and there's room beside "Notes" and its
    /// button: on a narrow Notes card it would cover the button.
    private func updateCat() {
        let wanted = AppSettings.shared.showsNotesCat
        let fits = header.map { cat.frame.minX >= $0.frame.maxX + 8 } ?? true
        let hide = !(wanted && fits)
        if cat.isHidden != hide {
            cat.isHidden = hide
            redDot.isHidden = hide
            if hide { snow.clear() }
            updateStars()
        }
    }

    /// Lit from midnight to five while the panel is open and the cat is there.
    private func updateStars() {
        stars.show(isOpen && cat.isLateNight && !cat.isHidden)
    }

    /// Re-sizes text, rows and the list. Reads the text size, so it runs again when that changes.
    private func applyTextSize() {
        _ = TextSizeSetting.shared.size
        headerTitle.font = UIScale.font(13, weight: .semibold)
        headerHeight?.constant = UIScale.pt(28)
        listWidth?.constant = UIScale.pt(150)
        table.rowHeight = UIScale.pt(38)
        editor.textView.baseFont = UIScale.font(13)
        // About the shell's size, but no taller than leaves room above it for
        // its tallest hat: the space above the header grows more slowly than
        // the text. That's from its paws (1 below the list's top) to the
        // panel's top edge, which is all that cuts it off.
        let room = PanelController.cardInset + Self.headerTop + UIScale.pt(28) + Self.listGap + 1
        let catHeight = min(UIScale.pt(NotesCat.height), NotesCat.height(under: room))
        catSize[0].constant = catHeight
        catSize[1].constant = catHeight * NotesCat.aspect
        catTrailing?.constant = -UIScale.pt(20)
        updatePlaceholder()
        shownRows = rows.map(\.key)
        table.reloadData()
        selectCurrentRow()
    }

    // MARK: Panel showing and hiding

    func willShow() {
        if editor.note == nil, editor.text.isEmpty, let name = lastNoteName,
           let note = store.notes.first(where: { $0.url.lastPathComponent == name }), !windows.contains(note) {
            open(note)
        }
        updatePlaceholder(appearing: true)
        isOpen = true
        cat.shown()
        updateStars()
        if cat.snows, !cat.isHidden {
            if snow.opened() { cat.batAtSnowflake() }
        } else {
            snow.clear()
        }
    }

    /// Closing the panel (or quitting) leaves the note: saved, renamed, or trashed if empty.
    func willHide() {
        leaveCurrent()
        redDot.letGo()
        cat.hidden()
        snow.closed()
        isOpen = false
        updateStars()
    }

    // MARK: Following the store

    private func refresh() {
        let newNotes = store.notes  // read first: that's what keeps this running on changes
        guard !isDraggingOut else {
            listIsStale = true
            return
        }
        // Another Mac's edits show when none are waiting here.
        let shown = editor.note?.title ?? ""
        switch editor.follow(newNotes) {
        case .none:
            break
        case .changed:
            note("\(shown) changed elsewhere; showing the new version")
        case .gone:
            note("\(shown) was renamed or deleted elsewhere, or can’t be read now")
            editor.clear()
        }
        notes = newNotes
        let names = Set(newNotes.map(\.url.lastPathComponent))
        glances = glances.filter { names.contains($0.key) }
        reloadList()
        updatePlaceholder()
    }

    /// Brings the list up to date. Rows that stay keep their views, refreshed
    /// in place; one coming or going is put in or taken out on its own, with a
    /// slide for a new note, a fold for one moved to the Trash, and a move for
    /// one pinned or unpinned (all at once with Reduce Motion on).
    private func reloadList() {
        let old = shownRows
        let new = rows.map(\.key)
        shownRows = new
        if old == new || updateRows(from: old, to: new) {
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<new.count), columnIndexes: [0])
        } else {
            table.reloadData()
        }
        // Rows that stayed keep their row views, whose note may have a new color.
        table.enumerateAvailableRowViews { rowView, row in
            guard rows.indices.contains(row) else { return }
            (rowView as? NoteSelectionRowView)?.color = rows[row].color
        }
        selectCurrentRow()
    }

    /// Changes the table's rows from `old` to `new` one by one, animating
    /// what's pending. False if it can't (then the caller reloads them all):
    /// rows that stay can only change order by one pending move.
    private func updateRows(from old: [RowKey], to new: [RowKey]) -> Bool {
        let oldKeys = Set(old)
        let newKeys = Set(new)
        guard table.numberOfRows == old.count, oldKeys.count == old.count, newKeys.count == new.count else { return false }
        let removed = old.indices.filter { !newKeys.contains(old[$0]) }
        let inserted = new.indices.filter { !oldKeys.contains(new[$0]) }
        let staying = old.filter(newKeys.contains)
        let staid = new.filter(oldKeys.contains)
        let animates = !Motion.isReduced
        var move: (from: Int, to: Int, key: RowKey)?
        if staying != staid {
            guard animates, let pending = pendingMove, pending.isFresh,
                  staying.filter({ $0 != pending.key }) == staid.filter({ $0 != pending.key }),
                  let from = staying.firstIndex(of: pending.key), let to = staid.firstIndex(of: pending.key) else { return false }
            move = (from, to, pending.key)
            pendingMove = nil
        }
        let folding = pendingRemoval.flatMap { $0.isFresh ? $0.key : nil }
        isSelectingProgrammatically = true
        defer { isSelectingProgrammatically = false }
        // Each step counts rows as the one before left them: going from the
        // bottom up, then the move among the rows that stay, then coming top down.
        table.beginUpdates()
        for index in removed.reversed() {
            let folds = animates && old[index] == folding
            if folds { pendingRemoval = nil }
            table.removeRows(at: [index], withAnimation: folds ? [.effectFade, .slideUp] : [])
        }
        if let move { table.moveRow(at: move.from, to: move.to) }
        for index in inserted {
            let isNew = new[index] == .draft
            if isNew { glowStart = animates ? CACurrentMediaTime() : nil }
            table.insertRows(at: [index], withAnimation: animates && isNew ? [.slideDown] : [])
        }
        table.endUpdates()
        if let move, case .note(let name) = move.key, notes.first(where: { $0.url.lastPathComponent == name })?.isPinned == true {
            // Once the row is on its way up, after its contents are refreshed.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(0.12))
                guard let self, let row = self.shownRows.firstIndex(of: move.key) else { return }
                (self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NoteRowView)?.dropPin()
            }
        }
        return true
    }

    /// `key`'s row on screen, if the panel is open and the row in view.
    private func screenFrame(ofRow key: RowKey) -> NSRect? {
        guard let window = view.window, window.isVisible, let row = shownRows.firstIndex(of: key) else { return nil }
        let rect = table.rect(ofRow: row).intersection(table.visibleRect)
        guard !rect.isEmpty else { return nil }
        return window.convertToScreen(table.convert(rect, to: nil))
    }

    /// The row of what's in the editor: the draft, or the open note.
    private var currentRow: Int? {
        if isDraft { return 0 }
        guard let name = editor.note?.url.lastPathComponent,
              let index = notes.firstIndex(where: { $0.url.lastPathComponent == name }) else { return nil }
        return index
    }

    /// Selects the row of what's in the editor, on paper of its color.
    private func selectCurrentRow() {
        paper.color = currentRow.map { rows[$0].color } ?? .yellow
        isSelectingProgrammatically = true
        defer { isSelectingProgrammatically = false }
        if let row = currentRow {
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        } else {
            table.deselectAll(nil)
        }
    }

    /// Redraws just the open note's row, for its live title, peek and to-dos.
    private func refreshCurrentRow() {
        guard let row = currentRow else { return }
        table.reloadData(forRowIndexes: [row], columnIndexes: [0])
    }

    /// Redraws the row of the note named `name`: edited in its own window.
    private func refreshRow(named name: String) {
        guard let row = shownRows.firstIndex(of: .note(name)) else { return }
        table.reloadData(forRowIndexes: [row], columnIndexes: [0])
    }

    /// The placeholder, with a tip under it: the next one each time an empty
    /// note comes into view (`appearing`: the panel is opening on it).
    private func updatePlaceholder(appearing: Bool = false) {
        let shows = editor.text.isEmpty
        if shows, appearing || (placeholder.isHidden && view.window?.isVisible == true) {
            if tipSeen { tips.advance() }
            tipSeen = true
        }
        placeholder.isHidden = !shows
        let first = isDraft ? "Type your new note"
            : notes.isEmpty ? "No notes yet. Type here, or press ⌘N." : "Type to start a note"
        let spacing = NSMutableParagraphStyle()
        spacing.paragraphSpacingBefore = UIScale.pt(4)
        let text = NSMutableAttributedString(string: first, attributes: [.font: UIScale.font(13), .foregroundColor: NSColor.tertiaryLabelColor])
        text.append(NSAttributedString(string: "\n" + tips.current, attributes: [
            .font: UIScale.font(11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: spacing]))
        placeholder.attributedStringValue = text
    }

    // MARK: Opening, saving, leaving

    private func open(_ note: Note) {
        if windows.contains(note) {
            windows.open(note)
            return selectCurrentRow()
        }
        guard leaveCurrent() else { return selectCurrentRow() }
        guard let fresh = store.library.note(at: note.url) else { return }
        do {
            try editor.load(fresh)
            lastNoteName = fresh.url.lastPathComponent
            if let place = leftOff[fresh.url.lastPathComponent] {
                show(place)
            } else {
                editor.textView.scroll(to: nil)  // not wherever the note before was scrolled to
            }
        } catch {
            // Left as it is: shown blank, leaving it would send it to the Trash.
            lastNoteName = nil
            Alerts.showError("Couldn’t open “\(fresh.title)”", error)
        }
        updatePlaceholder()
        selectCurrentRow()
    }

    /// The cursor and scroll as they were left, as far as the text goes now.
    private func show(_ place: LeftOff) {
        let textView = editor.textView
        let length = (textView.string as NSString).length
        let location = min(place.selection.location, length)
        textView.setSelectedRange(NSRange(location: location, length: min(place.selection.length, length - location)))
        textView.scroll(to: place.place)
    }

    /// Puts the keyboard in the editor.
    func focusEditor() {
        view.window?.makeFirstResponder(editor.textView)
    }

    /// Opens `note` with the keyboard at its end, ready to add to it.
    func show(_ note: Note) {
        open(note)
        guard editor.note?.url.lastPathComponent == note.url.lastPathComponent else { return }
        let end = NSRange(location: (editor.text as NSString).length, length: 0)
        editor.textView.setSelectedRange(end)
        editor.textView.scrollRangeToVisible(end)
        focusEditor()
    }

    @objc func newNote() {
        note("new note")
        guard leaveCurrent() else { return }
        isDraft = true
        editor.clear()
        reloadList()
        updatePlaceholder()
        focusEditor()
        cat.react(.newNote)
        Sounds.play(.newNote)
    }

    /// After the editor saved: a new note got its file (named after its first
    /// line), or the note became a separate copy. The list catches up.
    private func saved(_ saved: NoteSession.Saved) {
        if case .created = saved { isDraft = false }
        lastNoteName = editor.note?.url.lastPathComponent
        if isDraggingOut {
            listIsStale = true
        } else {
            notes = store.notes
            reloadList()
        }
    }

    /// Saves, then renames the note to its first line, or trashes it if it's empty.
    /// If it couldn't be saved, it stays open with its text, and this returns false.
    @discardableResult
    private func leaveCurrent() -> Bool {
        guard editor.saveNow() else { return false }
        defer {
            editor.clear()
            reloadList()
        }
        if isDraft {
            // Still no file: it was left empty, so it simply disappears.
            isDraft = false
            note("empty new note discarded")
        }
        guard let leaving = editor.note else { return true }
        let place = LeftOff(selection: editor.textView.selectedRange(), place: editor.textView.place)
        leftOff[leaving.url.lastPathComponent] = nil
        do {
            if editor.isBlank {
                try store.library.delete(leaving)
                lastNoteName = nil
            } else {
                lastNoteName = try editor.renameToFirstLine()?.url.lastPathComponent
                if let name = lastNoteName { leftOff[name] = place }
            }
        } catch {
            Log.error("Couldn’t tidy up note \(leaving.title): \(error.localizedDescription)")
        }
        store.reload()
        return true
    }

    // MARK: List actions

    /// The right-clicked row's menu. Its items carry the note they're about,
    /// so they act on it whatever is selected meanwhile.
    private func fill(_ menu: NSMenu, for row: Row) {
        @discardableResult
        func add(_ title: String, _ action: Selector?, for note: Note? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = note?.url
            return item
        }
        guard case .note(let clicked) = row else {
            add("Move to Trash", #selector(discardDraftFromMenu))
            return
        }
        add("Open in Its Own Window", #selector(openInWindow), for: clicked)
        add("Open With", nil).submenu = openWithMenu(for: clicked)
        add("Show in Finder", #selector(showInFinder), for: clicked)
        menu.addItem(.separator())
        add("Copy", #selector(copyNote), for: clicked)
        if ReadAloud.shared.isReading {
            add("Stop Reading", #selector(stopReading))
        } else {
            add("Read Aloud", #selector(readNoteAloud), for: clicked)
        }
        add("Duplicate", #selector(duplicateNote), for: clicked)
        add(clicked.isPinned ? "Unpin" : "Pin", #selector(togglePin), for: clicked)
        add("Color", nil).submenu = colorMenu(for: clicked)
        menu.addItem(.separator())
        add("Move to Trash", #selector(trashFromMenu), for: clicked)
    }

    /// Apps that open Markdown files, the default one first.
    private func openWithMenu(for note: Note) -> NSMenu {
        let menu = NSMenu()
        let workspace = NSWorkspace.shared
        let preferred = workspace.urlForApplication(toOpen: note.url)?.standardizedFileURL
        // Without ".app", which Finder shows when it's set to show all extensions.
        let name = { (app: URL) -> String in
            let shown = FileManager.default.displayName(atPath: app.path(percentEncoded: false))
            return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        }
        let apps = workspace.urlsForApplications(toOpen: note.url)
            .map(\.standardizedFileURL)
            .filter { $0 != Bundle.main.bundleURL.standardizedFileURL }
            .sorted { ($0 == preferred ? 0 : 1, name($0).lowercased()) < ($1 == preferred ? 0 : 1, name($1).lowercased()) }
        for app in apps {
            let item = menu.addItem(withTitle: app == preferred ? "\(name(app)) (default)" : name(app),
                                    action: #selector(openWith), keyEquivalent: "")
            item.target = self
            item.representedObject = [note.url, app]
            let icon = workspace.icon(forFile: app.path(percentEncoded: false))
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            if app == preferred, apps.count > 1 { menu.addItem(.separator()) }
        }
        if apps.isEmpty {
            menu.addItem(withTitle: "No Apps", action: nil, keyEquivalent: "").isEnabled = false
        }
        return menu
    }

    /// The colors, each with its dot, the note's own checked.
    private func colorMenu(for note: Note) -> NSMenu {
        let menu = NSMenu()
        for (index, color) in NoteColor.allCases.enumerated() {
            let item = menu.addItem(withTitle: color.name, action: #selector(setColor), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.representedObject = note.url
            item.image = color.dot
            item.state = color == note.color ? .on : .off
        }
        return menu
    }

    /// The note a menu item is about, as the list has it now.
    private func menuNote(_ sender: NSMenuItem) -> Note? {
        let url = (sender.representedObject as? URL) ?? (sender.representedObject as? [URL])?.first
        guard let name = url?.lastPathComponent else { return nil }
        return notes.first { $0.url.lastPathComponent == name }
    }

    /// Writes edits waiting for `note`, here or in its window, so other apps
    /// and copies get the latest text.
    private func flush(_ note: Note) {
        if note.url.lastPathComponent == editor.note?.url.lastPathComponent { editor.saveNow() }
        windows.saveNow(note)
    }

    @objc private func openInWindow(_ sender: NSMenuItem) {
        guard var target = menuNote(sender) else { return }
        note("Open in Its Own Window \(target.title)")
        // Taken now: leaving the note may rename it.
        let row = screenFrame(ofRow: .note(target.url.lastPathComponent))
        if target.url.lastPathComponent == editor.note?.url.lastPathComponent {
            // Leaving it saves it and renames it to its first line (or trashes it if empty).
            guard leaveCurrent(), let name = lastNoteName,
                  let left = store.notes.first(where: { $0.url.lastPathComponent == name }) else { return }
            target = left
            lastNoteName = nil
            updatePlaceholder()
        }
        windows.open(target, below: view.window?.frame, from: row)
    }

    @objc private func openWith(_ sender: NSMenuItem) {
        guard let target = menuNote(sender), let app = (sender.representedObject as? [URL])?.last else { return }
        note("Open With \(app.deletingPathExtension().lastPathComponent): \(target.title)")
        flush(target)
        NSWorkspace.shared.open([target.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        note("Show in Finder \(target.title)")
        flush(target)
        NSWorkspace.shared.activateFileViewerSelecting([target.url])
    }

    /// Its latest text, waiting edits included, read aloud.
    @objc private func readNoteAloud(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        note("Read Aloud \(target.title)")
        flush(target)
        guard let text = try? store.library.read(target), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return NSSound.beep()
        }
        ReadAloud.shared.read(text)
    }

    @objc private func stopReading() {
        note("Stop Reading")
        ReadAloud.shared.stop()
    }

    @objc private func copyNote(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        note("Copy \(target.title)")
        flush(target)
        do {
            let text = try store.library.read(target)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } catch {
            Alerts.showError("Couldn’t copy “\(target.title)”", error)
        }
    }

    /// A copy named after its first line ("Groceries 2"), opened here.
    @objc private func duplicateNote(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        note("Duplicate \(target.title)")
        flush(target)
        do {
            let copy = try store.library.create(text: try store.library.read(target), color: target.color)
            store.reload()
            open(copy)
        } catch {
            Alerts.showError("Couldn’t duplicate “\(target.title)”", error)
        }
    }

    @objc private func togglePin(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        note("\(target.isPinned ? "Unpin" : "Pin") \(target.title)")
        pendingMove = Pending(key: .note(target.url.lastPathComponent))
        do {
            try store.library.setPinned(target, !target.isPinned)
            if !target.isPinned { cat.react(.pinned) }
        } catch {
            Alerts.showError("Couldn’t \(target.isPinned ? "unpin" : "pin") “\(target.title)”", error)
        }
        store.reload()
    }

    @objc private func setColor(_ sender: NSMenuItem) {
        guard let target = menuNote(sender), NoteColor.allCases.indices.contains(sender.tag) else { return }
        let color = NoteColor.allCases[sender.tag]
        guard color != target.color else { return }
        note("Color \(target.title) \(color.rawValue)")
        do {
            try store.library.setColor(target, color)
        } catch {
            Alerts.showError("Couldn’t change the color of “\(target.title)”", error)
        }
        store.reload()
    }

    /// ⌘⌫: the selected note goes to the Trash, or the new note is discarded.
    private func deleteSelectedNote() {
        let selected = table.selectedRow
        guard rows.indices.contains(selected) else { return }
        switch rows[selected] {
        case .draft: discardDraft()
        case .note(let target): trash(target)
        }
    }

    @objc private func trashFromMenu(_ sender: NSMenuItem) {
        guard let target = menuNote(sender) else { return }
        trash(target)
    }

    @objc private func discardDraftFromMenu() {
        guard isDraft else { return }
        discardDraft()
    }

    /// The new note, which has no file yet, just goes.
    private func discardDraft() {
        note("new note discarded")
        pendingRemoval = Pending(key: .draft)
        isDraft = false
        editor.clear()  // with nothing waiting to be saved
        reloadList()
        updatePlaceholder()
    }

    private func trash(_ target: Note) {
        note("Move to Trash \(target.title)")
        // Its window saves what it has, then closes, so the Trash gets the
        // latest. If it can't save, it stays open with the text, and the note stays.
        guard windows.closeForTrash(target) else { return note("\(target.title) stays: its window couldn’t save") }
        pendingRemoval = Pending(key: .note(target.url.lastPathComponent))
        leftOff[target.url.lastPathComponent] = nil
        if target.url.lastPathComponent == editor.note?.url.lastPathComponent {
            // Don't save or rename what's about to go: the editor lets go of it unsaved.
            editor.clear()
            lastNoteName = nil
        }
        do {
            try store.library.delete(target)
            cat.react(.trashed)
            Sounds.play(.trashed)
        } catch {
            Alerts.showError("Couldn’t move “\(target.title)” to the Trash", error)
        }
        store.reload()
    }

    private func note(_ message: String) {
        Log.info("Notes: \(message)")
    }
}

// MARK: Editor

extension NotesPanelController: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        editor.textChanged()
        let textView = editor.textView
        // A ticked to-do gets its own reaction (`onTick`).
        if !textView.isTicking {
            cat.typed(caret: textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil))
        }
        if editor.note == nil, !isDraft {
            // Typing with nothing open starts a new note.
            isDraft = true
            reloadList()
        } else {
            refreshCurrentRow()
        }
        updatePlaceholder()
    }
}

// MARK: Right-click menu

extension NotesPanelController: NSMenuDelegate {
    /// Fills the list's menu for the row that was right-clicked.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow
        guard rows.indices.contains(row) else { return }
        fill(menu, for: rows[row])
    }
}

// MARK: List

extension NotesPanelController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: NoteRowView.identifier, owner: nil) as? NoteRowView ?? NoteRowView()
        // The open note's (or new note's) row shows the title as typed so far.
        func typed() -> String? { editor.isBlank ? nil : NoteNaming.title(for: editor.text) }
        switch rows[row] {
        case .draft:
            cell.show(name: nil, title: typed() ?? "New Note", detail: "Not saved yet", glance: NoteGlance(text: editor.text),
                      edited: nil, pinned: false, windowed: false)
        case .note(let note):
            let isOpen = note.url.lastPathComponent == editor.note?.url.lastPathComponent
            cell.show(name: note.url.lastPathComponent, title: isOpen ? (typed() ?? note.title) : note.title,
                      detail: NoteDate.short(note.modified), glance: glance(of: note), edited: note.modified,
                      pinned: note.isPinned, windowed: windows.contains(note))
        }
        return cell
    }

    /// `note`'s peek and to-dos: as typed if it's open, here or in its own
    /// window; otherwise from its file, read once for each version. A note
    /// that's only in iCloud has none: it isn't downloaded for a peek.
    private func glance(of note: Note) -> NoteGlance? {
        let name = note.url.lastPathComponent
        if name == editor.note?.url.lastPathComponent { return NoteGlance(text: editor.text) }
        if let text = windows.text(of: note) { return NoteGlance(text: text) }
        if let known = glances[name], known.modified == note.modified { return known.glance }
        switch CloudStatus.state(of: note.url) {
        case .cloudOnly, .downloading: return nil
        case .local, .downloaded: break
        }
        guard let text = try? store.library.read(note) else { return nil }
        let glance = NoteGlance(text: text)
        glances[name] = (note.modified, glance)
        return glance
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView = NoteSelectionRowView()
        if rows.indices.contains(row) { rowView.color = rows[row].color }
        return rowView
    }

    /// A new note's row glows for a moment after it slides in, whenever its row view is made.
    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        guard let start = glowStart, isDraft, row == 0 else { return }
        let elapsed = CACurrentMediaTime() - start
        guard elapsed < Self.glowLength else { return glowStart = nil }
        (rowView as? NoteSelectionRowView)?.glow(elapsed: elapsed, of: Self.glowLength)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSelectingProgrammatically, rows.indices.contains(table.selectedRow),
              case .note(let selected) = rows[table.selectedRow] else { return }
        guard selected.url.lastPathComponent != editor.note?.url.lastPathComponent else { return }
        note("opened \(selected.title)")
        open(selected)
    }

    // Dragging a note out: its text, plus its .md for Finder.

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard case .note(let dragged) = rows[row] else { return nil }  // a new note has nothing to drag yet
        isDraggingOut = true
        draggedNote = dragged
        if dragged.url.lastPathComponent == editor.note?.url.lastPathComponent { editor.saveNow() }
        let text = (try? store.library.read(dragged)) ?? ""
        note("dragging out \(dragged.title)")
        return DragOut.writer(forNote: dragged.url, text: text)
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                   endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDraggingOut = false
        draggedNote = nil
        if listIsStale {
            listIsStale = false
            refresh()
        }
        if movedInList {
            movedInList = false
            return
        }
        note(operation.isEmpty ? "drag out ended: not taken" : "drag out ended: taken")
        if !operation.isEmpty { onDraggedOut?(screenPoint) }
    }

    // Dragging a note within the list moves it; dropping text from elsewhere
    // onto the list starts a new note with it.

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        if info.draggingSource as? NSTableView === table {
            if let window = tableView.window { cat.watchNote(at: window.convertPoint(toScreen: info.draggingLocation)) }
            guard let landing = landingRow(near: row) else { return [] }
            tableView.setDropRow(landing, dropOperation: .above)
            return .move
        }
        guard info.draggingPasteboard.canReadObject(forClasses: [NSString.self], options: nil) else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)  // the whole list
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if info.draggingSource as? NSTableView === table { return moveDragged(above: row) }
        guard let text = info.draggingPasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        note("text dropped onto the list")
        guard leaveCurrent() else { return false }
        do {
            let created = try store.library.create(text: text)
            store.reload()
            open(created)
            Sounds.play(.newNote)
            return true
        } catch {
            Alerts.showError("Couldn’t create a note from the dropped text", error)
            return false
        }
    }

    /// Where the dragged note can land, above which row: among the notes of
    /// its own group (pinned or not), the nearest place to `row`.
    private func landingRow(near row: Int) -> Int? {
        guard let dragged = draggedNote else { return nil }
        let first = isDraft ? 1 : 0
        let pinnedEnd = first + notes.filter(\.isPinned).count
        let group = dragged.isPinned ? first...pinnedEnd : pinnedEnd...rows.count
        return min(max(row, group.lowerBound), group.upperBound)
    }

    /// The dragged note lands above `row`, and the list keeps that order.
    private func moveDragged(above row: Int) -> Bool {
        guard let dragged = draggedNote else { return false }
        let name = dragged.url.lastPathComponent
        let names = notes.map(\.url.lastPathComponent)
        let order = NotesLibrary.reordered(names, moving: name, above: row - (isDraft ? 1 : 0))
        guard order != names else { return false }
        note("moved \(dragged.title) in the list")
        movedInList = true
        cat.react(.noteMoved)
        pendingMove = Pending(key: .note(name))
        do {
            try store.library.saveOrder(order)
        } catch {
            Alerts.showError("Couldn’t move “\(dragged.title)”", error)
        }
        store.reload()
        return true
    }
}

/// A row in the notes list: title, then when it was last edited and a peek at
/// what's in it, with a pin if it's pinned, a window if it's open in its own,
/// and a ring for its to-dos if it has any.
@MainActor
final class NoteRowView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("NoteRow")
    private let title = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let pin = NSImageView()
    private let windowBadge = NSImageView()
    private lazy var badges = NSStackView(views: [windowBadge, pin])
    private let ring = ToDoRing()
    private var ringSize: NSLayoutConstraint?
    private var ringGaps: [NSLayoutConstraint] = []
    /// The note shown (its file name, or nil for a new one), so a reused row
    /// doesn't animate one note's ring from another's.
    private var shownName: String?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        date.font = .systemFont(ofSize: 10)
        date.lineBreakMode = .byTruncatingTail
        date.maximumNumberOfLines = 1
        date.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let stack = NSStackView(views: [title, date])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        for badge in [pin, windowBadge] {
            badge.contentTintColor = .secondaryLabelColor
            badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        pin.wantsLayer = true
        badges.spacing = 3
        badges.setContentCompressionResistancePriority(.required, for: .horizontal)
        for view in [stack, badges, ring] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        let ringSize = ring.widthAnchor.constraint(equalToConstant: 0)
        self.ringSize = ringSize
        ringGaps = [stack.trailingAnchor.constraint(lessThanOrEqualTo: ring.leadingAnchor),
                    badges.trailingAnchor.constraint(equalTo: ring.leadingAnchor)]
        // The badges sit at the end of the title line; the date and peek can
        // run on under them, up to the ring, which is at the end of the row.
        NSLayoutConstraint.activate(ringGaps + [
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: badges.leadingAnchor, constant: -3),
            badges.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            ring.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            ring.centerYAnchor.constraint(equalTo: centerYAnchor),
            ringSize,
            ring.heightAnchor.constraint(equalTo: ring.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `detail`: the short date (or "Not saved yet"); `edited`: when, in full,
    /// for the tooltip; `name`: the note's file name, nil for a new note.
    func show(name: String?, title text: String, detail: String, glance: NoteGlance?, edited: Date?, pinned: Bool, windowed: Bool) {
        title.font = UIScale.font(12, weight: .semibold)
        title.stringValue = text
        // One line, cut short with "…" (styled text brings its own line breaking).
        let oneLine = NSMutableParagraphStyle()
        oneLine.lineBreakMode = .byTruncatingTail
        let line = NSMutableAttributedString(string: detail, attributes: [
            .font: UIScale.font(10), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: oneLine])
        if let peek = glance?.peek, !peek.isEmpty {
            line.append(NSAttributedString(string: "  " + peek, attributes: [
                .font: UIScale.font(10), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: oneLine]))
        }
        date.attributedStringValue = line
        pin.image = pinned ? NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: UIScale.pt(9), weight: .semibold)) : nil
        pin.isHidden = !pinned
        windowBadge.image = windowed ? NSImage(systemSymbolName: "macwindow", accessibilityDescription: "In its own window")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: UIScale.pt(9), weight: .semibold)) : nil
        windowBadge.isHidden = !windowed

        let todos = glance.flatMap { $0.total > 0 ? (done: $0.done, total: $0.total) : nil }
        ring.show(done: todos?.done ?? 0, of: todos?.total ?? 0, animated: name == shownName)
        ring.isHidden = todos == nil
        ringSize?.constant = todos == nil ? 0 : UIScale.pt(13)
        ringGaps.forEach { $0.constant = todos == nil ? 0 : -4 }
        shownName = name

        let notes = [pinned ? "Pinned" : nil, windowed ? "In its own window" : nil].compactMap { $0 }
        tipDetails = (notes.isEmpty ? [] : [notes.joined(separator: ", ")])
            + (todos.map { [$0.done == $0.total ? "All \($0.total) to-dos done" : "\($0.done) of \($0.total) to-dos done"] } ?? [])
            + (edited.map { ["Edited \(NoteDate.full($0))"] } ?? [])
        needsLayout = true
    }

    /// Just pinned: the pin drops in with a small bounce.
    func dropPin() {
        guard !Motion.isReduced, !pin.isHidden, let layer = pin.layer else { return }
        let drop = CASpringAnimation(keyPath: "transform.translation.y")
        drop.fromValue = 8 * Motion.upward(for: layer)
        drop.toValue = 0
        drop.damping = 9
        drop.stiffness = 300
        drop.duration = drop.settlingDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.12
        layer.add(drop, forKey: "drop")
        layer.add(fade, forKey: "fade")
    }

    /// What hovering adds to the row: what its badges and ring mean, and the full date.
    private var tipDetails: [String] = []

    /// Hovering shows the title too, but only when it's cut short, which is
    /// known once the row is laid out.
    override func layout() {
        super.layout()
        let titleCut = title.intrinsicContentSize.width > title.frame.width + 0.5
        let tip = (titleCut ? [title.stringValue] : []) + tipDetails
        toolTip = tip.isEmpty ? nil : tip.joined(separator: "\n")
    }
}

/// A note's to-dos in its row: a ring that fills as they're ticked, and a
/// check inside once they're all done.
@MainActor
final class ToDoRing: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let check = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for shape in [track, arc, check] {
            shape.fillColor = nil
            shape.lineCap = .round
            shape.lineJoin = .round
            layer?.addSublayer(shape)
        }
        arc.strokeEnd = 0
        check.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// `done` of `total` ticked; easing there from what it showed if `animated`.
    func show(done: Int, of total: Int, animated: Bool) {
        let fraction = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        let allDone = total > 0 && done == total
        Motion.ease(arc, "strokeEnd", to: fraction, duration: 0.25, animated: animated)
        Motion.ease(check, "opacity", to: Float(allDone ? 1 : 0), duration: 0.2, animated: animated)
        setAccessibilityElement(total > 0)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel(allDone ? "All \(total) to-dos done" : "\(done) of \(total) to-dos done")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let width = max(1.5, bounds.width * 0.15)
        let circle = bounds.insetBy(dx: width / 2, dy: width / 2)
        // From the top, clockwise.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: circle.midX, y: circle.midY), radius: circle.width / 2,
                    startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for shape in [track, arc] {
            shape.frame = bounds
            shape.path = path
            shape.lineWidth = width
        }
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: bounds.width * 0.3, y: bounds.height * 0.5))
        mark.addLine(to: CGPoint(x: bounds.width * 0.45, y: bounds.height * 0.35))
        mark.addLine(to: CGPoint(x: bounds.width * 0.71, y: bounds.height * 0.65))
        check.frame = bounds
        check.path = mark
        check.lineWidth = width
        CATransaction.commit()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = NSColor.labelColor.withAlphaComponent(0.15).cgColor
            arc.strokeColor = NSColor.systemGreen.cgColor
            check.strokeColor = NSColor.systemGreen.cgColor
        }
    }
}

/// The selected note is a stronger yellow than the Notes card, whether or not
/// the list has focus.
/// Under the pointer, an unselected row gets a fainter yellow.
/// A note in another color has its row in that, selected or not.
final class NoteSelectionRowView: NSTableRowView {
    var color = NoteColor.yellow {
        didSet { if color != oldValue { needsDisplay = true } }
    }
    var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }
    private var glowLayer: CALayer?

    /// A new note's row: lit a stronger yellow, fading over `length`, `elapsed` into it.
    func glow(elapsed: CFTimeInterval, of length: CFTimeInterval) {
        guard !Motion.isReduced else { return }
        wantsLayer = true
        guard let layer else { return }
        let glow = glowLayer ?? CALayer()
        glowLayer = glow
        glow.cornerRadius = 5
        effectiveAppearance.performAsCurrentDrawingAppearance {
            glow.backgroundColor = NoteTint.color.withAlphaComponent(0.45).cgColor
        }
        if glow.superlayer !== layer { layer.insertSublayer(glow, at: 0) }
        needsLayout = true
        glow.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1 - elapsed / length
        fade.toValue = 0
        fade.duration = length - elapsed
        glow.add(fade, forKey: "glow")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowLayer?.frame = bounds.insetBy(dx: 4, dy: 1)
        CATransaction.commit()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        if color == .yellow { fill(NoteTint.selection) }
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if color != .yellow {
            color.fill(outline, isSelected ? NoteTint.coloredSelection : isHovered ? NoteTint.coloredHover : NoteTint.colored,
                       in: effectiveAppearance)
        } else if isHovered, !isSelected {
            fill(NoteTint.hover)
        }
    }

    private var outline: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 1), xRadius: 5, yRadius: 5)
    }

    private func fill(_ opacity: Opacity) {
        NoteTint.color.withAlphaComponent(opacity.value(in: effectiveAppearance)).setFill()
        outline.fill()
    }

    /// Keeps the title in the normal text color; the default turns it white,
    /// which is unreadable on pale yellow in light mode.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// The notes list: ⌘⌫ deletes, and right-clicking a row shows its menu
/// (rings it, without selecting it); below the rows there's none.
@MainActor
final class NotesTableView: NSTableView {
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51, event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            onDelete?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        row(at: convert(event.locationInWindow, from: nil)) >= 0 ? super.menu(for: event) : nil
    }

    // MARK: Hover

    /// The row under the pointer is lit faintly, as tiles are (StashGridView).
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

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        updateHover()
    }

    /// Reloading makes the rows afresh.
    override func didAdd(_ rowView: NSTableRowView, forRow row: Int) {
        super.didAdd(rowView, forRow: row)
        (rowView as? NoteSelectionRowView)?.isHovered = row == hoveredRow
    }

    /// The row under the pointer, asked afresh: a panel that closed with the
    /// pointer inside never hears it leave.
    private var hoveredRow: Int {
        guard let window, window.isVisible else { return -1 }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return visibleRect.contains(point) ? row(at: point) : -1
    }

    private func updateHover() {
        let hovered = hoveredRow
        enumerateAvailableRowViews { rowView, row in
            (rowView as? NoteSelectionRowView)?.isHovered = row == hovered
        }
    }
}
