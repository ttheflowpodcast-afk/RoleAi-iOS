import SwiftUI

/// A glass control whose internal light responds to the measured signal.
/// Idle motion is a reflection only. Amplitude comes from AudioStudio.
struct Prism: View {
    let active: Bool
    let live: Bool
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let shape = Capsule(style:.continuous)
        let tint = live ? Color.mint : Color.blue
        ZStack {
            shape.fill(Color(white:0.05).opacity(opaque ? 1 : 0.73))
            if !opaque {
                RadialGradient(colors:[tint.opacity(0.68),.clear],center:.bottomLeading,
                               startRadius:0,endRadius:117)
                RadialGradient(colors:[Color.purple.opacity(0.48),.clear],center:.bottomTrailing,
                               startRadius:0,endRadius:80)
            }
            TimelineView(.animation(minimumInterval:active ? 1.0/60 : 1.0/30, paused:reduced || phase != .active)) { tick in
                let time = reduced ? 0 : tick.date.timeIntervalSinceReferenceDate
                PrismLight(time:time, level:active ? level : 0, live:live)
            }
            shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.22),.clear,.white.opacity(0.09),.white.opacity(0.68)],
                                              startPoint:.top,endPoint:.bottom),lineWidth:1.2)
            shape.inset(by:4).trim(from:0.11,to:0.42)
                .stroke(LinearGradient(colors:[.clear,.cyan.opacity(0.85),.white.opacity(0.9),.clear],
                                       startPoint:.leading,endPoint:.trailing),lineWidth:2)
            if active {
                Image(systemName:"stop.fill").font(.system(size:13,weight:.bold))
                    .foregroundStyle(.white).frame(width:32,height:32)
                    .background(.red,in:Circle()).offset(y:35)
            }
        }
        .clipShape(shape)
        .glassEffect(.clear.interactive(),in:shape)
        .shadow(color:tint.opacity(active ? 0.25 : 0.14),radius:25,y:10)
        .frame(width:active ? 204 : 176,height:active ? 138 : 128)
        .animation(reduced ? nil : .spring(duration:0.42,bounce:0.19),value:active)
        .environment(\.layoutDirection,.leftToRight)
        .accessibilityHidden(true)
    }
}

private struct PrismLight: View {
    let time: Double
    let level: Double
    let live: Bool

    var body: some View {
        Canvas { c,size in
            let w = size.width, h = size.height
            let center = CGPoint(x:w*(0.50+0.074*sin(time*2)), y:h*0.493)
            let field = Path(CGRect(origin:.zero,size:size))
            c.fill(field,with:.radialGradient(Gradient(colors:[
                .white.opacity(0.42),.white.opacity(0.15),.clear
            ]),center:CGPoint(x:0.5*w,y:h*1.05),startRadius:0,endRadius:w*0.48))
            c.blendMode = .plusLighter
            c.fill(field,with:.radialGradient(Gradient(colors:[
                .white.opacity(0.53),.white.opacity(0.14),.clear
            ]),center:center,startRadius:0,endRadius:w*0.40))
            let colors: [Color] = live ? [.mint,.cyan,.white,.blue,.pink] : [.blue,.cyan,.white,.orange,.pink]
            let beam = GraphicsContext.Shading.linearGradient(Gradient(colors:colors),
                startPoint:CGPoint(x:0,y:0),endPoint:CGPoint(x:w,y:0))
            let energy = max(0,min(1,(level-0.08)*1.19))
            let motion = 0.035 + 0.136*energy
            let t = time.truncatingRemainder(dividingBy:200*Double.pi)
            for i in 0..<9 {
                let k = Double(i-4)
                var path = Path()
                for n in 0...66 {
                    let u = Double(n)/66
                    let envelope = sin(Double.pi*u) * sin(Double.pi*u)
                    let phase = 5.9*u + t*3.1 + k*0.59
                    let wave = sin(phase) + 0.36*cos(10*u-t*2.3+k*0.34)
                    let y = 0.49 + envelope*(motion*wave + 0.009*k)
                    let p = CGPoint(x:w*u,y:h*y)
                    if n == 0 { path.move(to:p) } else { path.addLine(to:p) }
                }
                var stripe = c
                stripe.opacity = i == 4 ? 0.98 : 0.41
                stripe.stroke(path,with:beam,lineWidth:i == 4 ? 2.7 : 1.55)
                if i == 4 || i == 1 || i == 7 {
                    stripe.addFilter(.blur(radius:5))
                    stripe.stroke(path,with:beam,lineWidth:6)
                }
            }
            var shine = c
            shine.scaleBy(x:1,y:0.26)
            let iris = CGPoint(x:center.x,y:center.y/0.26)
            shine.fill(Path(CGRect(x:0,y:0,width:w,height:h*4)),with:.radialGradient(
                Gradient(colors:[.white,.white.opacity(0.47),.clear]),center:iris,startRadius:0,endRadius:w*0.3))
        }
    }
}
