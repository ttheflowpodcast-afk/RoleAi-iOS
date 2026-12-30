import Foundation
import Accelerate

/// Full 24-layer ACE-Step SFT flow transformer. Classifier-free guidance
/// branches share each weight read, but never attend to each other.
final class ACEDiT {
    private let weights:ACEDiTWeights
    private let rotary:[Float]
    private let conditioning:[Float]
    private let tokens:Int
    private var projector = ACEGuidance()
    private let guidance:Float
    private let branches:Int
    // Only text/lyric/timbre K/V projections are invariant across steps.
    // Scoped to this solve. Never reuse self-attention, queries or noise.
    private struct Projection {
        var keys: [Float]
        var values: [Float]
    }
    private var projections = [Int:Projection]()
    private var projectionBytes = 0
    private let projectionLimit = 192 * 1024 * 1024
    private let difference:([Float],[Float])

    init(url:URL,states:[Float],empty:[Float],guidance:Float) throws {
        guard states.count.isMultiple(of:2048), (1...1025).contains(states.count/2048),
              empty.count == 2048 else { throw Issue("DiT · conditioning dimensions") }
        let w = try ACEDiTWeights(url:url)
        weights = w
        rotary = try w.dense(24,64)
        self.guidance = guidance
        branches = guidance > 1 ? 2 : 1
        tokens = states.count/2048
        var batch = states
        if guidance > 1 { for _ in 0..<tokens { batch += empty } }
        conditioning = try Self.linear(w,batch,21,2048,2048,bias:true)
        // This SFT scheduler always sets timestep_r == timestep.
        difference = try Self.time(w,0,10)
    }

