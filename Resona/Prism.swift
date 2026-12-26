import SwiftUI

/// A low-contrast field of continuous strokes. The idle movement is a small
/// breathing line. Only microphone samples open the envelope during capture.
struct Prism: View {
    let active: Bool
    let live: Bool
    let levels: [Double]
    @AppStorage("Ink") private var ink = "graphite"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var color: Color {
        if contrast == .increased { return .primary }
        switch ink {
        case "jade": return scheme == .dark ? Color(red:0.58,green:0.83,blue:0.77) : Color(red:0.12,green:0.36,blue:0.34)
        case "slate": return scheme == .dark ? Color(red:0.70,green:0.78,blue:0.94) : Color(red:0.25,green:0.33,blue:0.49)
        default: return .primary
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval:active ? 1.0/60 : 1.0/24,paused:reduced || phase != .active)) { tick in
            let time = reduced ? 0 : tick.date.timeIntervalSinceReferenceDate
            InkLines(time:time,live:live,signal:active ? levels : [],ink:color)
        }
        .frame(maxWidth:.infinity,minHeight:144,maxHeight:144)
        .environment(\.layoutDirection,.leftToRight)
        .accessibilityHidden(true)
    }
}

private struct InkLines: View {
    let time: Double
    let live: Bool
    let signal: [Double]
    let ink: Color

    var body: some View {
        Canvas { context,size in
            let middle = size.height / 2
            let t = time * (live ? 1.6 : 1.15)
            let idle = signal.isEmpty
            let power = idle ? 0.20 : signal.suffix(5).reduce(0,+)/5
            let shade = GraphicsContext.Shading.linearGradient(
                Gradient(colors:[.clear,ink.opacity(0.6),ink,ink.opacity(0.6),.clear]),
                startPoint:.zero,endPoint:CGPoint(x:size.width,y:0))
            var wave = [CGPoint]()
            wave.reserveCapacity(111)
            for i in 0...110 {
                let u = Double(i)/110
                let envelope = sin(u*Double.pi)
                let sample = idle ? 0.26 : signal[Int((1-abs(2*u-1))*Double(signal.count-1))]
                let strength = min(1,0.62*power+0.38*sample)
                let amplitude = middle*envelope*(0.075+0.86*strength)
                let y = sin(8.0*u-t)*0.67 + sin(14.0*u+1.2*t)*0.33
                wave.append(CGPoint(x:amplitude,y:y))
            }
            for i in -10...10 {
                let layer = Double(i)/10
                var path = Path()
                for n in wave.indices {
                    let u = Double(n)/110
                    let point = wave[n]
                    let bend = sin(9.1*u-t*1.27+layer*1.85)
                    let span = point.y*0.54 + bend*0.52 + layer*0.32
                    let p = CGPoint(x:u*size.width,y:middle+point.x*span)
                    if n == 0 { path.move(to:p) } else { path.addLine(to:p) }
                }
                var line = context
                line.opacity = i == 0 ? 0.90 : 0.09+0.32*(1-abs(layer))
                line.stroke(path,with:shade,lineWidth:i == 0 ? 1.8 : 0.88)
            }
        }
    }
}
