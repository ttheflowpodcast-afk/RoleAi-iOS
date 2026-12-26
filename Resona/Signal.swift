import Foundation
import AVFoundation
import Accelerate

enum Signal {
    static func read(_ url: URL, reference: Bool = false, preview: Bool = false) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let plan = try AudioReadPlan(frames: file.length, rate: format.sampleRate, reference: reference, preview:preview)
        guard format.channelCount > 0,
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)
        else { throw Issue("تعذّر إعداد قراءة الصوت") }

        let reader = ConverterSource(input,file:file,plan:plan)
        var samples = [Float]()
        func append(_ buffer: AVAudioPCMBuffer) throws {
            let count = Int(buffer.frameLength)
            guard let channel = buffer.floatChannelData?[0], samples.count + count <= 4_820_000
            else { throw Issue("تعذر فك الصوت أو تجاوز خمس دقائق") }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: count))
        }
        if format.sampleRate == 16000 && format.channelCount == 1 {
            // Imported PCM and previous renders already at the model rate.
            while try reader.next(input.frameCapacity) {
                try Task.checkCancellation()
                try append(input)
            }
        } else {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
                  let converter = AVAudioConverter(from: format, to: mono),
                  let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 8192)
            else { throw Issue("صيغة الصوت غير مدعومة") }
            if format.sampleRate != 16000 {
                converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
            }
            if format.channelCount > 1 { converter.downmix = true }
            var emptyReads = 0
            while true {
                try Task.checkCancellation()
                output.frameLength = 0
                var error: NSError?
                let state = converter.convert(to: output, error: &error) { count, status in
                    reader.supply(count,status)
                }
                if let failure = reader.failure { throw failure }
                if let error { throw error }
                guard state != .error else { throw Issue("تعذر فك الصوت") }
                if output.frameLength > 0 {
                    try append(output)
                    emptyReads = 0
                } else { emptyReads += 1 }
                if state == .endOfStream { break }
                if emptyReads >= 3 {
                    if reader.finished { break }
                    throw Issue("تعذرت متابعة قراءة الصوت")
                }
            }
        }
        try reader.verify(samples.count)
        guard samples.count >= 8000, samples.allSatisfy({ $0.isFinite }) else { throw Issue("الصوت تالف أو أقصر من نصف ثانية") }
        return samples
    }

    static func save(_ samples: [Float], to url: URL, bits: Int = 16) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM,
            AVNumberOfChannelsKey: 1, AVSampleRateKey: 16000.0, AVLinearPCMBitDepthKey: bits,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let n = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: n) else { throw Issue("PCM") }
        buffer.frameLength = n
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        try file.write(from: buffer)
    }
}

struct VoiceBank {
    private var raw = [Float]()
    private var frames = [ReferencePath.Frame]()

    mutating func append(_ features: [Float], first: Int, metadata: ArraySlice<ReferencePath.Frame?>) {
        for (index,frame) in metadata.enumerated() {
            guard let frame else { continue }
            let offset = (first+index)*1024
            raw.append(contentsOf: features[offset..<(offset+1024)])
            frames.append(frame)
        }
    }
    private var lengths = [Float]()
    private var penalties = [Float]()
    private var dense = false
    private var center = [Float]()

    // Keep a single, row-major FP32 bank. Store one norm per row so
    // the vocoder receives the unnormalized magnitude after retrieval.
    private static func normalize(_ values: inout [Float]) -> [Float] {
        let rows = values.count / 1024
        var norms = [Float](repeating:0,count:rows)
        values.withUnsafeMutableBufferPointer { buffer in
            for i in 0..<rows {
                let row = buffer.baseAddress! + i*1024
                var sum: Float = 0
                vDSP_svesq(row,1,&sum,1024)
                norms[i] = max(1e-8,sum.squareRoot())
                var gain = 1/norms[i]
                vDSP_vsmul(row,1,&gain,row,1,1024)
            }
        }
        return norms
    }

