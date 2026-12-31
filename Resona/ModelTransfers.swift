import Foundation

/// Background URLSession owns the network transfers, even while the UI is
/// suspended. Its delegate runs on the main queue. Only rename the temporary
/// file here. Hashing and Core ML compilation run in ACEPackage off this queue.
@MainActor
final class ModelTransfers: NSObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = ModelTransfers()
    static let identifier = (Bundle.main.bundleIdentifier ?? "org.resona.studio.ios") + ".ace.downloads"
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier:Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.httpMaximumConnectionsPerHost = 2
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 7 * 86400
        return URLSession(configuration:config,delegate:self,delegateQueue:.main)
    }()
    private var systemCompletion: (() -> Void)?
    private var waiting: CheckedContinuation<Void,Error>?
    private var transfers = [Int:URLSessionDownloadTask]()
    private var amounts = [Int:Int]()
    private var total = 0
    var pendingBytes: Int { waiting == nil ? 0 : max(0, total - amounts.values.reduce(0,+)) }
    private var lastUpdate = Date.distantPast
    private var progress: ((Int,Int) -> Void)?

    func reconnect(_ completion: @escaping () -> Void) {
        systemCompletion = completion
        _ = session
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let finish = systemCompletion
        systemCompletion = nil
        finish?()
    }

    func fetch(_ files: [ACEPackage.File], report: @escaping @MainActor (Int,Int) -> Void) async throws {
        guard waiting == nil else { throw Issue("ACE-Step · Busy") }
        let existing = await session.allTasks
        try Task.checkCancellation()
        guard waiting == nil else { throw Issue("ACE-Step · Busy") }
        total = 0
        amounts.removeAll()
        for file in files where !file.staged {
            let task: URLSessionDownloadTask
            if let live = existing.first(where:{ $0.taskDescription == file.sha && $0.state == .running })
                as? URLSessionDownloadTask {
                task = live
            } else {
                task = session.downloadTask(with:file.source)
                task.taskDescription = file.sha
                task.countOfBytesClientExpectsToReceive = Int64(file.size)
            }
            transfers[task.taskIdentifier] = task
            amounts[task.taskIdentifier] = max(0,Int(task.countOfBytesReceived))
            total += file.size
        }
        guard !transfers.isEmpty else { return }
        progress = report
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting = continuation
                report(amounts.values.reduce(0,+),total)
                for task in transfers.values where task.state == .suspended { task.resume() }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<Void,Error>) {
        guard let pending = waiting else { return }
        waiting = nil
        progress = nil
        for task in transfers.values { task.cancel() }
        transfers.removeAll()
        pending.resume(with:result)
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten bytes: Int64,
                    totalBytesExpectedToWrite expected: Int64) {
        guard transfers[task.taskIdentifier] != nil else { return }
        amounts[task.taskIdentifier] = Int(bytes)
        if Date().timeIntervalSince(lastUpdate) >= 0.5 {
            lastUpdate = Date()
            if let free = StorageBudget.free(at: ACEPackage.root), free < StorageBudget.reserve {
                finish(.failure(Issue("Low storage · توقف التنزيل لحماية المساحة المتبقية")))
                return
            }
            progress?(min(total,amounts.values.reduce(0,+)),total)
        }
    }

    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let file = ACEPackage.files.first(where:{ $0.sha == task.taskDescription }) else { return }
        let id = task.taskIdentifier
        do {
            guard (task.response as? HTTPURLResponse)?.statusCode == 200,
                  try location.resourceValues(forKeys:[.fileSizeKey]).fileSize == file.size else {
                throw Issue("ACE-Step · HTTP \((task.response as? HTTPURLResponse)?.statusCode ?? 0) · " + file.name)
            }
            let fm = FileManager.default
            if fm.fileExists(atPath:file.stage.path) { try fm.removeItem(at:file.stage) }
            try fm.moveItem(at:location,to:file.stage)
            guard transfers.removeValue(forKey:id) != nil else { return }
            amounts[id] = file.size
            progress?(amounts.values.reduce(0,+),total)
            if transfers.isEmpty { finish(.success(())) }
        } catch {
            if transfers[id] != nil { finish(.failure(error)) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if transfers[task.taskIdentifier] != nil {
            finish(.failure(error ?? URLError(.cannotCreateFile)))
        }
    }
}
