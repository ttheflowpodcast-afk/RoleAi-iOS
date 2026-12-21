import Foundation
// Only read the pinned model files. Archive names never become output URLs.
final class ModelArchive {
    private struct Entry {
        let header: Int
        let compressed: Int
        let size: Int
        let method: Int
    }

    private let file: FileHandle
    private var entries = [String: Entry]()
    private static let invalid = Issue("ملف ZIP غير صالح. اختر أرشيف نماذج RoleAi كاملًا من تطبيق الملفات.")
    private static let chunk = 1024 * 1024

    init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        let length = try file.seekToEnd()
        guard length >= 22, length <= 700_000_000 else { throw Self.invalid }
        let tailSize = min(Int(length), 65557)
        let tail = try read(Int(length) - tailSize, tailSize)
        guard let end = stride(from: tailSize-22, through: 0, by: -1).first(where: {
            tail.le32($0) == 0x06054b50 && $0 + 22 + tail.le16($0+20) == tailSize
        }) else { throw Self.invalid }
        let count = tail.le16(end+10)
        let size = tail.le32(end+12)
        let start = tail.le32(end+16)
        guard (1...1024).contains(count), size <= 2_000_000, start+size <= Int(length),
              tail.le32(end+4) == 0 else { throw Self.invalid }
        let table = try read(start, size)
        var offset = 0
        var allow = Set(ModelFiles.hashes.keys).union(AdditionalModels.hashes.keys).union(PremiumModels.hashes.keys).union(StudioModels.hashes.keys)
        allow.formUnion(SpeakerFiles.hashes.keys)
        allow.formUnion(FlowFiles.hashes.keys)
        allow.formUnion(XVCFiles.items)
        allow.formUnion(XVCUpgrade.items)
        for i in 0..<8 { allow.insert("Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin.part0" + String(i)) }
        for _ in 0..<count {
            guard offset+46 <= table.count, table.le32(offset) == 0x02014b50 else { throw Self.invalid }
            let nameStart = offset+46
            let nameEnd = nameStart+table.le16(offset+28)
            let next = nameEnd+table.le16(offset+30)+table.le16(offset+32)
            guard next <= table.count else { throw Self.invalid }
            defer { offset = next }
            let name = String(decoding: table[nameStart..<nameEnd], as: UTF8.self)
            guard !name.hasPrefix("__MACOSX/"), !name.contains("../") else { continue }
            guard let key = allow.first(where: { name == $0 || name.hasSuffix("/" + $0) }) else { continue }
            let entry = Entry(header: table.le32(offset+42), compressed: table.le32(offset+20),
                              size: table.le32(offset+24), method: table.le16(offset+10))
            guard entries[key] == nil, table.le16(offset+8) & 1 == 0,
                  entry.method == 0 || entry.method == 8,
                  entry.header + 30 + entry.compressed <= start,
                  (1...400_000_000).contains(entry.size) else { throw Self.invalid }
            entries[key] = entry
        }
        let markers = ["features.f32","SpeakerPrintIn.f32","MeanStepIn.f32"] + XVCFiles.numbers.map(XVCFiles.marker) + XVCUpgrade.indices.map(XVCUpgrade.marker)
        guard markers.filter({ entries[$0] != nil }).count == 1 else { throw Self.invalid }
    }

    deinit { try? file.close() }

    private func read(_ offset: Int, _ count: Int) throws -> Data {
        try file.seek(toOffset: UInt64(offset))
        guard let bytes = try file.read(upToCount: count), bytes.count == count else { throw Self.invalid }
        return bytes
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func stream(_ name: String, consume: (Data) throws -> Void) throws {
        guard let entry = entries[name] else { throw Issue("ملف ناقص داخل ZIP · " + name) }
        let header = try read(entry.header,30)
        guard header.le32(0) == 0x04034b50, header.le16(8) == entry.method else { throw Self.invalid }
        let start = entry.header+30+header.le16(26)+header.le16(28)
        if entry.method == 0 {
            guard entry.size == entry.compressed else { throw Self.invalid }
            for offset in stride(from: 0, to: entry.size, by: Self.chunk) {
                try consume(read(start+offset,min(Self.chunk,entry.size-offset)))
            }
            return
        }
        guard entry.compressed > 0, entry.compressed <= 400_000_000 else { throw Self.invalid }
        try ZipInflate.decode(read(start, entry.compressed), size: entry.size, consume: consume)
    }
}

private extension Data {
    func le16(_ i: Int) -> Int { Int(self[i]) | (Int(self[i+1]) << 8) }
    func le32(_ i: Int) -> Int { le16(i) | (le16(i+2) << 16) }
}
