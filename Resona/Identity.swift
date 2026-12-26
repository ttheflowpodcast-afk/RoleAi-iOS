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
    @AppStorage("HapticScale") private var strength = 0.85
    @Binding var appearance: String

    private func style(_ id:String, name:String) -> some View {
        let selected = appearance == id
        return Button {
            guard !selected else { return }
            appearance = id
            Touch.tap(0.7)
        } label: {
            VStack(spacing:7) {
                RoundedRectangle(cornerRadius:15)
                    .fill(id == "dark" ? Color(white:0.085) : .white)
                    .overlay {
                        if id == "system" {
                            GeometryReader { box in
                                Color(white:0.085).frame(width:box.size.width/2)
                            }.clipShape(RoundedRectangle(cornerRadius:15))
                        }
                        ResonaMark(size:36).foregroundStyle(.white).blendMode(.difference)
                    }
                    .compositingGroup()
                    .frame(height:72)
                    .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.primary.opacity(selected ? 1 : 0.13),lineWidth:selected ? 2 : 1))
                Text(language.text(name)).font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.68)
                Image(systemName:selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? .primary : .tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(CapturePress()).accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        Form {
            Section(language.text("Appearance")) {
                HStack(spacing:12) {
                    style("system",name:"System")
                    style("light",name:"Light")
                    style("dark",name:"Dark")
                }.padding(.vertical,8)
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
                if haptics {
                    HStack {
                        Image(systemName:"waveform.low").accessibilityHidden(true)
                        Slider(value:$strength,in:0.25...1,step:0.05,onEditingChanged:{ editing in
                            if !editing { Touch.tap(1) }
                        }).tint(Color(uiColor:.label)).accessibilityLabel(language.text("Haptic strength"))
                        Image(systemName:"waveform.high").accessibilityHidden(true)
                    }
                }
            }
        }.navigationTitle(language.text("Customize Resona")).navigationBarTitleDisplayMode(.inline)
    }
}
