import Foundation
import CryptoKit

struct ModelCatalog: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        let path: String
        let size: Int64
        let sha256: String
    }
    let version: Int
    let checkpoint: String
    let offsets: [Int]
    let files: [Item]
    var bytes: Int64 { files.reduce(0) { $0 + $1.size } }
    static let source = "e5b1a55b89c1367dacf97e3e19bfd829a01529dbfdeefa8caeb59b3f1b81dadb"

    static func read(_ url: URL) throws -> Self {
        let c = try JSONDecoder().decode(Self.self, from: Data(contentsOf:url))
        guard c.version == 1, c.checkpoint == source, c.offsets.count == 7, c.offsets.allSatisfy({ $0 >= 0 && $0 < 200_000_000 }),
              !c.files.isEmpty, c.files.count < 500, Set(c.files.map(\.path)).count == c.files.count,
              c.files.allSatisfy({ item in
                  !item.path.hasPrefix("/") && !item.path.contains("..") && !item.path.isEmpty &&
                  item.size >= 0 && item.size < 600_000_000 && item.sha256.count == 64 && item.sha256.allSatisfy(\.isHexDigit)
              }) else { throw Problem("Invalid Resona model catalog") }
        return c
    }
}

typealias ProgressSink = @Sendable (String, Double?) -> Void

private final class TransferMeter: NSObject, URLSessionDownloadDelegate {
    let base: Int64, total: Int64
    let progress: ProgressSink
    init(_ base: Int64, _ total: Int64, _ progress: @escaping ProgressSink) {
        self.base = base; self.total = total; self.progress = progress
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten / 2_097_152 != (totalBytesWritten - bytesWritten) / 2_097_152 {
            progress("Whisper Large v3", Double(base+totalBytesWritten)/Double(total))
        }
    }
}

actor ModelVault {
    static let shared = ModelVault()
    static let release = "https://github.com/ttheflowpodcast-afk/RoleAi-iOS/releases/download/resona-next-whisper-v1/"
    static let root = URL.applicationSupportDirectory.appendingPathComponent("Whisper-v1",isDirectory:true)
    private let fm = FileManager.default
    private var modifying = false
    private var readers = 0
    private let client = URLSession(configuration: .ephemeral)

    func catalog() throws -> ModelCatalog {
        guard let url = Bundle.main.url(forResource:"Catalog",withExtension:"json") else { throw Problem("Missing catalog") }
        return try ModelCatalog.read(url)
    }
    private func matches(_ file: ModelCatalog.Item) -> Bool {
        (try? Self.root.appendingPathComponent(file.path).resourceValues(forKeys:[.fileSizeKey]).fileSize) == Int(file.size)
    }
    func status() throws -> (ready: Bool, stored: Int64, total: Int64) {
        let data = try catalog()
        let present = data.files.filter(matches)
        return (present.count == data.files.count && fm.fileExists(atPath:Self.root.appendingPathComponent("Verified").path),
                present.reduce(0) { $0 + $1.size }, data.bytes)
    }
    func acquire() throws -> ModelCatalog {
        guard !modifying, readers == 0, try status().ready else {
            throw Problem(copyText("Wait for model installation.", "انتظر اكتمال تثبيت النموذج."))
        }
        let data = try catalog()
        readers += 1
        return data
    }
    func release() { readers = max(0,readers-1) }

    static func free(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath:url.path)
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
    }

    private func valid(_ url: URL, _ file: ModelCatalog.Item) throws -> Bool {
        let stream = try FileHandle(forReadingFrom:url)
        defer { try? stream.close() }
        var hash = SHA256()
        var total = 0
        while let bytes = try stream.read(upToCount:1<<20), !bytes.isEmpty {
            try Task.checkCancellation()
            total += bytes.count
            hash.update(data:bytes)
        }
        return total == file.size && hash.finalize().map { String(format:"%02x",$0) }.joined() == file.sha256
    }

    func install(_ report: @escaping ProgressSink) async throws {
        guard !modifying, readers == 0 else { throw Problem(copyText("Model busy", "النموذج مشغول")) }
        modifying = true
        defer { modifying = false }
        var root = Self.root
        let catalog = try catalog()
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        let marker = root.appendingPathComponent("Verified")
        if fm.fileExists(atPath:marker.path) { try fm.removeItem(at:marker) }
        let missing = catalog.files.filter { !matches($0) }.reduce(Int64(0)) { $0+$1.size }
        guard missing == 0 || Self.free(root) > missing + 1_000_000_000 else {
            throw Problem(copyText("Free space needed including safety margin", "المساحة المطلوبة مع هامش الأمان") +
                          " · " + (missing+1_000_000_000).formatted(.byteCount(style:.file)))
        }
        var verified = [String:URL]()
        var received: Int64 = 0
        for item in catalog.files {
            try Task.checkCancellation()
            let output = root.appendingPathComponent(item.path)
            report(copyText("Checking files","فحص الملفات"),Double(received)/Double(catalog.bytes))
            if matches(item), try valid(output,item) {
                verified[item.sha256] = output
                received += item.size
                continue
            }
            if let prior = verified[item.sha256] {
                try fm.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
                if fm.fileExists(atPath:output.path) { try fm.removeItem(at:output) }
                try fm.copyItem(at:prior,to:output)
                received += item.size
                continue
            }
            guard let url = URL(string:Self.release+item.sha256+".bin"), Self.free(root) > item.size+900_000_000 else {
                throw Problem(copyText("Insufficient storage", "المساحة غير كافية"))
            }
            let delegate = TransferMeter(received,catalog.bytes,report)
            let (tmp,response) = try await client.download(from:url,delegate:delegate)
            defer { try? fm.removeItem(at:tmp) }
            guard (response as? HTTPURLResponse)?.statusCode == 200, try valid(tmp,item) else {
                throw Problem(copyText("Model integrity check failed", "تعذّر التحقق من سلامة النموذج"))
            }
            try Task.checkCancellation()
            try fm.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
            if fm.fileExists(atPath:output.path) { try fm.removeItem(at:output) }
            try fm.moveItem(at:tmp,to:output)
            verified[item.sha256] = output
            received += item.size
        }
        try Data(catalog.checkpoint.utf8).write(to:marker,options:.atomic)
    }

    func remove() throws {
        guard !modifying, readers == 0 else { throw Problem(copyText("Model busy","النموذج مشغول")) }
        if fm.fileExists(atPath:Self.root.path) { try fm.removeItem(at:Self.root) }
    }
}
