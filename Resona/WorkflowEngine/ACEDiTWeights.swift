import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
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

    // Per-solve storage. Only the current layer is unpacked. The large
    // timestep projection must not pin a 96 MiB buffer for the entire solve.
    private var workspace = [Float]()
    private var packed = [UInt16]()
    private static let halfTable: [Float] = {
        (0...65535).map { UInt16($0) }.withUnsafeBytes {
            ACETensors.expandHalf($0,count:65536)
        }
    }()

    func sparse(_ index:Int,_ count:Int) throws -> [Float] {
        try withProjection(index,count) { Array(UnsafeBufferPointer(start:$0,count:count)) }
    }

    func withProjection<T>(_ index:Int,_ count:Int,_ body:(UnsafePointer<Float>) -> T) throws -> T {
        try Self.checkpoint()
        let data = blobs[index], mask = blobs[index+1]
        guard data.type == 1,data.bytes <= count*2,data.bytes.isMultiple(of:2),
              mask.type == 9,mask.bytes*8 == count else { throw Self.invalid }
        let maskStart = mask.offset-data.offset
        let length = maskStart+mask.bytes
        guard maskStart >= data.bytes, maskStart-data.bytes < 128 else { throw Self.invalid }

        // A single contiguous positional read includes the aligned mask
        // header. Short reads never expose contents of the previous layer.
        let words = ((length+131071)/131072)*65536
        let transient = count > 6144*2048
        if transient || workspace.count < count { workspace = [] }
        if transient || packed.count < words { packed = [] }
        defer {
            if transient {
                workspace = []
                packed = []
            }
        }
        if packed.isEmpty { packed = [UInt16](repeating:0,count:words) }
        let descriptor = file.fileDescriptor
        try packed.withUnsafeMutableBytes { raw in
            var position = 0
            while position < length {
                let n = pread(descriptor,raw.baseAddress!+position,length-position,off_t(data.offset+position))
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Self.invalid }
                position += n
            }
        }
        if workspace.isEmpty { workspace = [Float](repeating:0,count:count) }
        try packed.withUnsafeBufferPointer { values in
            let bits = UnsafeRawPointer(values.baseAddress!).advanced(by:maskStart).assumingMemoryBound(to:UInt8.self)
            try workspace.withUnsafeMutableBufferPointer { output in
                #if arch(arm64) && RESONA_RUST
                guard resona_unpack_half(bits,mask.bytes,values.baseAddress,data.bytes/2,output.baseAddress) != 0
                    else { throw Self.invalid }
                #else
                let table = Self.halfTable
                memset(output.baseAddress!,0,count*MemoryLayout<Float>.stride)
                var j = 0
                for i in 0..<mask.bytes {
                    var live = bits[i]
                    guard j+live.nonzeroBitCount <= data.bytes/2 else { throw Self.invalid }
                    while live != 0 {
                        output[8*i+live.trailingZeroBitCount] = table[Int(values[j])]
                        live &= live-1
                        j += 1
                    }
                }
                guard j == data.bytes/2 else { throw Self.invalid }
                #endif
            }
        }
        try Task.checkCancellation()
        return workspace.withUnsafeBufferPointer { body($0.baseAddress!) }
    }
}