    private static func linear(_ w:ACEDiTWeights,_ input:[Float],_ index:Int,_ width:Int,_ out:Int,
                               bias:Bool = false) throws -> [Float] {
        let n = input.count/width
        var result = [Float](repeating:0,count:n*out)
        try w.withProjection(index,width*out) { weight in
            cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,Int32(n),Int32(out),Int32(width),1,
                        input,Int32(width),weight,Int32(width),0,&result,Int32(out))
        }
        if bias {
            let offset = try w.dense(index+2,out)
            for i in result.indices { result[i] += offset[i%out] }
        }
        return result
    }

    private static func silu(_ x:Float) -> Float { x/(1+exp(-x)) }

    private static func time(_ w:ACEDiTWeights,_ t:Float,_ base:Int) throws -> ([Float],[Float]) {
        let phase = try w.dense(0,128).map { $0*t*1000 }
        let features = phase.map { cos($0) } + phase.map { sin($0) }
        let a = try linear(w,features,base,256,2048,bias:true)
        let b = try linear(w,a.map(silu),base+3,2048,2048,bias:true)
        return (b,try linear(w,b.map(silu),base+6,2048,12288,bias:true))
    }

    private func norm(_ input:[Float],_ index:Int,_ width:Int = 2048) throws -> [Float] {
        let scale = try weights.dense(index,width)
        var x = input
        for start in stride(from:0,to:x.count,by:width) {
            var sum:Float = 0
            for j in 0..<width { sum += x[start+j]*x[start+j] }
            let inverse = 1/sqrt(sum/Float(width)+1e-6)
            for j in 0..<width { x[start+j] *= inverse*scale[j] }
        }
        return x
    }

    private func modulate(_ x:[Float],_ normIndex:Int,_ table:[Float],_ base:Int) throws -> [Float] {
        var y = try norm(x,normIndex)
        for i in y.indices {
            let j = base+i%2048
            y[i] = y[i]*(1+table[j+2048])+table[j]
        }
        return y
    }

    // Frequencies and positions are identical across heads, layers and steps.
    private var phases = [(Float,Float)]()

    private func rotate(_ x:inout [Float],heads:Int,frames:Int) {
        while phases.count < frames*64 {
            let a = Float(phases.count/64)*rotary[phases.count%64]
            phases.append((cos(a),sin(a)))
        }
        for t in 0..<frames {
            for i in 0..<64 {
                let (c,s) = phases[t*64+i]
                for b in 0..<branches {
                    for h in 0..<heads {
                        let j = ((b*frames+t)*heads+h)*128+i
                        let l = x[j], r = x[j+64]
                        x[j] = c*l-s*r
                        x[j+64] = s*l+c*r
                    }
                }
            }
        }
    }

    private func attention(_ x:[Float],_ base:Int,cross:Bool,sliding:Bool) throws -> [Float] {
        let n = x.count/(2048*branches)
        let m = cross ? tokens : n
        let context = cross ? conditioning : x
        var q = try norm(Self.linear(weights,x,base,2048,2048),base+2,128)
        var k: [Float]
        let v: [Float]
        if projectionBytes > 0 && !ACEDiTWeights.canRetain(0) {
            projections.removeAll()
            projectionBytes = 0
        }
        if cross, let hit = projections[base] {
            k = hit.keys
            v = hit.values
        } else {
            k = try norm(Self.linear(weights,context,base+3,2048,1024),base+5,128)
            v = try Self.linear(weights,context,base+6,2048,1024)
            if cross {
                let bytes = (k.count + v.count) * MemoryLayout<Float>.stride
                if bytes + projectionBytes <= projectionLimit && ACEDiTWeights.canRetain(bytes) {
                    projections[base] = Projection(keys:k,values:v)
                    projectionBytes += bytes
                }
            }
        }
        if !cross {
            rotate(&q,heads:16,frames:n)
            rotate(&k,heads:8,frames:n)
        }
        var result = [Float](repeating:0,count:x.count)
        var scores = [Float](repeating:0,count:n*m)
        let rows = Int32(n), cols = Int32(m)
        for branch in 0..<branches {
            for h in 0..<16 {
                try Task.checkCancellation()
                let qi = branch*n*2048+h*128
                let ki = branch*m*1024+(h/2)*128
                q.withUnsafeBufferPointer { a in
                    k.withUnsafeBufferPointer { b in
                        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,rows,cols,128,1/sqrt(128),
                                    a.baseAddress!+qi,2048,b.baseAddress!+ki,1024,0,&scores,cols)
                    }
                }
                for i in 0..<n {
                    let start = i*m
                    let lo = sliding ? max(0,i-128) : 0
                    let hi = sliding ? min(m,i+129) : m
                    let peak = scores[(start+lo)..<(start+hi)].max()!
                    var sum:Float = 0
                    if lo > 0 { for j in 0..<lo { scores[start+j] = 0 } }
                    if hi < m { for j in hi..<m { scores[start+j] = 0 } }
                    for j in lo..<hi {
                        let value = exp(scores[start+j]-peak)
                        scores[start+j] = value
                        sum += value
                    }
                    for j in lo..<hi { scores[start+j] /= sum }
                }
                v.withUnsafeBufferPointer { a in
                    result.withUnsafeMutableBufferPointer { b in
                        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,rows,128,cols,1,
                                    scores,cols,a.baseAddress!+ki,1024,0,b.baseAddress!+qi,2048)
                    }
                }
            }
        }
        return try Self.linear(weights,result,base+8,2048,2048)
    }

    private func block(_ x:inout [Float],_ layer:Int,_ projection:[Float]) throws {
        let base = 25+31*layer
        var table = try weights.sparse(base,12288)
        for j in table.indices { table[j] += projection[j] }
        let a = try attention(modulate(x,base+2,table,0),base+3,cross:false,sliding:layer.isMultiple(of:2))
        for j in x.indices { x[j] += a[j]*table[4096+j%2048] }
        let c = try attention(norm(x,base+13),base+14,cross:true,sliding:false)
        for j in x.indices { x[j] += c[j] }
        let y = try modulate(x,base+24,table,6144)
        var gate = try Self.linear(weights,y,base+25,2048,6144)
        let up = try Self.linear(weights,y,base+27,2048,6144)
        for i in gate.indices { gate[i] = Self.silu(gate[i])*up[i] }
        let delta = try Self.linear(weights,gate,base+29,6144,2048)
        for i in x.indices { x[i] += delta[i]*table[10240+i%2048] }
        guard x.allSatisfy(\.isFinite) else { throw Issue("DiT · nonfinite layer") }
    }

    func velocity(_ latent:[Float],context:[Float],time:Float,progress:(Int)->Void) throws -> [Float] {
        let n = latent.count/128
        guard (8...750).contains(n),latent.count == n*128,context.count == n*256 else {
            throw Issue("DiT · patch dimensions")
        }
        var (embedding,projection) = try Self.time(weights,time,1)
        for j in embedding.indices { embedding[j] += difference.0[j] }
        for j in projection.indices { projection[j] += difference.1[j] }
        // Convolution with kernel = stride = 2. Interleave adjacent samples
        // per channel, in the stored [output, input, kernel] weight order.
        var pairs = [Float](repeating:0,count:n*384)
        for t in 0..<(n*2) {
            for j in 0..<192 {
                pairs[(t/2)*384+j*2+t%2] = j < 128 ? context[t*128+j] : latent[t*64+j-128]
            }
        }
        let kernel = try weights.dense(19,2048*384)
        let bias = try weights.dense(20,2048)
        var x = [Float](repeating:0,count:n*2048)
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasTrans,Int32(n),2048,384,1,pairs,384,kernel,384,0,&x,2048)
        for j in x.indices { x[j] += bias[j%2048] }
        if branches == 2 { x += x }
        for layer in 0..<24 {
            try autoreleasepool { try block(&x,layer,projection) }
            progress(layer+1)
        }
        var table = try weights.dense(769,4096)
        for j in table.indices { table[j] += embedding[j%2048] }
        let normalized = try modulate(x,770,table,0)
        let out = try weights.dense(771,2048*128)
        let offset = try weights.dense(772,64)
        var y = [Float](repeating:0,count:n*128*branches)
        cblas_sgemm(CblasRowMajor,CblasNoTrans,CblasNoTrans,Int32(n*branches),128,2048,1,
                    normalized,2048,out,128,0,&y,128)
        var result = latent
        var unconditional = branches == 2 ? latent : []
        for i in result.indices {
            let j = (i/128)*128+(i%64)*2+(i/64)%2
            result[i] = y[j]+offset[i%64]
            if branches == 2 { unconditional[i] = y[j+n*128]+offset[i%64] }
        }
        if branches == 2 { return try projector.combine(result,unconditional,scale:guidance) }
        guard result.allSatisfy(\.isFinite) else { throw Issue("DiT · nonfinite velocity") }
        return result
    }
}
