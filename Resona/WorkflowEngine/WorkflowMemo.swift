import Foundation

/// Content keys exclude canvas state, node IDs and filenames from the on-disk path.
/// Inputs are sorted because JSONEncoder does not sort dictionaries with Int keys.
struct WorkflowFingerprint: Encodable {
    let revision: String
    let kind: StepKind
    let values: [String:String]
    let bypass: Bool
    let inputs: [String:String]
    let external: [String]

    func key() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Self.digest(try encoder.encode(self))
    }

    static func digest(_ data: Data) -> String {
        var sha = ModelDigest()
        data.withUnsafeBytes { sha.update($0) }
        return sha.finalize().map { String(format:"%02x",$0) }.joined()
    }

    static func dialogue(_ project: DubProject) throws -> String {
        var content = project
        content.title = ""
        content.peaks = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return digest(try encoder.encode(content))
    }

    /// Stable across sandbox relocation. Never include the user's path.
    static func analysisStamp(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber,
              let date = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber else { throw Issue("Missing file metadata") }
        return [inode.stringValue, String(date.timeIntervalSince1970.bitPattern), size.stringValue].joined(separator: "|")
    }

    static func file(_ url: URL) throws -> String {
        var sha = ModelDigest()
        let stream = try FileHandle(forReadingFrom:url)
        defer { try? stream.close() }
        while let bytes = try stream.read(upToCount:1 << 20), !bytes.isEmpty {
            try Task.checkCancellation()
            bytes.withUnsafeBytes { sha.update($0) }
        }
        return sha.finalize().map { String(format:"%02x",$0) }.joined()
    }
}

/// Music and dubbing have separate executors but share one render directory.
/// Serialize quota checks with commits and invalidate other writers' size maps.
private final class RenderWrites: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64 = 0

    func access<T>(_ body: (inout UInt64) throws -> T) rethrows -> T {
        try lock.withLock { try body(&revision) }
    }
}
struct WorkflowMemo {
    var root: URL
    var limit = 2 * 1024 * 1024 * 1024
    private(set) var used = 0
    private static let writes = RenderWrites()
    private var sizes = [String: Int]()
    private var generation: UInt64?
    private var prepared: Bool { generation != nil }
    init(root:URL) { self.root = root }

    mutating func prepare() throws {
        try Self.writes.access { try refresh($0) }
    }

    private mutating func refresh(_ revision: UInt64) throws {
        guard generation != revision else { return }
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        #if os(iOS)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        #endif
        let files = try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.fileSizeKey])
        sizes = [:]
        for file in files { sizes[file.lastPathComponent] = Self.size(file) }
        used = sizes.values.reduce(0, +)
        generation = revision
    }

    private mutating func committed(_ url: URL, bytes: Int, revision: inout UInt64) {
        used += bytes - (sizes.updateValue(bytes, forKey: url.lastPathComponent) ?? 0)
        revision &+= 1
        generation = revision
    }

    mutating func purge() throws {
        try Self.writes.access { revision in
            try refresh(revision)
            defer { revision &+= 1; generation = nil; sizes = [:]; used = 0 }
            try FileManager.default.removeItem(at:root)
        }
    }

    private static func size(_ url:URL) -> Int? {
        try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize
    }
    private func fits(_ bytes: Int, at url: URL) -> Bool {
        let retained = used - (sizes[url.lastPathComponent] ?? 0)
        guard prepared, bytes > 0, bytes <= limit, retained <= limit - bytes else { return false }
        // Atomic replacement still needs space for the complete staged file.
        #if os(iOS)
        guard let available = StorageBudget.free(at: root),
              StorageBudget.allows(free: available, additional: bytes) else { return false }
        #endif
        return true
    }

    func audio(_ key:String, ext:String) -> URL? {
        let url = root.appendingPathComponent(key+"."+ext)
        guard prepared, (Self.size(url) ?? 0) > 0 else { return nil }
        return url
    }

    mutating func retainAudio(_ source:URL, key:String) throws -> URL {
        guard prepared, let bytes = Self.size(source) else { return source }
        return try Self.writes.access { revision in
            try refresh(revision)
            let target = root.appendingPathComponent(key+"."+source.pathExtension)
            guard fits(bytes, at: target) else { return source }
            try FileManager.default.moveItem(at:source,to:target)
            committed(target, bytes: bytes, revision: &revision)
            return target
        }
    }

    // Small FP32 intermediates use one integrity-checked file, never the weights.
    mutating func store(_ samples:[Float],frames:Int,key:String) throws {
        guard prepared, frames > 0, let count = UInt32(exactly: frames), !samples.isEmpty,
              samples.count <= (9_000_000 - 68) / 4, samples.count * 4 + 68 <= limit,
              samples.allSatisfy(\.isFinite) else { return }
        let url = root.appendingPathComponent(key+".tensor")
        var header = count.littleEndian
        var data = withUnsafeBytes(of:&header) { Data($0) }
        samples.withUnsafeBytes { data.append(contentsOf:$0) }
        data.append(contentsOf:WorkflowFingerprint.digest(data).utf8)
        try Task.checkCancellation()
        try Self.writes.access { revision in
            try refresh(revision)
            guard fits(data.count, at: url) else { return }
            if Self.size(url) == data.count, (try? Data(contentsOf: url)) == data { return }
            try data.write(to: url, options: .atomic)
            committed(url, bytes: data.count, revision: &revision)
        }
    }

    func tensor(_ key:String) -> (frames:Int, samples:[Float])? {
        let url = root.appendingPathComponent(key+".tensor")
        guard prepared, let size = Self.size(url), (72...9_000_000).contains(size), size.isMultiple(of:4),
              let data = try? Data(contentsOf:url), data.count == size,
              data.suffix(64).elementsEqual(WorkflowFingerprint.digest(data.dropLast(64)).utf8) else { return nil }
        let frames = data.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) }
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self).dropFirst().dropLast(16)) }
        guard frames > 0, samples.allSatisfy(\.isFinite) else { return nil }
        return (frames,samples)
    }
}

/// Only the executor's private scratch directory may be passed here. Reclaim
/// superseded renders between jobs, never during rendering or from the library.
enum RenderScratch {
    static func reclaim(in directory: URL, protecting live: Set<URL>) throws {
        let fm = FileManager.default
        let keep = Set(live.map { $0.standardizedFileURL.path })
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) {
            try Task.checkCancellation()
            guard ["wav", "m4a"].contains(url.pathExtension),
                  UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  !keep.contains(url.standardizedFileURL.path),
                  let flags = try? url.resourceValues(forKeys: keys),
                  flags.isRegularFile == true, flags.isSymbolicLink != true else { continue }
            try? fm.removeItem(at: url)
        }
    }
}

/// A bounded, in-memory index of successfully verified exports. Check the
/// output file too, so external replacement cannot reuse stale results.
final class MovieMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var items = [(URL, String, String)]()

    static func stamp(_ url: URL) throws -> String {
        try url.path + "|" + WorkflowFingerprint.analysisStamp(url)
    }

    func matches(_ url: URL, key: String) -> Bool {
        guard let stamp = try? Self.stamp(url) else { return false }
        return lock.withLock { items.contains { $0.0 == url && $0.1 == key && $0.2 == stamp } }
    }

    func remember(_ url: URL, key: String) {
        guard let stamp = try? Self.stamp(url) else { return }
        lock.withLock {
            items.removeAll { $0.0 == url }
            items.append((url, key, stamp))
            if items.count > 12 { items.removeFirst() }
        }
    }
}
