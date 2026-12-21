import Foundation

// Optimize the actual convex mixture consumed by the vocoder. The first
// scorer is fixed during this stage. No PCM or embeddings enter a checkpoint.
enum TemporalFit {
    struct Row {
        let x: [Float]
        let gram: [Float]
        let fixed: [Float]

        init(_ item: MatchNetwork.Example, _ network: MatchNetwork) {
            x = item.neighbors
            gram = item.gram
            let mix = network.mix(item.inputs)
            let n = mix.count
            var values = [Float](repeating:0,count:n)
            for i in 0..<n {
                let prior: Float = 0.88/Float(n) + (i == 0 ? 0.12 : 0)
                values[i] = 0.45*(0.28*prior+0.72*mix[i])
            }
            fixed = values
        }
    }

    static func loss(_ w: [Float], _ row: Row, gradient: inout [Float]) -> Float {
        let n = row.fixed.count
        guard (2...8).contains(n), row.x.count == 10*n, row.gram.count == n*n,
              w.count == 576, gradient.isEmpty || gradient.count == w.count else { return .infinity }
        var trace = [Float](repeating:0,count:gradient.isEmpty ? 0 : 36*n)
        let p = TemporalMatcher.forward(row.x,w,trace:&trace)
        var residual = [Float](repeating:0,count:n)
        var value: Float = 0
        var mean: Float = 0
        for i in 0..<n {
            for j in 0..<n { residual[i] += row.gram[i*n+j]*(row.fixed[j]+0.55*p[j]) }
            value += residual[i]*(row.fixed[i]+0.55*p[i])
            mean += residual[i]*p[i]
        }
        guard !gradient.isEmpty else { return value }
        var back = [Float](repeating:0,count:24)
        for i in 0..<n {
            let delta = 1.10*p[i]*(residual[i]-mean)
            for h in 0..<24 { back[h] = 0 }
            for j in 0..<12 {
                let v = trace[36*i+24+j]
                gradient[564+j] += delta*v
                let g = delta*w[564+j]*(1-v*v)
                gradient[552+j] += g
                for h in 0..<24 {
                    gradient[264+j*24+h] += g*trace[i*36+h]
                    back[h] += g*w[264+j*24+h]
                }
            }
            for h in 0..<24 {
                let a = trace[i*36+h]
                let g = back[h]*(1-a*a)
                gradient[240+h] += g
                for j in 0..<10 { gradient[h*10+j] += g*row.x[i*10+j] }
            }
        }
        return value
    }

    private static func evaluate(_ w: [Float],_ rows: [Row]) -> Float {
        var none = [Float]()
        return rows.reduce(Float(0)) { $0 + loss(w,$1,gradient:&none) } / Float(rows.count)
    }

    static func error(_ net: MatchNetwork,_ data: [MatchNetwork.Example],k: Int) -> Float {
        let w = net.contextK == k ? net.context : nil
        return evaluate(w ?? TemporalMatcher.base(k),data.map { Row($0,net) })
    }

    static func tune(_ net: MatchNetwork, train: [MatchNetwork.Example],
                     validation: [MatchNetwork.Example], k: Int,
                     progress: (Int) throws -> Void) throws -> MatchNetwork {
        guard net.valid, (2...8).contains(k), train.count >= 48, validation.count >= 12 else {
            throw Issue("أضف كلامًا أوضح للتخصيص · More clear speech needed")
        }
        let samples = train.map { Row($0,net) }
        let heldOut = validation.map { Row($0,net) }
        let prior = TemporalMatcher.base(k)
        var w = (net.contextK == k ? net.context : nil) ?? prior
        var best = net
        var minimum = evaluate(w,heldOut)
        var last = 0
        var m = [Float](repeating:0,count:576)
        var v = m
        for epoch in 1...32 {
            var grad = [Float](repeating:0,count:576)
            for (i,sample) in samples.enumerated() {
                if i % 32 == 0 { try Task.checkCancellation() }
                guard loss(w,sample,gradient:&grad).isFinite else { throw Issue("Invalid contextual training row") }
            }
            let correction = (1-pow(Float(0.999),Float(epoch))).squareRoot() / (1-pow(Float(0.9),Float(epoch)))
            let rate: Float = epoch > 16 ? 0.0005 : 0.0015
            for j in w.indices {
                let g = grad[j]/Float(samples.count) + 0.0002*(w[j]-prior[j])
                m[j] = 0.9*m[j] + 0.1*g
                v[j] = 0.999*v[j] + 0.001*g*g
                let value = w[j] - rate*correction*m[j]/(v[j].squareRoot()+1e-8)
                guard value.isFinite else { throw Issue("Context · nonfinite update") }
                w[j] = min(prior[j]+0.08,max(prior[j]-0.08,value))
            }
            let score = evaluate(w,heldOut)
            if score.isFinite && score < minimum-1e-7 {
                minimum = score
                last = epoch
                best.contextK = k
                best.context = w
            }
            try progress(epoch)
            if epoch-last >= 5 { break }
        }
        return best
    }
}
