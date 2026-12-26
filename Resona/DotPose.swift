import Foundation

// Continuous time, so a dropped frame or a paused tab never queues motion.
struct DotPose {
    var lift: CGFloat = 0
    var lean: CGFloat = 0
    var stretch: CGFloat = 1
    var eye: CGFloat = 1
    var rightEye: CGFloat = 1
    var look: CGFloat = 0
    var gaze: CGFloat = 0
    var voice: CGFloat = 0
    var wave: CGFloat = 0
    var light: CGFloat = 0
    var joy: CGFloat = 0
    var glint: CGFloat = 0

    init() {}

    init(time: Double, age: Double, style: Int, level: Double) {
        let t = CGFloat(time.truncatingRemainder(dividingBy:Double.pi*200)) + CGFloat(style)*0.68
        let elapsed = CGFloat(max(0,age))
        func bell(_ x: CGFloat, _ width: CGFloat) -> CGFloat {
            let edge = min(1,abs(x)/width)
            return 1-edge*edge*(3-2*edge)
        }
        let beat = ((CGFloat(time.truncatingRemainder(dividingBy:100))+CGFloat(style)*0.68)*0.24).truncatingRemainder(dividingBy:1)
        let blink = max(bell(beat-0.45,0.028),style%3 == 0 ? bell(beat-0.52,0.022) : 0)
        voice = level.isFinite ? min(1,max(0,(CGFloat(level)-0.09)*1.30)) : 0
        joy = bell(elapsed-0.32,0.32)
        glint = bell(elapsed-0.44,0.34)
        lift = 1.55*sin(t*2.2) + 1.1*voice + 5*joy
        lean = 0.038*sin(t*1.8)+0.13*joy*sin(elapsed*12)
        stretch = 1+0.018*sin(t*2.2)+0.035*voice+0.056*joy-0.045*bell(elapsed-0.61,0.12)
        wave = 0.5+0.5*sin(t*2.1)
        light = sin(t*1.2)
        look = 1.85*tanh(3*sin(t*1.4))
        gaze = 0.85*sin(t*2.5)-joy
        eye = 1-blink
        rightEye = min(eye,1-bell(elapsed-0.30,0.115))
    }
}
