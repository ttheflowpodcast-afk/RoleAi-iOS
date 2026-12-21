import Foundation

// Candidate attention learned across parallel utterances of different
// synthetic voices. The model only sees local similarity, never sample IDs.
enum TemporalMatcher {
    static func base(_ k: Int) -> [Float] {
        k <= 4 ? TunedWeights.values : TemporalWeights.values
    }

    static func weights(_ x: [Float], custom: [Float]? = nil) -> [Float] {
        var trace = [Float]()
        return forward(x,custom ?? base(x.count/10),trace:&trace)
    }

    static func forward(_ x: [Float], _ w: [Float], trace: inout [Float]) -> [Float] {
        let n = x.count / 10
        guard n > 0, n <= 8, x.count == 10*n else { return [] }
        guard w.count == 576, trace.isEmpty || trace.count == 36*n else { return [] }
        var hidden = [Float](repeating:0,count:24)
        var y = [Float](repeating:0,count:n)
        for i in 0..<n {
            for j in 0..<24 {
                var v = w[240+j]
                for k in 0..<10 { v += x[i*10+k]*w[j*10+k] }
                hidden[j] = tanh(v)
                if !trace.isEmpty { trace[i*36+j] = hidden[j] }
            }
            for j in 0..<12 {
                var v = w[552+j]
                for k in 0..<24 { v += hidden[k]*w[264+j*24+k] }
                let h = tanh(v)
                y[i] += w[564+j]*h
                if !trace.isEmpty { trace[i*36+24+j] = h }
            }
        }
        let peak = y.max() ?? 0
        var sum: Float = 0
        for i in y.indices {
            y[i] = exp(y[i]-peak)
            sum += y[i]
        }
        for i in y.indices { y[i] /= sum }
        return y
    }

    static func features(_ scores: [Float], _ delta: Float) -> [Float] {
        let base = scores[0]
        var x = [(base-0.65)*4,delta*16]
        for i in 1...4 { x.append((scores[i]-base)*5) }
        for i in 5...8 { x.append((scores[i]-0.65)*3) }
        return x.map { min(3,max(-3,$0)) }
    }
}
