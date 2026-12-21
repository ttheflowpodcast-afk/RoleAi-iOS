import Foundation

// Keep only review results and bounded ranking costs. Discard all embeddings
// after review. A low cosine is a cue to listen, never an identity decision.
struct VoiceReview: Sendable {
    struct Clip: Identifiable, Sendable {
        let id: URL
        let activeSeconds: Double
        let clipped: Bool
        let windows: Int
        let check: Bool
    }

    struct Scan: Sendable {
        let url: URL
        let activity: Double
        let clipping: Bool
        let seconds: Int
        let vectors: [(offset: Int, unit: [Float])]
    }

    let clips: [Clip]
    let costs: [URL:[Float]]
    var activeSeconds: Double { clips.reduce(0) { $0 + $1.activeSeconds } }
    var canWeight: Bool { costs.values.contains { ($0.max() ?? 0) > 0 } }

    static func normalized(_ x: [Float]) throws -> [Float] {
        let norm = x.reduce(Float(0)) { $0 + $1*$1 }.squareRoot()
        guard x.count == 256, norm.isFinite, norm > 1e-7 else { throw Issue("SpeakerPrint · invalid embedding") }
        return x.map { $0/norm }
    }

    static func scan(url: URL, pcm: [Float], predict: ([Float]) throws -> [Float]) throws -> Scan {
        guard pcm.count >= 48_000 else { throw Issue("يلزم تسجيل أوضح وأطول · Choose a longer sample") }
        let frames = pcm.count/320
        var energy = [Float]()
        var peaks = 0
        for i in 0..<frames {
            var sum: Float = 0
            for x in pcm[i*320..<(i+1)*320] {
                sum += x*x
                if abs(x) >= 0.998 { peaks += 1 }
            }
            energy.append((sum/320).squareRoot())
        }
        let threshold = max(0.0005,energy.sorted()[9*frames/10]*0.05)
        let activity = energy.map { $0 > threshold ? 1 : 0 }
        let seconds = (pcm.count+15999)/16000
        var vectors = [(Int,[Float])]()
        var starts = Array(stride(from:0,through:pcm.count-48000,by:32000))
        if starts.last != pcm.count-48000 { starts.append(pcm.count-48000) }
        for start in starts {
            try Task.checkCancellation()
            let i = start/320
            guard activity[i..<(i+150)].reduce(0,+) >= 45 else { continue }
            let value = try normalized(predict(Array(pcm[start..<(start+48000)])))
            vectors.append((start/16000,value))
        }
        return Scan(url:url, activity:Double(activity.reduce(0,+))/50,
                    clipping:peaks*1000 > pcm.count, seconds:seconds, vectors:vectors)
    }

    static func combine(_ scans: [Scan]) throws -> VoiceReview {
        func mean(_ rows: [[Float]]) throws -> [Float] {
            var sum = [Float](repeating:0,count:256)
            for row in rows {
                guard row.count == sum.count else { throw Issue("SpeakerPrint · shape") }
                for i in sum.indices { sum[i] += row[i] }
            }
            return try normalized(sum)
        }
        func cosine(_ a: [Float], _ b: [Float]) -> Float {
            zip(a,b).reduce(Float(0)) { $0 + $1.0*$1.1 }
        }
        let centers: [[Float]?] = try scans.map { scan in
            scan.vectors.isEmpty ? nil : try mean(scan.vectors.map { $0.unit })
        }
        let valid = centers.compactMap { $0 }
        guard !valid.isEmpty else { throw Issue("زد مدة الكلام الواضح · More clear speech needed") }
        // Equal clip weights prevent one long file from dominating a collection.
        // With two conflicting clips we cannot tell which is intended.
        let anchor = try mean(valid)
        let pairConflict = valid.count == 2 && cosine(valid[0],valid[1]) < 0.30
        var costs = [URL:[Float]]()
        var clips = [Clip]()
        for (i,scan) in scans.enumerated() {
            var values = [Float](repeating:0,count:scan.seconds)
            var counts = [Int](repeating:0,count:scan.seconds)
            var review = centers[i] == nil || pairConflict
            if let center = centers[i], valid.count >= 3, cosine(center,anchor) < 0.65 { review = true }
            for window in scan.vectors {
                let score = cosine(window.unit,anchor)
                if score < 0.35 { review = true }
                let cost = pairConflict ? 0 : min(0.025, max(0,0.70-score)*0.05)
                for j in window.offset..<min(window.offset+3,values.count) {
                    values[j] += cost
                    counts[j] += 1
                }
            }
            for j in values.indices where counts[j] > 0 { values[j] /= Float(counts[j]) }
            costs[scan.url] = values
            clips.append(Clip(id:scan.url,activeSeconds:scan.activity,clipped:scan.clipping,
                              windows:scan.vectors.count,check:review))
        }
        return VoiceReview(clips:clips,costs:costs)
    }
}
