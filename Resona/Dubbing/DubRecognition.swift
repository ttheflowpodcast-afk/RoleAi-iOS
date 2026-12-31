import Foundation

enum DubRecognition: String, CaseIterable, Sendable {
    case automatic = "Auto"
    case apple = "Apple Speech"
    case whisper = "Whisper Large v3"
    case omni = "OmniASR 1B"
    case qwen = "Whisper + Qwen3-ASR"
    case review = "Whisper + OmniASR"

    static let locales = [
        "ar-SA","ar-MA","en-US","en-GB","fr-FR","es-ES","de-DE","pt-BR","it-IT","zh-CN","zh-TW","ja-JP",
        "ko-KR","ru-RU","tr-TR","hi-IN","nl-NL","vi-VN","id-ID","pl-PL","th-TH","uk-UA","sv-SE",
        "ca","fi","he","el","ms","cs","ro","da","hu","ta","no","ur","hr","bg","lt","la","mi","ml","cy",
        "sk","te","fa","lv","bn","sr","az","sl","kn","et","mk","br","eu","is","hy","ne","mn","bs","kk",
        "sq","sw","gl","mr","pa","si","km","sn","yo","so","af","oc","ka","be","tg","sd","gu","am","yi",
        "lo","uz","fo","ht","ps","tk","nn","mt","sa","lb","my","bo","tl","mg","as","tt","haw","ln","ha",
        "ba","jw","su","yue"
    ]
    static func language(_ locale: String) -> String {
        String(locale.prefix { $0 != "-" && $0 != "_" }).lowercased()
    }
    static func qwenLanguage(_ locale: String) -> String? {
        let names = ["en":"English","zh":"Chinese","ar":"Arabic","fr":"French","de":"German",
                     "yue":"Cantonese","es":"Spanish","pt":"Portuguese","id":"Indonesian",
                     "it":"Italian","ko":"Korean","ru":"Russian","th":"Thai","vi":"Vietnamese",
                     "ja":"Japanese","tr":"Turkish","hi":"Hindi","ms":"Malay","nl":"Dutch",
                     "sv":"Swedish","da":"Danish","fi":"Finnish","pl":"Polish","cs":"Czech",
                     "tl":"Filipino","fil":"Filipino","hu":"Hungarian","mk":"Macedonian",
                     "fa":"Persian","ro":"Romanian","el":"Greek"]
        return names[language(locale)]
    }
    func resolve(whisper: Bool, omni: Bool, locale: String, qwen: Bool = false) throws -> Self {
        let supported = Self.locales.contains { Self.language($0) == Self.language(locale) }
        if self == .automatic { return whisper && supported ? .whisper : .apple }
        if self == .review || self == .whisper || self == .qwen {
            guard supported else { throw Issue("Whisper · Unsupported language · اللغة غير مدعومة") }
            guard whisper else { throw Issue("Download Whisper Large v3 · نزّل Whisper Large v3") }
        }
        if self == .qwen {
            guard Self.qwenLanguage(locale) != nil else { throw Issue("Qwen3-ASR · Unsupported language · اللغة غير مدعومة") }
            guard qwen else { throw Issue("Download Qwen3-ASR · نزّل Qwen3-ASR") }
        }
        if (self == .omni || self == .review) && !omni { throw Issue("Download OmniASR · نزّل OmniASR") }
        return self
    }

    // Both sides see the overlap. Only the window containing a word's midpoint owns it.
    static func owned(_ words: [DubWord], in region: Range<Int>) -> [DubWord] {
        words.filter { $0.end > $0.start && region.contains($0.start + ($0.end - $0.start) / 2) }
    }
    static func append(_ line: DubCue, to cues: inout [DubCue]) {
        guard line.valid else { return }
        var row = line
        if let previous = cues.last, previous.end > row.start {
            if previous.source == row.source || previous.end >= row.end { return }
            row.start = previous.end
            row.words = row.words.compactMap {
                guard $0.end > row.start else { return nil }
                return DubWord(text: $0.text, start: max($0.start, row.start), end: $0.end)
            }
            if !row.words.isEmpty { row.source = row.words.map(\.text).joined().trimmingCharacters(in: .whitespaces) }
        }
        if row.valid { cues.append(row) }
    }

    // CTC blank is zero. A repeated character separated by a blank is significant.
    static func decode(_ indices: [Int], vocabulary: [String], offset: Int, limit: Int) -> [DubWord] {
        var words = [DubWord]()
        var previous = -1
        for (frame, id) in indices.enumerated() {
            let start = offset + frame * 20
            if start >= limit { break }
            defer { previous = id }
            guard id >= 4, vocabulary.indices.contains(id) else { continue }
            if id == previous {
                if !words.isEmpty { words[words.count - 1].end = min(limit, start + 20) }
                continue
            }
            let text = vocabulary[id].replacingOccurrences(of: "▁", with: " ")
            words.append(DubWord(text: text, start: start, end: min(limit, start + 20)))
        }
        return words
    }
}
