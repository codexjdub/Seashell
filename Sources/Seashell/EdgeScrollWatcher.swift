import AppKit
import SeashellCore

/// Watches scrolling with the pointer at the top edge of any screen and reports
/// pull-downs and push-ups as they go (part of the way, the whole way, or
/// stopped short), with the screen they happen on.
@MainActor
final class EdgeScrollWatcher {
    var onUpdate: ((EdgeScrollDetector.Update, NSScreen) -> Void)?

    private var detector = EdgeScrollDetector()
    private var monitors: [Any] = []
    /// Where the gesture under way is.
    private var screen: NSScreen?
    /// While one is partway: notices the wheel going quiet.
    private var quietCheck: Task<Void, Never>?

    /// Every scroll on the Mac wakes Seashell while this is on, so it's on only
    /// when a gesture could do something.
    var isWatching = false {
        didSet {
            guard isWatching != oldValue else { return }
            isWatching ? start() : stop()
        }
    }

    private func start() {
        detector.reset()
        // Global for scrolls over other apps and the menu bar; local for scrolls over Seashell's own windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }) {
            monitors.append(local)
        }
        Log.info(monitors.count == 2 ? "Watching scrolls at the top edge" : "Couldn’t watch scrolling; pulling down won’t open the panel")
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        report(detector.cancel())
        Log.info("Stopped watching scrolls at the top edge")
    }

    private func handle(_ event: NSEvent) {
        // Momentum keeps scrolling after the fingers lift; only the gesture itself counts.
        guard event.momentumPhase.isEmpty, !event.phase.contains(.mayBegin) else { return }
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.containing(point), PanelGeometry.isAtTopEdge(point, screenFrame: screen.frame) else {
            report(detector.cancel())
            return
        }
        let phase: EdgeScrollDetector.Phase =
            event.phase.contains(.began) ? .began
            : event.phase.contains(.ended) || event.phase.contains(.cancelled) ? .ended
            : event.phase.isEmpty ? .none : .changed
        let downward = EdgeScrollDetector.downward(deltaY: event.scrollingDeltaY,
                                                   invertedFromDevice: event.isDirectionInvertedFromDevice)
        guard let update = detector.add(downward: downward, precise: event.hasPreciseScrollingDeltas,
                                        phase: phase, at: event.timestamp) else { return }
        self.screen = screen
        report(update)
        if case .partway = update { watchForQuiet() }
    }

    private func report(_ update: EdgeScrollDetector.Update?) {
        guard let update, let screen else { return }
        onUpdate?(update, screen)
    }

    /// A wheel's clicks (or a trackpad gesture's end) may never come: once
    /// it's been quiet a while, it stops.
    private func watchForQuiet() {
        quietCheck?.cancel()
        quietCheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, detector.isPartway else { return }
                report(detector.tick(at: ProcessInfo.processInfo.systemUptime))
            }
        }
    }
}
