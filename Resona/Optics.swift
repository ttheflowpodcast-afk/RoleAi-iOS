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
    var crest: Double { 0.72 - 0.019*sin(time*2.2) + 0.115*ramp(2.6, 3.9) }
    var focus: CGPoint {
        let sweep = time * 2.48
        let lock = ramp(2.65, 3.45)
        let x = 0.5 + 0.19*sin(sweep)*(1-lock)
        let y = (0.905 + 0.028*cos(sweep) - 0.27*ramp(0.24, 2.61))*(1-lock) + 0.423*lock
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
    // Each cutout appears once. Stagger the depth rows in a shallow arc,
    // with room for the two actions on compact phones.
    func particles() -> [Item] {
        guard time > 3.12 else { return [] }
        var list = [Item]()
        let pulse = ramp(5.27,6.94)*(1-ramp(7.48,9.8))
        let t = max(0,time-3.15)
        let order = [0,4,9,2,12,6,1,8,7,3,10,15,5,13,14,11]
        for i in order.indices {
            let k = Double(i)
            let delay = 3.13 + Double((i*7)%16)*0.041
            let p = ramp(delay,delay+1.16)
            if p == 0 { continue }
            let row = Double(i/4)
            let col = Double(i%4)
            let seed = k*2.399963
            let spin = t*0.72+seed
            let depth = 0.85 + 0.16*sin(spin)
            let lateral = (col-1.5)*(0.218-0.008*row) + 0.026*cos(spin) + 0.021*sin(row*4.5)
            let base = 0.166 + row*0.091 + 0.016*sin(spin+row) + 0.014*cos(seed)
            let x = 0.5 + lateral*p + pulse*(lateral*0.38+0.018*sin(seed))
            let y = 0.423 + (base-0.423)*p - pulse*(0.046+0.024*cos(seed))
            let size = (0.168+0.024*cos(seed))*depth*sqrt(p)
            let angle = 0.34*sin(spin) + (1-p)*sin(seed)*2.8 + pulse*0.82*cos(seed)
            list.append(Item(index:order[i],x:x,y:y,size:size,angle:angle,depth:depth))
        }
        return list.sorted { $0.depth < $1.depth }
    }
}
