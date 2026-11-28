import AppKit
import SeashellCore

/// A small looping drawing for a tip in the Tips window, in grey and the
/// accent color: the gesture rather than a symbol for it. It runs only while
/// the window is on screen; with Reduce Motion on, it holds a still frame of
/// the moment that matters.
@MainActor
final class TipDrawing: NSView {
    enum Kind {
        case pullDown
        case shake
        case grab
        /// The keys of the shortcut, e.g. ["⌃", "⌥", "S"].
        case shortcut([String])
        case tearOff
        case menuBarDrop
        case services
        case screenshot
    }

    static let size = NSSize(width: 64, height: 44)

    /// Colors, set for the current appearance (see `recolor`).
    private enum Paint {
        case line, ink, paper, accent, soft, white
        var color: NSColor {
            switch self {
            case .line: .tertiaryLabelColor
            case .ink: .secondaryLabelColor
            case .paper: .controlBackgroundColor
            case .accent: .controlAccentColor
            case .soft: .controlAccentColor.withAlphaComponent(0.28)
            case .white: .white
            }
        }
    }

    private let kind: Kind
    /// Everything is drawn in here, y growing downward.
    private let stage = CALayer()
    private var duration: CFTimeInterval = 3
    private var painted: [(layer: CALayer, fill: Paint?, stroke: Paint?)] = []
    private var loops: [(layer: CALayer, animation: CAKeyframeAnimation)] = []
    private var running = false
    private var occlusionObserver: (any NSObjectProtocol)?

