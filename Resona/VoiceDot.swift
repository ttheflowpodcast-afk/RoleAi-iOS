import SwiftUI
import UIKit

extension Portrait {
    var tint: Color {
        let colors: [Color] = [
            Color(red:0.69,green:0.92,blue:0.24), Color(red:1,green:0.35,blue:0.24),
            Color(red:0.23,green:0.52,blue:1), Color(red:1,green:0.54,blue:0.68),
            Color(red:1,green:0.84,blue:0.16), Color(red:0.73,green:0.52,blue:1),
            Color(red:0.31,green:0.87,blue:0.78), Color(red:1,green:0.58,blue:0.23),
            Color(red:0.86,green:0.87,blue:1), Color(red:0.98,green:0.23,blue:0.57)
        ]
        if style >= 16 { return [.mint, .cyan, .indigo, .pink, .orange, .green][style-16] }
        return style < Self.characterCount ? colors[style] : VoiceGlyph.accents[style - Self.characterCount]
    }
    func title(_ english: Bool) -> String {
        let ar = ["ضفدع","زهرة","بحّار","خوخة","نجمة","قطّة","برعم","شمسة","غيمة","قلب"]
        let en = ["Pip","Poppy","Skipper","Peach","Star","Kit","Sprout","Sunny","Nimbus","Heart"]
        if photo != nil { return english ? "Custom photo" : "صورة مخصّصة" }
        if style >= 16 { return "Dot · "+String(style - 15) }
        if style >= Self.characterCount {
            return (english ? VoiceGlyph.names : VoiceGlyph.arabic)[style - Self.characterCount]
        }
        return (english ? en : ar)[style]
    }
}

struct VoiceDot: View {
    let portrait: Portrait
    var animated = false
    var level = 0.0
    var draft: UIImage? = nil
    var reaction = 0
    @State private var started = Date()
    @State private var thumbnail: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let photo = draft ?? thumbnail {
                Circle().fill(.clear)
                    .overlay { Image(uiImage:photo).resizable().scaledToFill() }
                    .clipShape(Circle()).overlay(Circle().stroke(.white.opacity(0.3),lineWidth:1))
                    .scaleEffect(reduce ? 1 : 0.94+CGFloat(level)*0.06)
                    .animation(reduce ? nil : .smooth(duration:0.13),value:level)
            } else if animated && !reduce && phase == .active {
                TimelineView(.animation(minimumInterval:1.0/30)) { timeline in
                    let pose = DotPose(time:timeline.date.timeIntervalSinceReferenceDate,
                                       age:timeline.date.timeIntervalSince(started),
                                       style:portrait.style,level:level)
                    face(pose)
                }
            } else {
                face(DotPose())
            }
        }
        .onChange(of:reaction) { _,_ in started = Date() }
        .onChange(of:portrait.style) { _,_ in started = Date() }
        .onChange(of:animated) { _,enabled in if enabled { started = Date() } }
        .aspectRatio(1,contentMode:.fit)
        .accessibilityHidden(true)
        .task(id:portrait.photo) {
            thumbnail = nil
            guard let id = portrait.photo else { return }
            let data = await Task.detached(priority:.utility) { try? Data(contentsOf:Portrait.file(id)) }.value
            if !Task.isCancelled, let data { thumbnail = UIImage(data:data) }
        }
    }

    @ViewBuilder private func face(_ pose: DotPose) -> some View {
        if portrait.style >= 16 { Moss(variant:portrait.style-16,pose:pose) }
        else { character(pose) }
    }

    private func character(_ pose: DotPose) -> some View {
        let index = portrait.style
        let tone = portrait.tint
        return Canvas { context, size in
            let unit = min(size.width,size.height)/100
            context.translateBy(x:(size.width-unit*100)/2,y:(size.height-unit*100)/2)
            context.scaleBy(x:unit,y:unit)
            if index < Portrait.characterCount {
                DotArt.draw(&context,index:index,tint:tone,pose:pose)
            } else {
                VoiceGlyph.draw(&context, variant:index - Portrait.characterCount, pose:pose, compact:unit < 0.55)
            }
        }
    }
}