    mutating func prepare() throws {
        guard raw.count >= 1024 * 10, raw.count == frames.count*1024 else {
            throw Issue("لا توجد عينة واضحة كافية")
        }
        dense = frames.contains { $0.phase != 0 }
        penalties = frames.map { $0.penalty }
        lengths = Self.normalize(&raw)
        let usable = frames.indices.filter { frames[$0].usable }
        center = Self.centroid(raw,at:usable)
    }

    private static func centroid(_ matrix: [Float], at rows: [Int]) -> [Float] {
        guard rows.count >= 16 else { return [] }
        var result = [Float](repeating:0,count:1024)
        for r in rows {
            for j in 0..<1024 { result[j] += matrix[r*1024+j] }
        }
        for i in result.indices { result[i] /= Float(rows.count) }
        return result
    }

    private func retrieve(_ query: [Float], omitted: [Int]? = nil, reserved: [Bool] = []) throws -> ([Int],[Float]) {
        let count = query.count/1024
        let n = frames.count
        let width = 8
        guard count > 0, query.count == count*1024, n >= width,
              raw.count == n*1024, penalties.count == n,
              omitted == nil || (reserved.count == n && omitted?.count == count &&
                                  omitted?.allSatisfy({ frames.indices.contains($0) }) == true) else {
            throw Issue("Invalid retrieval dimensions")
        }
        var indices = [Int](repeating:0,count:count*width)
        var values = [Float](repeating:0,count:count*width)
        // Bound temporary matrices independently of total recording length.
        // vDSP_mtrans takes columns followed by rows for its input.
        let tile = min(40,count)
        var columns = [Float](repeating:0,count:tile*1024)
        var products = [Float](repeating:0,count:tile*n)
        var scores = products
        for start in stride(from:0,to:count,by:tile) {
            try Task.checkCancellation()
            let rows = min(tile,count-start)
            query.withUnsafeBufferPointer { q in
                vDSP_mtrans(q.baseAddress! + start*1024,1,&columns,1,1024,vDSP_Length(rows))
            }
            vDSP_mmul(raw,1,columns,1,&products,1,vDSP_Length(n),vDSP_Length(rows),1024)
            vDSP_mtrans(products,1,&scores,1,vDSP_Length(rows),vDSP_Length(n))
            scores.withUnsafeMutableBufferPointer { s in
                for t in 0..<rows {
                    let row = s.baseAddress! + t*n
                    vDSP_vsub(penalties,1,row,1,row,1,vDSP_Length(n))
                    if let omitted {
                        let source = frames[omitted[start+t]]
                        for j in 0..<n {
                            let candidate = frames[j]
                            if reserved[j] || (candidate.clip == source.clip && abs(candidate.position-source.position) < 12) {
                                row[j] = -.infinity
                            }
                        }
                    }
                    for rank in 0..<width {
                        var value: Float = 0
                        var index: vDSP_Length = 0
                        vDSP_maxvi(row,1,&value,&index,vDSP_Length(n))
                        let result = (start+t)*width+rank
                        indices[result] = Int(index)
                        values[result] = value
                        row[Int(index)] = -.infinity
                    }
                }
            }
        }
        return (indices,values)
    }

    private func inputs(_ ids: [Int], scores: [Float], ranks: [Int], anchor: Int,
                        t: Int, query: [Float], lengths q: [Float]) -> [Float] {
        var features = [Float]()
        features.reserveCapacity(ranks.count*6)
        for rank in ranks {
            let i = t*8+rank
            let j = ids[i]
            var context: Float = 0
            var seen: Float = 0
            for delta in [-1,1] {
                let u = t+delta, v = j+delta
                guard frames.indices.contains(v), q.indices.contains(u),
                      frames[j].clip == frames[v].clip, frames[j].phase == frames[v].phase,
                      frames[v].position-frames[j].position == delta else { continue }
                var dot: Float = 0
                raw.withUnsafeBufferPointer { a in
                    query.withUnsafeBufferPointer { b in
                        vDSP_dotpr(a.baseAddress!+v*1024,1,b.baseAddress!+u*1024,1,&dot,1024)
                    }
                }
                context += dot
                seen += 1
            }
            let neighbor = seen > 0 ? context/seen : scores[i]
            features.append(max(-3,(scores[i]-scores[t*8])*16))
            features.append(min(3,max(-3,(neighbor-scores[i])*5)))
            features.append(rank == anchor ? 1 : 0)
            features.append(min(2,max(-2,(scores[i]-0.65)*4)))
            features.append(min(2,abs(lengths[j]/max(1e-6,q[t])-1)*5))
            features.append(Float(rank)/4)
        }
        return features
    }

