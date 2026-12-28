import Foundation
#if os(iOS)
import os
#endif

/// Sparse FP16 constants in the installed, digest-verified SFT MIL program.
/// Only materialize the projection being multiplied. The three shared zero
/// bias blobs occur once, inside layer zero, and are omitted from the index.
final class ACEDiTWeights {
    private struct Blob {
        var offset:Int
        var bytes:Int
        var type:UInt32
    }
    private let file:FileHandle
    private let blobs:[Blob]
    private static let invalid = Issue("DiT · Incompatible SFT weights · أوزان غير متوافقة")

    static func canRetain(_ bytes: Int) -> Bool {
        #if os(iOS)
        return Int(os_proc_available_memory()) > 640 * 1024 * 1024 + bytes
        #else
        return true
        #endif
    }

    static func checkpoint() throws {
        try Task.checkCancellation()
        #if os(iOS)
        let headroom = os_proc_available_memory()
        if headroom > 0 && headroom < 256 * 1024 * 1024 {
            throw Issue("DiT · Low memory. Close other apps and retry. · الذاكرة المتاحة منخفضة. أغلق التطبيقات الأخرى وأعد المحاولة.")
        }
        #endif
        #if os(iOS) || os(macOS)
        if ProcessInfo.processInfo.thermalState == .critical {
            throw Issue("DiT · Let the device cool down · اترك الجهاز يبرد")
        }
        #endif
    }

    init(url:URL) throws {
        let handle = try FileHandle(forReadingFrom:url)
        let length = try handle.seekToEnd()
        guard length == 2_400_756_160 else { throw Self.invalid }
        var list = [Blob]()
        var offset = 0
        for i in -1..<776 {
            try Task.checkCancellation()
            try handle.seek(toOffset:UInt64(offset))
            guard let header = try handle.read(upToCount:64),header.count == 64 else { throw Self.invalid }
            let h = header.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            if i == -1 {
                guard h[0] == 776,h[1] == 2 else { throw Self.invalid }
                offset = 64
                continue
            }
            guard h[0] == 0xdeadbeef,h[3] == 0,h[5] == 0,Int(h[4]) == offset+64 else { throw Self.invalid }
            let entry = Blob(offset:Int(h[4]),bytes:Int(h[2]),type:h[1])
            offset = (entry.offset+entry.bytes+63)/64*64
            guard offset <= length else { throw Self.invalid }
            if i == 30 || i == 34 || i == 54 {
                guard entry.bytes <= 12288, let bias = try handle.read(upToCount:entry.bytes),
                      bias.count == entry.bytes, bias.allSatisfy({ $0 == 0 }) else { throw Self.invalid }
            } else { list.append(entry) }
        }
        guard offset == length,list[769].offset == 2_400_219_264 else { throw Self.invalid }
        file = handle
        blobs = list
    }

    private func read(_ b:Blob) throws -> Data {
        try file.seek(toOffset:UInt64(b.offset))
        guard let data = try file.read(upToCount:b.bytes),data.count == b.bytes else { throw Self.invalid }
        return data
    }

    func dense(_ index:Int,_ count:Int) throws -> [Float] {
        let blob = blobs[index]
        guard blob.bytes == count*2,blob.type == 1 else { throw Self.invalid }
        return try read(blob).withUnsafeBytes { ACETensors.expandHalf($0,count:count) }
    }

    func sparse(_ index:Int,_ count:Int) throws -> [Float] {
        try Self.checkpoint()
        let data = blobs[index], mask = blobs[index+1]
        guard data.type == 1,data.bytes <= count*2,data.bytes.isMultiple(of:2),
              mask.type == 9,mask.bytes*8 == count else { throw Self.invalid }
        let bits = try read(mask)
        let values = try read(data)
        #if arch(arm64) && RESONA_RUST
        // Unpack and widen in one pass. No dense FP16 scratch matrix.
        if !values.isEmpty {
            return try [Float](unsafeUninitializedCapacity:count) { output, initialized in
                let valid = bits.withUnsafeBytes { rawMask in
                    values.withUnsafeBytes { rawValues in
                        resona_unpack_half(rawMask.bindMemory(to:UInt8.self).baseAddress, bits.count,
                                           rawValues.bindMemory(to:UInt16.self).baseAddress, values.count/2,
                                           output.baseAddress)
                    }
                }
                guard valid != 0 else { throw Self.invalid }
                initialized = count
            }
        }
        #endif
        // Scatter directly into binary16. A single widening pass avoids
        // a second FP32 copy of the nonzero weights.
        var half = [UInt16](repeating:0,count:count)
        try values.withUnsafeBytes { raw in
            let packed = raw.bindMemory(to:UInt16.self)
            try bits.withUnsafeBytes { maskBytes in
                var j = 0
                for (i,byte) in maskBytes.bindMemory(to:UInt8.self).enumerated() {
                    guard j + byte.nonzeroBitCount <= packed.count else { throw Self.invalid }
                    var live = byte
                    while live != 0 {
                        half[8*i+live.trailingZeroBitCount] = packed[j]
                        live &= live-1
                        j += 1
                    }
                }
                guard j == packed.count else { throw Self.invalid }
            }
        }
        return half.withUnsafeBytes { ACETensors.expandHalf($0,count:count) }
    }
}
