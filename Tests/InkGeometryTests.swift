let canvas = CGSize(width:350,height:144)
let signals: [[Double]] = [[],[0],[1],Array(repeating:0.45,count:59),Array(repeating:1,count:59)]
for frame in 0..<30 {
    for signal in signals {
        let shape = InkGeometry(time:Double(frame)*0.71,live:frame%2 == 0,signal:signal)
        precondition(shape.samples.count == 111)
        for layer in [-1.0,0,1] {
            for sample in shape.samples {
                let p = shape.point(sample,layer:layer,size:canvas)
                precondition((0...canvas.width).contains(p.x) && (0...canvas.height).contains(p.y))
            }
        }
    }
}
print("Ink bounds and empty, silent and full-level inputs passed")