    private func ranks(_ anchor: Int, _ k: Int) -> [Int] {
        var result = [anchor]
        for r in 0..<k where r != anchor && result.count < k { result.append(r) }
        return result
    }

    // Only consult neighboring frames on the same recording and phase.
    // Pad context at the boundary instead of leaking across a splice.
    private func temporalInput(_ ids: [Int], ranks: [Int], at t: Int, query: [Float]) -> [Float] {
        func dot(_ a: [Float], _ i: Int, _ b: [Float], _ j: Int) -> Float {
            var score: Float = 0
            a.withUnsafeBufferPointer { x in
                b.withUnsafeBufferPointer { y in
                    vDSP_dotpr(x.baseAddress!+i*1024,1,y.baseAddress!+j*1024,1,&score,1024)
                }
            }
            return score
        }
        let best = dot(query,t,raw,ids[t*8])
        let count = query.count/1024
        var input = [Float]()
        input.reserveCapacity(ranks.count*10)
        let before = dot(query,t,query,max(0,t-1))
        let after = dot(query,t,query,min(count-1,t+1))
        for rank in ranks {
            let j = ids[t*8+rank]
            let base = dot(query,t,raw,j)
            var values: [Float] = [base,base,base,base,base,before,1,after,1]
            for (index,d) in [-1,1,-2,2].enumerated() {
                let v = j+d
                guard frames.indices.contains(v), frames[j].clip == frames[v].clip,
                      frames[j].phase == frames[v].phase,
                      frames[v].position-frames[j].position == d else { continue }
                if index < 2 { values[6+index*2] = dot(raw,j,raw,v) }
                if t+d >= 0 && t+d < count { values[1+index] = dot(query,t+d,raw,v) }
            }
            input += TemporalMatcher.features(values,base-best)
        }
        return input
    }

    func match(_ x: [Float], k: Int, network: MatchNetwork? = nil, temporal: Bool = false, active: [Int] = [], shift: Float = 0) throws -> [Float] {
        let count = x.count/1024
        guard [40,64,100,200].contains(count), x.count == count*1024,
              (1...8).contains(k), frames.count >= 8, lengths.count == frames.count,
              penalties.count == frames.count, raw.count == frames.count*1024,
              (0...1).contains(shift), active.allSatisfy({ (0..<count).contains($0) }) else {
            throw Issue("Invalid voice bank or query dimensions")
        }
        var query = x
        let norms = Self.normalize(&query)
        if shift > 0, center.count == 1024, active.count >= 16 {
            let source = Self.centroid(query,at:active)
            for r in active {
                for j in 0..<1024 { query[r*1024+j] += shift*(center[j]-source[j]) }
            }
            _ = Self.normalize(&query)
        }
        let (ids,scores) = try retrieve(query)
        let path = ReferencePath.best(indices:ids,values:scores,width:8,frames:frames)
        var result = [Float](repeating:0,count:x.count)
        for t in 0..<count {
            let chosen = ranks(path[t],k)
            var weights = [Float](repeating:0.88/Float(k),count:k)
            weights[0] += 0.12
            if let network, k > 1 {
                let learned = network.mix(inputs(ids,scores:scores,ranks:chosen,anchor:path[t],t:t,query:query,lengths:norms))
                for r in 0..<k { weights[r] += 0.72*(learned[r]-weights[r]) }
                if temporal {
                    let features = temporalInput(ids,ranks:chosen,at:t,query:query)
                    let local = TemporalMatcher.weights(features,custom:network.contextK == k ? network.context : nil)
                    for r in 0..<k { weights[r] += 0.55*(local[r]-weights[r]) }
                }
            }
            raw.withUnsafeBufferPointer { src in
                result.withUnsafeMutableBufferPointer { dst in
                    for r in 0..<k {
                        let j = ids[t*8+chosen[r]]
                        var factor = lengths[j]*weights[r]
                        let row = dst.baseAddress!+t*1024
                        vDSP_vsma(src.baseAddress!+j*1024,1,&factor,row,1,row,1,1024)
                    }
                }
            }
        }
        if dense { ReferencePath.blend(&result,normalized:query) }
        return result
    }

