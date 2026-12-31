import Foundation

enum DubLoadError: LocalizedError, Sendable {
    case busy(String)
    case failed(String, String)
    case expired(String, Int64)

    var errorDescription: String? {
        switch self {
        case .busy(let name): return name + " · Core ML is finishing an earlier load. Retry after it finishes. · ما زال النظام يجهّز النموذج السابق. أعد المحاولة بعد انتهائه."
        case .failed(let name, let detail): return name + " · " + detail
        case .expired(let name, let seconds): return name + " · Load timed out (\(seconds)s) · انتهت مهلة تحميل المكوّن"
        }
    }
}

/// A timed-out native load must not retain the editor, the transcription lease,
/// the other model components or a reference to a live WhisperKit instance.
/// Only the worker opening the file can release this slot.
final class DubModelGate: @unchecked Sendable {
    static let shared = DubModelGate()
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "org.resona.speech.open", qos: .userInitiated)
    private var active: String?
    var current: String? { lock.withLock { active } }

    // A brief grace period lets an open left behind by Stop finish. This never
    // queues another load and never resets the parent inactivity deadline.
    func waitUntilIdle(limit: Duration) async throws {
        let deadline = ContinuousClock.now + limit
        while let name = current {
            try Task.checkCancellation()
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { throw DubLoadError.busy(name) }
            try await Task.sleep(for: min(remaining, .milliseconds(200)))
        }
        try Task.checkCancellation()
    }

    // DubDownloads serializes prediction. The gate serializes both lookup and
    // creation, including native work that outlives its original waiter.
    func component<Value: Sendable>(_ label: String, key: String, slot: DubWarmSlot<Value>?,
                                    limit: Duration, trace: ModelStorageTrace = .shared,
                                    minimumFree: Int64 = StorageBudget.reserve,
                                    retain: @escaping @Sendable (Value) -> Bool,
                                    create: @escaping @Sendable () throws -> Value) async throws -> Value {
        let stage = label + " · " + key
        return try await open(label, limit: limit) {
            let lease = slot?.take(key)
            if let value = lease?.value, let lease {
                slot?.store(value, key: key, ticket: lease.ticket)
                trace.reuse(stage)
                return value
            }
            let value = try trace.open(stage, minimumFree: minimumFree, create)
            // Publish before releasing the gate even when the UI timed out.
            // A memory warning or model replacement invalidates this ticket.
            if let lease, retain(value) { slot?.store(value, key: key, ticket: lease.ticket) }
            return value
        }
    }

    func open<Value: Sendable>(_ name: String, limit: Duration,
                               operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        do {
            return try await DubRun<Value>.perform(timeout: limit, report: { _ in }) { [self] _ in
                try Task.checkCancellation()
                try lock.withLock {
                    if let active { throw DubLoadError.busy(active) }
                    active = name
                }
                return try await withCheckedThrowingContinuation { continuation in
                    queue.async { [self] in
                        let result = Result { try operation() }
                        lock.withLock { active = nil }
                        switch result {
                        case .success(let value): continuation.resume(returning: value)
                        case .failure(let pause as ModelStoragePause):
                            continuation.resume(throwing: pause)
                        case .failure(let error):
                            continuation.resume(throwing: DubLoadError.failed(name, error.localizedDescription))
                        }
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            if let pause = error as? ModelStoragePause { throw pause }
            if let failure = error as? DubLoadError { throw failure }
            if error is CancellationError { throw error }
            throw DubLoadError.expired(name, limit.components.seconds)
        }
    }
}

enum DubLoadPolicy {
    static let encoderPreference = "Dub.Whisper.ANEEncoder"
    static var requestANEEncoder: Bool { UserDefaults.standard.bool(forKey: encoderPreference) }
    static let decoderPreference = "Dub.Whisper.ANEDecoder"
    static var requestANEDecoder: Bool { UserDefaults.standard.bool(forKey: decoderPreference) }

    static var configuration: String {
        (requestANEEncoder ? "ane" : "cpu") + "/" + (requestANEDecoder ? "ane" : "cpu")
    }

    static func limit(_ file: String) -> Duration {
        if file == "TextDecoder.mlmodelc" { return .seconds(30) }
        return file.hasSuffix(".mlpackage") ? .seconds(75) : .seconds(45)
    }

    // A first native specialization can take much longer than a warm lookup.
    // Stay below the 150s inactivity deadline of the parent transcription.
    static func openingLimit(_ file: String, weightBytes: Int64?) -> Duration {
        if let weightBytes, weightBytes >= 512 * 1_048_576 { return .seconds(125) }
        return limit(file)
    }

    static func retryOnCPU(_ error: DubLoadError, alreadyCPU: Bool) -> Bool {
        if case .failed = error { return !alreadyCPU }
        return false
    }

    static func alternatives(primary: DubRecognition, omni: Bool, occupied: Bool) -> [DubRecognition] {
        if primary == .apple { return [] }
        if primary != .omni && omni && !occupied { return [.omni, .apple] }
        return [.apple]
    }
}

/// One idle network set, transferred to a single consumer. Invalidation also
/// prevents an in-flight job from refilling the slot after memory pressure.
final class DubWarmSlot<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var idle: (key: String, value: Value)?

    var occupied: Bool { lock.withLock { idle != nil } }

    func contains(_ key: String) -> Bool { lock.withLock { idle?.key == key } }

    func take(_ key: String) -> (ticket: UInt64, value: Value?) {
        lock.withLock {
            generation &+= 1
            defer { idle = nil }
            return (generation, idle?.key == key ? idle?.value : nil)
        }
    }

    func store(_ value: Value, key: String, ticket: UInt64) {
        lock.withLock {
            guard ticket == generation, idle == nil else { return }
            idle = (key, value)
        }
    }

    func clear() {
        let released = lock.withLock {
            generation &+= 1
            defer { idle = nil }
            return idle?.value
        }
        // Avoid expensive Core ML teardown on the caller's UI thread.
        if let released, Thread.isMainThread {
            DispatchQueue.global(qos: .userInitiated).async { withExtendedLifetime(released) {} }
        }
    }
}

/// Heavy models rotate as a family. Keep component handles only for the
/// selected family, even if a previous driver call returns after a switch.
final class DubComponentBank<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var family = ""
    private var slots = [String: DubWarmSlot<Value>]()

    func select(_ next: String) {
        let old = lock.withLock { () -> [String: DubWarmSlot<Value>] in
            guard family != next else { return [:] }
            family = next
            defer { slots = [:] }
            return slots
        }
        for slot in old.values { slot.clear() }
    }

    func slot(_ name: String, family requested: String) -> DubWarmSlot<Value>? {
        lock.withLock {
            guard family == requested else { return nil }
            if let slot = slots[name] { return slot }
            let slot = DubWarmSlot<Value>()
            slots[name] = slot
            return slot
        }
    }

    func count(for requested: String? = nil) -> Int {
        let current = lock.withLock { requested == nil || family == requested ? Array(slots.values) : [] }
        return current.filter(\.occupied).count
    }

    func cached(_ name: String) -> DubWarmSlot<Value>? { lock.withLock { slots[name] } }
}
