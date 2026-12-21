import SwiftUI
import AVKit

struct OutputPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .label
        picker.activeTintColor = .systemCyan
        picker.prioritizesVideoDevices = false
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct LevelRibbon: View {
    @Environment(\.colorScheme) private var scheme
    let levels: [Double]
    let live: Bool
    var body: some View {
        Canvas { context, size in
            let width = size.width/CGFloat(max(1,levels.count))
            let dark = scheme == .dark
            let colors: [Color] = live ? [.indigo,dark ? .cyan : .teal,.teal] : [.purple,.indigo,dark ? .cyan : .blue]
            let gradient = GraphicsContext.Shading.linearGradient(Gradient(colors: colors),
                startPoint: .zero, endPoint: CGPoint(x: size.width,y: 0))
            for i in levels.indices {
                let amplitude = min(1,max(0,CGFloat(levels[i])))
                let h = 2 + amplitude*(size.height-2)
                let frame = CGRect(x: CGFloat(i)*width+width*0.18,y: (size.height-h)/2,width: width*0.64,height: h)
                context.fill(Path(roundedRect: frame,cornerRadius: width/2),with: gradient)
            }
        }.frame(height:88)
        .mask(LinearGradient(stops:[.init(color:.clear,location:0),
                                    .init(color:.white,location:0.08),
                                    .init(color:.white,location:1)],startPoint:.leading,endPoint:.trailing))
        .accessibilityElement(children:.ignore)
        .accessibilityValue(Text(String(format:"%.0f dB",60*(levels.last ?? 0)-60)))
    }
}

struct StudioBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var solid
    let live: Bool

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            (dark ? Color(red:0.023,green:0.032,blue:0.075) : Color(red:0.963,green:0.97,blue:1))
            if !solid {
                RadialGradient(colors:[Color.indigo.opacity(dark ? 0.46 : 0.16),.clear],
                               center:.init(x:0.12,y:0.32),startRadius:0,endRadius:365)
                RadialGradient(colors:[(live ? Color.teal : Color.cyan).opacity(dark ? 0.20 : 0.13),.clear],
                               center:.init(x:0.94,y:0.58),startRadius:0,endRadius:275)
            }
        }.ignoresSafeArea()
    }
}

struct StudioTrigger: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let active: Bool
    let live: Bool
    let level: Double

    var body: some View {
        let color = active ? Color.red : live ? Color(red:0.015,green:0.49,blue:0.53) : Color.indigo
        ZStack {
            Circle().stroke(color.opacity(0.23),lineWidth:2)
                .scaleEffect(reduceMotion ? 1 : 1 + 0.09*level)
                .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:level)
            Circle().stroke(color.opacity(0.10),lineWidth:1)
                .scaleEffect(reduceMotion ? 1.08 : 1.08 + 0.15*level)
                .animation(reduceMotion ? nil : .easeOut(duration:0.20),value:level)
            Circle().fill(color.gradient)
                .overlay { Circle().strokeBorder(.white.opacity(0.23),lineWidth:1) }
                .frame(width:100,height:100)
                .shadow(color:color.opacity(0.26),radius:16,y:5)
            Image(systemName:active ? "stop.fill" : live ? "waveform" : "mic.fill")
                .font(.system(size:38,weight:.medium))
                .foregroundStyle(.white)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }.frame(width:116,height:116)
        .background { Circle().fill(.clear).glassEffect(.regular.interactive(),in:Circle()) }
        .contentShape(Circle())
    }
}

struct OperationPanel: View {
    let message: String
    let installing: Bool
    let english: Bool
    let cancellable: Bool
    let cancel: () -> Void

    private var title: String {
        if installing { return english ? "Installing models" : "تثبيت النماذج" }
        return english ? "Processing on iPhone" : "المعالجة على الآيفون"
    }

    private var fraction: Double? {
        if message.hasSuffix("%"),
           let part = message.split(separator:" ").last,
           let percent = Double(part.dropLast()), (0...100).contains(percent) {
            return percent/100
        }
        // Core ML does not report fraction complete inside one compilation.
        // Count only complete packages, never estimate completion from time.
        if installing, message.hasPrefix("Core ML · ") {
            let fields = message.components(separatedBy:" · ")
            guard fields.count == 3 else { return nil }
            let numbers = fields[1].split(separator:"/").compactMap { Double(String($0)) }
            if numbers.count == 2 && numbers[1] > 0 { return (numbers[0]-1)/numbers[1] }
        }
        return nil
    }

    var body: some View {
        VStack(spacing:22) {
            Image(systemName:installing ? "square.stack.3d.up.fill" : "waveform")
                .font(.system(size:42,weight:.medium)).foregroundStyle(.tint)
                .frame(width:94,height:94)
                .glassEffect(.regular,in:Circle())
            Text(title).font(.title2.bold())
            if let fraction {
                ProgressView(value:fraction).progressViewStyle(.linear)
                    .accessibilityLabel(title)
            } else { ProgressView().controlSize(.large) }
            Text(message).font(.callout.monospacedDigit()).multilineTextAlignment(.center)
                .textSelection(.enabled)
            if installing {
                Text(english ? "Keep RoleAi open. Compilation can take time. No audio runs during installation." : "أبقِ التطبيق مفتوحًا. قد يستغرق تجهيز كل نموذج بعض الوقت. لا يُشغَّل الصوت أثناء التثبيت.")
                    .multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
            }
            if cancellable {
                Button(english ? "Cancel" : "إلغاء",action:cancel)
                    .buttonStyle(.glass).controlSize(.large)
            }
        }.padding(.horizontal,12).padding(.top,54)
    }
}
