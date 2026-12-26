import Foundation

// A Viterbi pass over a small shortlist. The frame position in the
// original recording is preserved even after trimming long pauses.
enum ReferencePath {
    struct Frame {
        let clip: Int
        let position: Int
        let penalty: Float
        var phase: Int = 0
        var usable: Bool = true
    }

    static func analyze(_ x: [Float], clip: Int, phase: Int = 0, speech: [Float] = [], emphasis: [Float] = []) throws -> [Frame?] {
        let frames = x.count / 320
        guard frames >= 10 else { throw Issue("المرجع قصير جدًا") }
        var energy = [Float](repeating: 0, count: frames)
        var clipped = [Int](repeating: 0, count: frames)
        for i in 0..<frames {
            var total: Float = 0
            for j in 0..<320 {
                let value = x[i*320+j]
                total += value*value
                if abs(value) >= 0.998 { clipped[i] += 1 }
            }
            energy[i] = (total/320).squareRoot()
        }
        let sorted = energy.sorted()
        let high = sorted[frames*9/10]
        let threshold = max(0.00025,min(0.004,high*0.035))
        var keep = [Bool](repeating: false,count: frames)
        var active = 0
        for i in 0..<frames where energy[i] > threshold {
            active += 1
            for j in max(0,i-5)...min(frames-1,i+5) { keep[j] = true }
        }
        guard active >= 10 else { throw Issue("المرجع شبه صامت. اختر عينة كلام أوضح.") }
        return (0..<frames).map { i in
            // Keep sparse silence examples to preserve the vocoder's
            // silence representation without filling the bank with them.
            guard keep[i] || i % 25 == 0 else { return nil }
            let block = (i*320+160+phase*160)/512
            let noise = keep[i] && speech.indices.contains(block) ? speech[block] : 0
            let second = (i*320+160+phase*160)/16000
            let mismatch = keep[i] && emphasis.indices.contains(second) ? emphasis[second] : 0
            let penalty = min(0.045,Float(clipped[i])*0.003) + noise + mismatch
            return Frame(clip:clip,position:i,penalty:penalty,phase:phase,usable:energy[i] > threshold && penalty < 0.03)
        }
    }

    // Only diffuse dense matches across a boundary when the source itself
    // is similar on both sides. Preserve the full change across consonants.
    static func blend(_ result: inout [Float], normalized: [Float]) {
        let raw = result
        for index in stride(from:1024,to:result.count,by:1024) {
            var cosine: Float = 0
            for i in index..<(index+1024) { cosine += normalized[i]*normalized[i-1024] }
            let weight = min(0.12,max(0,(cosine-0.60)*0.48))
            if weight == 0 { continue }
            for i in index..<(index+1024) {
                let change = weight*(raw[i]-raw[i-1024])
                result[i-1024] += change
                result[i] -= change
            }
        }
    }

    static func best(indices: [Int], values: [Float], width: Int, frames: [Frame]) -> [Int] {
        let count = indices.count / width
        var parent = [Int](repeating: 0,count: indices.count)
        var prior = [Float](repeating: 0,count: width)
        var current = prior
        for t in 0..<count {
            let base = t*width
            for j in 0..<width {
                let frame = frames[indices[base+j]]
                var bestScore = -Float.infinity
                var from = 0
                for i in 0..<width {
                    var bonus: Float = 0
                    if t > 0 {
                        let prev = frames[indices[base-width+i]]
                        if frame.clip == prev.clip {
                            let delta = 2*(frame.position-prev.position) + frame.phase-prev.phase
                            switch delta {
                            case 2: bonus = 0.020
                            case 1,3: bonus = 0.012
                            case 4: bonus = 0.008
                            case 0: bonus = 0.003
                            default: break
                            }
                        }
                    }
                    if prior[i]+bonus > bestScore {
                        bestScore = prior[i]+bonus
                        from = i
                    }
                }
                current[j] = values[base+j] + bestScore
                parent[base+j] = from
            }
            swap(&prior,&current)
        }
        var rank = prior.indices.max { prior[$0] < prior[$1] } ?? 0
        var result = [Int](repeating: 0,count: count)
        for t in (0..<count).reversed() {
            result[t] = rank
            rank = parent[t*width+rank]
        }
        return result
    }
}
