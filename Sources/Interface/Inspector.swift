import AVFoundation
import SwiftUI
@preconcurrency import Translation

struct LineInspector: View {
    let item: Session
    let initial: Line
    let save: (Session) -> Void
    @State private var row: Line
    @State private var comparison = ""
    @State private var reading: Task<Void,Never>?
    @State private var back: TranslationSession.Configuration?
    @State private var reversed = ""
    @State private var message = ""
    @AppStorage("highQuality") private var high = true
    @Environment(\.dismiss) private var dismiss

    init(item: Session, initial: Line, save: @escaping (Session) -> Void) {
        self.item = item
        self.initial = initial
        self.save = save
        _row = State(initialValue:initial)
    }
    private var source: String { row.original.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var target: String { row.translated.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var invalid: Bool {
        guard let i = item.lines.firstIndex(where:{ $0.id == row.id }) else { return true }
        let low = i == 0 ? 0 : item.lines[i-1].end
        let high = i+1 == item.lines.count ? item.cursor : item.lines[i+1].start
        return source.isEmpty || row.start < low || row.end > high || row.end <= row.start
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(Languages.name(item.source)) {
                    TextField(copyText("Source","النص الأصلي"),text:$row.original,axis:.vertical).lineLimit(2...7)
                }
                Section {
                    TextField(copyText("Translation","الترجمة"),text:$row.translated,axis:.vertical).lineLimit(2...7)
                    if !target.isEmpty {
                        Button(copyText("Clear to translate again","إفراغ لإعادة الترجمة")) { row.translated = "" }
                    }
                } header: { Text(Languages.name(item.target)) }
                footer: {
                    if source != initial.original && target == initial.translated && !target.isEmpty {
                        Text(copyText("Saving will clear the old translation for this line.","سيؤدي الحفظ إلى مسح الترجمة القديمة لهذه الجملة."))
                    }
                }
                Section {
                    if !target.isEmpty {
                        Button {
                            message = ""
                            reversed = ""
                            let from = Locale.Language(identifier:item.target)
                            let to = Locale.Language(identifier:item.source)
                            if #available(iOS 26.4,*), high { back = .init(source:from,target:to,preferredStrategy:.highFidelity) }
                            else { back = .init(source:from,target:to) }
                        } label: { Label(copyText("Back-translate for review","ترجمة عكسية للمراجعة"),systemImage:"arrow.uturn.backward") }
                            .disabled(reading != nil || back != nil)
                    }
                    if back != nil { ProgressView() }
                    if !reversed.isEmpty {
                        Text(reversed)
                        Text(copyText("Compare the meaning with the source. This is not an accuracy score.","قارن المعنى بالنص الأصلي. هذه المراجعة لا تقيس نسبة الدقة.")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if item.target == "en" && item.source != "en" {
                        Button {
                            if let reading { reading.cancel(); return }
                            comparison = ""
                            message = ""
                            let snapshot = row
                            reading = Task {
                                defer { reading = nil }
                                do {
                                    let value = try await Library.shared.secondReading(snapshot,in:item)
                                    try Task.checkCancellation()
                                    if row.start == snapshot.start && row.end == snapshot.end { comparison = value }
                                } catch { if !Task.isCancelled { message = error.localizedDescription } }
                            }
                        } label: {
                            if reading != nil { Label(copyText("Stop comparison","إيقاف المقارنة"),systemImage:"stop.circle") }
                            else { Label(copyText("Translate audio with Whisper","ترجمة الصوت مباشرةً عبر Whisper"),systemImage:"waveform") }
                        }.disabled(back != nil || invalid)
                        if !comparison.isEmpty {
                            Text(comparison)
                            Button(copyText("Use this translation","اعتماد هذه الترجمة")) {
                                row.translated = comparison
                                comparison = ""
                            }
                        }
                    }
                    if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(.secondary) }
                } header: { Text(copyText("Meaning check","مراجعة المعنى")) }
                Section {
                    Stepper(copyText("Start","البداية")+" · "+Line.clock(row.start,precise:true),value:$row.start,in:0...item.duration,step:100)
                    Stepper(copyText("End","النهاية")+" · "+Line.clock(row.end,precise:true),value:$row.end,in:0...item.duration,step:100)
                    if invalid { Text(copyText("Check text and timing. Lines cannot overlap.","تحقّق من النص والتوقيت ومن عدم تداخل الجمل.")).foregroundStyle(.orange) }
                }.monospacedDigit()
            }
            .translationTask(back) { session in
                defer { back = nil }
                let snapshot = target
                do {
                    try await session.prepareTranslation()
                    let answer = try await session.translate(snapshot)
                    if snapshot == target && !Task.isCancelled { reversed = answer.targetText }
                } catch { if !Task.isCancelled { message = error.localizedDescription } }
            }
            .onChange(of:row.translated) { reversed = "" }
            .onChange(of:row.start) { comparison = "" }
            .onChange(of:row.end) { comparison = "" }
            .onDisappear { reading?.cancel() }
            .navigationTitle(copyText("Review line","مراجعة الجملة")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button(copyText("Cancel","إلغاء")) { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button(copyText("Save","حفظ")) {
                        guard let i = item.lines.firstIndex(where:{ $0.id == row.id }) else { return }
                        var next = item
                        row.original = source
                        row.translated = source != initial.original && target == initial.translated ? "" : target
                        row.reviewed = !row.translated.isEmpty
                        row.uncertain = false
                        next.lines[i] = row
                        dismiss()
                        save(next)
                    }.disabled(invalid)
                }
            }
        }
    }
}

struct Options: View {
    @State var item: Session
    let save: (Session) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var voices = [AVSpeechSynthesisVoice]()
    @AppStorage("highQuality") private var high = true
    var body: some View {
        NavigationStack {
            Form {
                Section(copyText("Languages","اللغات")) {
                    if item.cursor == 0 {
                        LanguagePair(source:$item.source,target:$item.target)
                    } else {
                        LabeledContent(copyText("Source","المصدر"),value:Languages.name(item.source))
                        Picker(copyText("Translation","الترجمة"),selection:$item.target) {
                            ForEach(Languages.codes.filter { $0 != item.source },id:\.self) { code in Text(Languages.name(code)).tag(code) }
                        }.disabled(item.lines.contains(where:{ !$0.translated.isEmpty }))
                    }
                    if #available(iOS 26.4,*) { Toggle(copyText("High-fidelity translation","ترجمة عالية الدقة"),isOn:$high) }
                }
                Section {
                    Picker(copyText("Voice","الصوت"),selection:$item.voice) {
                        Text(copyText("System default","صوت النظام")).tag("")
                        ForEach(voices.filter { $0.language.hasPrefix(item.target) },id:\.identifier) { voice in
                            Text(voice.name+" · "+voice.language).tag(voice.identifier)
                        }
                    }.pickerStyle(.inline)
                } footer: {
                    Text(copyText("Choose an installed voice for this project. More voices are available in iOS Accessibility settings.","اختر صوتًا مثبّتًا لهذا المشروع. يمكنك تنزيل أصوات أخرى من إعدادات تسهيلات الاستخدام."))
                }
            }
            .navigationTitle(copyText("Languages and voice","اللغات والصوت")).navigationBarTitleDisplayMode(.inline)
            .onAppear { voices = AVSpeechSynthesisVoice.speechVoices().filter { !$0.voiceTraits.contains(.isPersonalVoice) } }
            .onChange(of:item.target) { item.voice = "" }
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button(copyText("Cancel","إلغاء")) { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button(copyText("Save","حفظ")) { dismiss(); save(item) } }
            }
        }
    }
}
