import Foundation
import Combine

private actor DubVerifier {
    func check(_ file: DubAsset, at url: URL) throws { try file.verify(url) }

    func damaged(_ pack: DubPack, progress: @Sendable (Double) -> Void) throws -> [DubAsset] {
        let total = Double(pack.bytes)
        var offset = 0
        var invalid = [DubAsset]()
        for file in pack.files {
            try Task.checkCancellation()
            if try !file.matches(pack.path(file), progress: { progress(Double(offset + $0) / total) }) {
                invalid.append(file)
            }
            offset += file.bytes
        }
        return invalid
    }
}

@MainActor
final class DubDownloads: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = DubDownloads()
    static let identifier = (Bundle.main.bundleIdentifier ?? "org.resona.studio.ios") + ".speech.downloads"
    struct Status {
        var received = 0
        var running = false
        var checking = false
        var ready = false
        var stopping = false
        var problem: String?
    }
    @Published private(set) var status = [DubPack: Status]()
    @Published private(set) var recognizing = false
    @Published private(set) var auditing: DubPack?
    @Published private(set) var auditProgress = 0.0
    @Published private(set) var verified: DubPack?
    private var auditID = UUID()
    private var auditTask: Task<Void, Never>?
    private let verifier = DubVerifier()
    private let fm = FileManager.default
    private var checking = [String: Task<Void, Never>]()
    private var amounts = [String: Int]()
    private static let transferFiles = Dictionary(uniqueKeysWithValues:
        DubPack.allCases.flatMap { pack in pack.files.map { (pack.rawValue + "/" + $0.transferID, $0) } })
    private var attempts = [String: Int]()
    private var last = Date.distantPast
    private var restored = false
    private var completion: (() -> Void)?
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.httpMaximumConnectionsPerHost = 2
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 7 * 86400
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    func acquire() throws {
        try Task.checkCancellation()
        guard auditing == nil else { throw Issue("Checking model files · فحص الملفات جارٍ، انتظر أو أوقف الفحص") }
        guard !recognizing else { throw Issue("Previous speech model still active · المحرّك السابق ما زال يعمل، انتظر تحريره قبل إعادة المحاولة") }
        recognizing = true
    }
    func release() { recognizing = false }

    func cancelAudit() { auditTask?.cancel() }

    func audit(_ pack: DubPack, resetCompiled: Bool = false) {
        guard !recognizing, auditing == nil, runID(pack) == nil, status[pack]?.ready == true,
              status[pack]?.stopping != true else { return }
        if let name = DubModelGate.shared.current {
            status[pack]?.problem = DubLoadError.busy(name).localizedDescription
            return
        }
        let id = UUID()
        auditID = id
        auditing = pack
        verified = nil
        auditProgress = 0
        status[pack]?.problem = nil
        auditTask = Task {
            defer { auditing = nil; auditTask = nil }
            do {
                let bad = try await verifier.damaged(pack) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.auditID == id, self.auditing == pack else { return }
                        self.auditProgress = max(self.auditProgress, min(1, fraction))
                    }
                }
                try Task.checkCancellation()
                if resetCompiled {
                    guard bad.isEmpty else { throw Issue("Check model files first · استخدم فحص وإصلاح أولًا") }
                    for bundle in pack.derivedBundles where fm.fileExists(atPath: bundle.path) {
                        try fm.removeItem(at: bundle)
                    }
                }
                guard !bad.isEmpty else { verified = pack; return }
                if pack == .whisper { DubWhisper.releaseMemory() }
                // Remove only confirmed damaged assets and their derived compilation.
                for file in bad {
                    if let name = file.path.split(separator: "/").first, name.hasSuffix(".mlpackage") {
                        let cache = pack.root.appendingPathComponent(String(name)).deletingPathExtension()
                            .appendingPathExtension("mlmodelc")
                        if fm.fileExists(atPath: cache.path) { try fm.removeItem(at: cache) }
                    }
                    try fm.removeItem(at: pack.path(file))
                }
                refresh(pack)
                auditing = nil
                start(pack)
            } catch {
                refresh(pack)
                if !Task.isCancelled { status[pack]?.problem = error.localizedDescription }
            }
        }
    }

    var pendingBytes: Int {
        DubPack.allCases.reduce(0) { total, pack in
            guard runID(pack) != nil else { return total }
            return total + max(0, pack.bytes - (status[pack]?.received ?? 0))
        }
    }

    private func runID(_ pack: DubPack) -> String? { UserDefaults.standard.string(forKey: pack.key) }
    private func token(_ pack: DubPack, _ file: DubAsset) -> String {
        pack.rawValue + "/" + (runID(pack) ?? "-") + "/" + file.transferID
    }
    private func identify(_ task: URLSessionTask) -> (DubPack, DubAsset)? {
        guard let key = task.taskDescription else { return nil }
        let parts = key.split(separator: "/", maxSplits: 2)
        guard parts.count == 3, let pack = DubPack(rawValue: String(parts[0])),
              let id = runID(pack), id == String(parts[1]),
              let file = Self.transferFiles[pack.rawValue + "/" + String(parts[2])] else { return nil }
        return (pack, file)
    }
    private func resumeFile(_ pack: DubPack, _ file: DubAsset) -> URL {
        pack.root.appendingPathComponent(file.transferID + ".resume")
    }
    private func partial(_ pack: DubPack, _ file: DubAsset) -> URL {
        pack.root.appendingPathComponent(file.transferID + ".part")
    }
    private func refresh(_ pack: DubPack) {
        var value = status[pack] ?? Status()
        let missing = pack.files.filter { !pack.complete($0) }
        value.ready = missing.isEmpty
        if value.ready {
            UserDefaults.standard.removeObject(forKey: pack.key)
            value.problem = nil
        }
        value.running = runID(pack) != nil
        value.checking = missing.contains { checking[$0.transferID] != nil }
        value.received = pack.bytes - missing.reduce(0) { $0 + $1.bytes - min($1.bytes, amounts[$1.transferID] ?? 0) }
        status[pack] = value
    }

    func reconnect(_ finish: @escaping () -> Void) {
        completion = finish
        _ = session
        restore()
    }
    func restore() {
        guard !restored else { return }
        restored = true
        for pack in DubPack.allCases {
            refresh(pack)
            if runID(pack) != nil { schedule(pack) }
        }
    }
    func start(_ pack: DubPack) {
        guard auditing != pack, runID(pack) == nil, status[pack]?.stopping != true, !pack.installed else { return }
        do {
            var root = pack.root
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try root.setResourceValues(flags)
            let needed = pack.files.filter { !pack.complete($0) && !fm.fileExists(atPath: partial(pack, $0).path) }
                .reduce(0) { $0 + $1.bytes }
            if needed > 0 {
                try StorageBudget.require(needed, at: root, pending: pendingBytes + ModelTransfers.shared.pendingBytes)
            }
            for file in pack.files { attempts[file.transferID] = nil }
            UserDefaults.standard.set(UUID().uuidString, forKey: pack.key)
            status[pack] = Status()
            refresh(pack)
            schedule(pack)
        } catch { status[pack, default: Status()].problem = error.localizedDescription }
    }
    private func schedule(_ pack: DubPack) {
        guard let id = runID(pack) else { return }
        Task {
            let current = await session.allTasks
            guard runID(pack) == id else { return }
            for file in pack.files where !pack.complete(file) && checking[file.transferID] == nil {
                if fm.fileExists(atPath: partial(pack, file).path) {
                    verify(pack, file)
                } else if let task = current.first(where: { $0.taskDescription == token(pack, file) }) {
                    amounts[file.transferID] = max(0, Int(task.countOfBytesReceived))
                    if task.state == .suspended { task.resume() }
                } else { enqueue(pack, file) }
            }
            refresh(pack)
        }
    }
    private func enqueue(_ pack: DubPack, _ file: DubAsset) {
        guard runID(pack) != nil, let url = URL(string: file.remote) else { return }
        let task: URLSessionDownloadTask
        let resume = resumeFile(pack, file)
        if let data = try? Data(contentsOf: resume) {
            task = session.downloadTask(withResumeData: data)
            try? fm.removeItem(at: resume)
        } else { task = session.downloadTask(with: url) }
        task.taskDescription = token(pack, file)
        task.countOfBytesClientExpectsToReceive = Int64(file.bytes)
        task.resume()
    }
    func pause(_ pack: DubPack, problem: String? = nil) {
        guard runID(pack) != nil else { return }
        let keys = Dictionary(uniqueKeysWithValues: pack.files.map { (token(pack, $0), $0) })
        UserDefaults.standard.removeObject(forKey: pack.key)
        for file in pack.files {
            checking.removeValue(forKey: file.transferID)?.cancel()
            amounts[file.transferID] = nil
        }
        status[pack] = Status(stopping: true, problem: problem)
        refresh(pack)
        Task {
            for case let task as URLSessionDownloadTask in await session.allTasks {
                guard let file = keys[task.taskDescription ?? ""] else { continue }
                let resume: Data? = await withCheckedContinuation { waiter in
                    task.cancel(byProducingResumeData: { waiter.resume(returning: $0) })
                }
                if let data = resume {
                    try? data.write(to: resumeFile(pack, file), options: .atomic)
                }
            }
            status[pack]?.stopping = false
        }
    }
    func remove(_ pack: DubPack) {
        guard auditing != pack, runID(pack) == nil, !recognizing, status[pack]?.stopping != true else { return }
        if let name = DubModelGate.shared.current {
            status[pack, default: Status()].problem = DubLoadError.busy(name).localizedDescription
            return
        }
        do {
            if pack == .whisper { DubWhisper.releaseMemory() }
            if fm.fileExists(atPath: pack.root.path) { try fm.removeItem(at: pack.root) }
            if verified == pack { verified = nil }
            for file in pack.files { amounts[file.transferID] = nil }
            status[pack] = Status()
        } catch { status[pack]?.problem = error.localizedDescription }
    }

    private func verify(_ pack: DubPack, _ file: DubAsset) {
        let staged = partial(pack, file)
        amounts[file.transferID] = file.bytes
        checking[file.transferID] = Task {
            do {
                try await verifier.check(file, at: staged)
                try Task.checkCancellation()
                let dest = pack.path(file)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(at: staged, to: dest)
                checking[file.transferID] = nil
                amounts[file.transferID] = nil
                refresh(pack)
            } catch {
                guard !Task.isCancelled else { return }
                checking[file.transferID] = nil
                try? fm.removeItem(at: staged)
                retry(pack, file, error)
            }
        }
        refresh(pack)
    }
    private func retry(_ pack: DubPack, _ file: DubAsset, _ error: Error) {
        amounts[file.transferID] = nil
        attempts[file.transferID, default: 0] += 1
        if attempts[file.transferID, default: 0] <= 2 { enqueue(pack, file) }
        else { pause(pack, problem: error.localizedDescription) }
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten bytes: Int64,
                    totalBytesExpectedToWrite expected: Int64) {
        guard let (pack, file) = identify(task) else { return }
        amounts[file.transferID] = max(0, Int(bytes))
        if Date().timeIntervalSince(last) >= 0.4 {
            last = Date()
            refresh(pack)
            if let free = StorageBudget.free(at: pack.root), free < StorageBudget.reserve {
                pause(pack, problem: "Low storage · توقف التنزيل لحماية المساحة المتبقية")
            }
        }
    }
    func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let (pack, file) = identify(task), !pack.complete(file), checking[file.transferID] == nil else { return }
        do {
            let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            guard [200, 206].contains(code), try location.resourceValues(forKeys: [.fileSizeKey]).fileSize == file.bytes else {
                throw Issue("HTTP \(code) · " + file.path)
            }
            let staged = partial(pack, file)
            if !fm.fileExists(atPath: staged.path) { try fm.moveItem(at: location, to: staged) }
            verify(pack, file)
        } catch { retry(pack, file, error) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let (pack, file) = identify(task), checking[file.transferID] == nil, !pack.complete(file) else { return }
        if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? data.write(to: resumeFile(pack, file), options: .atomic)
        }
        retry(pack, file, error)
    }
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let finish = completion
        completion = nil
        finish?()
    }
}
