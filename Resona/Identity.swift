import SwiftUI

/// The same five paths as the Resona icon, rendered at the display scale.
struct ResonaMark: View {
    var size: CGFloat = 64
    var body: some View {
        Canvas { c, bounds in
            let scale = bounds.width / 400
            c.translateBy(x:bounds.width/2,y:bounds.height/2)
            c.scaleBy(x:scale,y:scale)
            for sign in [-1.0,1.0] {
                var end = Path()
                end.move(to:CGPoint(x:156*sign,y:-14))
                end.addLine(to:CGPoint(x:156*sign,y:14))
                c.stroke(end,with:.foreground,style:StrokeStyle(lineWidth:43,lineCap:.round))
                var wing = Path()
                wing.move(to:CGPoint(x:85*sign,y:-56))
                wing.addCurve(to:CGPoint(x:85*sign,y:56),control1:CGPoint(x:96*sign,y:-22),control2:CGPoint(x:96*sign,y:22))
                c.stroke(wing,with:.foreground,style:StrokeStyle(lineWidth:50,lineCap:.round))
            }
            var center = Path()
            center.move(to:CGPoint(x:0,y:-130))
            center.addCurve(to:.zero,control1:CGPoint(x:-24,y:-90),control2:CGPoint(x:-24,y:-44))
            center.addCurve(to:CGPoint(x:0,y:130),control1:CGPoint(x:24,y:44),control2:CGPoint(x:24,y:90))
            c.stroke(center,with:.foreground,style:StrokeStyle(lineWidth:60,lineCap:.round))
        }
        .frame(width:size,height:size)
        .environment(\.layoutDirection,.leftToRight).accessibilityHidden(true)
    }
}

struct BrandHeader: View {
    var body: some View {
        VStack(spacing:5) {
            ResonaMark(size:65)
            Text(verbatim:"Resona").font(.system(size:34,weight:.semibold)).tracking(-1.1)
            Text(verbatim:"Powered by Zakarias ❤️").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }.environment(\.layoutDirection,.leftToRight)
            .frame(maxWidth:.infinity).padding(.bottom,8)
            .listRowBackground(Color.clear)
    }
}

struct Personalization: View {
    @AppStorage("Ink") private var ink = "graphite"
    @AppStorage("ResonaLanguage") private var language = Language.system
    @AppStorage("Haptics") private var haptics = true
    @Binding var appearance: String

    var body: some View {
        Form {
            Section {
                Picker(selection:$appearance) {
                    Text(language.text("System")).tag("system")
                    Text(language.text("Light")).tag("light")
                    Text(language.text("Dark")).tag("dark")
                } label: {
                    Label(language.text("Appearance"),systemImage:"circle.lefthalf.filled")
                }
                .pickerStyle(.menu)
                .tint(.secondary)
                .onChange(of:appearance) { _,_ in Touch.tap(0.45) }
                Picker(selection:$language) {
                    ForEach(Language.allCases,id:\.self) { Text($0.name).tag($0) }
                } label: { Label(language.text("Language"),systemImage:"globe") }
                    .tint(Color(uiColor:.label))
            }
            Section(language.text("Waveform")) {
                Prism(active:false,live:false,levels:[]).frame(height:88).clipped()
                Picker(language.text("Waveform"),selection:$ink) {
                    Text(language.text("Graphite")).tag("graphite")
                    Text(language.text("Jade")).tag("jade")
                    Text(language.text("Slate")).tag("slate")
                }.pickerStyle(.segmented)
                .onChange(of:ink) { _,_ in Touch.tap() }
            }
            Section {
                Toggle(isOn:$haptics) { Label(language.text("Haptics"),systemImage:"hand.tap") }
                    .tint(Color(uiColor:.systemTeal))
            }
        }.studioScrollFade().navigationTitle(language.text("Customize Resona")).navigationBarTitleDisplayMode(.inline)
    }
}
