import SwiftUI
import UIKit

@MainActor
enum Touch {
    static func tap(_ strength: CGFloat = 0.5) {
        if UserDefaults.standard.object(forKey:"Haptics") as? Bool == false { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: strength)
    }
}

// Fur is a procedurally rendered surface. Eye, lid, gaze and mouth poses
// are drawn independently at the display scale.
struct Moss: View {
    var variant: Int = 0
    var pose = DotPose()
    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width,proxy.size.height)
            ZStack {
                Image("Fur").resizable().scaledToFit()
                    .hueRotation(.degrees(Double(variant)*58))
                Canvas { c, size in
                    for sign in [-1.0,1.0] {
                        let x = d*(0.5 + CGFloat(sign)*0.112 + pose.look*0.005)
                        let y = d*(0.51 + pose.gaze*0.005)
                        let open = sign < 0 ? pose.eye : pose.rightEye
                        let h = d * (0.014 + open * 0.091)
                        let eye = CGRect(x:x-d*0.041,y:y-h/2,width:d*0.082,height:h)
                        c.fill(Path(ellipseIn:eye),with:.radialGradient(Gradient(colors:[Color(white:0.31),Color(white:0.065),.black]),center:CGPoint(x:x-d*0.014,y:y-h*0.24),startRadius:0,endRadius:d*0.067))
                        c.fill(Path(ellipseIn:CGRect(x:x-d*0.022,y:y-h*0.32,width:d*0.019,height:h*0.20)),with:.color(.white.opacity(0.91)))
                    }
                    var smile = Path()
                    smile.move(to:CGPoint(x:d*0.462,y:d*0.61))
                    smile.addQuadCurve(to:CGPoint(x:d*0.538,y:d*0.61),control:CGPoint(x:d*0.5,y:d*(0.649+0.018*pose.joy)))
                    if pose.voice > 0.08 {
                        smile.addQuadCurve(to:CGPoint(x:d*0.462,y:d*0.61),control:CGPoint(x:d*0.5,y:d*(0.64+0.115*pose.voice)))
                        c.fill(smile,with:.color(.black))
                    }
                    c.stroke(smile,with:.color(.black.opacity(0.87)),style:StrokeStyle(lineWidth:max(1,d*0.008),lineCap:.round))
                }
            }
            .scaleEffect(x:2-pose.stretch,y:pose.stretch)
            .rotationEffect(.radians(Double(pose.lean)))
            .offset(y:-d*pose.lift/155)
        }.aspectRatio(1,contentMode:.fit)
    }
}

struct Welcome: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("ResonaLanguage") private var language = Language.system
    @State private var start = Date()
    var finish: () -> Void

    var body: some View {
        ZStack {
            Color(red:0.976,green:0.984,blue:0.968).ignoresSafeArea()
            TimelineView(.animation(minimumInterval:1.0/30,paused:reduced)) { tick in
                let t = reduced ? 6.0 : max(0,tick.date.timeIntervalSince(start))
                GeometryReader { proxy in
                    let w = proxy.size.width
                    let h = proxy.size.height
                    let lift = CGFloat(min(1,max(0,(t-0.45)/2.8)))
                    let ease = 1-pow(1-lift,3)
                    ZStack {
                        silk(t).ignoresSafeArea()
                        let radius = min(145,w*0.36)*ease
                        ForEach(0..<8,id:\.self) { i in
                            let angle = Double(i) * .pi/4 + 0.14*t
                            let side = CGFloat(22 + (i*11)%21)
                            Image(systemName:["music.note","mic.fill","waveform","leaf.fill","sparkle","quote.bubble.fill","headphones","circle.hexagongrid.fill"][i])
                                .font(.system(size:side*0.52,weight:.medium))
                                .foregroundStyle(Color(red:0.075,green:0.28,blue:0.21))
                                .frame(width:side,height:side).background(.thinMaterial,in:Circle())
                                .offset(x:radius*cos(angle),y:radius*sin(angle))
                                .opacity(min(1,max(0,t-2.4)))
                        }
                        let pose = reduced ? DotPose() : DotPose(time:t,age:t,style:0,level:0)
                        Moss(pose:pose).frame(width:min(196,w*0.47))
                            .shadow(color:.black.opacity(0.15),radius:14,y:14)
                            .padding(10).background(.ultraThinMaterial,in:Circle())
                            .overlay(Circle().stroke(.white.opacity(0.88),lineWidth:2))
                            .scaleEffect(0.45+ease*0.55)
                            .offset(y:(1-ease)*h*0.49)
                    }.frame(width:w,height:h)
                }
            }.accessibilityHidden(true)
            VStack(spacing:16) {
                HStack {
                    Menu {
                        Picker("Language",selection:$language) {
                            ForEach(Language.allCases,id:\.self) { Text($0.name).tag($0) }
                        }
                    } label: { Label(language.name,systemImage:"globe").font(.subheadline) }
                    Spacer()
                    Button(language.text("Skip"),action:finish).buttonStyle(.glass)
                }
                Spacer().frame(height:10)
                Text("Resona").font(.system(size:53,weight:.medium,design:.serif))
                    .tracking(-2)
                Spacer()
                Text(language.text("Your voice, new possibilities."))
                    .font(.title2.bold()).multilineTextAlignment(.center)
                    .foregroundStyle(.white).shadow(color:.black.opacity(0.8),radius:5)
                Button(action:finish) {
                    HStack { Text(language.text("Get started")); Image(systemName:"arrow.forward") }
                        .font(.headline).frame(maxWidth:.infinity,minHeight:56)
                        .background(.black,in:Capsule()).foregroundStyle(.white)
                }.buttonStyle(CapturePress())
            }.padding(24)
        }.environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
         .environment(\.colorScheme,.light).tint(.black)
         #if targetEnvironment(simulator)
         .task {
             if CommandLine.arguments.contains("-RecordPreview") {
                 try? await Task.sleep(for:.seconds(7))
                 if !Task.isCancelled { finish() }
             }
         }
         #endif
         .task {
             if !reduced {
                 try? await Task.sleep(for:.milliseconds(850))
                 if !Task.isCancelled { Touch.tap(0.38) }
                 try? await Task.sleep(for:.milliseconds(1790))
                 if !Task.isCancelled { Touch.tap(0.64) }
             }
         }
    }

    private func silk(_ time:Double) -> some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            let t = CGFloat(time)
            for i in 0..<84 {
                let f = CGFloat(i)/84
                var path = Path()
                path.move(to:CGPoint(x:-2,y:h+4))
                for p in 0...64 {
                    let a = CGFloat(p)/64
                    let wave = sin(4*a + t + f*3)*0.036 + cos(a*6 - t*0.6 + f)*0.03
                    let y = h*(0.68 + wave + f*0.24 + 0.12*exp(-t))
                    path.addLine(to:CGPoint(x:w*a,y:y))
                }
                path.addLine(to:CGPoint(x:w+2,y:h+4))
                path.closeSubpath()
                let tint = Color(red:0.02+0.16*f,green:0.41-0.26*f,blue:0.30-0.15*f)
                c.fill(path,with:.color(tint.opacity(0.16)))
                c.stroke(path,with:.color(.white.opacity(0.13)),lineWidth:0.65)
            }
        }
    }
}
