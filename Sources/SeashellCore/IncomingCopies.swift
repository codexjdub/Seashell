import Foundation
import Observation
import Synchronization

/// A file or folder on its way into a shelf, as `FileMover` reports it.
public struct IncomingCopy: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// The shelf it's going into, by name.
    public let shelf: String
    /// Its name there.
    public let name: String
    public let source: URL
    /// Bytes in all, and copied so far, as `FileSize` counts them.
    public var total: Int64
    public var copied: Int64 = 0
    /// Copied and in place; it stays a moment, until its item shows (see `IncomingCopies`).
    public var isDone = false

    public init(id: UUID = UUID(), shelf: String, name: String, source: URL, total: Int64) {
        self.id = id
        self.shelf = shelf
        self.name = name
        self.source = source
        self.total = total
    }

    /// How far along it is, 0 to 1.
    public var fraction: Double {
        isDone ? 1 : total > 0 ? min(1, max(0, Double(copied) / Double(total))) : 0
    }
}

/// What `FileMover` says about a slow copy: only one still going after a
/// moment starts, so quick ones never show.
public enum CopyEvent: Equatable, Sendable {
    case started(IncomingCopy)
    case progressed(UUID, copied: Int64)
    /// Copied, checked and in place (`landed`), or given up.
    case finished(UUID, landed: Bool)
}

/// Files and folders still copying into a shelf after half a second (from
/// another disk or a server), for their tiles and the menu bar icon to show
/// how far along they are. `FileMover` tells it, through `report`.
@MainActor @Observable
public final class IncomingCopies {
    public static let shared = IncomingCopies()

    /// Newest first.
    public private(set) var copies: [IncomingCopy] = []
    /// How long one that's done stays, in case its item takes a moment to show.
    @ObservationIgnored public var linger: Duration = .seconds(3)

    public init() {}

    /// Those going into the shelf called `shelf`, newest first.
    public func copies(into shelf: String) -> [IncomingCopy] {
        copies.filter { $0.shelf == shelf }
    }

    /// How far along everything still copying is, all together; nil when nothing is.
    public var fraction: Double? {
        let going = copies.filter { !$0.isDone }
        guard !going.isEmpty else { return nil }
        let total = going.reduce(Int64(0)) { $0 + $1.total }
        let copied = going.reduce(Int64(0)) { $0 + min($1.copied, $1.total) }
        return total > 0 ? Double(copied) / Double(total) : 0
    }

    public func apply(_ event: CopyEvent) {
        switch event {
        case .started(let copy):
            copies.insert(copy, at: 0)
        case .progressed(let id, let copied):
            guard let index = copies.firstIndex(where: { $0.id == id }) else { return }
            copies[index].copied = copied
        case .finished(let id, let landed):
            guard let index = copies.firstIndex(where: { $0.id == id }) else { return }
            guard landed else {
                copies.remove(at: index)
                return
            }
            copies[index].isDone = true
            copies[index].copied = copies[index].total
            let linger = linger
            Task { [weak self] in
                try? await Task.sleep(for: linger)
                self?.copies.removeAll { $0.id == id }
            }
        }
    }

    /// For `FileMover`: hands what it says to the main thread, in order.
    public nonisolated var report: FileMover.CopyProgress {
        { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.apply(event) } }
        }
    }
}

/// Watches a copy into a shelf while it runs: says nothing of one done
/// within `after` seconds, then how far along it is every `every`, from the
/// size of the copy so far. A copy's file grows as it's written (the space
/// for it is set aside at the start, but its size isn't).
struct CopyWatch: Sendable {
    var after: TimeInterval = 0.5
    var every: TimeInterval = 0.25

    /// Runs `copy`, which copies `source` to `staging` and moves it into place
    /// as `name` in `shelf`. `total`: the source's size if it was just taken.
    func run(_ source: URL, to staging: URL, as name: String, in shelf: URL, total: Int64?,
             report: @escaping FileMover.CopyProgress, _ copy: () throws -> Void) throws {
        let watch = Watch(IncomingCopy(shelf: shelf.lastPathComponent, name: name, source: source, total: total ?? 0),
                          measuresTotal: total == nil, staging: staging, every: every, report: report)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + after) { watch.begin() }
        do {
            try copy()
            watch.end(landed: true)
        } catch {
            watch.end(landed: false)
            throw error
        }
    }
}

/// One copy being watched. What it reports goes out under the lock, so
/// `started` comes before anything else and `finished` last, or nothing at all.
private final class Watch: Sendable {
    private enum State { case waiting, shown, over }
    private let state = Mutex(State.waiting)
    private let copy: IncomingCopy
    private let measuresTotal: Bool
    private let staging: URL
    private let every: TimeInterval
    private let report: FileMover.CopyProgress

    init(_ copy: IncomingCopy, measuresTotal: Bool, staging: URL, every: TimeInterval, report: @escaping FileMover.CopyProgress) {
        self.copy = copy
        self.measuresTotal = measuresTotal
        self.staging = staging
        self.every = every
        self.report = report
    }

    func begin() {
        guard state.withLock({ $0 == .waiting }) else { return }
        var copy = copy
        if measuresTotal { copy.total = Self.size(of: copy.source) ?? 0 }
        let shown = state.withLock { state in
            guard state == .waiting else { return false }
            state = .shown
            report(.started(copy))
            return true
        }
        if shown { poll() }
    }

    private func poll() {
        guard state.withLock({ $0 == .shown }) else { return }
        // Gone once it's moved into place, just before the end.
        if let copied = Self.size(of: staging) {
            state.withLock { state in
                if state == .shown { report(.progressed(copy.id, copied: copied)) }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + every) { self.poll() }
    }

    func end(landed: Bool) {
        state.withLock { state in
            if state == .shown { report(.finished(copy.id, landed: landed)) }
            state = .over
        }
    }

    /// Read afresh: a URL keeps the sizes it read before.
    private static func size(of url: URL) -> Int64? {
        try? FileSize.measure(URL(filePath: url.path(percentEncoded: false))).bytes
    }
}
