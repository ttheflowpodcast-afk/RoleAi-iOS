import Foundation

enum AudioRouting {
    static func combine(_ a:[[Float]],_ b:[[Float]],node:WorkflowNode) throws -> [[Float]] {
        guard a.count == 2,b.count == 2,a[0].count == a[1].count,b[0].count == b[1].count else { throw Issue("Stereo") }
        if node.kind == .stereo {
            let n = min(a[0].count,b[0].count)
            return [Array(a[0].prefix(n)),Array(b[1].prefix(n))]
        }
        let op = node.text("Operation")
        var result = a
        var peak:Float = 1
        for ch in 0...1 {
            try Task.checkCancellation()
            var samples = a[ch]
            for i in samples.indices {
                let x = samples[i], y:Float = i < b[ch].count ? b[ch][i] : 0
                switch op {
                case "add": samples[i] = x+y
                case "subtract": samples[i] = x-y
                case "multiply": samples[i] = x*y
                case "mean": samples[i] = (x+y)/2
                default: throw Issue("Operation")
                }
                peak = max(peak,abs(samples[i]))
            }
            result[ch] = samples
        }
        if peak > 1 {
            for ch in 0...1 { for i in result[ch].indices { result[ch][i] /= peak } }
        }
        return result
    }
}
