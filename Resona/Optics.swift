import Foundation

// Motion is sampled against elapsed time so ProMotion, 60 Hz and skipped
// frames all land on the same poses. Coordinates are normalized to the stage.
struct Optics {
    let time: Double
    func ramp(_ a: Double, _ b: Double) -> Double {
        let x = min(1, max(0, (time - a) / (b - a)))
        return x*x*(3-2*x)
    }

    var title: Double { 1 - ramp(2.48, 3.08) }
    var reveal: Double { ramp(3.25, 3.94) }
    var edge: Double { ramp(3.22, 3.66) * (1 - 0.84*ramp(4.4, 8)) }
    var crest: Double { 0.72 - 0.019*sin(time*2.2) + 0.08*ramp(2.6, 3.9) }
    var focus: CGPoint {
        let sweep = time * 2.48
        let lock = ramp(2.65, 3.45)
        let x = 0.5 + 0.19*sin(sweep)*(1-lock)
        let y = (0.905 + 0.028*cos(sweep) - 0.27*ramp(0.24, 2.61))*(1-lock) + 0.463*lock
        return CGPoint(x:x, y:y)
    }
    var diameter: Double {
        let inspection = 0.95 - 0.76*ramp(1.15, 2.75)
        return inspection + (time < 3.62 ? 2.45*ramp(2.84, 3.62) : 0)
            + 0.035*ramp(3.62, 4.34)
    }
    var glass: Double { 1 - ramp(3.29, 3.62) + ramp(3.65, 4.12) }
    var split: Double { ramp(6.8, 7.25) }

    struct Item {
        let index: Int
        let x, y, size, angle, depth: Double
    }
    // Four loose trails, projected with perspective. The outward impulse
    // opens an empty space around the loupe before the pieces float back.
    func particles() -> [Item] {
        guard time > 3.12 else { return [] }
        var list = [Item]()
        let pulse = ramp(5.27, 6.94)*(1-ramp(7.48, 9.8))
        let t = max(0, time-3.15)
        for i in 0..<32 {
            let k = Double(i)
            let delay = 3.13 + k*0.035
            let p = ramp(delay,delay+1.43)
            if p == 0 { continue }
            let row = Double(i % 8)
            let col = Double(i / 8)
            let seed = k*2.399963
            let spin = t*0.48+seed
            let depth = 0.77 + 0.27*sin(spin) + 0.09*cos(seed)
            let weight = (i < 16 ? 1.05 : 0.78) * depth
            let width = 0.38 - 0.018*row
            let lateral = (col-1.5)*width*0.65 + 0.078*cos(spin) + 0.068*sin(seed)
            let base = 0.145 + row*0.045 + 0.023*sin(spin+row) + 0.018*sin(k*9)
            let x = 0.5 + lateral*p + pulse*(lateral*0.79 + 0.056*sin(seed))
            let y = 0.463 + (base-0.463)*p - pulse*(0.094+0.059*cos(seed))
            let size = (0.159 + 0.039*cos(seed))*weight*sqrt(p)
            let angle = 0.59*sin(spin) + (1-p)*sin(seed)*3 + pulse*1.2*cos(seed)
            list.append(Item(index:(i*7 + (i/16)*5)%16, x:x, y:y, size:size, angle:angle, depth:weight))
        }
        return list.sorted { $0.depth < $1.depth }
    }
}
