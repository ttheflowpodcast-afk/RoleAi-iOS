import SwiftUI

struct ReviewPanel: View {
    @ObservedObject var audio: AudioStudio
    let english: Bool
    private func tr(_ ar: String, _ en: String) -> String { english ? Language.chosen.text(en) : ar }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if let review = audio.review {
                Label(tr("مراجعة العينات","Sample review"),systemImage:"waveform.badge.magnifyingglass")
                    .font(.headline)
                ForEach(review.clips) { row in
                    HStack(spacing:12) {
                        Button { audio.play(row.id) } label: {
                            Image(systemName:audio.active == row.id && !audio.paused ? "pause.fill" : "play.fill")
                                .frame(width:26,height:28)
                        }.buttonStyle(.glass).accessibilityLabel(tr("استماع أو إيقاف مؤقت","Play or pause"))
                        VStack(alignment:.leading,spacing:3) {
                            Text(audio.names[row.id.lastPathComponent] ?? row.id.deletingPathExtension().lastPathComponent)
                                .lineLimit(1).truncationMode(.middle)
                            Text(String(format:"%.1f s",row.activeSeconds) + tr(" نشطة"," active") + " · ×" + String(row.windows))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if row.check || row.clipped {
                                Text(hint(row)).font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        Button { audio.selection.remove(row.id) } label: {
                            Image(systemName:"minus.circle").frame(width:38,height:44)
                        }.accessibilityLabel(tr("إلغاء تحديد العينة","Deselect sample"))
                    }
                }
                if review.canWeight && !audio.usingXVC {
                    Toggle(tr("تفضيل المقاطع المتّسقة","Favor consistent segments"),isOn:$audio.weightReviewed)
                    Text(tr("يؤثر في المباشر والتسجيلات حتى يتغيّر التحديد.","Applies to live and saved audio until selection changes."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if review.activeSeconds < 30 {
                    Text(tr("لتحسين التغطية، أضف كلامًا متنوعًا للشخص نفسه حتى تصل إلى 30 ثانية نشطة.","For wider coverage add varied speech from the same speaker to reach 30 active seconds."))
                        .font(.footnote)
                }
                Text(tr("النشاط تقدير بمستوى الصوت. × عدد النوافذ المفحوصة. قد يغيّر الضجيج نتيجة المقارنة.","Activity is level-based. × counts analyzed windows. Noise can change the comparison."))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button { audio.lab(.review) } label: {
                    Label(tr("مراجعة اتساق الصوت","Check voice consistency"),systemImage:"waveform.badge.magnifyingglass")
                }.buttonStyle(.glass)
            }
        }
    }

    private func hint(_ row: VoiceReview.Clip) -> String {
        if row.windows == 0 { return tr("كلام واضح غير كافٍ","Insufficient clear audio") }
        if row.clipped { return tr("تشبّع في التسجيل","Possible clipping") }
        return tr("استمع للتحقق من اختلاف الصوت","Listen for a possible mismatch")
    }
}

struct LabPreferences: View {
    @ObservedObject var audio: AudioStudio
    let english: Bool
    let installExtras: () -> Void
    let removeExtra: (Int) -> Void
    @AppStorage("H1Clean") private var clean = false
    @AppStorage("H1Speaker") private var speaker = false
    @AppStorage("H1Strength") private var strength = 0.55
    @State private var removal: Int?
    let install: () -> Void
    let perform: (LabAction) -> Void
    private func tr(_ ar: String, _ en: String) -> String { english ? Language.chosen.text(en) : ar }

    @ViewBuilder private var xvcExtras: some View {
        Button(action:installExtras) {
            Label(tr("استيراد GTCRN أو ECAPA","Import GTCRN or ECAPA"),systemImage:"doc.zipper")
        }
        if audio.upgrades.contains(3) {
            Toggle(tr("إزالة الضجيج","Denoise")+" · GTCRN",isOn:$clean)
                .onChange(of:clean) { _,_ in audio.clearPreview() }
            if clean {
                Slider(value:$strength,in:0.1...1,step:0.05)
                    .accessibilityLabel(tr("قوة التنظيف","Denoise mix"))
                    .onChange(of:strength) { _,_ in audio.clearPreview() }
                Text(tr("مزج الصوت المنقّى","Clean signal mix")+" · \(Int((strength*100).rounded()))%")
                    .font(.caption)
            }
            Button(tr("إزالة GTCRN","Remove GTCRN"),role:.destructive) { removal = 3 }
        }
        Text(tr("ينقّي GTCRN المرجع والمدخل عند استخدام X-VC وقد يزيد التأخير. يحتفظ بالأصل.",
                "GTCRN cleans the reference and source during X-VC conversion. It can add delay. Originals are preserved."))
            .font(.footnote).foregroundStyle(.secondary)
        if audio.upgrades.contains(4) {
            Toggle(tr("اختيار المرجع","Reference selection")+" · ECAPA",isOn:$speaker)
                .onChange(of:speaker) { _,_ in audio.clearPreview() }
            Button(tr("إزالة ECAPA","Remove ECAPA"),role:.destructive) { removal = 4 }
        }
        Text(tr("يقارن ECAPA بصمات المقاطع أثناء تجهيز الشخصية لترجيح صوت متّسق. أضف عدة عينات واضحة للشخص نفسه. لا يغيّر أوزان X-VC.",
                "ECAPA ranks candidate excerpts by speaker consistency. Use several clear samples of one speaker. X-VC weights stay fixed."))
            .font(.footnote).foregroundStyle(.secondary)
    }

    var body: some View {
        Section(tr("إضافات محلية","Local add-ons")) {
            if audio.usingXVC {
                xvcExtras
            }
            if !audio.hasSpeaker || !audio.hasFlow {
                Button(action:install) { Label(tr("استيراد Speaker أو MeanStep","Import Speaker or MeanStep"),systemImage:"doc.zipper") }
            }
            Text(tr("أضف Speaker لمراجعة عيّنات الشخص نفسه في «الأصوات».","Add Speaker to review one person's samples in Voices.")).font(.footnote)
            if audio.hasSpeaker {
                Button(tr("إزالة WeSpeaker","Remove WeSpeaker"),role:.destructive) { perform(.remove(.speaker)) }
            }
            Text(tr("تختبر إضافة MeanStep خطوة المحوّل بمدخل ثابت. يعرض القياس وسيط ثلاث محاولات لطلب الحوسبة المختار. يظل تحويل الصوت على المحرّك الحالي.","MeanStep tests one converter step with fixed input. Timing is the median of three runs for the requested compute option. Audio still uses the current engine."))
                .font(.footnote)
            if audio.hasFlow {
                Button { perform(.measure) } label: { Label(tr("قياس خطوة MeanVC2","Measure MeanVC2 step"),systemImage:"timer") }
                if !audio.flowReport.isEmpty {
                    Text(audio.flowReport).font(.caption.monospacedDigit()).environment(\.layoutDirection,.leftToRight)
                }
                Button(tr("إزالة MeanStep","Remove MeanStep"),role:.destructive) { perform(.remove(.flow)) }
            }
        }
        .confirmationDialog(tr("حذف الإضافة؟","Delete add-on?"),isPresented:Binding(
            get:{ removal != nil },set:{ if !$0 { removal = nil } }),presenting:removal) { index in
                Button(tr("حذف","Delete"),role:.destructive) { removeExtra(index) }
            }
    }
}
