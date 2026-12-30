import Foundation

/// ACE-Step SFT adaptive projected guidance. The model layout is [1, time, 64].
/// Keep momentum only for this solve. Project along time, independently per feature.
struct ACEGuidance {
    private var momentum = [Float]()

    mutating func combine(_ prediction:[Float],_ empty:[Float],scale:Float) throws -> [Float] {
        guard !prediction.isEmpty, prediction.count.isMultiple(of:64),
              scale.isFinite, scale >= 1, prediction.count == empty.count else {
            throw Issue("ACE-Step · guidance dimensions")
        }
        guard scale > 1 else { return prediction }
        if momentum.isEmpty { momentum = [Float](repeating:0,count:prediction.count) }
        guard momentum.count == prediction.count else { throw Issue("ACE-Step · guidance duration") }
        var result = prediction
        for c in 0..<64 {
            try Task.checkCancellation()
            var energy = 0.0, dot = 0.0, updateEnergy = 0.0
            for i in stride(from:c,to:prediction.count,by:64) {
                let delta = prediction[i]-empty[i]-0.75*momentum[i]
                momentum[i] = delta
                let a = Double(prediction[i]), b = Double(delta)
                energy += a*a
                dot += a*b
                updateEnergy += b*b
            }
            // Bound the difference before removing its parallel component.
            let limit = 2.5/max(2.5,sqrt(updateEnergy))
            let parallel = dot/max(1e-24,energy)
            for i in stride(from:c,to:prediction.count,by:64) {
                let residual = Double(momentum[i])-parallel*Double(prediction[i])
                result[i] += (scale-1)*Float(limit*residual)
            }
        }
        guard result.allSatisfy(\.isFinite) else { throw Issue("ACE-Step · nonfinite guidance") }
        return result
    }
}

/// Overlap adjacent stereo VAE windows in their shared context. Both windows
/// decode the same timeline, so use complementary gains, not equal power.
struct ACEStereoAssembly {
    static let hop = 1920
    static let block = 100
    static let context = 25
    private static let overlap = 2 * hop
    private(set) var channels:[[Float]] = [[],[]]

    mutating func append(_ planar:[Float],origin:Int,frames:Int,start:Int,total:Int) throws {
        let end = min(total,start+Self.block)
        let first = start*Self.hop
        let last = end*Self.hop
        let tail = end == total ? 0 : min(Self.overlap,(total-end)*Self.hop)
        let length = frames*Self.hop
        let shared = channels[0].count-first
        guard start >= origin, start < end, planar.count == length*2,
              last+tail <= origin*Self.hop+length,
              shared == (start == 0 ? 0 : min(Self.overlap,last-first)) else {
            throw Issue("ACE-Step · VAE window alignment")
        }
        for c in 0...1 {
            let source = c*length+(start-origin)*Self.hop
            for j in 0..<shared {
                let t = Float(j)/Float(max(1,shared-1))
                let blend = t*t*(3-2*t)
                let prior = channels[c][first+j]
                channels[c][first+j] = prior+(planar[source+j]-prior)*blend
            }
            channels[c].append(contentsOf:planar[(source+shared)..<(source+last-first+tail)])
        }
    }

    mutating func protectPeaks() throws {
        let multiplier = try Self.gain(channels)
        guard multiplier < 1 else { return }
        for c in channels.indices {
            try Task.checkCancellation()
            channels[c].withUnsafeMutableBufferPointer { buffer in
                for i in buffer.indices { buffer[i] *= multiplier }
            }
        }
    }

    /// Linked gain preserves stereo and dynamics. Do not amplify quiet outputs.
    static func gain(_ channels:[[Float]]) throws -> Float {
        var peak:Float = 0
        for channel in channels {
            try Task.checkCancellation()
            for sample in channel {
                guard sample.isFinite else { throw Issue("ACE-Step · invalid audio") }
                peak = max(peak,abs(sample))
            }
        }
        guard peak > 0.000001 else { throw Issue("ACE-Step · Silent output · ناتج صامت") }
        return min(1,0.89125094/peak) // −1 dBFS sample peak
    }
}
