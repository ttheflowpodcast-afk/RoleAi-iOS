import Foundation

// The exported encoder consumes 2.4 s on an 80 ms token grid. Keep the
// lookahead fixed across hop changes so every input sample is emitted once.
struct XVCStream {
    static let lookahead = 3840
    static let overlap = 640
    static let hops = [2560, 3840, 5120, 6400, 7680, 10240, 12800, 15360, 20480, 25600]
    static let backlogLimit = 6.4
    private(set) var hop: Int
    private var history = [Float](repeating: 0, count: XVCSignal.length)
    private var tail = [Float]()
    private var envelope = SpeechDSP.Envelope()
    private var level: Float = 1
    private var slow = 0
    private var costs = [Double]()
    private var stable = 0
    private var previousGaps = 0
    private(set) var nextStart: Int?

    static func initialHop(seconds: Double) -> Int {
        // Include headroom for resampling, jitter and thermal changes.
        hops.first { Double($0) / 16000 * 0.72 >= seconds } ?? XVCSignal.hop
    }

    init(initial: Int) {
        hop = Self.hops.contains(initial) ? initial : XVCSignal.hop
    }

    // Learn from actual microphone blocks only. Shorter blocks cannot
    // retroactively remove audio already queued. Never drop a phoneme.
    mutating func observe(seconds: Double, backlog: Double, gaps: Int = 0) {
        guard seconds.isFinite, seconds > 0, let index = Self.hops.firstIndex(of:hop) else { return }
        costs.append(seconds)
        if costs.count > 12 { costs.removeFirst() }
        let duration = Double(hop)/16000
        let starved = gaps > previousGaps
        previousGaps = gaps
        slow = seconds > duration*0.85 ? slow+1 : 0
        if slow >= 2 || backlog > duration*1.6 || starved {
            let larger = Self.hops[min(index+1,Self.hops.count-1)]
            hop = max(larger,Self.initialHop(seconds:seconds))
            nextStart = hop
            stable = 0
            slow = 0
            return
        }
        stable += 1
        guard stable >= 8 else { return }
        let sorted = costs.sorted()
        let target = Self.initialHop(seconds:sorted[sorted.count*9/10])
        if target < hop, index > 0 {
            hop = max(target,Self.hops[index-1])
        }
        nextStart = max(hop,target)
        stable = 0
    }

    var required: Int { hop + Self.lookahead }
    var offset: Int { XVCSignal.length - required }

    // Keep future samples in pending. Zero padding is only for a final drain.
    mutating func take(_ pending: inout [Float], finishing: Bool) -> (pcm:[Float], count:Int)? {
        guard !pending.isEmpty, finishing || pending.count >= required else { return nil }
        let count = min(pending.count,hop)
        var pcm = Array(history.suffix(offset))
        pcm.reserveCapacity(XVCSignal.length)
        pcm.append(contentsOf:pending.prefix(required))
        if pcm.count < XVCSignal.length {
            pcm += repeatElement(Float(0),count:XVCSignal.length-pcm.count)
        }
        history.removeFirst(count)
        history.append(contentsOf:pending.prefix(count))
        pending.removeFirst(count)
        return (pcm,count)
    }

    mutating func synthesize(_ wave: [Float], source: [Float], count: Int) throws -> [Float] {
        guard count > 0, count <= hop, source.count == XVCSignal.length else { throw Issue("X-VC · frame") }
        var output = try XVCSignal.center(wave,offset:offset,count:hop,tail:&tail)
        if count < output.count { output.removeLast(output.count-count) }
        envelope.apply(&output,source:source,start:offset)
        let rms = (output.reduce(Float(0)) { $0 + $1*$1 } / Float(count)).squareRoot()
        // Do not amplify breaths to speech level. Slow gain changes preserve expression.
        let target = rms < 0.008 ? level : min(1.8,max(0.55,0.08/rms))
        for i in output.indices {
            level += (target-level) * (target < level ? 0.001 : 0.00012)
            output[i] = SpeechDSP.limit(output[i]*level)
        }
        return output
    }
}
