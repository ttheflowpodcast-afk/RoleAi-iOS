import Foundation

// Shared 6 -> 8 -> 1 scorer. Each candidate gets a logit. Softmax keeps
// the result inside the convex hull of real, unnormalized speaker frames.
struct MatchNetwork: Sendable, Codable, Equatable {
    private(set) var parameters: [Float]
    // Optional fields keep existing 64-parameter JSON profiles readable.
    var context: [Float]?
    var contextK: Int?
    static let initial = MatchNetwork(parameters: MatchWeights.values)

    var valid: Bool {
        if let context {
            guard context.count == 576, context.allSatisfy({ $0.isFinite && abs($0) < 12 }),
                  let contextK, (2...8).contains(contextK) else { return false }
        } else if contextK != nil { return false }
        return parameters.count == 64 && parameters.allSatisfy { $0.isFinite && abs($0) < 12 }
    }

    struct Example {
        let inputs: [Float]
        // Gram matrix of candidate reconstruction errors, normalized by
        // target energy. The loss and its derivative need no audio cache.
        let gram: [Float]
        var neighbors: [Float] = []
    }

    private func forward(_ x: [Float], hidden: inout [Float]) -> [Float] {
        let n = x.count / 6
        var logits = [Float](repeating:0,count:n)
        for i in 0..<n {
            for h in 0..<8 {
                var a = parameters[7*h+6]
                for j in 0..<6 { a += x[i*6+j]*parameters[7*h+j] }
                let value = tanh(a)
                hidden[i*8+h] = value
                logits[i] += value*parameters[56+h]
            }
        }
        let top = logits.max() ?? 0
        var total: Float = 0
        for i in logits.indices {
            logits[i] = exp(logits[i]-top)
            total += logits[i]
        }
        for i in logits.indices { logits[i] /= total }
        return logits
    }

    func mix(_ inputs: [Float]) -> [Float] {
        var hidden = [Float](repeating:0,count:inputs.count/6*8)
        return forward(inputs,hidden:&hidden)
    }

    func loss(_ sample: Example, gradient: inout [Float]) -> Float {
        let n = sample.inputs.count / 6
        var hidden = [Float](repeating:0,count:n*8)
        let p = forward(sample.inputs,hidden:&hidden)
        var residual = [Float](repeating:0,count:n)
        var value: Float = 0
        for i in 0..<n {
            for j in 0..<n { residual[i] += sample.gram[i*n+j]*p[j] }
            value += residual[i]*p[i]
        }
        if gradient.isEmpty { return value }
        for i in 0..<n {
            let delta = 2*p[i]*(residual[i]-value)
            for h in 0..<8 {
                let a = hidden[i*8+h]
                gradient[56+h] += delta*a
                let g = delta*parameters[56+h]*(1-a*a)
                gradient[h*7+6] += g
                for j in 0..<6 { gradient[h*7+j] += g*sample.inputs[i*6+j] }
            }
        }
        return value
    }

    func evaluate(_ examples: [Example]) -> Float {
        var none = [Float]()
        return examples.reduce(Float(0)) { $0 + loss($1,gradient:&none) } / Float(examples.count)
    }

    func fit(train: [Example], validation: [Example], epochs: Int,
             progress: (Int) throws -> Void) throws -> MatchNetwork {
        guard valid, train.count >= 48, validation.count >= 12 else {
            throw Issue("أضف كلامًا واضحًا أكثر · More speech needed")
        }
        var model = self
        var best = self
        var bestLoss = evaluate(validation)
        var m = [Float](repeating:0,count:64)
        var v = m
        for epoch in 1...epochs {
            try Task.checkCancellation()
            var grad = [Float](repeating:0,count:64)
            for sample in train { _ = model.loss(sample,gradient:&grad) }
            let correction = (1-pow(Float(0.999),Float(epoch))).squareRoot() / (1-pow(Float(0.9),Float(epoch)))
            for j in grad.indices {
                let g = grad[j]/Float(train.count) + 0.0001*(model.parameters[j]-parameters[j])
                m[j] = 0.9*m[j] + 0.1*g
                v[j] = 0.999*v[j] + 0.001*g*g
                model.parameters[j] -= 0.022*correction*m[j]/(v[j].squareRoot()+1e-8)
            }
            guard model.valid else { throw Issue("MatchNetwork · numerical error") }
            let candidate = model.evaluate(validation)
            if candidate.isFinite && candidate < bestLoss {
                bestLoss = candidate
                best = model
            }
            try progress(epoch)
        }
        return best
    }
}
