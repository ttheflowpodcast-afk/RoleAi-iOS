import SwiftUI
import AVFoundation

struct DubTimeline: View {
    let player: AVPlayer
    let project: DubProject
    let language: Language
    @Binding var elapsed: Int
    @State private var observer: Any?
    @State private var columns = [Float]()
    @State private var scrubbing = false
    @State private var wasPlaying = false

    private var current: DubCue? {
        let cues = project.cues
        var low = 0, high = cues.count
        while low < high {
            let i = (low + high) / 2
            if cues[i].start > elapsed { high = i } else { low = i + 1 }
        }
        return low > 0 && cues[low - 1].end > elapsed ? cues[low - 1] : nil
    }

    private func karaoke(_ line: DubCue) -> AttributedString {
        var text = AttributedString(line.source)
        var cursor = text.startIndex
        for word in line.words {
            let token = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty, let range = text[cursor...].range(of: token) else { continue }
            if word.start <= elapsed && elapsed < word.end { text[range].foregroundColor = .accentColor }
            cursor = range.upperBound
        }
        return text
    }

    private func seek(_ position: Int) {
        elapsed = min(project.duration, max(0, position))
        player.seek(to: CMTime(value: Int64(elapsed), timescale: 1000))
    }

    var body: some View {
        VStack(spacing: 8) {
            if let line = current {
                Text(karaoke(line)).font(.body.weight(.medium)).lineLimit(3)
                if !line.translation.isEmpty { Text(line.translation).font(.subheadline).foregroundStyle(.secondary) }
            }
            Canvas { context, size in
                let x = size.width * CGFloat(elapsed) / CGFloat(max(1, project.duration))
                let width = size.width / CGFloat(max(1, columns.count))
                for (i, peak) in columns.enumerated() {
                    let height = max(1, min(size.height, CGFloat(peak).squareRoot() * size.height * 2))
                    let left = CGFloat(i) * width
                    let r = CGRect(x: left, y: (size.height - height) / 2, width: max(1, width * 0.68), height: height)
                    context.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(left < x ? .accentColor : .secondary))
                }
                context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.primary))
            }.frame(height: 48).contentShape(Rectangle())
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !scrubbing { wasPlaying = player.rate != 0; player.pause(); scrubbing = true }
                            elapsed = Int(max(0, min(1, value.location.x / max(1, geo.size.width))) * CGFloat(project.duration))
                        }.onEnded { _ in
                            scrubbing = false
                            seek(elapsed)
                            if wasPlaying { player.play() }
                        })
                }
            }
            .accessibilityElement().accessibilityLabel(language.dub("Timeline"))
            .accessibilityValue(DubCue.timestamp(elapsed))
            .accessibilityAdjustableAction { direction in seek(elapsed + (direction == .increment ? 1000 : -1000)) }
            HStack {
                Text(DubCue.timestamp(elapsed))
                Spacer()
                Text(DubCue.timestamp(project.duration)).foregroundStyle(.secondary)
            }.font(.caption.monospacedDigit())
        }
        .environment(\.layoutDirection, .leftToRight)
        .task(id: project.id) {
            let peaks = project.peaks
            let strideLength = max(1, (peaks.count + 159) / 160)
            columns = stride(from: 0, to: peaks.count, by: strideLength).map { i in
                peaks[i..<min(peaks.count, i + strideLength)].max() ?? 0
            }
        }
        .onAppear {
            guard observer == nil else { return }
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 12), queue: .main) { time in
                MainActor.assumeIsolated {
                    if !scrubbing && time.seconds.isFinite { elapsed = max(0, Int(time.seconds * 1000)) }
                }
            }
        }.onDisappear {
            if let observer { player.removeTimeObserver(observer); self.observer = nil }
        }
    }
}

struct DubLanguages: View {
    @State var project: DubProject
    let language: Language
    let save: (DubProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var original: DubProject?
    @State private var confirm = false
    private func t(_ key: String) -> String { language.dub(key) }

    private func apply(reset: Bool) {
        if reset {
            for i in project.cues.indices {
                project.cues[i].translation = ""
                project.cues[i].original = nil
                project.cues[i].dismissSuggestions()
            }
            project.voices = [:]
        }
        save(project)
        dismiss()
    }
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField(t("Project name"), text: $project.title) }
                Section {
                    DubLocalePicker(name: t("Speech language"), language: language, selection: $project.source)
                    DubLocalePicker(name: t("Output language"), language: language, selection: $project.target)
                    Picker(t("Transcribe"), selection: Binding(get: { project.recognition ?? DubRecognition.automatic.rawValue },
                        set: { project.recognition = $0 })) {
                        ForEach(DubRecognition.allCases, id: \.self) { mode in
                            Text(mode == .automatic ? t("Default") : mode.rawValue).tag(mode.rawValue)
                        }
                    }
                } footer: { Text(t("Select voices in the line editor.")) }
                if DubAnalysis.canClean || DubAnalysis.canGroup {
                    Section {
                        if DubAnalysis.canClean {
                            Toggle(t("Reduce noise") + " · GTCRN", isOn: Binding(get: { project.denoise == true }, set: { project.denoise = $0 }))
                        }
                        if DubAnalysis.canGroup {
                            Toggle(t("Suggest speakers"), isOn: Binding(get: { project.groupSpeakers == true }, set: { project.groupSpeakers = $0 }))
                        }
                    } header: { Text(t("Transcribe")) }
                    footer: { Text(t("For the next transcript. Review speaker labels before dubbing.")) }
                }
            }.navigationTitle(t("Languages")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save")) {
                        let changed = project.source != original?.source || project.target != original?.target
                        if changed && (!project.voices.isEmpty || project.cues.contains(where: { !$0.translation.isEmpty })) {
                            confirm = true
                        } else { apply(reset: changed) }
                    }.disabled(project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog(t("Change languages?"), isPresented: $confirm, titleVisibility: .visible) {
                Button(t("Save changes"), role: .destructive) { apply(reset: true) }
            } message: { Text(t("Changing languages clears existing translations and voice choices.")) }
            .onAppear { if original == nil { original = project } }
        }.presentationDetents([.medium, .large])
    }
}

