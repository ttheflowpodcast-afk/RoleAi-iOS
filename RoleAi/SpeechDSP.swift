import Foundation

// Boundaries are located inside both windows, away from the vocoder edges.
enum SpeechDSP {
    static let step = 22400
    static let margin = 4160
    static func context(_ samples: [Float], at start: Int) -> [Float] {
        ConversionLayout.original.context(samples,at:start)
    }

    // Choose a local offset by normalized waveform correlation. Taper the
    // offset back to zero to preserve the exact timeline and prevent drift.
    static func join(_ previous: [Float], _ next: inout [Float]) {
        let n = min(previous.count, next.count)
        guard n >= 320 else { return }
        let radius = min(96,n/6)
        let center = n/2
        var best: Float = 0.32
        var shift = 0
        for lag in -radius...radius {
            var xy: Float = 0, xx: Float = 0, yy: Float = 0
            for i in stride(from: center-radius, to: center+radius, by: 2) {
                let x = previous[i], y = next[i+lag]
                xy += x*y
                xx += x*x
                yy += y*y
            }
            let score = xy / max(0.000001,(xx*yy).squareRoot()) - 0.0007*Float(abs(lag))
            if score > best { shift = lag; best = score }
        }
        let original = Array(next.prefix(n))
        for i in 0..<n {
            let phase = Float(i)/Float(n-1)
            let mix = 0.5 - 0.5*cos(Float.pi*phase)
            let pos = min(Float(n-1), max(0,Float(i)+Float(shift)*sin(Float.pi*phase)))
            let left = Int(pos)
            let value = original[left] + (original[min(n-1,left+1)]-original[left])*(pos-Float(left))
            next[i] = previous[i] + (value-previous[i])*mix
        }
    }

    static func limit(_ sample: Float) -> Float {
        let peak = abs(sample)
        if peak <= 0.8 { return sample }
        let level = 0.8 + 0.16*tanh((peak-0.8)/0.16)
        return sample < 0 ? -level : level
    }

    // Downward expansion from source energy keeps quiet vocoder noise out
    // of pauses. Keep a release tail for unvoiced endings.
    struct Envelope {
        private var gain: Float = 0
        private var last: Float = 0
        private var dc: Float = 0

        mutating func apply(_ wave: inout [Float], source: [Float], start: Int) {
            for offset in stride(from: 0,to: wave.count,by: 160) {
                let end = min(wave.count,offset+160)
                var power: Float = 0
                for i in offset..<end {
                    let v = source[start+i]
                    power += v*v
                }
                let rms = (power/Float(end-offset)).squareRoot()
                let target = min(1,max(0,(rms-0.00015)/0.0015))
                for i in offset..<end {
                    gain += (target-gain)*(target > gain ? 0.03 : 0.00085)
                    let value = wave[i]
                    dc = value - last + 0.993*dc
                    last = value
                    wave[i] = dc*gain
                }
            }
        }
    }
}

// Model frame stride = 320 samples. The previous output's trailing overlap
// is held until the next prediction so only finalized samples are played.
struct LiveWindow {
    let overlap: Int
    let lookahead: Int
    let sourceOffset: Int
    var history: [Float]

    init(layout: ConversionLayout = .original) {
        history = [Float](repeating: 0,count: layout.length)
        overlap = layout.compact && layout != .wide ? 320 : 640
        sourceOffset = layout.first*320
        lookahead = layout == .focus ? 2560 : layout == .wide ? 960 : layout.compact ? 640 : 1280
    }
    var tail = [Float]()
    var envelope = SpeechDSP.Envelope()
    var level: Float = 1

    mutating func append(_ x: [Float]) {
        history.removeFirst(x.count)
        history.append(contentsOf: x)
    }

    mutating func synthesize(_ prediction: [Float], hop: Int) -> [Float] {
        let end = prediction.count-lookahead
        let start = end-hop-overlap
        var output = Array(prediction[start..<end])
        SpeechDSP.join(tail,&output)
        tail = Array(output.suffix(overlap))
        output.removeLast(overlap)
        envelope.apply(&output,source: history,start: start+sourceOffset)
        var power: Float = 0
        for v in output { power += v*v }
        let rms = (power/Float(hop)).squareRoot()
        let desired = rms < 0.003 ? level : min(3,max(0.45,0.07/rms))
        for i in output.indices {
            level += (desired-level)*(desired < level ? 0.002 : 0.00014)
            output[i] = SpeechDSP.limit(output[i]*level)
        }
        return output
    }
}
