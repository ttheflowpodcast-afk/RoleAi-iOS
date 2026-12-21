import Foundation

// Use the same active windows for every candidate. Keep the user's
// requested K unless a different render gains enough to justify switching.
enum RenderSelection {
    static func windows(_ x: [Float]) -> [Int] {
        guard x.count >= 48000 else { return [] }
        var positions = Array(stride(from:0,through:x.count-48000,by:24000))
        if positions.last != x.count-48000 { positions.append(x.count-48000) }
        let ranked = positions.map { start -> (Int,Int) in
            var activity = 0
            for i in stride(from:start,to:start+48000,by:320) {
                var sum: Float = 0
                for j in i..<(i+320) { sum += x[j]*x[j] }
                if sum > 0.00032 { activity += 1 }
            }
            return (start,activity)
        }.filter { $0.1 >= 45 }.sorted { $0.1 > $1.1 }
        var result = [Int]()
        for (start,_) in ranked where result.allSatisfy({ abs($0-start) >= 24000 }) {
            result.append(start)
            if result.count == 2 { break }
        }
        return result
    }

    static func center(_ pcm: [Float], positions: [Int], predict: ([Float]) throws -> [Float]) throws -> [Float] {
        var sum = [Float](repeating:0,count:256)
        for start in positions {
            let unit = try VoiceReview.normalized(predict(Array(pcm[start..<(start+48000)])))
            for j in sum.indices { sum[j] += unit[j] }
        }
        return try VoiceReview.normalized(sum)
    }

    static func contour(_ pcm: [Float]) -> [Float] {
        var levels = [Float]()
        for start in stride(from:0,through:pcm.count-320,by:320) {
            var energy: Float = 0
            for i in start..<(start+320) { energy += pcm[i]*pcm[i] }
            levels.append(log(0.001 + (energy/320).squareRoot()))
        }
        let mean = levels.reduce(0,+)/Float(max(levels.count,1))
        for i in levels.indices { levels[i] -= mean }
        let norm = max(1e-6,levels.reduce(Float(0)) { $0 + $1*$1 }.squareRoot())
        return levels.map { $0/norm }
    }

    static func dot(_ a: [Float],_ b: [Float]) -> Float {
        zip(a,b).reduce(Float(0)) { $0 + $1.0*$1.1 }
    }
}
