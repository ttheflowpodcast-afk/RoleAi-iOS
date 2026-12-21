import Foundation

// A fitted recipe holds no PCM, Mel data, or speaker embeddings. Reference IDs
// refer to immutable local clips. The segment is found again at inference.
struct XVCFit: Codable, Sendable, Equatable {
    let samples: [String]
    let segment: Int
    let scale: Float
    let strength: Float
    let vad: Bool

    static let scales: [Float] = [1,1.15,1.35,0.90]
    var valid: Bool {
        !samples.isEmpty && samples == samples.sorted() && segment >= 0 &&
            segment < samples.count*4 && Self.scales.contains(scale) && (0...1).contains(strength)
    }

    static func read(_ file: URL) throws -> [Self] {
        guard FileManager.default.fileExists(atPath:file.path) else { return [] }
        return try JSONDecoder().decode([Self].self,from:Data(contentsOf:file)).filter(\.valid)
    }

    static func save(_ rows:[Self], to file:URL) throws {
        guard rows.allSatisfy(\.valid) else { throw Issue("X-VC · invalid fit") }
        if rows.isEmpty {
            if FileManager.default.fileExists(atPath:file.path) { try FileManager.default.removeItem(at:file) }
            return
        }
        let bytes = try JSONEncoder().encode(rows)
        #if os(iOS)
        try bytes.write(to:file,options:[.atomic,.completeFileProtection])
        #else
        try bytes.write(to:file,options:.atomic)
        #endif
    }

    // Two disjoint windows. Prefer speech near the first and last thirds.
    static func windows(_ input:[Float]) -> [Int] {
        let length = XVCSignal.length
        guard input.count >= 80000 else { return [] }
        let half = input.count/2
        var result = [Int]()
        for (lo,hi) in [(0,half),(half,input.count)] {
            let preferred = max(lo,min(hi-length,lo + (hi-lo)/2 - length/2))
            var starts = stride(from:XVCSignal.hop-6400,through:hi-length,by:XVCSignal.hop).filter { $0 >= lo }
            if starts.isEmpty { starts = Array(stride(from:lo,through:hi-length,by:3200)) + [hi-length] }
            var best: Int?
            var bestScore = -Double.infinity
            for start in starts {
                var active = 0
                for i in stride(from:start,to:start+length,by:320) {
                    var energy: Float = 0
                    for j in i..<(i+320) { energy += input[j]*input[j] }
                    if energy > 0.00512 { active += 1 }
                }
                let score = Double(active) - Double(abs(start-preferred))/6400
                if active >= 45 && score > bestScore { best = start; bestScore = score }
            }
            guard let best else { return [] }
            result.append(best)
        }
        return result
    }

    static func adjust(_ values:[Float],scale:Float) throws -> [Float] {
        guard values.count == 33088, scales.contains(scale), values.allSatisfy({ $0.isFinite }) else {
            throw Issue("X-VC · invalid conditioning")
        }
        var output = values
        for j in 0..<192 { output[j] *= scale }
        return output
    }

    static func candidates(scores:[Float],vectors:[[Float]],baseline:Int) -> [Int] {
        let others = scores.indices.filter {
            $0 != baseline && dot(vectors[$0],vectors[baseline]) >= 0.35
        }.sorted { scores[$0] > scores[$1] }
        return [baseline] + Array(others.prefix(2))
    }

    static func dot(_ a:[Float],_ b:[Float]) -> Float {
        zip(a,b).reduce(Float(0)) { $0 + $1.0*$1.1 }
    }

    static func contour(_ pcm:[Float]) -> [Float] {
        var values = [Float]()
        for i in stride(from:0,through:pcm.count-320,by:320) {
            var energy: Float = 0
            for j in i..<(i+320) { energy += pcm[j]*pcm[j] }
            values.append(log(0.001+(energy/320).squareRoot()))
        }
        let mean = values.reduce(0,+)/Float(max(1,values.count))
        let centered = values.map { $0-mean }
        let norm = max(1e-6,dot(centered,centered).squareRoot())
        return centered.map { $0/norm }
    }

    struct Observation {
        let identity: Float
        let contour: Float
        let level: Float
    }

    // Require improvement on the held-out window as well as on the first.
    // Reject a stronger embedding if it changes the energy contour too much.
    static func gain(_ candidate:[Observation], over base:[Observation]) -> Float? {
        guard base.count == 2, candidate.count == 2 else { return nil }
        var total: Float = 0
        for (a,b) in zip(candidate,base) {
            let change = a.identity-b.identity
            guard change.isFinite, change > 0.002, a.contour >= b.contour-0.05,
                  b.level > 1e-5, a.level >= 0.5*b.level, a.level <= 2*b.level else { return nil }
            total += change
        }
        return total >= 0.024 ? total/2 : nil
    }
}
