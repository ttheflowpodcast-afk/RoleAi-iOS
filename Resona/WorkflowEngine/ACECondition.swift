import Accelerate
import Foundation

// The SFT bundle stores the lyric and timbre transformers outside Core ML.
// Read one FP32 projection at a time instead of materializing the 2.43 GB checkpoint.
struct ACETensors {
    private struct Entry: Decodable {
        let dtype: String
        let shape: [Int]
        let data_offsets: [Int]
    }
    private let entries: [String:Entry]
    private let file: FileHandle
    private let base: Int

    init(_ path:String) throws {
        let url = ACEPackage.root.appendingPathComponent(path+".safetensors")
        file = try FileHandle(forReadingFrom:url)
        guard let prefix = try file.read(upToCount:8), prefix.count == 8 else { throw Issue(path) }
        let size = prefix.withUnsafeBytes { $0.loadUnaligned(as:UInt64.self) }
        guard size < 1<<20, let data = try file.read(upToCount:Int(size)) else { throw Issue(path) }
        base = 8+Int(size)
        entries = try JSONDecoder().decode([String:Entry].self,from:data)
    }

    func floats(_ name:String,_ shape:[Int]) throws -> [Float] {
        try Task.checkCancellation()
        guard let entry = entries[name], entry.shape == shape, entry.dtype == "F32",
              entry.data_offsets.count == 2 else { throw Issue(name) }
        let bytes = shape.reduce(1,*)*4
        try file.seek(toOffset:UInt64(base+entry.data_offsets[0]))
        guard let data = try file.read(upToCount:bytes),data.count == bytes else { throw Issue(name) }
        return data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }

    static func expandHalf(_ buffer:UnsafeRawBufferPointer,count:Int) -> [Float] {
        #if os(macOS) && arch(x86_64)
        // Swift does not expose Float16 on Intel Macs. Widen the same IEEE binary16 values.
        return buffer.bindMemory(to:UInt16.self).prefix(count).map { bits in
            let sign = UInt32(bits & 0x8000) << 16
            let exponent = UInt32((bits >> 10) & 31)
            let fraction = UInt32(bits & 1023)
            if exponent == 0 {
                let subnormal = Float(fraction) / 16777216
                return sign == 0 ? subnormal : -subnormal
            }
            let biased:UInt32 = exponent == 31 ? 255 : exponent + 112
            return Float(bitPattern:sign | (biased << 23) | (fraction << 13))
        }
        #else
        return buffer.bindMemory(to:Float16.self).prefix(count).map(Float.init)
        #endif
    }

    func lookup(_ ids:[Int]) throws -> [Float] {
        let name = "embed_tokens.weight"
        guard let entry = entries[name],entry.shape == [151669,1024],entry.dtype == "F16" else { throw Issue(name) }
        var result = [Float]()
        for id in ids {
            guard (0..<151669).contains(id) else { throw Issue(name) }
            try file.seek(toOffset:UInt64(base+entry.data_offsets[0]+id*2048))
            guard let data = try file.read(upToCount:2048),data.count == 2048 else { throw Issue(name) }
            data.withUnsafeBytes { result.append(contentsOf:Self.expandHalf($0,count:1024)) }
        }
        return result
    }

    func project(_ x:[Float],_ name:String,_ input:Int,_ output:Int) throws -> [Float] {
        let rows = x.count/input
        let w = try floats(name+".weight",[output,input])
        var y = [Float](repeating:0,count:rows*output)
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,Int32(rows),Int32(output),Int32(input),
                    1,x,Int32(input),w,Int32(input),0,&y,Int32(output))
        if entries[name+".bias"] != nil {
            let bias = try floats(name+".bias",[output])
            for i in y.indices { y[i] += bias[i%output] }
        }
        return y
    }

    private func norm(_ input:[Float],_ name:String,width:Int = 2048) throws -> [Float] {
        let weight = try floats(name+".weight",[width])
        var x = input
        for start in stride(from:0,to:x.count,by:width) {
            var sum:Float = 0
            for j in 0..<width { sum += x[start+j]*x[start+j] }
            let scale = 1/sqrt(sum/Float(width)+1e-6)
            for j in 0..<width { x[start+j] *= scale*weight[j] }
        }
        return x
    }

    private func rotate(_ x:inout [Float],heads:Int) {
        for i in 0..<64 {
            let frequency = pow(Float(1_000_000),-Float(i)/64)
            for t in 0..<(x.count/(heads*128)) {
                let angle = Float(t)*frequency
                let c = cos(angle), s = sin(angle)
                for head in 0..<heads {
                    let p = (t*heads+head)*128+i
                    let a = x[p], b = x[p+64]
                    x[p] = a*c-b*s
                    x[p+64] = a*s+b*c
                }
            }
        }
    }

    private func attention(_ x:[Float],_ path:String,sliding:Bool) throws -> [Float] {
        let n = x.count/2048
        var q = try norm(project(x,path+"q_proj",2048,2048),path+"q_norm",width:128)
        var k = try norm(project(x,path+"k_proj",2048,1024),path+"k_norm",width:128)
        let v = try project(x,path+"v_proj",2048,1024)
        rotate(&q,heads:16)
        rotate(&k,heads:8)
        var y = [Float](repeating:0,count:x.count)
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
            for i in 0..<n {
                let lo = sliding ? max(0,i-128) : 0
                let hi = sliding ? min(n,i+129) : n
                let start = i*n
                let peak = scores[(start+lo)..<(start+hi)].max()!
                var total: Float = 0
                for j in 0..<n {
                    let value = j >= lo && j < hi ? exp(scores[start+j]-peak) : 0
                    scores[start+j] = value
                    total += value
                }
                for j in lo..<hi { scores[start+j] /= total }
            }
            v.withUnsafeBufferPointer { values in
                y.withUnsafeMutableBufferPointer { destination in
                    cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,rows,128,rows,1,
                                scores,rows,values.baseAddress!+(h/2)*128,1024,0,destination.baseAddress!+h*128,2048)
                }
            }
        }
        return try project(y,path+"o_proj",2048,2048)
    }

    func encode(_ input:[Float],lyrics:Bool) throws -> [Float] {
        let prefix = lyrics ? "encoder.lyric_encoder." : "encoder.timbre_encoder."
        var x = try project(input,prefix+"embed_tokens",lyrics ? 1024 : 64,2048)
        for i in 0..<(lyrics ? 8 : 4) {
            try autoreleasepool {
                let path = prefix+"layers.\(i)."
                let a = try attention(norm(x,path+"input_layernorm"),path+"self_attn.",sliding:i.isMultiple(of:2))
                for j in x.indices { x[j] += a[j] }
                let y = try norm(x,path+"post_attention_layernorm")
                var gate = try project(y,path+"mlp.gate_proj",2048,6144)
                let up = try project(y,path+"mlp.up_proj",2048,6144)
                for j in gate.indices { gate[j] = gate[j]*up[j]/(1+exp(-gate[j])) }
                let delta = try project(gate,path+"mlp.down_proj",6144,2048)
                for j in x.indices { x[j] += delta[j] }
            }
        }
        let result = try norm(x,prefix+"norm")
        return lyrics ? result : Array(result.prefix(2048))
    }
}
