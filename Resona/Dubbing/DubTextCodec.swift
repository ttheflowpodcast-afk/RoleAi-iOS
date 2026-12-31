import Foundation

// Byte-level BPE shared by the two speech-review models. Special tokens are
// injected only by the prompt builder, never by encoding the user's dialogue.
struct DubTextCodec {
    private struct File: Decodable {
        struct Model: Decodable { let vocab: [String: Int]; let merges: [String] }
        let model: Model
    }
    private let vocab: [String: Int]
    private let pieces: [Int: String]
    private let ranks: [String: Int]
    private let symbols: [String]
    private let bytes: [UInt32: UInt8]
    private let pattern: NSRegularExpression

    init(folder: URL, speech: Bool) throws {
        let merges: [String]
        if speech {
            vocab = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: folder.appendingPathComponent("vocab.json")))
            merges = try String(contentsOf: folder.appendingPathComponent("merges.txt"), encoding: .utf8)
                .split(separator: "\n").dropFirst().map(String.init)
        } else {
            let data = try Data(contentsOf: folder.appendingPathComponent("tokenizer.json"), options: .mappedIfSafe)
            let source = try JSONDecoder().decode(File.self, from: data).model
            vocab = source.vocab
            merges = source.merges
        }
        pieces = Dictionary(vocab.map { ($0.value, $0.key) }, uniquingKeysWith: { x, _ in x })
        ranks = Dictionary(merges.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        var next: UInt32 = 256
        var map = [String](), inverse = [UInt32: UInt8]()
        for b: UInt32 in 0...255 {
            let direct = (33...126).contains(b) || (161...172).contains(b) || b >= 174
            let value = direct ? b : next
            if !direct { next += 1 }
            guard let scalar = Unicode.Scalar(value) else { throw Issue("BPE") }
            map.append(String(scalar))
            inverse[value] = UInt8(b)
        }
        symbols = map
        bytes = inverse
        pattern = try NSRegularExpression(pattern: speech
            ? #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#
            : #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?[\p{L}\p{M}]+|\p{N}| ?[^\s\p{L}\p{M}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#)
    }

    func encode(_ text: String) throws -> [Int] {
        let input = text.precomposedStringWithCanonicalMapping
        var result = [Int]()
        for match in pattern.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            let span = (input as NSString).substring(with: match.range)
            guard span.utf8.count <= 2048 else { throw Issue("Split long lines · قسّم الجملة الطويلة") }
            var row = span.utf8.map { symbols[Int($0)] }
            while row.count > 1 {
                var rank = Int.max, at = 0
                for i in 1..<row.count {
                    if let r = ranks[row[i-1] + " " + row[i]], r < rank { rank = r; at = i }
                }
                guard at > 0 else { break }
                row[at-1] += row[at]
                row.remove(at: at)
            }
            for piece in row {
                guard let id = vocab[piece] else { throw Issue("BPE vocabulary") }
                result.append(id)
            }
        }
        return result
    }

    func decode(_ ids: [Int]) throws -> String {
        var data = [UInt8]()
        for id in ids {
            guard let word = pieces[id] else { throw Issue("Unexpected output token · تعذر فك النص") }
            for scalar in word.unicodeScalars {
                guard let value = bytes[scalar.value] else { throw Issue("BPE byte") }
                data.append(value)
            }
        }
        guard let text = String(bytes: data, encoding: .utf8) else { throw Issue("Invalid UTF-8") }
        return text
    }
}

struct DubMarkCodec {
    private let vocabulary: [String: Int]
    private let merges: [UInt64: (rank: Int, token: Int)]

    init(data: Data) throws {
        var cursor = 0
        func number(_ width: Int = 4) throws -> Int {
            guard cursor + width <= data.count else { throw Issue("Invalid BPE length") }
            var result = 0
            for offset in 0..<width { result |= Int(data[cursor + offset]) << (8 * offset) }
            cursor += width
            return result
        }
        guard try number() == 0x31455042 else { throw Issue("Invalid BPE header") }
        let count = try number()
        guard count <= 300000 else { throw Issue("Vocabulary size") }
        var ids = [String: Int]()
        for i in 0..<count {
            let length = try number(2)
            guard cursor + length <= data.count,
                  let value = String(data: data[cursor..<(cursor + length)], encoding: .utf8) else { throw Issue("BPE piece") }
            ids[value] = i
            cursor += length
        }
        vocabulary = ids
        let pairs = try number()
        guard data.count - cursor == pairs * 12 else { throw Issue("BPE pairs") }
        var table = [UInt64: (Int, Int)]()
        for i in 0..<pairs {
            let l = try number(), r = try number(), x = try number()
            guard max(l, r, x) < count else { throw Issue("BPE pair") }
            table[UInt64(l) << 32 | UInt64(r)] = (i, x)
        }
        merges = table
    }

    func encode(_ word: String) throws -> [Int] {
        var row = [Int]()
        for scalar in ("▁" + word).unicodeScalars {
            if let known = vocabulary[String(scalar)] { row.append(known) }
            else {
                for byte in String(scalar).utf8 {
                    guard let id = vocabulary[String(format: "<0x%02X>", byte)] else { throw Issue("BPE fallback") }
                    row.append(id)
                }
            }
        }
        while row.count > 1 {
            var rank = Int.max, at = 0, value = 0
            for i in 1..<row.count {
                if let pair = merges[UInt64(row[i-1]) << 32 | UInt64(row[i])], pair.rank < rank {
                    rank = pair.rank; at = i; value = pair.token
                }
            }
            if at == 0 { break }
            row[at-1] = value
            row.remove(at: at)
        }
        return row
    }
}
