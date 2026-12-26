import SwiftUI

struct XVCSettings: View {
    @ObservedObject var audio: AudioStudio
    let english: Bool
    let install: () -> Void
    let dismiss: () -> Void
    @AppStorage("HybridEnabled") private var hybrid = false
    @State private var removeHybrid = false
    @AppStorage("H1Compute") private var request = "CPU + ANE"
    @AppStorage("Silero") private var vad = true
    @AppStorage("InspectXVC") private var inspect = false
    @State private var confirm = false

    private func tr(_ ar: String,_ en: String) -> String { english ? Language.chosen.text(en) : ar }
    private var parts: String { audio.xvcParts.map { String($0) }.joined(separator:" · ") }
    private var hybridParts: [Int] { audio.upgrades.filter { $0 < 3 }.map { $0+1 } }
    private func resetPreview() {
        audio.clearPreview()
        audio.diagnostic = ""
        audio.releaseCache()
    }

    @ViewBuilder private var upgradeControls: some View {
        if audio.hybridReady {
            Picker(tr("الدقة","Precision"),selection:$hybrid) {
                Text("Hybrid").tag(true)
                Text("FP32").tag(false)
            }.pickerStyle(.segmented)
            .onChange(of:hybrid) { _,_ in resetPreview() }
        } else if hybridParts.count == 3 {
            Text(tr("الأجزاء الثلاثة موجودة. يعيد الفحص المراحل المتأثرة إلى FP32 عند الحاجة. لا يلزم تنزيلها مجددًا.",
                    "All three parts are present. Validation can restore affected stages to FP32. No download required."))
                .font(.footnote).foregroundStyle(.secondary)
            Button(tr("إعادة فحص Hybrid","Retry Hybrid validation")) {
                dismiss()
                audio.run(mode:request,xvcURLs:[])
            }
        } else {
            Button(action:install) {
                Label(tr("استيراد ترقية Hybrid","Import Hybrid upgrade")+" · \(hybridParts.count)/3",systemImage:"cpu")
            }
            if !hybridParts.isEmpty {
                Text(tr("الأجزاء المثبتة","Installed parts")+" · "+hybridParts.map { String($0) }.joined(separator:" · "))
                    .font(.caption)
            }
        }
        Text(tr("تستخدم الترقية دقة مختلطة مع الاحتفاظ بنماذج FP32 الأصلية. يقرّر Core ML أي معالج يشغّل كل عملية.",
                "Hybrid keeps the original FP32 packages. Core ML schedules individual operations."))
            .font(.footnote).foregroundStyle(.secondary)
        if !hybridParts.isEmpty {
            Button(tr("إزالة الترقية فقط","Remove upgrade only"),role:.destructive) { removeHybrid = true }
                .confirmationDialog("Hybrid",isPresented:$removeHybrid) {
                    Button(tr("حذف الترقية","Delete upgrade"),role:.destructive) {
                        dismiss()
                        audio.run(mode:request,removeUpgrade:0)
                    }
                }
        }
    }
    var body: some View {
        Section {
            if audio.hasXVC && audio.classicInstalled {
                Picker(tr("المحرّك","Engine"),selection: Binding(
                    get:{ audio.usingXVC },set:{ audio.switchEngine($0) })) {
                    Text("X-VC").tag(true)
                    Text("Classic").tag(false)
                }.pickerStyle(.segmented)
            }
            if !audio.hasXVC {
                ProgressView(value:Double(audio.xvcParts.count),total:5) {
                    Text(tr("أجزاء المحرّك","Installed parts")+" · \(audio.xvcParts.count)/5")
                }
                if !parts.isEmpty {
                    Text(tr("مُثبّت","Installed")+" · "+parts).font(.caption.monospacedDigit())
                }
                if audio.xvcParts.count == 5 {
                    Button(tr("إعادة فحص X-VC","Retry X-VC validation")) {
                        dismiss()
                        audio.run(mode:"CPU",xvcURLs:[])
                    }
                } else {
                    Button(action:install) {
                        Label(tr("استيراد أجزاء X-VC","Import X-VC parts"),systemImage:"doc.zipper")
                    }
                    Text(tr("اختر ملف ZIP من «على الـ iPhone الخاص بي» ثم اضغط «فتح». يمكنك اختيار عدة أجزاء. انتظر نسخها دون فك الضغط. يبدأ الفحص بعد آخر جزء.",
                            "Select one or more ZIPs from On My iPhone, tap Open and wait for Files to copy them. Keep them zipped. Validation starts after the last part."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if audio.usingXVC {
                upgradeControls
                Picker(tr("طلب الحوسبة","Requested compute"),selection:$request) {
                    Text("CPU + ANE").tag("CPU + ANE")
                    Text("CPU").tag("CPU")
                }.pickerStyle(.segmented)
                .onChange(of:request) { _,_ in resetPreview() }
                Text(tr("يضبط البث طول الدفعة أثناء الكلام لكل مسار صوتي. اختر سماعة وميكروفون Bluetooth لاستخدامهما معًا.",
                        "Live learns a block size for each route as you speak. Choose Bluetooth headset + mic to use both."))
                    .font(.footnote).foregroundStyle(.secondary)
                if audio.version4 {
                    Toggle("Silero VAD",isOn:$vad)
                }
                Toggle(tr("خطة الحوسبة لكل المراحل","Show device plan for all stages"),isOn:$inspect)
                if inspect {
                    Text(tr("يعرض الفحص عدد العمليات المفضلة والمدعومة لكل معالج ثم المجموع المعروف. الخطة لا تقيس الاستهلاك الفعلي.","The test shows preferred/supported operations per device and the known total. These are plans, not runtime utilization."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button(tr("فحص الدقة والزمن","Check accuracy and time")) {
                    dismiss()
                    audio.run(mode:request)
                }
                if !audio.diagnostic.isEmpty {
                    DisclosureGroup(tr("نتيجة آخر فحص","Last check")) {
                        Text(tr("يبيّن العدد من ١٠ المراحل المختلطة المعتمدة. × تعني محاولة مرفوضة. الخطأ العددي لا يقيس تشابه المتحدث.",
                                "The count out of 10 shows retained mixed stages. × marks rejected attempts. NRMSE measures numerical error, not speaker similarity."))
                            .font(.footnote).foregroundStyle(.secondary)
                        Text(audio.diagnostic).font(.caption.monospacedDigit()).textSelection(.enabled)
                            .environment(\.layoutDirection,.leftToRight)
                    }
                }
                Text(tr("يفصل الفحص تحميل المراحل عن معالجتها. قد يتضمّن أول تشغيل تهيئة إضافية.",
                        "Load and pipeline times are separate. First predictions can include startup overhead."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !audio.xvcParts.isEmpty {
                Button(tr("إزالة X-VC","Remove X-VC"),role:.destructive) { confirm = true }
                    .confirmationDialog(tr("حذف X-VC وترقياته وإضافاته؟","Delete X-VC, its upgrades and add-ons?"),isPresented:$confirm) {
                        Button(tr("حذف","Delete"),role:.destructive) {
                            dismiss()
                            audio.run(mode:request,eraseXVC:true)
                        }
                    }
            }
        } header: {
            Text("glm-4 X-VC · Beta")
        } footer: {
            Text("Built with glm-4 · X-VC · ERes2Net")
        }
        .disabled(audio.busy || audio.recording)
    }
}
