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
        if let available = try? root.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           available < Int64(bytes) + 512 * 1024 * 1024 { return false }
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
