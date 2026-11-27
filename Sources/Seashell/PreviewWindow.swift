import AppKit
import Quartz
import SeashellCore

/// Seashell's own preview window, below the pull-down panel. It uses the same
/// Quick Look view as Finder, but unlike the system Quick Look window it never
/// needs Seashell to be the active app: the panel keeps the keyboard, so Space,
/// Esc and the arrows always reach Seashell.
@MainActor
final class PreviewWindow {
    private(set) var isShowing = false
    /// What it shows.
    private(set) var url: URL?
    /// Counts showings, so a close still fading doesn't hide a preview shown again.
    private var showings = 0
    private lazy var window = makeWindow()
    private lazy var previewView: QLPreviewView? = QLPreviewView(frame: .zero, style: .normal)
    private let title = NSTextField(labelWithString: "")

    /// Below `owner`, just above its level, and on every Space only if it is:
    /// an unpinned window's preview stays on its Space with it. It grows out
    /// of `tile` (on screen) if given, unless Reduce Motion is on.
    func show(_ url: URL, below owner: NSWindow, in visibleFrame: NSRect, from tile: NSRect? = nil) {
        showings += 1
        window.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
        window.collectionBehavior = owner.collectionBehavior.contains(.canJoinAllSpaces)
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .transient] : [.fullScreenAuxiliary, .transient]
        title.font = UIScale.font(12, weight: .semibold)
        let frame = PanelGeometry.previewFrame(below: owner.frame, in: visibleFrame)
        update(url)
        isShowing = true
        guard let tile, !Motion.isReduced else {
            window.setFrame(frame, display: false)
            window.alphaValue = 1
            window.orderFront(nil)
            return
        }
        window.setFrame(tile, display: false)
        window.alphaValue = 0
        window.orderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            window.animator().setFrame(frame, display: true)
            window.animator().alphaValue = 1
        }
    }

    /// Follows the selection while open.
    func update(_ url: URL) {
        self.url = url
        title.stringValue = url.lastPathComponent
        previewView?.previewItem = url as NSURL
    }

    /// Goes at once.
    func hide() {
        guard isShowing else { return }
        isShowing = false
        showings += 1
        window.orderOut(nil)
        clear()
    }

    /// Closed with Space or Esc: it shrinks back into `tile` (on screen), or
    /// fades if that's gone. At once with Reduce Motion on.
    func close(into tile: NSRect?) {
        guard isShowing else { return }
        guard !Motion.isReduced else { return hide() }
        isShowing = false
        let showing = showings
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = tile == nil ? 0.15 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            if let tile { window.animator().setFrame(tile, display: true) }
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.showings == showing else { return }  // shown again meanwhile
                self.window.orderOut(nil)
                self.window.alphaValue = 1
                self.clear()
            }
        })
    }

    private func clear() {
        url = nil
        previewView?.previewItem = nil
    }

    private func makeWindow() -> NSPanel {
        // Never key: the pull-down panel keeps the keyboard.
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: PanelGeometry.previewMaxSize),
                             styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true

        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.alignment = .center

        var subviews: [NSView] = [title]
        if let previewView {
            previewView.shouldCloseWithWindow = false
            subviews.append(previewView)
        } else {
            Log.error("Couldn’t create a Quick Look view; previews will be blank")
        }
        for subview in subviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(subview)
        }
        var constraints = [
            title.topAnchor.constraint(equalTo: background.topAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
            title.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
        ]
        if let previewView {
            constraints += [
                previewView.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
                previewView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 10),
                previewView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -10),
                previewView.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -10),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        window.contentView = background
        return window
    }
}
