import Foundation

struct ACETokenizer {
    private struct TokenFile: Decodable {
        struct Model: Decodable {
            let vocab: [String:Int]
            let merges: [[String]]
        }
        let model: Model
    }
    private let vocab: [String:Int]
    private let ranks: [String:Int]
    private let pattern: NSRegularExpression
    private let symbols: [String]

    init(_ url: URL) throws {
        let model = try JSONDecoder().decode(TokenFile.self,from:Data(contentsOf:url)).model
        vocab = model.vocab
        var table = [String:Int]()
        for (i,pair) in model.merges.enumerated() where pair.count == 2 {
            table[pair.joined(separator:" ")] = i
        }
        ranks = table
        var next = 256
        symbols = (0...255).map { b in
            if (33...126).contains(b) || (161...172).contains(b) || b >= 174 { return String(UnicodeScalar(b)!) }
            defer { next += 1 }
            return String(UnicodeScalar(next)!)
        }
        pattern = try NSRegularExpression(pattern:#"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#)
    }

    func encode(_ text:String, limit:Int) throws -> [Int] {
        var ids = [Int]()
        let normalized = text.precomposedStringWithCanonicalMapping
        for match in pattern.matches(in:normalized,range:NSRange(normalized.startIndex...,in:normalized)) {
            // Regex token boundaries can split a grapheme before an Arabic combining mark.
            let part = (normalized as NSString).substring(with:match.range)
            guard part.utf8.count <= 1024 else {
                throw Issue("Shorten this word · اختصر هذه الكلمة")
            }
            var pieces = part.utf8.map { symbols[Int($0)] }
            while pieces.count > 1 {
                var best = Int.max
                var chosen = 0
                for i in 1..<pieces.count {
                    if let rank = ranks[pieces[i-1]+" "+pieces[i]],rank < best { best = rank; chosen = i }
                }
                if best == Int.max { break }
                pieces[chosen-1] += pieces[chosen]
                pieces.remove(at:chosen)
            }
            for piece in pieces {
                guard let id = vocab[piece], ids.count < limit-1 else {
                    throw Issue("Shorten the prompt or lyrics · اختصر الوصف أو الكلمات")
                }
                ids.append(id)
            }
        }
        return ids + [151643]
    }
}
