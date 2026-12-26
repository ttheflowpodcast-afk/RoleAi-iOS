import Foundation

extension ModelInstall {
    // Only read a recipe after the installer has verified its pinned SHA-256.
    // Each record contains a literal byte count and a span in the base tensor file.
    static func assemble(_ root: URL, name: String) throws {
        let suffix = ".mlpackage/Data/com.apple.CoreML/weights/weight.bin"
        let recipe = root.appendingPathComponent(name + ".parts")
        let target = root.appendingPathComponent(name + suffix)
        let original = root.appendingPathComponent((name.hasPrefix("Encoder") ? "Encoder" : "Decoder") + suffix)
        let fm = FileManager.default
        let data = try Data(contentsOf: recipe)
        let half = name.hasSuffix("Fast")
        let input = try FileHandle(forReadingFrom: original)
        defer { try? input.close() }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard fm.createFile(atPath: target.path, contents: nil) else { throw Issue(name) }
        let sink = try FileHandle(forWritingTo: target)
        defer { try? sink.close() }
        var hash = ModelDigest()
        var written = 0
        var cursor = 0
        func number() throws -> Int {
            guard cursor+4 <= data.count else { throw Issue(name) }
            defer { cursor += 4 }
            return data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))) }
        }
        func emit(_ block: Data) throws {
            written += block.count
            guard written <= 400_000_000 else { throw Issue(name) }
            block.withUnsafeBytes { hash.update($0) }
            try sink.write(contentsOf: block)
        }
        while cursor < data.count {
            try Task.checkCancellation()
            let literal = try number()
            let offset = try number()
            var count = try number()
            guard cursor+literal <= data.count else { throw Issue(name) }
            if literal > 0 { try emit(data.subdata(in: cursor..<(cursor+literal))) }
            cursor += literal
            try input.seek(toOffset: UInt64(offset))
            while count > 0 {
                try Task.checkCancellation()
                guard let bytes = try input.read(upToCount: min(count,1_048_576)), !bytes.isEmpty else { throw Issue(name) }
                if half {
                    guard bytes.count.isMultiple(of: 4) else { throw Issue(name) }
                    var reduced = Data(count: bytes.count/2)
                    bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                        reduced.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                            for i in 0..<(raw.count/4) {
                                let value = raw.loadUnaligned(fromByteOffset:i*4,as:Float.self)
                                dst.storeBytes(of:Float16(value).bitPattern.littleEndian,toByteOffset:i*2,as:UInt16.self)
                            }
                        }
                    }
                    try emit(reduced)
                } else {
                    try emit(bytes)
                }
                count -= bytes.count
            }
        }
        let digest = hash.finalize().map { String(format: "%02x",$0) }.joined()
        guard digest == (StudioModels.weights[name] ?? PremiumModels.weights[name] ?? AdditionalModels.weights[name]) else { throw Issue("SHA-256 · " + name) }
        try fm.removeItem(at: recipe)
    }
}
