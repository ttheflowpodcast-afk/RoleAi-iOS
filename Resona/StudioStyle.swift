import SwiftUI

struct StudioHeader: View {
    let title: String
    let symbol: String
    let english: Bool
    let blocked: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing:12) {
            Image(systemName:symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(title).font(.largeTitle.bold()).minimumScaleFactor(0.78)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength:4)
            Button(action:open) {
                Image(systemName:"slider.horizontal.3").font(.headline).frame(width:32,height:34)
            }.buttonStyle(.glass).disabled(blocked)
                .accessibilityLabel(english ? "Settings" : "الإعدادات")
        }.padding(.bottom,6)
    }
}

struct CapturePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduce ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.83 : 1)
            .animation(reduce ? nil : .spring(duration:0.23,bounce:0.18),value:configuration.isPressed)
    }
}

struct ClipWave: View {
    let bars: [CGFloat]
    let played: Double
    let active: Bool
    let accent: Color
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        Canvas { context, size in
            let step = size.width/CGFloat(max(1,bars.count))
            let width = max(1,step*0.62)
            for (i,level) in bars.enumerated() {
                let h = 2 + CGFloat(level)*(size.height-2)
                let rect = CGRect(x:CGFloat(i)*step,y:(size.height-h)/2,width:width,height:h)
                let passed = Double(i) < played*Double(bars.count)
                let tone = active && !passed ? Color.secondary.opacity(0.32) : accent
                context.fill(Path(roundedRect:rect,cornerRadius:width/2),with:.color(tone))
            }
        }.frame(height:36).scaleEffect(x:direction == .rightToLeft ? -1 : 1,y:1)
            .accessibilityHidden(true)
    }
}

struct MatchPanel: View {
    @ObservedObject var audio: AudioStudio
    let english: Bool
    let mode: String
    let k: Int
    @State private var confirmDeletion = false
    @State private var showInfo = false
    private func tr(_ ar: String,_ en: String) -> String { english ? Language.chosen.text(en) : ar }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            let fit = audio.fitted
            HStack {
                Label(fit == nil ? tr("مطابقة الصوت","Voice matching") : tr("مطابقة مخصّصة","Personalized matching"),
                      systemImage:fit == nil ? "waveform" : "checkmark.seal.fill")
                    .font(.headline)
                Spacer()
                Button { showInfo.toggle() } label: {
                    Image(systemName:"info.circle").frame(width:44,height:44)
                }.accessibilityLabel(tr("حول التخصيص","About personalization"))
            }
            if showInfo {
                Text(tr("يتعلّم التطبيق مزج سمات الصوت. عند تشغيل سياق النطق يضبط أيضًا أوزان الشبكة الثانية. لا تُحفظ النتيجة إلا بتحسّن إعادة البناء على جزء محجوز. لا تتغيّر أوزان WavLM أو مولّد الصوت.",
                        "Training adjusts the blend, including the second network when phonetic context is on. Saving requires lower held-out error. WavLM and the vocoder stay fixed."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if k == 1 {
                Text(tr("اختر K أكبر من 1 في الإعدادات لتدريب المطابقة.","Choose K above 1 in Settings to train the matcher."))
                    .font(.footnote)
            } else {
                Toggle(fit == nil ? tr("استخدام الشبكة الأساسية","Use pretrained matcher") : tr("استخدام التخصيص","Use personalization"),
                       isOn:$audio.useTraining)
                if let fit {
                    if let trainedK = fit.network.contextK {
                        Label(tr("تم ضبط شبكة السياق","Context network adapted")+" · K = "+String(trainedK),
                              systemImage:"checkmark.seal").font(.subheadline)
                        if k != trainedK {
                            Text(tr("أعد K إلى قيمة التدريب لاستخدام أوزان السياق المحفوظة.","Restore the trained K to use saved context weights."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text(fit.created.formatted(date:.abbreviated,time:.shortened) + " · K " + String(fit.k))
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button { audio.lab(.train(k),mode:mode) } label: {
                        Label(fit == nil ? tr("تدريب المطابقة","Train matcher") : tr("إعادة التدريب","Train again"),
                              systemImage:"waveform.badge.plus")
                    }.buttonStyle(.glassProminent)
                    if fit != nil {
                        Button(role:.destructive) { confirmDeletion = true } label: {
                            Image(systemName:"trash").frame(width:24,height:32)
                        }.buttonStyle(.glass).accessibilityLabel(tr("مسح التخصيص","Erase personalization"))
                    }
                }
            }
        }.confirmationDialog(tr("مسح أوزان التخصيص لهذه العينات؟","Erase weights for these samples?"),
                             isPresented:$confirmDeletion,titleVisibility:.visible) {
            Button(tr("مسح التخصيص","Erase personalization"),role:.destructive) {
                audio.forget(MatchProfile.key(Array(audio.selection)))
            }
        }
    }
}
