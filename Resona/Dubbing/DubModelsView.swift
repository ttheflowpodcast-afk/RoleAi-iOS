import SwiftUI
import Translation

struct DubLocalePicker: View {
    let name: String
    let language: Language
    @Binding var selection: String
    var body: some View {
        Picker(name, selection: $selection) {
            ForEach(DubRecognition.locales, id: \.self) { code in
                Text(Locale(identifier: language.rawValue).localizedString(forIdentifier: code) ?? code).tag(code)
            }
        }
    }
}

struct DubModelsView: View {
    let language: Language
    @State var source: String
    @State var target: String
    @ObservedObject private var downloads = DubDownloads.shared
    @AppStorage(DubLoadPolicy.encoderPreference) private var aneEncoder = false
    @AppStorage(DubLoadPolicy.decoderPreference) private var aneDecoder = false
    @State private var resetting: DubPack?
    @State private var removing: DubPack?
    @State private var request: TranslationSession.Configuration?
    @State private var availability: LanguageAvailability.Status?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    init(language: Language, source: String, target: String) {
        self.language = language
        _source = State(initialValue: source)
        _target = State(initialValue: target)
    }

    private var ar: Bool { language.arabic }
    private var pair: String { source + ">" + target }
    private func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { ResonaStorageView(arabic: ar) } label: {
                    Label(ar ? "مساحة التخزين" : "Storage", systemImage: "internaldrive")
                }
                Section {
                    ForEach([DubPack.whisper, .omni, .qwen]) { pack in
                        row(pack, downloads.status[pack] ?? .init())
                    }
                } header: { Text(language.dub("Transcribe")) }
                footer: {
                    Text(ar ? "يستخدم الوضع التلقائي Whisper بعد تنزيله، وإلا يستخدم Apple. لمراجعة المقاطع الصعبة اختر Whisper مع OmniASR أو Qwen3-ASR من لغات المشروع." :
                        "Auto uses installed Whisper or Apple. In project languages, pair Whisper with OmniASR or Qwen3-ASR to check difficult speech.")
                }
                Section {
                    ForEach([DubPack.marks, .proof]) { pack in row(pack, downloads.status[pack] ?? .init()) }
                } header: { Text(ar ? "التدقيق الذكي" : "AI review") }
                footer: {
                    Text(ar ? "يضبط mmBERT المسافات والترقيم بحذر. يقترح Qwen3.5 تصحيحات للنص والترجمة لموافقتك. يحتاج تجهيز النماذج أول مرة إلى مساحة إضافية." :
                        "mmBERT adjusts spacing and punctuation conservatively. Qwen3.5 suggests text and translation changes for approval. First use needs additional storage for compilation.")
                }
                Section {
                    DubLocalePicker(name: language.dub("From"), language: language, selection: $source)
                    DubLocalePicker(name: language.dub("To"), language: language, selection: $target)
                    if request != nil || availability == nil {
                        ProgressView(ar ? "جارٍ تجهيز اللغات" : "Preparing languages")
                    } else if availability == .installed {
                        Label(ar ? "متاحة دون اتصال" : "Available offline", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
                    } else if availability == .supported {
                        Button(ar ? "تنزيل لغات الترجمة" : "Download translation languages", systemImage: "arrow.down.circle") {
                            failure = nil
                            request = .init(source: Locale.Language(identifier: source), target: Locale.Language(identifier: target))
                        }
                    } else {
                        Text(ar ? "لا يدعم النظام الترجمة بين هاتين اللغتين." : "This language pair is unavailable on this device.")
                            .foregroundStyle(.secondary)
                    }
                    if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                } header: { Text("Apple · " + language.dub("Offline translation")) }
                footer: {
                    Text(ar ? "يدير iOS حزم الترجمة. لا يغيّر التنزيل لغات مشروعك. تُعالَج الوسائط محليًا." :
                        "iOS manages translation packs. Downloading does not change the project languages. Media stays on this device.")
                }.disabled(request != nil)
            }
            .scrollContentBackground(scheme == .dark ? .hidden : .visible)
            .background(scheme == .dark ? Color.black : Color(uiColor: .systemGroupedBackground))
            .navigationTitle(ar ? "نماذج الذكاء الاصطناعي" : "AI models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(language.dub("Done")) { dismiss() } }
            }
            .task(id: pair) {
                downloads.restore()
                availability = nil
                failure = nil
                let status = await LanguageAvailability().status(from: Locale.Language(identifier: source), to: Locale.Language(identifier: target))
                if !Task.isCancelled { availability = status }
            }
            .translationTask(request, action: Self.prepare { error in
                guard request != nil else { return }
                request = nil
                failure = error
                if error == nil { availability = .installed }
            })
            .confirmationDialog(ar ? "إزالة النسخة المجمّعة بعد فحص ملفات النموذج؟" : "Verify originals and remove the compiled copy?",
                                isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
                                titleVisibility: .visible, presenting: resetting) { pack in
                Button(ar ? "فحص وإزالة النسخة المجمّعة" : "Verify and remove compiled copy", role: .destructive) {
                    downloads.audit(pack, resetCompiled: true)
                }
            } message: { _ in
                Text(ar ? "سيُعاد تجهيزها محليًا عند الاستخدام القادم. ستبقى ملفات النموذج الأصلية محفوظة." :
                    "The next use recompiles locally. Original model files are preserved.")
            }
            .confirmationDialog(ar ? "حذف ملفات النموذج؟" : "Remove model files?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { pack in
                Button(language.dub("Delete"), role: .destructive) { downloads.remove(pack) }
            }
        }.tint(.teal)
    }

    // Translation owns this non-Sendable session. Never capture it in view state or a separate task.
    nonisolated private static func prepare(_ finish: @escaping @MainActor @Sendable (String?) -> Void)
        -> @Sendable (TranslationSession) async -> Void {
        { session in
            do {
                try await session.prepareTranslation()
                await finish(nil)
            } catch {
                await finish(error.localizedDescription)
            }
        }
    }

    private func row(_ pack: DubPack, _ state: DubDownloads.Status) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: pack == .whisper ? "waveform" : "text.magnifyingglass")
                    .font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pack.title).font(.headline)
                    Text("Core ML · " + size(pack.bytes)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                if state.ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).accessibilityLabel(ar ? "مثبّت" : "Installed") }
            }
            if pack == .whisper {
                Toggle(ar ? "استخدام ANE لترميز الصوت" : "Use ANE for audio encoding", isOn: $aneEncoder)
                    .disabled(downloads.recognizing)
                    .onChange(of: aneEncoder) { _, _ in DubNeural.dropWhisper("AudioEncoder.mlmodelc") }
                Toggle(ar ? "استخدام ANE لفك النص" : "Use ANE for text decoding", isOn: $aneDecoder)
                    .disabled(downloads.recognizing)
                    .onChange(of: aneDecoder) { _, _ in DubNeural.dropWhisper("TextDecoder.mlmodelc") }
                Text(ar ? "يعمل Large v3 كاملًا على CPU افتراضيًا. قد يحتاج التجهيز الأول أو تغيير المعالج إلى عدة غيغابايت إضافية حتى مع CPU. راقب التغيّر في مساحة التخزين قبل تكرار المحاولة." :
                    "Full Large v3 defaults to CPU. First use or a compute change can require several extra gigabytes even on CPU. Check Storage before repeating a failed load.")
                    .font(.footnote).foregroundStyle(.secondary)
                if DubWhisper.ready {
                    Label(ar ? "جاهز لإعادة الاستخدام" : "Ready to reuse", systemImage: "memorychip")
                        .font(.footnote).foregroundStyle(.tint)
                }
            }
            if downloads.auditing == pack {
                ProgressView(value: downloads.auditProgress)
                Text("SHA-256 · " + downloads.auditProgress.formatted(.percent)).font(.caption.monospacedDigit())
            } else if downloads.verified == pack {
                Label(ar ? "تم التحقق من سلامة الملفات" : "Files verified", systemImage: "checkmark.shield")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if state.ready {
                Text(ar ? "يعيد الفحص تنزيل الملفات التالفة فقط." : "Repair downloads only damaged files.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if state.received > 0 && !state.ready || state.running {
                ProgressView(value: Double(state.received), total: Double(pack.bytes))
                Text(size(state.received) + " / " + size(pack.bytes) + (state.checking ? " · SHA-256" : ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if state.ready && (pack == .marks || pack == .proof) && downloads.auditing != pack {
                Button(ar ? "إعادة تجهيز النسخة المجمّعة" : "Reset compiled cache") { resetting = pack }
                    .buttonStyle(.borderless)
                    .disabled(downloads.recognizing || downloads.auditing != nil)
            }
            if let problem = state.problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            HStack {
                if state.stopping { ProgressView() }
                else if state.running {
                    Button(ar ? "إيقاف مؤقت" : "Pause", systemImage: "pause") { downloads.pause(pack) }
                } else if downloads.auditing == pack {
                    Button(language.dub("Cancel"), systemImage: "stop.fill") { downloads.cancelAudit() }
                } else if state.ready {
                    Button(ar ? "فحص وإصلاح" : "Verify and repair", systemImage: "checkmark.shield") { downloads.audit(pack) }
                        .disabled(downloads.recognizing || downloads.auditing != nil)
                } else {
                    Button(state.received > 0 || state.problem != nil ? (ar ? "استئناف" : "Resume") : (ar ? "تنزيل" : "Download"),
                           systemImage: "arrow.down.circle") { downloads.start(pack) }
                }
                Spacer()
                if !state.running && !state.stopping && FileManager.default.fileExists(atPath: pack.root.path) {
                    Button(role: .destructive) { removing = pack } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }.accessibilityLabel(language.dub("Delete")).disabled(downloads.recognizing || downloads.auditing == pack)
                }
            }.frame(minHeight: 44).buttonStyle(.borderless)
        }.padding(.vertical, 6)
    }
}
