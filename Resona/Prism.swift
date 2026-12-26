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
        let shape = InkGeometry(time:time,live:live,signal:signal)
        let edge = ink.opacity(0.6)
        let ramp = Gradient(colors:[Color.clear,edge,ink,edge,Color.clear])
        return Canvas { context,size in
            let end = CGPoint(x:size.width,y:0)
            let shade = GraphicsContext.Shading.linearGradient(ramp,startPoint:.zero,endPoint:end)
            for i in -10...10 {
                let layer = Double(i)/10.0
                var path = Path()
                for (index,sample) in shape.samples.enumerated() {
                    let point = shape.point(sample,layer:layer,size:size)
                    if index == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
                var line = context
                let opacity: Double = 0.09 + 0.32*(1.0-abs(layer))
                line.opacity = i == 0 ? 0.90 : opacity
                let width: CGFloat = i == 0 ? 1.8 : 0.88
                line.stroke(path,with:shade,lineWidth:width)
            }
        }
    }
}
