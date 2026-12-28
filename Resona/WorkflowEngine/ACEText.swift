import Accelerate
import Foundation

/// Bounded-memory FP32 path for the pinned SFT Qwen3 model. The MIL program
/// expands 197 sparse constants, including a 151669 x 1024 embedding table.
/// Only read the selected embedding rows and one projection at a time.
/// The blob order and sizes below are specific to ACEPackage.revision.
final class ACEText {
    private struct Blob {
        let offset: Int
        let bytes: Int
        let type: UInt32
    }
    private let file: FileHandle
    private let blobs: [Blob]
    private static let invalid = Issue("Qwen3 · Invalid SFT weights · تحقّق من ملفات النموذج")

    init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom:url)
        let length = try handle.seekToEnd()
        guard length == 1_980_034_496 else { throw Self.invalid }
        var items = [Blob]()
        var offset = 0
        for index in 0...511 {
            try Task.checkCancellation()
            try handle.seek(toOffset:UInt64(offset))
            guard let data = try handle.read(upToCount:64), data.count == 64 else { throw Self.invalid }
            let h = data.withUnsafeBytes { Array($0.bindMemory(to:UInt32.self)) }
            if index == 0 {
                guard h[0] == 511, h[1] == 2 else { throw Self.invalid }
                offset = 64
                continue
            }
            guard h[0] == 0xDEADBEEF, h[3] == 0, h[5] == 0, h[4] == offset+64 else { throw Self.invalid }
            let blob = Blob(offset:Int(h[4]),bytes:Int(h[2]),type:h[1])
            offset = (blob.offset+blob.bytes+63) / 64 * 64
            guard offset <= length else { throw Self.invalid }
            items.append(blob)
        }
        guard items[506].offset == 1_980_005_312, offset == length else { throw Self.invalid }
        file = handle
        blobs = items
    }

    private func read(_ blob: Blob, start: Int = 0, bytes: Int) throws -> Data {
        try Task.checkCancellation()
        guard start >= 0, bytes >= 0, start+bytes <= blob.bytes else { throw Self.invalid }
        try file.seek(toOffset:UInt64(blob.offset+start))
        guard let data = try file.read(upToCount:bytes), data.count == bytes else { throw Self.invalid }
        return data
    }

    private func vector(_ index: Int, _ size: Int) throws -> [Float] {
        let blob = blobs[index]
        guard blob.type == 2, blob.bytes == size*4 else { throw Self.invalid }
        return try read(blob,bytes:blob.bytes).withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }

    private func mask(_ index: Int, _ count: Int) throws -> Data {
        let blob = blobs[index+1]
        guard blobs[index].type == 2, blob.type == 9, blob.bytes == count/8 else { throw Self.invalid }
        return try read(blob,bytes:blob.bytes)
    }

    // Core ML UINT1 is packed least-significant bit first. Check the number
    // of set bits before accessing each packed FP32 row or projection.
    private func expand(_ index: Int, mask: Data, start: Int = 0, bytes: Int) throws -> [Float] {
        guard bytes.isMultiple(of:4), bytes <= mask.count*32 else { throw Self.invalid }
        let packed = try read(blobs[index],start:start,bytes:bytes)
        return try packed.withUnsafeBytes { raw in
            let values = raw.bindMemory(to:Float.self)
            #if arch(arm64) && RESONA_RUST
            if !values.isEmpty {
                return try [Float](unsafeUninitializedCapacity:mask.count*8) { output, initialized in
                    let valid = mask.withUnsafeBytes { bitmap in
                        resona_unpack_float(bitmap.bindMemory(to:UInt8.self).baseAddress, mask.count,
                                            values.baseAddress,values.count,output.baseAddress)
                    }
                    guard valid != 0 else { throw Self.invalid }
                    initialized = output.count
                }
            }
            #endif
            var output = [Float](repeating:0,count:mask.count*8)
            var cursor = 0
            for (i,bits) in mask.enumerated() {
                guard cursor + bits.nonzeroBitCount <= values.count else { throw Self.invalid }
                var live = bits
                while live != 0 {
                    output[i*8+live.trailingZeroBitCount] = values[cursor]
                    cursor += 1
                    live &= live-1
                }
            }
            guard cursor == values.count else { throw Self.invalid }
            return output
        }
    }

    private func embeddings(_ ids: [Int]) throws -> [Float] {
        let bits = try mask(0,151669*1024)
        var rows = [Int:[Float]]()
        var position = 0, offset = 0
        for id in Set(ids).sorted() {
            guard (0..<151669).contains(id) else { throw Self.invalid }
            let start = id*128
            for i in position..<start { offset += bits[i].nonzeroBitCount*4 }
            position = start
            let row = bits.subdata(in:start..<(start+128))
            let size = row.reduce(0) { $0+$1.nonzeroBitCount*4 }
            rows[id] = try expand(0,mask:row,start:offset,bytes:size)
        }
        return ids.flatMap { rows[$0] ?? [] }
    }

    private func linear(_ x: [Float], _ index: Int, _ input: Int, _ output: Int) throws -> [Float] {
        let w = try expand(index,mask:mask(index,input*output),bytes:blobs[index].bytes)
        let n = x.count/input
        var y = [Float](repeating:0,count:n*output)
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,Int32(n),Int32(output),Int32(input),
                    1,x,Int32(input),w,Int32(input),0,&y,Int32(output))
        let bias = try vector(output == 2048 ? 508 : output == 1024 ? 509 : 510,output)
        if bias.contains(where: { $0 != 0 }) {
            for i in y.indices { y[i] += bias[i%output] }
        }
        return y
    }

    private func norm(_ input: [Float], _ index: Int, width: Int = 1024) throws -> [Float] {
        let w = try vector(index,width)
        var x = input
        for i in stride(from:0,to:x.count,by:width) {
            var sum: Float = 0
            for j in 0..<width { sum += x[i+j]*x[i+j] }
            let scale = 1 / sqrt(sum/Float(width)+1e-6)
            for j in 0..<width { x[i+j] *= scale*w[j] }
        }
        return x
    }

    private func rotate(_ x: inout [Float], _ heads: Int, _ frequency: [Float]) {
        for t in 0..<(x.count/(heads*128)) {
            for i in 0..<64 {
                let angle = Float(t)*frequency[i]
                let c = cos(angle), s = sin(angle)
                for h in 0..<heads {
                    let a = (t*heads+h)*128+i
                    let u = x[a], v = x[a+64]
                    x[a] = u*c-v*s
                    x[a+64] = u*s+v*c
                }
            }
        }
    }

    private func attention(_ x: [Float], _ base: Int, _ frequency: [Float]) throws -> [Float] {
        let n = x.count/1024
        var q = try norm(linear(x,base+1,1024,2048),base+3,width:128)
        var k = try norm(linear(x,base+4,1024,1024),base+6,width:128)
        let v = try linear(x,base+7,1024,1024)
        rotate(&q,16,frequency)
        rotate(&k,8,frequency)
        var y = [Float](repeating:0,count:n*2048)
        var scores = [Float](repeating:0,count:n*n)
        let rows = Int32(n)
        for h in 0..<16 {
            try Task.checkCancellation()
            q.withUnsafeBufferPointer { a in
                k.withUnsafeBufferPointer { b in
                    cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,rows,rows,128,1/sqrt(128),
                                a.baseAddress!+h*128,2048,b.baseAddress!+(h/2)*128,1024,0,&scores,rows)
                }
            }
            // All supplied tokens are valid. Qwen uses causal attention.
            for i in 0..<n {
                let start = i*n
                let peak = scores[start...(start+i)].max()!
                var total: Float = 0
                for j in 0..<n {
                    let value: Float = j <= i ? exp(scores[start+j]-peak) : 0
                    scores[start+j] = value
                    total += value
                }
                for j in 0...i { scores[start+j] /= total }
            }
            v.withUnsafeBufferPointer { values in
                y.withUnsafeMutableBufferPointer { dst in
                    cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,rows,128,rows,1,
                                scores,rows,values.baseAddress!+(h/2)*128,1024,0,dst.baseAddress!+h*128,2048)
                }
            }
        }
        return try linear(y,base+9,2048,1024)
    }

    func encode(_ ids: [Int], progress: (Int) -> Void) throws -> [Float] {
        guard (16...256).contains(ids.count) else { throw Issue("Qwen3 · token count") }
        var x = try embeddings(ids)
        let frequency = try vector(507,64)
        for layer in 0..<28 {
            #if os(iOS) || os(macOS)
            if ProcessInfo.processInfo.thermalState == .critical {
                throw Issue("Cool down the device · اترك الجهاز يبرد")
            }
            #endif
            let base = 2+layer*18
            let a = try attention(norm(x,base),base,frequency)
            for j in x.indices { x[j] += a[j] }
            let y = try norm(x,base+11)
            var gate = try linear(y,base+12,1024,3072)
            let up = try linear(y,base+14,1024,3072)
            for j in gate.indices { gate[j] = gate[j]*up[j]/(1+exp(-gate[j])) }
            let delta = try linear(gate,base+16,3072,1024)
            for j in x.indices { x[j] += delta[j] }
            guard x.allSatisfy(\.isFinite) else { throw Issue("Qwen3 · numerical error") }
            progress(layer+1)
        }
        let output = try norm(x,506)
        guard output.allSatisfy(\.isFinite) else { throw Issue("Qwen3 · numerical error") }
        return output
    }
}
