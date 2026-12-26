import Foundation

struct InkGeometry {
    struct Sample {
        let u: Double
        let strength: Double
        let center: Double
    }

    let phase: Double
    let samples: [Sample]

    init(time: Double, live: Bool, signal: [Double]) {
        let t = time * (live ? 1.6 : 1.15)
        self.phase = t
        let recent = signal.suffix(5)
        let mean: Double = recent.isEmpty ? 0.20 : recent.reduce(0.0,+)/Double(recent.count)
        var values = [Sample]()
        values.reserveCapacity(111)
        for i in 0...110 {
            let u = Double(i)/110.0
            let offset = 1.0 - abs(2.0*u-1.0)
            let index = Int(offset*Double(max(0,signal.count-1)))
            let level: Double = signal.isEmpty ? 0.26 : signal[index]
            let strength: Double = max(0,min(1,0.62*mean+0.38*level))
            let amplitude = sin(u*Double.pi)*(0.075+0.79*strength)
            let center = sin(8.0*u-t)*0.67 + sin(14.0*u+1.2*t)*0.33
            values.append(Sample(u:u,strength:amplitude,center:center))
        }
        samples = values
    }

    func point(_ value: Sample, layer: Double, size: CGSize) -> CGPoint {
        let bend = sin(9.1*value.u-phase*1.27+layer*1.85)
        let span = value.center*0.54 + bend*0.52 + layer*0.32
        let y = 0.5 + 0.41*value.strength*span
        return CGPoint(x:value.u*Double(size.width),y:y*Double(size.height))
    }
}
