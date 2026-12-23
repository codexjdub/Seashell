import AppKit

/// The Settings window's pages, in the sidebar's order.
enum SettingsPage: Int, CaseIterable {
    case general, opening, shelves, notes

    var title: String {
        switch self {
        case .general: "General"
        case .opening: "Opening"
        case .shelves: "Shelves"
        case .notes: "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .opening: "rectangle.topthird.inset.filled"
        case .shelves: "tray.full"
        case .notes: "note.text"
        }
    }
}

/// The list of pages down the Settings window's left side. One is always
/// chosen; the arrow keys move between them.
@MainActor
final class SettingsSidebar: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    static let width: CGFloat = 160

    let table = NSTableView()
    var onChoose: ((SettingsPage) -> Void)?

    override func loadView() {
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("page")))
        table.headerView = nil
        table.style = .sourceList
        table.rowSizeStyle = .default
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Pages")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        view = scroll
    }

    func select(_ page: SettingsPage) {
        table.selectRowIndexes([page.rawValue], byExtendingSelection: false)
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { SettingsPage.allCases.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let page = SettingsPage(rawValue: row) else { return nil }
        let cell = NSTableCellView()
        // The cell's own image and text: macOS sizes and colors them to suit.
        let image = NSImageView(image: NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)!)
        let label = NSTextField(labelWithString: page.title)
        cell.imageView = image
        cell.textField = label
        for view in [image, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            // Centered on one line down the list: the symbols differ in width.
            image.centerXAnchor.constraint(equalTo: cell.leadingAnchor, constant: 12),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 28),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let page = SettingsPage(rawValue: table.selectedRow) else { return }
        onChoose?(page)
    }
}
