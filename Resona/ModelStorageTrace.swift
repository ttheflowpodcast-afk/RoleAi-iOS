import Foundation

/// Aggregate sandbox metadata only. Operations can overlap (e.g. a timed-out
/// load can finish after a speech job); their deltas must never be summed.
final class ModelStorageTrace: @unchecked Sendable {
    static let shared = ModelStorageTrace()
    enum Area: Int, CaseIterable, Sendable {
        case speech, music, cache, temporary, projects, renders, other
    }
    struct Snapshot: Sendable {
        let sizes: [Area: Int64]
        let free: Int64?
        func change(from earlier: Self, in area: Area) -> Int64? {
            guard let before = earlier.sizes[area], let after = sizes[area] else { return nil }
            return after - before
        }
        var total: Int64? {
            sizes.count == Area.allCases.count ? sizes.values.reduce(0, +) : nil
        }
        var scratch: Int64? {
            guard let caches = sizes[.cache], let temporary = sizes[.temporary] else { return nil }
            return caches + temporary
        }
    }
    enum Outcome: Sendable { case reused, completed, failed, cancelled, blocked }
    struct Entry: Identifiable, Sendable {
        let id = UUID()
        let date = Date()
        let stage: String
        let outcome: Outcome
        let before: Snapshot?
        let after: Snapshot?
        var summary = false
    }
    private let lock = NSLock()
    private let support: URL
    private let folders: [Area: URL]
    private let preferences: UserDefaults
    private var history = [Entry]()
    private static let alertKey = "ModelStorage.Growth.v1"
    static let threshold: Int64 = 512 * 1_048_576
    private static let rebuildKey = "ModelStorage.Rebuilds.v1"
    private var rebuilds: [String: Int]
    private var alerts: [String: Int64]
    var entries: [Entry] { lock.withLock { history } }
    var paused: [String] { lock.withLock { alerts.filter { $0.value < 0 }.keys.sorted() } }

