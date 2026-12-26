import Foundation

// File-only dynamics transfer. Measure relative energy over 100 ms and
// smooth gains over 20 ms. Does not touch the live callback or change F0.
enum SpeechExpression {
    static func follow(_ rendered: inout [Float], source: [Float]) throws {
        let n = rendered.count
        guard source.count == n, n >= 1600 else { return }
        func energy(_ a: Float) -> Double { Double(a)*Double(a) }
        var sourceEnergy = 0.0
        var renderEnergy = 0.0
        for j in 0..<n {
            sourceEnergy += energy(source[j])
            renderEnergy += energy(rendered[j])
        }
        guard min(sourceEnergy,renderEnergy) > 1e-8 else { return }
        let ratio = (renderEnergy/sourceEnergy).squareRoot()
        func reflected(_ index: Int) -> Int {
            if index < 0 { return -index-1 }
            if index >= n { return 2*n-index-1 }
            return index
        }
        var a = 0.0, b = 0.0
        for j in 0..<800 {
            a += 2*energy(source[j])
            b += 2*energy(rendered[j])
        }
        var gains = [Float](repeating:1,count:n)
        for j in 0..<n {
            if j % 8192 == 0 { try Task.checkCancellation() }
            let wanted = 0.001 + max(0,a/1600).squareRoot()*ratio
            let actual = 0.001 + max(0,b/1600).squareRoot()
            gains[j] = Float(min(2,max(0.5,pow(wanted/actual,0.68))))
            let add = reflected(j+800), remove = reflected(j-800)
            a += energy(source[add])-energy(source[remove])
            b += energy(rendered[add])-energy(rendered[remove])
        }
        var smooth = gains.prefix(160).reduce(0.0) { $0+2*Double($1) }
        var total = 0.0
        var peak: Float = 0
        for j in 0..<n {
            if j % 8192 == 0 { try Task.checkCancellation() }
            rendered[j] *= Float(smooth/320)
            peak = max(peak,abs(rendered[j]))
            total += energy(rendered[j])
            smooth += Double(gains[reflected(j+160)])-Double(gains[reflected(j-160)])
        }
        let scale = min(0.94/max(1e-8,peak),Float((renderEnergy/max(total,1e-8)).squareRoot()))
        for j in 0..<n { rendered[j] *= scale }
    }
}