struct DubLineEditor: View {
    @State var project: DubProject
    @State var cue: DubCue
    let profiles: [String]
    let language: Language
    let save: (DubProject) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error = ""
    @State private var voices = [AVSpeechSynthesisVoice]()
    private func t(_ key: String) -> String { language.dub(key) }
    private var locale: String { cue.translation.isEmpty ? project.source : project.target }

    private func time(_ title: String, _ ms: Binding<Int>) -> some View {
        let seconds = Binding<Double>(get: { Double(ms.wrappedValue) / 1000 }, set: { value in
            if value.isFinite { ms.wrappedValue = Int((min(86400, max(0, value)) * 1000).rounded()) }
        })
        return HStack {
            Text(t(title))
            TextField(t(title), value: seconds, format: .number.precision(.fractionLength(0...3)).grouping(.never))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
            Stepper(t(title), value: ms, in: 0...86_400_000, step: 10).labelsHidden()
        }
    }

    private func proposal(_ name: String, _ text: String, target: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
            Button(language.arabic ? "قبول الاقتراح" : "Accept suggestion", systemImage: "checkmark.circle") {
                if target {
                    cue.translation = text
                    cue.proofTranslation = nil
                } else {
                    if cue.source != text { cue.translation = "" }
                    cue.source = text
                    cue.dismissSuggestions()
                }
            }.buttonStyle(.borderless).frame(minHeight: 44)
            if !target && !cue.translation.isEmpty {
                Text(language.arabic ? "يحتاج تغيير الأصل إلى ترجمة جديدة." : "Changing the source clears its translation.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var voice: Binding<DubVoice> {
        Binding(get: { project.voices[cue.speaker] ?? DubVoice() },
                set: { project.voices[cue.speaker] = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("Original")) {
                    TextField(t("Source"), text: $cue.source, axis: .vertical).lineLimit(2...12)
                    if let other = cue.alternative { proposal("OmniASR", other) }
                    if let other = cue.qwenSuggestion { proposal("Qwen3-ASR", other) }
                    if let other = cue.proofSource { proposal("Qwen3.5", other) }
                }
                Section(t("Translation")) {
                    TextField(t("Translation"), text: $cue.translation, axis: .vertical).lineLimit(2...12)
                    if let other = cue.proofTranslation { proposal("Qwen3.5", other, target: true) }
                    if cue.script.count > cue.budget {
                        Label(t("This line may need more time."), systemImage: "clock").foregroundStyle(.secondary).font(.footnote)
                    }
                }
                if cue.requiresReview || cue.original != nil {
                    Section(t("Review")) {
                        if cue.requiresReview {
                            Button(language.arabic ? "الاحتفاظ بالنص ورفض الاقتراحات المتبقية" : "Keep text and dismiss remaining suggestions") {
                                cue.dismissSuggestions()
                            }
                        }
                        if let original = cue.original {
                            Text(original.source).foregroundStyle(.secondary)
                            if !original.translation.isEmpty { Text(original.translation).foregroundStyle(.secondary) }
                            Button(language.arabic ? "استعادة النص والترجمة قبل التعديل" : "Restore original text and translation") { cue.restore() }
                        }
                    }
                }
                Section(t("Seconds")) {
                    time("Start", $cue.start)
                    time("End", $cue.end)
                }
                Section {
                    TextField(t("Speaker"), text: $cue.speaker)
                    Picker(t("System voice"), selection: voice.identifier) {
                        Text(t("Default")).tag("")
                        ForEach(voices, id: \.identifier) { v in Text(v.name + " · " + v.language).tag(v.identifier) }
                    }
                    if !profiles.isEmpty || !voice.wrappedValue.profile.isEmpty {
                        Picker("X-VC", selection: voice.profile) {
                            Text(t("System voice")).tag("")
                            ForEach(profiles, id: \.self) { Text($0).tag($0) }
                        }
                    }
                } header: { Text(t("Speaker")) } footer: { Text(t("Use only authorized voices")) }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }.navigationTitle(t("Edit")).navigationBarTitleDisplayMode(.inline)
            .task(id: locale) {
                voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.prefix(2) == locale.prefix(2) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save")) {
                        do {
                            try project.edit(cue)
                            save(project)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }.disabled(!cue.valid || cue.speaker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.presentationDetents([.medium, .large])
    }
}
