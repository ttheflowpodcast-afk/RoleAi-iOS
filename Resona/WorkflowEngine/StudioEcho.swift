import Foundation

/// 48 kHz delay and reverb. Keep tap state across blocks and accumulate in
/// the original tap order so PCM is independent of block boundaries.
enum StudioEcho {
    static func process(_ samples: inout [Float], channel: Int, delay: Bool, mix: Float) throws {
        try Task.checkCancellation()
        guard (0...1).contains(channel), (0...1).contains(mix) else { throw Issue("Invalid stereo effect") }
        let taps = delay ? [14400] : [1423 + channel*83, 1777 + channel*97, 1987 + channel*113, 2137 + channel*131]
        let feedback: Float = delay ? 0.35 : 0.72
        let divisor = Float(taps.count)
        var ring = [Float](repeating: 0, count: taps.reduce(0, +))
        var wet = [Float](repeating: 0, count: min(4096, samples.count))
        for start in stride(from: 0, to: samples.count, by: 4096) {
            try Task.checkCancellation()
            let length = min(wet.count, samples.count - start)
            var base = 0
            for tap in taps where samples.count > tap {
                var index = base + start % tap
                let end = base + tap
                for i in 0..<length {
                    let echo = ring[index]
                    ring[index] = samples[start+i] + echo * feedback
                    wet[i] += echo / divisor
                    index += 1
                    if index == end { index = base }
                }
                base = end
            }
            for i in 0..<length {
                samples[start+i] = (1-mix) * samples[start+i] + mix * wet[i]
                wet[i] = 0
            }
        }
    }
}