    // Reserve the last fifth of each clip, in both phases, before mining
    // neighbors. Only phase zero participates in the reconstruction task.
    func examples(k: Int, contextual: Bool = false, progress: (Int) throws -> Void) throws -> ([MatchNetwork.Example],[MatchNetwork.Example]) {
        guard (2...8).contains(k) else { throw Issue("Training needs K ≥ 2") }
        var end = [Int:Int]()
        for f in frames { end[f.clip] = max(end[f.clip] ?? 0,f.position) }
        let excluded = frames.map { $0.position >= (end[$0.clip] ?? 0)*4/5 }
        // Neighbors examine up to two adjacent positions. Keep the final
        // two positions on the training side out of the candidate pool.
        let reserved = frames.map { $0.position+2 >= (end[$0.clip] ?? 0)*4/5 }
        let active = frames.indices.filter { frames[$0].phase == 0 && frames[$0].usable }
        guard active.count >= 80, reserved.filter({ !$0 }).count >= 64 else {
            throw Issue("سجّل كلامًا أوضح وأطول · More clear speech needed")
        }
        // Sample complete short runs so adjacent-frame features stay valid.
        // Never cross a recording, trimmed gap, phase or train/validation split.
        var runs = [Range<Int>]()
        var cursor = 0
        while cursor < frames.count {
            let first = frames[cursor]
            var end = cursor+1
            while end < frames.count && end-cursor < 24 {
                let next = frames[end]
                if first.clip != next.clip || first.phase != next.phase ||
                    next.position != first.position+end-cursor ||
                    excluded[cursor] != excluded[end] { break }
                end += 1
            }
            if first.phase == 0 && frames[cursor..<end].contains(where:{ $0.usable }) {
                runs.append(cursor..<end)
            }
            cursor = end
        }
        // Independent budgets prevent long reference files crowding out
        // short validation sections. Distribute each across the whole bank.
        var batches = [Range<Int>]()
        for heldOut in [false,true] {
            let pool = runs.filter { excluded[$0.lowerBound] == heldOut }
            let budget = min(heldOut ? 8 : 28,pool.count)
            for index in 0..<budget {
                batches.append(pool[index*(pool.count-1)/max(1,budget-1)])
            }
        }
        let budget = batches.count
        var train = [MatchNetwork.Example]()
        var test = [MatchNetwork.Example]()
        for part in 0..<budget {
            try Task.checkCancellation()
            let selected = Array(batches[part])
            let start = selected[0]
            let query = Array(raw[start*1024..<(start+selected.count)*1024])
            let norms = Array(lengths[start..<(start+selected.count)])
            let (ids,scores) = try retrieve(query,omitted:selected,reserved:reserved)
            guard scores.allSatisfy({ $0.isFinite }) else { throw Issue("Too few independent matches") }
            let path = ReferencePath.best(indices:ids,values:scores,width:8,frames:frames)
            for (t,target) in selected.enumerated() {
                let f = frames[target]
                guard f.usable, f.phase == 0, norms[t] > 1e-6 else { continue }
                let chosen = ranks(path[t],k)
                let x = inputs(ids,scores:scores,ranks:chosen,anchor:path[t],t:t,query:query,lengths:norms)
                var errors = [Float](repeating:0,count:k*1024)
                for a in 0..<k {
                    let j = ids[t*8+chosen[a]]
                    let scale = lengths[j]/norms[t]
                    for l in 0..<1024 { errors[a*1024+l] = raw[j*1024+l]*scale - query[t*1024+l] }
                }
                var gram = [Float](repeating:0,count:k*k)
                errors.withUnsafeBufferPointer { e in
                    for a in 0..<k {
                        for b in a..<k {
                            var d: Float = 0
                            vDSP_dotpr(e.baseAddress!+a*1024,1,e.baseAddress!+b*1024,1,&d,1024)
                            gram[a*k+b] = d
                            gram[b*k+a] = d
                        }
                    }
                }
                var example = MatchNetwork.Example(inputs:x,gram:gram)
                if contextual { example.neighbors = temporalInput(ids,ranks:chosen,at:t,query:query) }
                if excluded[target] { test.append(example) } else { train.append(example) }
            }
            try progress((part+1)*100/budget)
        }
        return (train,test)
    }
}

