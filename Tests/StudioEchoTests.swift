// Independent whole-buffer reference from build 120.
func renderReference(_ x: [Float], _ c: Int, _ delay: Bool, _ mix: Float) -> [Float] {
    let taps = delay ? [14400] : [1423+c*83,1777+c*97,1987+c*113,2137+c*131]
    var wet = [Float](repeating:0,count:x.count)
    for tap in taps where x.count > tap {
        var ring = [Float](repeating:0,count:tap)
        for i in x.indices {
            let echo = ring[i%tap]
            ring[i%tap] = x[i]+echo*(taps.count == 1 ? 0.35 : 0.72)
            wet[i] += echo/Float(taps.count)
        }
    }
    return x.indices.map { (1-mix)*x[$0]+mix*wet[$0] }
}
for length in [0, 1, 1423, 1424, 2048, 4095, 4096, 4097, 14400, 14401, 48007] {
    let source = (0..<length).map { i in Float(i * 1777 % 2077 - 1038) / 1038 }
    for c in 0...1 {
        for delay in [false, true] {
            for mix: Float in [0, 0.31, 1] {
                var pcm = source
                try StudioEcho.process(&pcm, channel: c, delay: delay, mix: mix)
                let expected = renderReference(source, c, delay, mix)
                precondition(pcm.count == expected.count && zip(pcm, expected).allSatisfy { $0.bitPattern == $1.bitPattern })
            }
        }
    }
}
for bad: Float in [.infinity, .nan, -1, 2] {
    var samples: [Float] = [1]
    do { try StudioEcho.process(&samples, channel: 0, delay: false, mix: bad); fatalError("Invalid mix") } catch is Issue {}
}
print("Block delay and reverb agree bit-for-bit with 132 whole-buffer fixtures")
