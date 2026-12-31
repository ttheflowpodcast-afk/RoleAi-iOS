import Foundation

/// Timestamps are 20 ms tokens. At every segment boundary compare the
/// total allowed timestamp probability with the best text token.
struct TimestampDecoder {
    static let eot = 50257, sot = 50258, translate = 50359, transcribe = 50360, first = 50365, count = 51866
    var emitted = [Int]()
    var uncertain = false
    var lowSpeech = false
    let milliseconds: Int

    static func probability(_ token: Int, in scores: [Float]) -> Float {
        guard let peak = scores.max(), peak.isFinite, scores.indices.contains(token) else { return 0 }
        return exp(scores[token]-peak) / scores.reduce(Float.zero) { $0 + exp($1-peak) }
    }

    mutating func choose(_ scores: [Float]) throws -> Int {
        guard scores.count == Self.count, scores.allSatisfy(\.isFinite) else { throw Problem("Whisper · Invalid logits") }
        let lastIsStamp = (emitted.last ?? 0) >= Self.first
        let opening = lastIsStamp && (emitted.count < 2 || emitted[emitted.count-2] >= Self.first)
        let closing = lastIsStamp && !opening
        let previous = emitted.last(where: { $0 >= Self.first }) ?? (Self.first-1)
        let lo = previous + (closing ? 0 : 1)
        let hi = Self.first + min(emitted.isEmpty ? 50 : 1500, (milliseconds+19)/20)
        var best = Self.eot
        if closing && previous >= hi { return Self.eot }
        var grade = emitted.isEmpty || emitted.count == 1 ? -Float.infinity : scores[best]
        if !closing && !emitted.isEmpty {
            for i in 0..<Self.eot where scores[i] > grade && !(opening && i == 220) {
                grade = scores[i]; best = i
            }
        }
        if !opening && lo <= hi {
            let peak = (lo...hi).max { scores[$0] < scores[$1] } ?? lo
            let sum = (lo...hi).reduce(Float.zero) { $0 + exp(scores[$1]-scores[peak]) }
            if scores[peak] + log(sum) > grade { best = peak }
        }
        if best < Self.eot && Self.probability(best, in:scores) < 0.08 { uncertain = true }
        if best != Self.eot { emitted.append(best) }
        if emitted.count >= 12 && Set(emitted.suffix(12)).count <= 2 { throw Problem(copyText("Repeated tokens. Review the audio.", "تكرار في التفريغ. راجع الصوت.")) }
        return best
    }

    func lines(vocabulary: [Data], offset: Int) -> [Line] {
        var output = [Line]()
        var start = 0
        var text = Data()
        func flush(_ limit: Int, _ incomplete: Bool) {
            let value = String(decoding:text,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            if limit > start && !value.isEmpty {
                output.append(Line(start:offset+start,end:offset+limit,original:value,uncertain:uncertain || incomplete || lowSpeech))
            }
            text.removeAll(keepingCapacity:true)
        }
        for id in emitted {
            if id >= Self.first {
                let time = min(milliseconds,(id-Self.first)*20)
                flush(time,false)
                start = time
            } else if vocabulary.indices.contains(id) { text.append(vocabulary[id]) }
        }
        flush(milliseconds,true)
        return output
    }
}
