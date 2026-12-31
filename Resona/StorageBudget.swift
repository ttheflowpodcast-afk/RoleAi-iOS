import Foundation
#if os(Linux)
import Glibc
#endif

enum StorageBudget {
    static let reserve: Int64 = 4_000_000_000
    static let defaultLimit = 512 * 1_048_576

    static func renderLimit(_ preference: Int?) -> Int {
        switch preference {
        case -1: 0
        case 0: Int.max
        case 2, 4, 8, 16: (preference ?? 0) * 1_073_741_824
        default: defaultLimit
        }
    }

    static func free(at folder: URL) -> Int64? {
        guard let info = try? FileManager.default.attributesOfFileSystem(forPath: folder.path),
              let bytes = info[.systemFreeSize] as? NSNumber else { return nil }
        return bytes.int64Value
    }

    // Disk preflight for *existing* model bundles. Installation, new
    // compilation and media writes still reserve 4 GB in addition to the file.
    static func openingReserve(weightBytes: Int64?) -> Int64 {
        guard let bytes = weightBytes, bytes > 0, bytes < reserve else { return reserve }
        // Allow for a second packed representation and transient compiler data.
        return min(reserve, max(512_000_000, bytes * 2 + 256_000_000))
    }

    static func modelWeights(_ url: URL) -> Int64? {
        let name = url.pathExtension == "mlpackage"
            ? "Data/com.apple.CoreML/weights/weight.bin" : "weights/weight.bin"
        let file = url.appendingPathComponent(name)
        guard let metadata = try? FileManager.default.attributesOfItem(atPath: file.path) else { return nil }
        return (metadata[.size] as? NSNumber)?.int64Value
    }

    // iOS may count purgeable space as available for important files. Report
    // it separately. Never allocate a model cache against those estimates.
    static func importantCapacity(at folder: URL) -> Int64? {
        #if os(iOS)
        return try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        #else
        return nil
        #endif
    }

    static func allows(free: Int64, additional: Int, pending: Int = 0) -> Bool {
        guard free >= reserve, additional >= 0, pending >= 0 else { return false }
        return free - reserve - Int64(additional) >= Int64(pending)
    }

    static func require(_ additional: Int, at folder: URL, pending: Int = 0) throws {
        guard let available = free(at: folder), allows(free: available, additional: additional, pending: pending) else {
            throw Issue("Keep 4 GB free after this operation · يلزم ترك ٤ غيغابايت فارغة بعد هذه العملية")
        }
    }

    private static func allocated(_ file: URL, _ values: URLResourceValues) -> Int64 {
        #if os(Linux)
        // Corelibs Foundation can scale st_blocks by the filesystem block size.
        // POSIX st_blocks already uses 512-byte units, including on tmpfs.
        var info = stat()
        if lstat(file.path, &info) == 0 { return Int64(info.st_blocks) * 512 }
        #endif
        return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
    }

    // Metadata only. Never traverse symbolic links or read media to measure storage.
    static func bytes(in root: URL) throws -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        let initial = try root.resourceValues(forKeys: keys)
        if initial.isSymbolicLink == true { return 0 }
        if initial.isRegularFile == true { return allocated(root, initial) }
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var result: Int64 = 0
        for case let file as URL in walker {
            try Task.checkCancellation()
            guard let values = try? file.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true { walker.skipDescendants(); continue }
            if values.isRegularFile == true { result += allocated(file, values) }
        }
        return result
    }
}

/// Protect derived files across the installer, the render actor and storage controls.
final class ModelFileAccess: @unchecked Sendable {
    private let lock = NSLock()
    private var inUse = false
    func acquire() throws {
        try lock.withLock {
            guard !inUse else { throw Issue("ACE-Step is in use · ملفات ACE-Step قيد الاستخدام") }
            inUse = true
        }
    }
    func release() { lock.withLock { inUse = false } }
}