    init(_ kind: Kind) {
        self.kind = kind
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        stage.frame = bounds
        stage.isGeometryFlipped = true
        layer?.addSublayer(stage)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.size.width),
            heightAnchor.constraint(equalToConstant: Self.size.height),
        ])
        setAccessibilityElement(false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        build()
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Running

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer = occlusionObserver { NotificationCenter.default.removeObserver(observer) }
        occlusionObserver = nil
        guard let window else { return stop() }
        updateScale()
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.runIfShowing() } }
        runIfShowing()
    }

    private func runIfShowing() {
        let showing = window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false
        if showing, !Motion.isReduced { start() } else { stop() }
    }

    private func start() {
        guard !running else { return }
        running = true
        let now = CACurrentMediaTime()
        for (layer, animation) in loops {
            animation.beginTime = layer.convertTime(now, from: nil)
            layer.add(animation, forKey: animation.keyPath)
        }
    }

    /// Back to the still frame: the layers' own values.
    private func stop() {
        guard running else { return }
        running = false
        for (layer, animation) in loops { layer.removeAnimation(forKey: animation.keyPath ?? "") }
    }

    // MARK: Colors and text sharpness

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    /// Text and the shell drawn sharp on the window's screen.
    private func updateScale() {
        let scale = window?.backingScaleFactor ?? 2
        for (layer, _, _) in painted { layer.contentsScale = scale }
        for mask in painted.compactMap(\.layer.mask) { mask.contentsScale = scale }
    }

    private func recolor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for (layer, fill, stroke) in painted {
                switch layer {
                case let shape as CAShapeLayer:
                    shape.fillColor = fill?.color.cgColor
                    shape.strokeColor = stroke?.color.cgColor
                case let text as CATextLayer:
                    text.foregroundColor = fill?.color.cgColor
                default:
                    layer.backgroundColor = fill?.color.cgColor
                    layer.borderColor = stroke?.color.cgColor
                }
            }
        }
        CATransaction.commit()
    }

    // MARK: Parts

    @discardableResult
    private func add<L: CALayer>(_ layer: L, to parent: CALayer? = nil, fill: Paint? = nil, stroke: Paint? = nil) -> L {
        (parent ?? stage).addSublayer(layer)
        painted.append((layer, fill, stroke))
        return layer
    }

    /// A rounded rectangle, as a layer whose children it can clip.
    @discardableResult
    private func box(_ frame: CGRect, radius: CGFloat = 3, in parent: CALayer? = nil, fill: Paint? = .paper,
                     stroke: Paint? = .line, clips: Bool = false) -> CALayer {
        let box = CALayer()
        box.frame = frame
        box.cornerRadius = radius
        box.borderWidth = stroke == nil ? 0 : 1
        box.masksToBounds = clips
        return add(box, to: parent, fill: fill, stroke: stroke)
    }

    private func shape(_ path: CGPath, frame: CGRect, in parent: CALayer? = nil, fill: Paint?, stroke: Paint?,
                       lineWidth: CGFloat = 1) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.frame = frame
        shape.path = path
        shape.lineWidth = lineWidth
        shape.lineJoin = .round
        return add(shape, to: parent, fill: fill, stroke: stroke)
    }

    private func dot(_ center: CGPoint, radius: CGFloat, in parent: CALayer? = nil, fill: Paint = .ink) -> CAShapeLayer {
        let size = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
        return shape(CGPath(ellipseIn: size, transform: nil),
                     frame: size.offsetBy(dx: center.x - radius, dy: center.y - radius), in: parent, fill: fill, stroke: nil)
    }

    /// A page with a folded corner, 11 × 14, centered on `center`.
    private func file(_ center: CGPoint, in parent: CALayer? = nil) -> CAShapeLayer {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 7, y: 0.5), CGPoint(x: 10.5, y: 4),
                                CGPoint(x: 10.5, y: 13.5), CGPoint(x: 0.5, y: 13.5)])
        path.closeSubpath()
        path.move(to: CGPoint(x: 7, y: 0.5))
        path.addLine(to: CGPoint(x: 7, y: 4))
        path.addLine(to: CGPoint(x: 10.5, y: 4))
        return shape(path, frame: CGRect(x: center.x - 5.5, y: center.y - 7, width: 11, height: 14), in: parent,
                     fill: .paper, stroke: .ink)
    }

    /// An arrow pointer whose tip is at `tip`.
    private func pointer(_ tip: CGPoint, in parent: CALayer? = nil) -> CAShapeLayer {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 10), CGPoint(x: 2.6, y: 7.6), CGPoint(x: 4.4, y: 11.2),
                                CGPoint(x: 5.8, y: 10.5), CGPoint(x: 4.1, y: 7), CGPoint(x: 7.4, y: 7)])
        path.closeSubpath()
        let arrow = shape(path, frame: CGRect(x: tip.x, y: tip.y, width: 8, height: 12), in: parent, fill: .ink, stroke: .paper,
                          lineWidth: 0.8)
        arrow.anchorPoint = .zero
        arrow.position = tip
        return arrow
    }

    private func text(_ string: String, _ frame: CGRect, size: CGFloat, in parent: CALayer? = nil, paint: Paint = .ink) -> CATextLayer {
        let text = CATextLayer()
        text.string = string
        text.font = NSFont.systemFont(ofSize: size, weight: .medium)
        text.fontSize = size
        text.alignmentMode = .center
        text.frame = frame
        return add(text, to: parent, fill: paint)
    }

    /// Seashell's menu bar shell, in `paint`.
    private func shell(_ frame: CGRect, in parent: CALayer? = nil, paint: Paint) -> CALayer {
        let shell = CALayer()
        shell.frame = frame
        let mask = CALayer()
        mask.frame = shell.bounds
        mask.contents = MenuBarIcon.image
        mask.contentsGravity = .resizeAspect
        shell.mask = mask
        return add(shell, to: parent, fill: paint)
    }

    /// A container for parts that move together.
    private func group(_ frame: CGRect, in parent: CALayer? = nil) -> CALayer {
        let group = CALayer()
        group.frame = frame
        (parent ?? stage).addSublayer(group)
        return group
    }

    // MARK: Motion

    /// Loops `keyPath` of `layer` through `values` at `times` (fractions of the
    /// loop), easing between them. When it's not running, the layer holds
    /// `values[still]`.
    private func loop(_ layer: CALayer, _ keyPath: String, _ values: [Any], at times: [Double], still: Int) {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: max(1, values.count - 1))
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        loops.append((layer, animation))
        layer.setValue(values[still], forKeyPath: keyPath)
    }

    private func points(_ list: [(CGFloat, CGFloat)]) -> [NSValue] {
        list.map { NSValue(point: NSPoint(x: $0.0, y: $0.1)) }
    }

    // MARK: The drawings

    private func build() {
        switch kind {
        case .pullDown: buildPullDown()
        case .shake: buildShake()
        case .grab: buildGrab()
        case .shortcut(let keys): buildShortcut(keys)
        case .tearOff: buildTearOff()
        case .menuBarDrop: buildMenuBarDrop()
        case .services: buildServices()
        case .screenshot: buildScreenshot()
        }
        recolor()
    }

    /// Two fingers at the top edge pull; the panel peeks after them, then
    /// slides the rest of the way itself.
    private func buildPullDown() {
        duration = 2.8
        let screen = box(CGRect(x: 4, y: 3, width: 56, height: 38), radius: 4, clips: true)
        let panel = box(CGRect(x: 10, y: 4, width: 36, height: 18), in: screen, fill: .soft, stroke: .accent)
        box(CGRect(x: 0, y: 0, width: 56, height: 4), radius: 0, in: screen, fill: .line, stroke: nil)
        let fingers = group(CGRect(x: 20, y: 5, width: 16, height: 6), in: screen)
        _ = dot(CGPoint(x: 3, y: 3), radius: 3, in: fingers)
        _ = dot(CGPoint(x: 13, y: 3), radius: 3, in: fingers)

        let moves = [0, 0.08, 0.16, 0.5, 0.62, 1.0]
        loop(fingers, "opacity", [0, 0, 1, 1, 0, 0], at: [0, 0.08, 0.16, 0.5, 0.6, 1], still: 3)
        loop(fingers, "position.y", [8, 8, 8, 24, 24, 8], at: moves, still: 3)
        loop(panel, "position.y", [-9, -9, -9, 1, 13, 13, -9, -9], at: [0, 0.08, 0.16, 0.48, 0.58, 0.8, 0.92, 1], still: 4)
    }

    /// A file shaken mid-drag; two shelves pop up, and it drops onto one.
    private func buildShake() {
        duration = 3
        let shelves = [CGPoint(x: 18, y: 11), CGPoint(x: 46, y: 11)].map { center in
            box(CGRect(x: center.x - 11, y: center.y - 7, width: 22, height: 14), fill: .soft, stroke: .accent)
        }
        let dragged = group(CGRect(x: 26, y: 23, width: 14, height: 18))
        _ = file(CGPoint(x: 6, y: 7), in: dragged)
        _ = pointer(CGPoint(x: 8, y: 8), in: dragged)

        loop(dragged, "position", points([(33, 32), (26, 32), (40, 32), (26, 32), (40, 32), (26, 32), (33, 32), (33, 32),
                                          (19, 13), (19, 13), (33, 32), (33, 32)]),
             at: [0, 0.06, 0.12, 0.18, 0.24, 0.30, 0.36, 0.55, 0.75, 0.86, 0.87, 1], still: 7)
        loop(dragged, "transform.scale", [1, 1, 0.55, 0.55, 1], at: [0, 0.55, 0.78, 0.87, 1], still: 0)
        loop(dragged, "opacity", [1, 1, 0, 0, 1], at: [0, 0.74, 0.82, 0.88, 1], still: 0)
        for (index, shelf) in shelves.enumerated() {
            let start = 0.38 + Double(index) * 0.05
            let times = [0, start, start + 0.08, start + 0.14, 0.88, 0.94, 1]
            loop(shelf, "transform.scale", [0.2, 0.2, 1.12, 1, 1, 0.2, 0.2], at: times, still: 3)
            loop(shelf, "opacity", [0, 0, 1, 1, 1, 0, 0], at: times, still: 3)
        }
    }

    /// ⌥ held and the pointer shaken: the latest tiles fan out from it.
    private func buildGrab() {
        duration = 3
        let key = box(CGRect(x: 3, y: 26, width: 16, height: 14))
        let pressed = box(key.bounds, in: key, fill: .soft, stroke: nil)
        _ = text("⌥", CGRect(x: 0, y: 0.5, width: 16, height: 13), size: 10, in: key)
        let tip = CGPoint(x: 40, y: 30)
        let targets: [(CGFloat, CGFloat)] = [(26, 11), (36, 7), (46, 7), (56, 11)]
        let tiles = targets.map { _ in box(CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10), radius: 2.5, fill: .soft, stroke: .accent) }
        let arrow = pointer(tip)

        loop(pressed, "opacity", [0, 0, 1, 1, 0, 0], at: [0, 0.04, 0.08, 0.5, 0.56, 1], still: 2)
        loop(arrow, "position.x", [40, 40, 34, 46, 34, 46, 40, 40], at: [0, 0.1, 0.16, 0.22, 0.28, 0.34, 0.4, 1], still: 0)
        for (index, (tile, target)) in zip(tiles, targets).enumerated() {
            let start = 0.44 + Double(index) * 0.04
            let times = [0, start, start + 0.14, 0.84, 0.94, 1]
            loop(tile, "position", points([(tip.x, tip.y), (tip.x, tip.y), target, target, (tip.x, tip.y), (tip.x, tip.y)]),
                 at: times, still: 2)
            loop(tile, "opacity", [0, 0, 1, 1, 0, 0], at: times, still: 2)
            loop(tile, "transform.scale", [0.3, 0.3, 1, 1, 0.3, 0.3], at: times, still: 2)
        }
    }

    /// The shortcut's keys go down one by one, and the panel drops.
    private func buildShortcut(_ keys: [String]) {
        duration = 2.8
        let screen = box(CGRect(x: 12, y: 2, width: 40, height: 20), clips: true)
        let panel = box(CGRect(x: 8, y: 1, width: 24, height: 10), in: screen, fill: .soft, stroke: .accent)
        let width: CGFloat = keys.count > 3 ? 13 : 14, gap: CGFloat = keys.count > 3 ? 2 : 3
        let row = CGFloat(keys.count) * width + CGFloat(keys.count - 1) * gap
        var last = 0.0
        for (index, symbol) in keys.enumerated() {
            let key = box(CGRect(x: (Self.size.width - row) / 2 + CGFloat(index) * (width + gap), y: 27, width: width, height: 14))
            let pressed = box(key.bounds, in: key, fill: .soft, stroke: nil)
            _ = text(symbol, CGRect(x: 0, y: 0.5, width: width, height: 13), size: 9.5, in: key)
            let down = 0.1 + Double(index) * 0.1
            last = down
            let times = [0, down, down + 0.04, 0.6, 0.66, 1]
            loop(pressed, "opacity", [0, 0, 1, 1, 0, 0], at: times, still: 2)
            loop(key, "transform.scale", [1, 1, 0.9, 0.9, 1, 1], at: times, still: 2)
        }
        loop(panel, "position.y", [-6, -6, 6, 6, -6, -6], at: [0, last + 0.02, last + 0.14, 0.85, 0.95, 1], still: 2)
    }

    /// A shelf's tab pulled out of the panel becomes a window of its own.
    private func buildTearOff() {
        duration = 3
        box(CGRect(x: 3, y: 4, width: 40, height: 28))
        box(CGRect(x: 7, y: 8, width: 12, height: 5), radius: 2, fill: .line, stroke: nil)
        let tab = box(CGRect(x: 21, y: 8, width: 12, height: 5), radius: 2, fill: .accent, stroke: nil)
        for index in 0..<3 {
            box(CGRect(x: 8 + CGFloat(index) * 11, y: 17, width: 8, height: 8), radius: 2, fill: .line, stroke: nil)
        }
        let carried = group(CGRect(x: 16, y: 2, width: 24, height: 19))
        let window = box(CGRect(x: 0, y: 0, width: 22, height: 16), in: carried, fill: .soft, stroke: .accent)
        _ = pointer(CGPoint(x: 13, y: 9), in: carried)

        loop(carried, "position", points([(28, 12), (28, 12), (49, 31), (49, 31), (49, 31), (28, 12)]),
             at: [0, 0.14, 0.5, 0.82, 0.9, 1], still: 3)
        loop(carried, "opacity", [0, 1, 1, 1, 0, 0], at: [0, 0.1, 0.5, 0.82, 0.9, 1], still: 2)
        loop(window, "transform.scale", [0.5, 0.5, 1, 1, 0.5], at: [0, 0.14, 0.5, 0.9, 1], still: 2)
        loop(tab, "opacity", [1, 1, 0, 0, 1], at: [0, 0.14, 0.17, 0.9, 1], still: 2)
    }

    /// A file dropped on the shell in the menu bar, which bounces as it catches it.
    private func buildMenuBarDrop() {
        duration = 2.8
        box(CGRect(x: 2, y: 2, width: 60, height: 10), radius: 2, fill: .line, stroke: nil)
        box(CGRect(x: 7, y: 6, width: 10, height: 2), radius: 1, fill: .ink, stroke: nil)
        box(CGRect(x: 21, y: 6, width: 7, height: 2), radius: 1, fill: .ink, stroke: nil)
        let catcher = group(CGRect(x: 43, y: 2.5, width: 9, height: 9))
        _ = shell(catcher.bounds, in: catcher, paint: .ink)
        let caught = shell(catcher.bounds, in: catcher, paint: .accent)
        let carried = group(CGRect(x: 0, y: 0, width: 14, height: 18))
        _ = file(CGPoint(x: 6, y: 7), in: carried)
        _ = pointer(CGPoint(x: 8, y: 8), in: carried)

        loop(carried, "position", points([(15, 33), (15, 33), (47, 13), (47, 13), (15, 33), (15, 33)]),
             at: [0, 0.08, 0.5, 0.8, 0.86, 1], still: 2)
        loop(carried, "transform.scale", [1, 1, 1, 0.3, 0.3, 1], at: [0, 0.08, 0.5, 0.6, 0.86, 1], still: 2)
        loop(carried, "opacity", [0, 1, 1, 0, 0, 0], at: [0, 0.08, 0.5, 0.6, 0.86, 1], still: 2)
        loop(catcher, "transform.scale", [1, 1, 1.3, 1, 1], at: [0, 0.56, 0.64, 0.74, 1], still: 0)
        loop(caught, "opacity", [0, 0, 1, 1, 0, 0], at: [0, 0.56, 0.6, 0.72, 0.84, 1], still: 3)
    }

    /// Right-click a file, Services ▸ Stash in Seashell, and off it goes to the shell.
    private func buildServices() {
        duration = 3.2
        let page = file(CGPoint(x: 12, y: 15))
        let menu = box(CGRect(x: 22, y: 3, width: 30, height: 31))
        menu.anchorPoint = .zero
        menu.position = CGPoint(x: 22, y: 3)
        let rows: [CGFloat] = [5, 12, 19, 26]
        let highlight = box(CGRect(x: 2, y: rows[0] - 2.5, width: 26, height: 7), radius: 2, in: menu, fill: .accent, stroke: nil)
        for y in rows { box(CGRect(x: 5, y: y, width: 20, height: 2), radius: 1, in: menu, fill: .ink, stroke: nil) }
        let target = shell(CGRect(x: 54, y: 34, width: 8, height: 8), paint: .ink)
        let lit = shell(target.frame, paint: .accent)
        _ = pointer(CGPoint(x: 16, y: 20))

        let menuTimes = [0, 0.1, 0.18, 0.62, 0.68, 1]
        loop(menu, "opacity", [0, 0, 1, 1, 0, 0], at: menuTimes, still: 2)
        loop(menu, "transform.scale", [0.6, 0.6, 1, 1, 1, 0.6], at: menuTimes, still: 2)
        loop(highlight, "position.y", [rows[0] + 1, rows[0] + 1, rows[1] + 1, rows[2] + 1, rows[2] + 1],
             at: [0, 0.26, 0.36, 0.46, 1], still: 3)
        loop(page, "position", points([(12, 15), (12, 15), (58, 38), (58, 38), (12, 15), (12, 15)]),
             at: [0, 0.66, 0.84, 0.86, 0.87, 1], still: 0)
        loop(page, "transform.scale", [1, 1, 0.35, 0.35, 1, 1], at: [0, 0.66, 0.84, 0.86, 0.87, 1], still: 0)
        loop(page, "opacity", [1, 1, 1, 0, 0, 1], at: [0, 0.66, 0.84, 0.86, 0.9, 1], still: 0)
        loop(lit, "opacity", [0, 0, 1, 0, 0], at: [0, 0.83, 0.87, 0.97, 1], still: 0)
    }

    /// ⇧⌘5: a selection drawn, a flash, and the shot lands in Main.
    private func buildScreenshot() {
        duration = 3.2
        let screen = box(CGRect(x: 4, y: 3, width: 56, height: 38), radius: 4, clips: true)
        box(CGRect(x: 6, y: 6, width: 30, height: 2), radius: 1, in: screen, fill: .line, stroke: nil)
        box(CGRect(x: 6, y: 11, width: 22, height: 2), radius: 1, in: screen, fill: .line, stroke: nil)
        _ = text("⇧⌘5", CGRect(x: 3, y: 26, width: 22, height: 11), size: 8, in: screen)
        let tray = box(CGRect(x: 38, y: 28, width: 15, height: 7), radius: 2, in: screen, fill: nil, stroke: .accent)
        tray.borderWidth = 1.2

        let small = CGPath(rect: CGRect(x: 14, y: 8, width: 2, height: 2), transform: nil)
        let whole = CGPath(rect: CGRect(x: 14, y: 8, width: 26, height: 15), transform: nil)
        let selection = shape(whole, frame: screen.bounds, in: screen, fill: nil, stroke: .accent)
        selection.lineDashPattern = [3, 2]
        let flash = box(CGRect(x: 14, y: 8, width: 26, height: 15), radius: 0, in: screen, fill: .white, stroke: nil)
        let shot = box(CGRect(x: 21, y: 11, width: 12, height: 9), radius: 1.5, in: screen, fill: .soft, stroke: .accent)

        loop(selection, "path", [small, small, whole, whole, whole, small], at: [0, 0.08, 0.38, 0.6, 0.64, 1], still: 2)
        loop(selection, "opacity", [0, 1, 1, 1, 0, 0], at: [0, 0.08, 0.38, 0.6, 0.64, 1], still: 2)
        loop(flash, "opacity", [0, 0, 0.85, 0, 0], at: [0, 0.6, 0.63, 0.74, 1], still: 0)
        loop(shot, "position", points([(27, 15.5), (27, 15.5), (27, 15.5), (45.5, 31.5), (45.5, 31.5), (27, 15.5)]),
             at: [0, 0.62, 0.66, 0.84, 0.94, 1], still: 3)
        loop(shot, "transform.scale", [1, 1, 1, 0.5, 0.5, 1], at: [0, 0.62, 0.66, 0.84, 0.94, 1], still: 3)
        loop(shot, "opacity", [0, 0, 1, 1, 0, 0], at: [0, 0.62, 0.66, 0.84, 0.94, 1], still: 3)
    }
}
