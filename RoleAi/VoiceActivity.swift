import Foundation

enum VoiceActivity {
    static func rows(_ pcm: [Float], first: Int, count: Int) -> [Int] {
        guard first >= 0, count > 0, pcm.count/320 >= first+count else { return [] }
        var power = [Float](repeating:0,count:count)
        for i in power.indices {
            let start = (first+i)*320
            for j in start..<(start+320) { power[i] += pcm[j]*pcm[j] }
        }
        let threshold = max(0.00128,power.sorted()[count*9/10]*0.003)
        return power.indices.filter { power[$0] >= threshold }
    }
}