struct ClipInfo {
    let created: Date?
    let duration: Double
    let analyzedDuration: Double
    let clipping: Bool
    let bars: [CGFloat]
    let activeSeconds: Double
    init(_ url: URL, reference: Bool? = nil, seconds: Double? = nil) throws {
        created = try? url.resourceValues(forKeys:[.creationDateKey]).creationDate
        let isReference = reference ?? url.lastPathComponent.hasPrefix("Ref-")
        let x = try Signal.read(url, reference: isReference)
        analyzedDuration = Double(x.count) / 16000
        if let seconds { duration = seconds }
        else if isReference, let player = try? AVAudioPlayer(contentsOf: url) { duration = player.duration }
        else { duration = analyzedDuration }
        clipping = Signal.peak(x) >= 0.999
        var pixels = [CGFloat]()
        var active = 0
        x.withUnsafeBufferPointer { data in
            for i in stride(from: 0, to: x.count, by: 320) {
                var rms: Float = 0
                let count = min(320,x.count-i)
                vDSP_rmsqv(data.baseAddress! + i, 1, &rms, vDSP_Length(count))
                if rms > 0.01 { active += count }
            }
            for i in 0..<108 {
                var peak: Float = 0
                let range = ClipTimeline.bucket(i,count:108,total:x.count)
                if !range.isEmpty {
                    vDSP_maxmgv(data.baseAddress! + range.lowerBound,1,&peak,vDSP_Length(range.count))
                }
                pixels.append(CGFloat(min(1,sqrt(peak))))
            }
        }
        activeSeconds = Double(active) / 16000
        bars = pixels
    }
}

extension Signal {
    static func rms(_ values: [Float]) -> Float {
        var value: Float = 0
        vDSP_rmsqv(values, 1, &value, vDSP_Length(values.count))
        return value
    }

    static func peak(_ values: [Float]) -> Float {
        var value: Float = 0
        vDSP_maxmgv(values, 1, &value, vDSP_Length(values.count))
        return value
    }

    // Preserve quiet consonants around activity and remove only long gaps.
    static func edited(_ url: URL, start: Double, end: Double, shorten: Bool, normalize: Bool, output: URL) throws {
        let samples = try read(url, reference: true)
        let a = max(0,Int(start*16000))
        let b = min(samples.count,Int(end*16000))
        guard b-a >= 8000 else { throw Issue("Minimum 0.5 s") }
        var y = [Float]()
        var quiet = 0
        var left = a
        for i in stride(from: a, to: b, by: 320) where shorten {
            let next = min(i+320,b)
            if rms(Array(samples[i..<next])) < 0.003 {
                quiet += next-i
            } else {
                if quiet > 16000 {
                    y.append(contentsOf: samples[left..<(i-quiet+3200)])
                    left = i-3200
                }
                quiet = 0
            }
        }
        let right = quiet > 16000 ? b-quiet+3200 : b
        y.append(contentsOf: samples[left..<right])
        guard y.count >= 8000, peak(y) > 0.001 else { throw Issue("Insufficient signal") }
        if normalize {
            let gain = min(8, 0.9 / peak(y))
            y = y.map { $0 * gain }
        }
        for i in 0..<80 {
            let fade = Float(i)/80
            y[i] *= fade
            y[y.count-1-i] *= fade
        }
        try save(y,to: output)
    }
}
