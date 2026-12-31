import Foundation

enum DubLoadError: LocalizedError, Sendable {
    case busy(String)
    case failed(String, String)
    case expired(String, Int64)

    var errorDescription: String? {
        switch self {
        case .busy(let name): return name + " · Previous load still finishing · التحميل السابق لم ينتهِ بعد"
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
                        case .failure(let error):
                            continuation.resume(throwing: DubLoadError.failed(name, error.localizedDescription))
                        }
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            if let failure = error as? DubLoadError { throw failure }
            if error is CancellationError { throw error }
            throw DubLoadError.expired(name, limit.components.seconds)
        }
    }
}

enum DubLoadPolicy {
    static let decoderPreference = "Dub.Whisper.ANEDecoder"
    static var requestANEDecoder: Bool { UserDefaults.standard.bool(forKey: decoderPreference) }

    static func limit(_ file: String) -> Duration {
        if file == "TextDecoder.mlmodelc" { return .seconds(30) }
        return file.hasSuffix(".mlpackage") ? .seconds(75) : .seconds(45)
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
