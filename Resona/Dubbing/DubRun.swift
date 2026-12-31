import Foundation

/// The private preview is only for the open transcript editor. Node logs receive label only.
struct DubUpdate: Sendable, Equatable {
    let stage: String
    let fraction: Double?
    let preview: String
    let loading: Bool

    init(_ stage: String, _ fraction: Double? = nil, preview: String = "", loading: Bool = false) {
        self.stage = stage
        self.fraction = fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        self.preview = preview
        self.loading = loading
    }

    static func display(_ status: String, arabic: Bool) -> String {
        guard arabic else { return status }
        return status.replacingOccurrences(of: "Loading · ", with: "تحميل · ")
            .replacingOccurrences(of: "Finishing previous load · ", with: "بانتظار انتهاء التهيئة السابقة · ")
            .replacingOccurrences(of: "Reusing loaded models", with: "إعادة استخدام النموذج من الذاكرة")
            .replacingOccurrences(of: "Recovery · ", with: "المحرّك البديل · ")
            .replacingOccurrences(of: " tokens", with: " رمز")
            .replacingOccurrences(of: "No flagged audio · لا مقاطع محددة للمراجعة", with: "لا مقاطع محددة للمراجعة")
            .replacingOccurrences(of: "Silence · صمت", with: "صمت")
            .replacingOccurrences(of: "Review unavailable · تعذّرت المراجعة", with: "تعذّرت المراجعة")
    }

    var label: String {
        if loading { return "Loading · " + stage }
        guard let fraction, fraction > 0 else { return stage }
        return stage + " · " + (fraction < 0.01 ? "<1%" : "\(Int(fraction * 100))%")
    }
}

typealias DubReport = @Sendable (DubUpdate) -> Void

/// WhisperKit dispatches decoder callbacks in detached tasks. Their cancellation
/// flag is unrelated to the owner of the transcription. Close each window once.
final class DubWindow: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var count = 0
    private var last = ContinuousClock.now

    func stop() { lock.withLock { stopped = true } }

    func accept(_ tokens: Int, report: () -> Void) -> Bool? {
        lock.withLock {
            guard !stopped else { return false }
            guard tokens > count else { return nil }
            let now = ContinuousClock.now
            guard count == 0 || now - last >= .milliseconds(400) else { return nil }
            count = tokens
            last = now
            report()
            return nil
        }
    }
}

/// The waiter may finish before an opaque framework call returns. The worker
/// retains its own model lease until it actually unwinds. Never unload a model
/// concurrently with prediction or free its storage from a cancellation handler.
final class DubRun<Output: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var closed = false
    private var waiter: CheckedContinuation<Output, Error>?
    private var worker: Task<Void, Never>?
    private var monitor: Task<Void, Never>?
    private var report: DubReport?
    private var last = ContinuousClock.now
    private var event: DubUpdate?
    private let timeout: Duration

    private init(timeout: Duration, report: @escaping DubReport) {
        self.timeout = timeout
        self.report = report
    }

    static func perform(timeout: Duration = .seconds(150), report: @escaping DubReport,
                        _ operation: @escaping @Sendable (@escaping DubReport) async throws -> Output) async throws -> Output {
        let run = DubRun(timeout: timeout, report: report)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let value = try await withCheckedThrowingContinuation { continuation in
                run.start(continuation, operation)
            }
            try Task.checkCancellation()
            return value
        } onCancel: {
            run.finish(.failure(CancellationError()), interrupt: true)
        }
    }

    private func start(_ continuation: CheckedContinuation<Output, Error>,
                       _ operation: @escaping @Sendable (@escaping DubReport) async throws -> Output) {
        lock.lock()
        guard !closed else {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        waiter = continuation
        last = .now
        worker = Task.detached(priority: .userInitiated) { [self] in
            do {
                try Task.checkCancellation()
                let value = try await operation { [weak self] update in self?.receive(update) }
                finish(.success(value))
            } catch { finish(.failure(error)) }
        }
        monitor = Task.detached { [weak self] in
            while let delay = self?.remaining() {
                if delay <= .zero {
                    self?.finish(.failure(Issue("No progress · توقّف التقدّم")), interrupt: true, expired: true)
                    if self?.remaining() == nil { break }
                } else {
                    do { try await Task.sleep(for: delay) } catch { break }
                }
            }
        }
        lock.unlock()
    }

    private func receive(_ value: DubUpdate) {
        let publish = lock.withLock { () -> DubReport? in
            guard !closed, event != value else { return nil }
            event = value
            last = .now
            return report
        }
        publish?(value)
    }

    private func remaining() -> Duration? {
        lock.withLock { closed ? nil : timeout - (ContinuousClock.now - last) }
    }

    private func finish(_ result: Result<Output, Error>, interrupt: Bool = false, expired: Bool = false) {
        lock.lock()
        guard !closed, !expired || ContinuousClock.now - last >= timeout else { lock.unlock(); return }
        closed = true
        let continuation = waiter, task = worker, timer = monitor
        let stage = event?.stage ?? "Core ML"
        waiter = nil
        worker = nil
        monitor = nil
        report = nil
        lock.unlock()
        timer?.cancel()
        if interrupt { task?.cancel() }
        if expired {
            continuation?.resume(throwing: Issue(stage + " · No progress for \(timeout.components.seconds)s · توقّف التقدّم، أعد المحاولة بعد تحرير النموذج"))
        } else {
            continuation?.resume(with: result)
        }
    }
}
