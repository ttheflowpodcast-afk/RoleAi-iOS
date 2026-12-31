import SwiftUI

struct SettingsView: View {
    @Bindable var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appLanguage") private var appLanguage = "system"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("touch") private var touch = true
    @AppStorage("highQuality") private var high = true
    @State private var confirming = false
    @State private var free: Int64 = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment:.leading,spacing:8) {
                        HStack {
                            Text("Whisper Large v3").font(.headline)
                            Spacer()
                            if desk.installed { Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.tide) }
                        }
                        Text("Resona · Core ML · CPU + ANE").font(.subheadline).foregroundStyle(.secondary)
                        if desk.catalogBytes > 0 {
                            Text(desk.stored.formatted(.byteCount(style:.file))+" / "+desk.catalogBytes.formatted(.byteCount(style:.file)))
                                .font(.subheadline.monospacedDigit()).environment(\.layoutDirection,.leftToRight)
                        }
                    }.padding(.vertical,6)
                    if desk.busy { ProgressBar(desk:desk).listRowInsets(EdgeInsets()) }
                    else {
                        Button { desk.install() } label: {
                            Label(desk.installed ? copyText("Verify and repair","تحقق وأصلح") :
                                    (desk.stored > 0 ? copyText("Resume download","استئناف التنزيل") : copyText("Download model","تنزيل النموذج")),
                                  systemImage:desk.installed ? "checkmark.shield" : "arrow.down.circle")
                        }
                        if desk.stored > 0 {
                            Button(role:.destructive) { confirming = true } label: { Text(copyText("Remove model","حذف النموذج")) }
                        }
                    }
                } header: { Text(copyText("Transcription","تفريغ الكلام")) }
                footer: { Text(copyText("Converted from OpenAI’s original weights. Downloads resume at the last verified file. Core ML may reserve extra space during first use.",
                                        "حُوِّل من أوزان OpenAI الأصلية. يستأنف التنزيل من آخر ملف تم التحقق منه. قد يحتاج Core ML مساحة إضافية عند الاستخدام الأول.")) }
                if desk.installed {
                    Section {
                        LabeledContent(copyText("Loaded components","المكوّنات المحمّلة"),value:"\(desk.resident) / 13")
                        Button(copyText("Inspect scheduling","فحص خطة التشغيل")) { desk.inspectPlan() }.disabled(desk.busy)
                        if !desk.plan.isEmpty {
                            Text(desk.plan).font(.caption.monospaced()).environment(\.layoutDirection,.leftToRight)
                        }
                    } header: { Text("CPU + ANE") }
                    footer: { Text(copyText("Representative graphs show ANE preferred / supported / all reported operations. This is a plan. Actual use varies.",
                                            "عيّنة من المكوّنات تعرض عمليات ANE المفضّلة ثم المدعومة ثم كل العمليات المُبلّغ عنها. هذه خطة تشغيل، ويختلف الاستخدام الفعلي.")) }
                }
                Section {
                    if #available(iOS 26.4,*) {
                        Toggle(copyText("High-fidelity translation","ترجمة عالية الدقة"),isOn:$high)
                    }
                    Picker(copyText("App language","لغة التطبيق"),selection:$appLanguage) {
                        Text(copyText("System","النظام")).tag("system")
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    }
                    Picker(copyText("Appearance","المظهر"),selection:$appearance) {
                        Text(copyText("System","النظام")).tag("system")
                        Text(copyText("Light","فاتح")).tag("light")
                        Text(copyText("Dark","داكن")).tag("dark")
                    }
                    Toggle(copyText("Haptics","الاستجابة اللمسية"),isOn:$touch)
                    LabeledContent(copyText("Free now","المساحة المتاحة"),value:free.formatted(.byteCount(style:.file)))
                } footer: {
                    Text(copyText("Translation and voices use installed Apple resources. Availability depends on language and device. Video and speech stay on this device.",
                                  "تستخدم الترجمة والدبلجة موارد Apple المحلية المتاحة للجهاز واللغة. يبقى الفيديو والكلام على هذا الجهاز."))
                }
                Section {
                    NavigationLink(copyText("Model license","ترخيص النموذج")) {
                        ScrollView { Text((try? String(contentsOf:Bundle.main.bundleURL.appendingPathComponent("WhisperLicense.txt"),encoding:.utf8)) ?? "MIT · OpenAI")
                                .font(.footnote).padding() }
                    }
                    Text("Resona 2.0 · Powered by Zakarias ❤️").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(copyText("Settings","الإعدادات")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button(copyText("Done","تم")) { dismiss() }.disabled(desk.busy) } }
            .confirmationDialog(copyText("Remove downloaded weights? Projects will stay.","حذف ملفات النموذج؟ ستبقى المشاريع محفوظة."),isPresented:$confirming,titleVisibility:.visible) {
                Button(copyText("Remove","حذف"),role:.destructive) { desk.removeModels() }
            }
        }.task(id:desk.busy) { free = ModelVault.free(.temporaryDirectory) }
            .interactiveDismissDisabled(desk.busy)
            .modifier(ReportIssue(desk:desk))
    }
}
