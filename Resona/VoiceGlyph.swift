import SwiftUI

// A stable contour for each voice. Only phase and amplitude vary with activity.
enum VoiceGlyph {
    static let names = ["Tide", "Ember", "Iris", "Halo", "Moss", "Dusk"]
    static let arabic = ["مدّ", "جمر", "سوسن", "هالة", "طحلب", "شفق"]
    static let accents: [Color] = [.cyan, .orange, .purple, .yellow, .mint, .pink]
    static let shadows: [Color] = [.blue, .red, .indigo, .pink, .teal, .purple]

    static func draw(_ context: inout GraphicsContext, variant: Int, pose: DotPose, compact: Bool) {
        let accent = accents[variant]
        let shadow = shadows[variant]
        let center = CGPoint(x: 50, y: 50)
        let disc = Path(ellipseIn: CGRect(x: 2, y: 2, width: 96, height: 96))
        context.fill(disc, with: .radialGradient(
            Gradient(colors: [shadow.mix(with: .black, by: 0.25), .black, shadow]),
            center: CGPoint(x: 37 + 6 * pose.light, y: 34), startRadius: 0, endRadius: 80))
        context.clip(to: disc)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: .degrees(Double(variant) * 31 + Double(pose.light) * 12))
        let rings = compact ? 6 : 15
        let sides = compact ? 48 : 96
        let amplitude = 1 + 0.15 * pose.voice + 0.08 * pose.joy
        let lobes = CGFloat([3, 5, 4, 2, 6, 3][variant])
        for i in 0..<rings {
            let fraction = CGFloat(i) / CGFloat(rings - 1)
            let phase = fraction * 4.4 + 1.6 * pose.wave
            let radius = (10 + 29 * fraction) * amplitude
            var curve = Path()
            for step in 0..<sides {
                let t = CGFloat(step) * 2 * .pi / CGFloat(sides)
                let ripple = sin(t * lobes + phase) * (5 + 3 * pose.voice)
                let distance = radius + ripple + cos(t * 2 - phase) * 3
                let point = CGPoint(x: distance * cos(t), y: distance * sin(t) * (variant == 5 ? 0.67 : 0.92))
                if step == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            curve.closeSubpath()
            let glow = accent.mix(with: .white, by: Double(1 - fraction) * 0.76)
            context.stroke(curve, with: .linearGradient(Gradient(colors: [shadow, glow, accent, shadow]),
                startPoint: CGPoint(x: -36, y: -20), endPoint: CGPoint(x: 38, y: 22)),
                lineWidth: compact ? 3.2 : 0.8 + 0.7 * (1 - fraction))
        }
    }
}
