import SwiftUI

/// A common 24 point grid for the studio's outline icons.
struct StudioMark: View {
    let name: String
    var size: CGFloat = 24
    var filled = false
    var emphasis: CGFloat = 0
    var body: some View {
        Canvas { context, bounds in
            let scale = bounds.width/24
            context.scaleBy(x:scale,y:scale)
            var p = Path()
            func line(_ a:CGFloat,_ b:CGFloat,_ c:CGFloat,_ d:CGFloat) {
                p.move(to:.init(x:a,y:b))
                p.addLine(to:.init(x:c,y:d))
            }
            func dot(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat) {
                p.addEllipse(in:CGRect(x:x-r,y:y-r,width:r*2,height:r*2))
            }
            switch name {
            case "house":
                p.move(to:.init(x:2.5,y:10.7))
                p.addQuadCurve(to:.init(x:4.3,y:7),control:.init(x:2.5,y:8.4))
                p.addLine(to:.init(x:9.7,y:2.9))
                p.addQuadCurve(to:.init(x:14.3,y:2.9),control:.init(x:12,y:1.2))
                p.addLine(to:.init(x:19.7,y:7))
                p.addQuadCurve(to:.init(x:21.5,y:10.7),control:.init(x:21.5,y:8.4))
                p.addLine(to:.init(x:21.5,y:18.6))
                p.addQuadCurve(to:.init(x:18.5,y:21.5),control:.init(x:21.5,y:21.5))
                p.addLine(to:.init(x:15,y:21.5))
                p.addLine(to:.init(x:15,y:16.6))
                p.addCurve(to:.init(x:9,y:16.6),control1:.init(x:15,y:12.5),control2:.init(x:9,y:12.5))
                p.addLine(to:.init(x:9,y:21.5))
                p.addLine(to:.init(x:5.5,y:21.5))
                p.addQuadCurve(to:.init(x:2.5,y:18.6),control:.init(x:2.5,y:21.5))
                p.closeSubpath()
            case "voice":
                for i in 0...96 {
                    let a = Double(i)*Double.pi/48
                    let radius = 9.65+0.62*cos(6*a+0.37)
                    let pt = CGPoint(x:12+radius*cos(a),y:12+radius*sin(a))
                    if i == 0 { p.move(to:pt) } else { p.addLine(to:pt) }
                }
                p.closeSubpath()
                for x in [7,12] {
                    p.move(to:.init(x:x,y:11))
                    p.addQuadCurve(to:.init(x:x+3,y:11),control:.init(x:CGFloat(x)+1.5,y:7.6))
                }
            case "grid":
                for x in [6.5,17.5] { for y in [6.5,17.5] { dot(x,y,3.85) } }
            case "menu":
                line(3,8,21,8)
                line(3,16,14.5,16)
            case "waveform":
                for (i,h) in [2.5,5.6,9.2,4.4,2].enumerated() {
                    let x = 2.8+Double(i)*4.6
                    line(x,12-h,x,12+h)
                }
            case "gear":
                for i in 0...120 {
                    let a = Double(i)*Double.pi/60
                    let r = 9.37 - 0.98*tanh(2.75*cos(6*a))
                    let pt = CGPoint(x:12+r*cos(a),y:12+r*sin(a))
                    if i == 0 { p.move(to:pt) } else { p.addLine(to:pt) }
                }
                p.closeSubpath()
                dot(12,12,3.5)
            case "plus":
                line(3,12,21,12)
                line(12,3,12,21)
            case "mic":
                p.addRoundedRect(in:CGRect(x:8,y:2,width:8,height:13),cornerSize:.init(width:4,height:4))
                p.move(to:.init(x:4.5,y:11.4))
                p.addCurve(to:.init(x:19.5,y:11.4),control1:.init(x:4.5,y:21.2),control2:.init(x:19.5,y:21.2))
                line(12,18.8,12,22)
            default: break
            }
            if filled || (emphasis > 0 && name != "waveform") {
                var interior = context
                interior.opacity = filled ? 1 : Double(emphasis)
                interior.fill(p,with:.foreground)
            }
            let weight: CGFloat = name == "waveform" ? 1.95 + 0.65 * emphasis : 1.95
            context.stroke(p,with:.foreground,style:StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round))
        }
        .frame(width:size,height:size)
        .accessibilityHidden(true)
    }
}