    init(support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0], cache: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0],
         temporary: URL = FileManager.default.temporaryDirectory, preferences: UserDefaults = .standard) {
        self.support = support
        self.preferences = preferences
        rebuilds = preferences.dictionary(forKey: Self.rebuildKey) as? [String: Int] ?? [:]
        alerts = (preferences.dictionary(forKey: Self.alertKey) as? [String: NSNumber] ?? [:]).mapValues(\.int64Value)
        folders = [
            .speech: support.appendingPathComponent("SpeechModels"),
            .music: support.appendingPathComponent("ACE-SFT"),
            .cache: cache, .temporary: temporary,
            .projects: support.appendingPathComponent("Dubbing"),
            .renders: support.appendingPathComponent("StudioRenders-v1")
        ]
    }

    // Called by workers, never from the view or a prediction loop.
    func snapshot() -> Snapshot {
        var sizes = folders.compactMapValues { try? StorageBudget.bytes(in: $0) }
        let fm = FileManager.default
        if !fm.fileExists(atPath: support.path) { sizes[.other] = 0 }
        else if let children = try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) {
            let known = Set(folders.values.map { $0.standardizedFileURL.path })
            sizes[.other] = try? children.reduce(Int64(0)) { sum, child in
                if known.contains(child.standardizedFileURL.path) { return sum }
                return sum + (try StorageBudget.bytes(in: child))
            }
        }
        return Snapshot(sizes: sizes, free: folders[.temporary].flatMap { StorageBudget.free(at: $0) })
    }

    func resume(_ stage: String) {
        lock.withLock {
            alerts.removeValue(forKey: stage)
            rebuilds.removeValue(forKey: stage)
            preferences.set(rebuilds, forKey: Self.rebuildKey)
            preferences.set(alerts, forKey: Self.alertKey)
        }
    }

    /// Guard both cumulative growth and repeated rebuilding after purges.
    /// Write counters only on a large increase. Warm handles remain usable.
    func observe(_ stage: String, before: Snapshot, after: Snapshot, failed: Bool = false) {
        guard let start = before.scratch, let end = after.scratch,
              end - start >= Self.threshold else { return }
        lock.withLock {
            let previous = alerts[stage]
            guard (previous ?? 0) >= 0 else { return }
            let repeats = min(3, max(0, rebuilds[stage] ?? (previous == nil ? 0 : 1))) + 1
            rebuilds[stage] = repeats
            let cumulative = previous.map { end - $0 >= Self.threshold } ?? false
            alerts[stage] = failed || cumulative || repeats >= 3 ? -1 : (previous ?? end)
            preferences.set(rebuilds, forKey: Self.rebuildKey)
            preferences.set(alerts, forKey: Self.alertKey)
        }
    }

    private func append(_ entry: Entry) {
        lock.withLock {
            history.insert(entry, at: 0)
            if history.count > 48 { history.removeLast() }
        }
    }

    func reuse(_ stage: String) {
        append(Entry(stage: stage, outcome: .reused, before: nil, after: nil))
    }

    func finish(_ stage: String, from start: Snapshot, outcome: Outcome, cold: Bool = false) {
        let end = snapshot()
        if cold { observe(stage, before: start, after: end, failed: outcome == .failed) }
        append(Entry(stage: stage, outcome: outcome, before: start, after: end, summary: !cold))
    }

    /// SwiftUI translation sessions must stay on their originating actor.
    /// Only the metadata scan travels to a background worker.
    func beginSystemJob() async -> Snapshot {
        await Task.detached(priority: .utility) { [self] in snapshot() }.value
    }

    func endSystemJob(_ stage: String, from start: Snapshot, completed: Bool) {
        let outcome: Outcome = Task.isCancelled ? .cancelled : (completed ? .completed : .failed)
        Task.detached(priority: .utility) { [self] in
            finish(stage, from: start, outcome: outcome)
        }
    }

    func finishJob(_ stage: String, from start: Snapshot, completed: Bool) {
        if Task.isCancelled {
            Task.detached(priority: .utility) { [self] in
                finish(stage, from: start, outcome: .cancelled)
            }
        } else {
            finish(stage, from: start, outcome: completed ? .completed : .failed)
        }
    }

    func beginColdOpen(_ stage: String, minimumFree: Int64 = StorageBudget.reserve) throws -> Snapshot {
        if paused.contains(stage) {
            throw ModelStoragePause(stage: stage)
        }
        let start = snapshot()
        if let free = start.free, free < minimumFree {
            append(Entry(stage: stage, outcome: .blocked, before: start, after: start))
            throw ModelStoragePause(stage: stage, required: minimumFree, available: free)
        }
        return start
    }

    func open<T>(_ stage: String, minimumFree: Int64 = StorageBudget.reserve, _ operation: () throws -> T) throws -> T {
        let start = try beginColdOpen(stage, minimumFree: minimumFree)
        do {
            let value = try operation()
            finish(stage, from: start, outcome: .completed, cold: true)
            return value
        } catch is CancellationError {
            finish(stage, from: start, outcome: .cancelled, cold: true)
            throw CancellationError()
        } catch {
            finish(stage, from: start, outcome: .failed, cold: true)
            if paused.contains(stage) { throw ModelStoragePause(stage: stage) }
            throw error
        }
    }
}

struct ModelStoragePause: LocalizedError, Sendable {
    let stage: String
    var required: Int64?
    var available: Int64?
    var errorDescription: String? {
        if let required, let available {
            let needed = required.formatted(.byteCount(style: .file))
            let free = available.formatted(.byteCount(style: .file))
            return stage + " · Free now " + free + " · Required " + needed +
                " · المساحة الفارغة الآن " + free + " · المطلوب " + needed + " · توقف الفتح قبل تحميل المكوّن"
        }
        return stage + " · Large cache increase. Review Settings → Storage before retrying. · زاد التخزين المؤقت بشكل كبير. راجع الإعدادات ← مساحة التخزين قبل إعادة المحاولة."
    }
}
