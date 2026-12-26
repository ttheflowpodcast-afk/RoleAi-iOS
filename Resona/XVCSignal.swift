import Foundation

enum XVCSignal {
    static let length = 38400
    static let reference = 81920
    static let hop = 25600

    // Match upstream volume normalization and the 40 Hz biquad at 16 kHz.
    static func prepare(_ samples: [Float]) throws -> [Float] {
        guard !samples.isEmpty, samples.allSatisfy({ $0.isFinite }) else { throw Issue("X-VC · PCM") }
        var peak: Float = 0
        var values = [Float]()
        for s in samples {
            peak = max(peak,abs(s))
            if abs(s) > 0.01 { values.append(abs(s)) }
        }
        var gain: Float = peak < 0.1 ? 0.1/max(peak,0.001) : 1
        if values.count > 10 {
            values.sort()
            let top = values[values.count*90/100..<values.count*99/100]
            let volume = Float(top.reduce(0.0) { $0 + Double($1) } / Double(top.count))
            gain *= min(10,max(0.1,0.2/max(volume,1e-6)))
            gain /= max(1,peak*gain)
        }
        let w = 2*Double.pi*40/16000
        let alpha = sin(w)/(2*0.707)
        let a0 = 1+alpha
        let a1 = -2*cos(w)/a0
        let a2 = (1-alpha)/a0
        let b = (1+cos(w))/(2*a0)
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        var output = samples
        for i in samples.indices {
            if i%16384 == 0 { try Task.checkCancellation() }
            let x = Double(samples[i]*gain)
            let y = b*(x-2*x1+x2)-a1*y1-a2*y2
            output[i] = Float(min(1,max(-1,y)))
            x2=x1
            x1=x
            y2=y1
            y1=y
        }
        return output
    }

    // Score continuous excerpts. Avoid stitching unrelated speech into the reference.
    static func choose(_ samples: [Float], penalties: [Float] = []) throws -> (score: Float, audio: [Float])? {
        guard samples.count >= 80000, samples.allSatisfy({ $0.isFinite }) else { return nil }
        var x = samples
        if x.count < reference { x += Array(repeating:0,count:reference-x.count) }
        var levels = [Float](), damage = [Float]()
        var faults = [Float](repeating:0,count:x.count/320)
        #if RESONA_RUST
        x.withUnsafeBufferPointer { src in
            faults.withUnsafeMutableBufferPointer { dst in
                resona_damage(src.baseAddress!, src.count, dst.baseAddress!)
            }
        }
        #else
        for i in faults.indices {
            var run = 0, longest = 0, active = 0, bad = 0
            for sample in x[i*320..<(i+1)*320] {
                run = abs(sample) < 0.000001 ? run+1 : 0
                longest = max(longest,run)
                if abs(sample) > 0.03 { active += 1 }
                if abs(sample) > 0.995 { bad += 1 }
            }
            faults[i] = (active >= 24 && longest >= 80 ? 0.8 : 0) + (bad >= 3 ? 1 : 0)
        }
        #endif
        for r in 0..<(x.count/320) {
            if r%256 == 0 { try Task.checkCancellation() }
            var energy: Float = 0, dc: Float = 0, difference: Float = 0
            var previous = x[r*320]
            var clipped = 0
            for s in x[r*320..<(r+1)*320] {
                energy += s*s
                dc += s
                difference += (s-previous)*(s-previous)
                previous = s
                if abs(s) >= 0.998 { clipped += 1 }
            }
            let variance = max(0,energy/320 - (dc/320)*(dc/320))
            let penalty = penalties.indices.contains(r) ? penalties[r] : 0
            let harshness = max(0,min(1,difference/max(0.000001,energy)-1))
            levels.append(variance.squareRoot())
            damage.append(faults[r]+16*penalty+min(4,Float(clipped)*0.12)+0.38*harshness)
        }
        // Compare coverage relative to speech level, rather than rewarding
        // the loudest reference. Quiet pauses are not scored as speech.
        let sorted = levels.sorted()
        let upper = max(0.004,sorted[sorted.count*90/100])
        let floor = sorted[sorted.count/10]
        let threshold = max(0.002,min(upper*0.24,max(upper*0.055,floor*1.6)))
        var sums = [Double(0)], active = [0]
        for i in levels.indices {
            let strength = min(1,levels[i]/(upper*0.45))
            let audible = levels[i] >= threshold
            let coverage = audible ? 0.65+0.35*strength : 0
            sums.append(sums[i]+Double(coverage-damage[i]))
            active.append(active[i]+(audible ? 1 : 0))
        }
        var best = -Float.infinity
        var index = 0
        let steadyFloor = min(1,floor/upper)
        for r in 0...(levels.count-256) {
            if r%256 == 0 { try Task.checkCancellation() }
            guard active[r+256]-active[r] >= 48 else { continue }
            let score = Float((sums[r+256]-sums[r])/256) - 0.45*steadyFloor
            // Prefer complete phonemes at boundaries when coverage is similar.
            let edge = min(1, (levels[r] + levels[r+255]) / (2 * upper))
            let adjusted = score - 0.025 * edge
            if adjusted > best { best=adjusted; index=r*320 }
        }
        guard best.isFinite else { return nil }
        return (best,Array(x[index..<(index+reference)]))
    }

    static func context(_ x: [Float], at start: Int) -> [Float] {
        var result = [Float](repeating:0,count:length)
        let a = start-6400
        let lo = max(0,a), hi = min(x.count,a+length)
        if hi > lo { result.replaceSubrange((lo-a)..<(hi-a),with:x[lo..<hi]) }
        return result
    }

    static func center(_ wave: [Float], offset: Int, count: Int, tail: inout [Float]) throws -> [Float] {
        let overlap = XVCStream.overlap
        guard wave.count == length, offset >= 0, count >= overlap,
              offset+count+overlap <= length, wave.allSatisfy({ $0.isFinite }) else { throw Issue("X-VC · waveform") }
        let end = offset + count
        var result = Array(wave[offset..<end])
        SpeechDSP.join(tail,&result)
        tail = Array(wave[end..<(end+overlap)])
        return result
    }

    static func error(_ a: [Float], _ b: [Float]) throws -> Float {
        guard a.count == b.count, !a.isEmpty else { throw Issue("X-VC · shape") }
        var d = 0.0, total = 0.0
        for i in a.indices {
            d += Double(a[i]-b[i])*Double(a[i]-b[i])
            total += Double(b[i])*Double(b[i])
        }
        guard total > 1e-12, d.isFinite else { throw Issue("X-VC · invalid output") }
        return Float((d/total).squareRoot())
    }
}
