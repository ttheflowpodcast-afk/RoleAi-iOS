import Foundation

// Streaming speaker proposals, with no persisted voice vectors. Each run uses
// one encoder only. Never compare vectors from unrelated embedding models.
struct DubGrouping {
    private struct Group {
        var center: [Float]
        var count: Int
    }
    private var groups = [Group]()
    private var previous: Int?
    let threshold: Float

    init(threshold: Float) { self.threshold = threshold }

    mutating func assign(_ vector: [Float]) -> String? {
        guard !vector.isEmpty, vector.count == (groups.first?.center.count ?? vector.count),
              vector.allSatisfy(\.isFinite) else { return nil }
        let norm = vector.reduce(Float.zero) { $0 + $1 * $1 }.squareRoot()
        guard norm.isFinite, norm > 1e-6 else { return nil }
        let unit = vector.map { $0 / norm }
        let scores = groups.map { group in
            zip(group.center, unit).reduce(Float.zero) { $0 + $1.0 * $1.1 }
        }
        let index: Int
        if let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] >= threshold {
            index = best
            let weight = Float(min(groups[best].count, 12))
            let sum = zip(groups[best].center, unit).map { $0 * weight + $1 }
            let length = sum.reduce(Float.zero) { $0 + $1 * $1 }.squareRoot()
            groups[best].center = sum.map { $0 / max(length, 1e-6) }
            groups[best].count += 1
        } else if let previous, scores[previous] > threshold - 0.04 {
            index = previous
        } else {
            guard groups.count < 26 else { return nil }
            index = groups.count
            groups.append(Group(center: unit, count: 1))
        }
        previous = index
        return UnicodeScalar(65 + index).map { String($0) }
    }
}
