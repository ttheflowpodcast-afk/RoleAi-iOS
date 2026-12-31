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

/// Single-writer storage, confined to WorkflowExecutor. No timestamp updates on
/// hits, TTL, automatic eviction, or copies of the original audio inputs.
struct WorkflowMemo {
    var root: URL
    var limit = 2 * 1024 * 1024 * 1024
    private(set) var used = 0
    private var prepared = false
    init(root:URL) { self.root = root }

    mutating func prepare() throws {
        guard !prepared else { return }
        let fm = FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        #if os(iOS)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        #endif
        let files = try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.fileSizeKey])
        used = files.reduce(0) { $0 + (Self.size($1) ?? 0) }
        prepared = true
    }

    mutating func purge() throws {
        try prepare()
        try FileManager.default.removeItem(at:root)
        prepared = false
        used = 0
    }

    private static func size(_ url:URL) -> Int? {
        try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize
    }
    private func fits(_ bytes:Int) -> Bool {
        guard prepared, bytes > 0, used + bytes <= limit else { return false }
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
        guard let bytes = Self.size(source), fits(bytes) else { return source }
        let target = root.appendingPathComponent(key+"."+source.pathExtension)
        try FileManager.default.moveItem(at:source,to:target)
        used += bytes
        return target
    }

    // Small FP32 intermediates use one integrity-checked file, never the weights.
    mutating func store(_ samples:[Float],frames:Int,key:String) throws {
        guard fits(samples.count*4+68) else { return }
        let url = root.appendingPathComponent(key+".tensor")
        var frames = UInt32(frames).littleEndian
        var data = withUnsafeBytes(of:&frames) { Data($0) }
        samples.withUnsafeBytes { data.append(contentsOf:$0) }
        data.append(contentsOf:WorkflowFingerprint.digest(data).utf8)
        try data.write(to:url,options:.atomic)
        used += data.count
    }

    func tensor(_ key:String) -> (frames:Int, samples:[Float])? {
        let url = root.appendingPathComponent(key+".tensor")
        guard prepared, let size = Self.size(url), (72...9_000_000).contains(size), size.isMultiple(of:4),
              let data = try? Data(contentsOf:url), data.count == size,
              data.suffix(64).elementsEqual(WorkflowFingerprint.digest(data.dropLast(64)).utf8) else { return nil }
        let frames = data.withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) }
        let samples = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self).dropFirst().dropLast(16)) }
        guard samples.allSatisfy(\.isFinite) else { return nil }
        return (frames,samples)
    }
}

/// A bounded, in-memory index of successfully verified exports. Check the
/// output file too, so external replacement cannot reuse stale results.
final class MovieMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var items = [(URL, String, String)]()

    static func stamp(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let inode = attributes[.systemFileNumber] as? NSNumber,
              let date = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber else { throw Issue("Missing file metadata") }
        return [url.path, inode.stringValue, String(date.timeIntervalSince1970.bitPattern), size.stringValue].joined(separator: "|")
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
