import SwiftUI
import UIKit

@MainActor
enum Touch {
    static func tap(_ strength: CGFloat = 0.5) {
        if UserDefaults.standard.object(forKey:"Haptics") as? Bool == false { return }
        let scale = UserDefaults.standard.double(forKey:"HapticScale")
        UIImpactFeedbackGenerator(style:strength > 0.72 ? .medium : .soft)
            .impactOccurred(intensity:min(1,strength*scale))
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
    @Environment(\.scenePhase) private var phase
    @AppStorage("ResonaLanguage") private var language = Language.system
    @EnvironmentObject private var account: GoogleAccount
    @State private var start: Date?
    @State private var feedback = IntroHaptics()
    @State private var touch: CGPoint?
    @State private var lastContact: Date = .distantPast
    @State private var lastPoint: CGPoint?
    var finish: () -> Void

    private func begin() {
        if !reduced { feedback.start() }
        start = Date()
    }

    private func exit() {
        feedback.stop()
        finish()
    }

    var body: some View {
        ZStack(alignment:.top) {
            TimelineView(.animation(minimumInterval:nil,paused:reduced || phase != .active)) { tick in
                let t = reduced ? 5 : max(0, tick.date.timeIntervalSince(start ?? tick.date))
                stage(Optics(time:t))
            }
            HStack {
                Menu {
                    Picker(language.text("Language"),selection:$language) {
                        ForEach(Language.allCases,id:\.self) { Text($0.name).tag($0) }
                    }
                } label: {
                    Label(language.name,systemImage:"globe").padding(.horizontal,12).frame(minHeight:44)
                }
                Spacer()
                ResonaMark(size:27).padding(.horizontal,12)
            }
            .font(.subheadline.weight(.medium)).padding(.horizontal,12)
            VStack(spacing:0) {
                Spacer()
                GoogleEntry(language:language,before:{ feedback.stop() },success:exit)
                Button(action:exit) {
                    Text(language.text("Get started")).font(.headline)
                        .frame(maxWidth:.infinity,minHeight:52)
                        .background(Color(uiColor:.label),in:Capsule())
                        .foregroundStyle(Color(uiColor:.systemBackground))
                }.buttonStyle(CapturePress()).padding(.top,10).disabled(account.working)
            }
            .frame(maxWidth:540).padding(.horizontal,30).padding(.bottom,12)
        }
        .background(Color(uiColor:.systemBackground).ignoresSafeArea())
        .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
        .tint(Color(uiColor:.label))
        .onAppear { if phase == .active { begin() } }
        .onChange(of:phase) { _, next in
            if next != .active { feedback.stop() }
            else if start == nil { begin() }
        }
        .onChange(of:reduced) { _, enabled in
            if enabled { feedback.stop() } else { begin() }
        }
        .onDisappear { feedback.stop() }
        #if targetEnvironment(simulator)
        .task {
            if CommandLine.arguments.contains("-RecordPreview") {
                try? await Task.sleep(for:.seconds(10))
                if !Task.isCancelled { exit() }
            }
        }
        #endif
    }

    private func stage(_ scene: Optics) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                OpticalCanvas(scene:scene, touch:touch)
                    .saturation(0.55)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance:0).onChanged { drag in
                        guard !reduced, scene.time > 3.94 else { return }
                        touch = drag.location
                        let point = drag.location
                        let distance = lastPoint.map { hypot(point.x-$0.x,point.y-$0.y) } ?? 100
                        let now = Date()
                        if distance > 32 && now.timeIntervalSince(lastContact) > 0.11 {
                            Touch.tap(lastPoint == nil ? 0.80 : 0.34)
                            lastContact = now
                            lastPoint = point
                        }
                    }.onEnded { _ in
                        if touch != nil { Touch.tap(0.45) }
                        touch = nil
                        lastPoint = nil
                    })
                    .accessibilityHidden(true)
                Text(verbatim:"Resona").font(.system(size:w*0.187,weight:.regular,design:.serif))
                    .tracking(-w*0.008).blur(radius:10*(1-scene.title))
                    .opacity(scene.title).position(x:w/2,y:h*0.414)
                    .allowsHitTesting(false)
                message(scene).frame(width:w*0.91,height:h*0.205)
                    .position(x:w/2,y:min(h*0.641,h-226))
                    .allowsHitTesting(false)
            }
        }.ignoresSafeArea()
    }

    @ScaledMetric(relativeTo:.title) private var pointSize: CGFloat = 29
    private func message(_ scene: Optics) -> some View {
        VStack(spacing:0) {
            Text(language.text("Your voice."))
            Text(language.text("Your videos."))
            ZStack {
                let part = scene.split
                Text(language.text("Dub in your language."))
                    .opacity(max(0,1-2*part)).blur(radius:part*6).offset(y:-14*part)
                    .accessibilityHidden(part > 0.5)
                Text(language.text("On your device."))
                    .opacity(max(0,2*part-1)).blur(radius:(1-part)*6).offset(y:14*(1-part))
                    .accessibilityHidden(part <= 0.5)
            }
        }
        .font(.system(size:CGFloat(pointSize),weight:.medium))
        .tracking(language.arabic ? 0 : -0.85)
        .lineLimit(1).minimumScaleFactor(0.58)
        .multilineTextAlignment(.center)
        .offset(y:24*(1-scene.reveal)).opacity(scene.reveal)
        .accessibilityElement(children:.combine).accessibilityHidden(scene.reveal < 0.5)
    }
}
