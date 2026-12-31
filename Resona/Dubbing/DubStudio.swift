import SwiftUI
import AVKit
import Translation
import UniformTypeIdentifiers

extension Language {
    func dub(_ text: String) -> String {
        arabic ? Self.dubArabic[text] ?? self.text(text) : self.text(text)
    }
    private static let dubArabic = [
        "Open":"فتح", "Save":"حفظ", "Delete":"حذف", "Import":"استيراد", "Export":"تصدير", "Translate":"ترجمة",
        "Transcribe":"تفريغ الكلام", "Dub":"دبلجة", "Projects":"المشاريع", "Close":"إغلاق", "Cancel":"إلغاء",
        "Add line":"إضافة جملة", "Edit":"تعديل", "Share":"مشاركة", "Speaker":"المتحدث", "Source":"الأصل",
        "Translation":"الترجمة", "Start":"البداية", "End":"النهاية", "Play":"تشغيل", "Jump to line":"انتقل إلى الجملة",
        "Languages":"اللغات", "From":"من", "To":"إلى", "Project":"المشروع", "New subtitles":"ترجمة مستقلة",
        "Import video or subtitles":"استيراد فيديو أو ترجمة", "Import subtitles":"استيراد ترجمة", "Attach video":"إرفاق فيديو",
        "Replace existing lines?":"استبدال الجمل الحالية؟", "Replace":"استبدال", "Delete project?":"حذف المشروع وملفاته المحلية؟",
        "Voice":"الصوت", "Default":"تلقائي", "Preview dialogue":"معاينة الدبلجة", "Re-dub line":"إعادة دبلجة الجملة",
        "Voice only":"الدبلجة فقط", "Lower original during speech":"خفض الصوت الأصلي أثناء الكلام",
        "Two audio tracks":"مساران صوتيان", "Burn subtitles":"دمج الترجمة بالصورة", "No lines yet":"لا توجد جمل بعد",
        "Offline translation":"ترجمة محلية", "Context · Apple Intelligence":"ترجمة سياقية · ذكاء Apple",
        "Translate missing lines":"ترجمة الأسطر المتبقية", "System voice":"صوت النظام", "Original":"النص الأصلي",
        "Use only authorized voices":"استخدم الأصوات المصرّح بها فقط", "Seconds":"بالثواني", "Timeline":"المخطط الزمني",
        "Video, voice and subtitles stay on this device. Language packs may need a download.":
        "تبقى مقاطع الفيديو والأصوات والترجمة على جهازك. قد تحتاج إلى تنزيل حزم اللغة.",
        "Changing languages clears existing translations and voice choices.":
        "تغيير اللغات يمسح الترجمات الحالية واختيارات الأصوات.",
        "This line may need more time.":"قد تحتاج هذه الجملة إلى وقت أطول.", "Review":"مراجعة",
        "Add background stem":"إضافة مسار خلفية معزول", "Mix with background stem":"المزج مع مسار الخلفية المعزول",
        "Reduce noise":"تقليل الضوضاء", "Suggest speakers":"اقتراح المتحدثين",
        "For the next transcript. Review speaker labels before dubbing.":"للتفريغ القادم. راجع أسماء المتحدثين قبل الدبلجة.",
        "Delete line?":"حذف الجملة؟", "Done":"تم", "Error":"خطأ", "OK":"حسنًا", "Project name":"اسم المشروع",
        "Use translation":"استخدم الترجمة", "Save changes":"حفظ التعديلات", "Change languages?":"تغيير اللغات؟",
        "Speech language":"لغة الكلام", "Output language":"لغة الدبلجة", "New project":"مشروع جديد",
        "Replace the current project’s lines with this transcript?":"استبدال الجمل الحالية بالتفريغ الجديد؟",
        "Adjust voices":"تخصيص الأصوات", "Selection":"التحديد", "Video":"فيديو", "Subtitles":"الترجمة النصية",
        "Audio and video":"الصوت والفيديو", "Select voices in the line editor.":"اختر صوت كل متحدث من محرّر الجملة.",
        "Translate and dub":"ترجم الفيديو ودبلجه"
    ]
}

struct DubStudio: View {
    let audio: AudioStudio
    let language: Language
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var projectTransition
    @State private var model = DubSession()
    @State private var importing = false
    @State private var settings = false
    @State private var models = false
    @State private var nodes = false
    @State private var returned: DubProject?
    @State private var pendingOnly = false
    @State private var edit: DubCue?
    @State private var deleting: DubStore.Entry?
    @State private var deleteCue: DubCue?
    @State private var replace = false
    @State private var picked: URL?
    @State private var elapsed = 0
    @State private var pickingBacking = false
    @State private var pickerTypes: [UTType] = [.data]
    private var project: DubProject { model.project }
    private var surface: Color { scheme == .dark ? .black : Color(uiColor: .systemBackground) }
    private var panel: Color { scheme == .dark ? Color(white: 18/255.0) : Color(uiColor: .secondarySystemBackground) }
    private func t(_ key: String) -> String { language.dub(key) }

    var body: some View {
        NavigationStack {
            Group {
                if model.editing { workspace }
                else { library }
            }
            .disabled(model.busy)
            .background(surface.ignoresSafeArea())
            .foregroundStyle(scheme == .dark ? Color(white: 237/255.0) : Color.primary, Color.secondary)
            .navigationTitle(model.editing ? project.title : t("Dubbing Studio"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if model.editing { model.close(); elapsed = 0; pendingOnly = false } else { dismiss() }
                    } label: {
                        Label(t(model.editing ? "Projects" : "Close"), systemImage: model.editing ? "chevron.backward" : "xmark")
                    }.disabled(model.busy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { models = true } label: {
                        Label(language.arabic ? "نماذج الذكاء الاصطناعي" : "AI models", systemImage: "cpu")
                    }
                }
                if model.editing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { settings = true } label: { Label(t("Languages"), systemImage: "translate") }
                            .disabled(model.busy)
                    }
                    ToolbarItem(placement: .topBarTrailing) { exportMenu.disabled(model.busy || project.cues.isEmpty) }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.busy { progress.padding(.horizontal, 14).padding(.bottom, 6) }
                else if model.editing { controls.padding(.horizontal, 14).padding(.bottom, 6) }
            }
            .animation(reduced ? nil : .snappy(duration: 0.26), value: model.editing)
            .translationTask(model.translation) { session in await model.translate(session) }
            .fileImporter(isPresented: $importing, allowedContentTypes: pickerTypes) { result in
                switch result {
                case .success(let url):
                    if pickingBacking { model.attachBacking(url) }
                    else if model.editing && !project.cues.isEmpty && ["ass","srt","vtt"].contains(url.pathExtension.lowercased()) {
                        picked = url
                        replace = true
                    } else { model.importing(url) }
                case .failure(let error): model.issue = error.localizedDescription
                }
            }
            .fullScreenCover(isPresented: $nodes, onDismiss: {
                if let returned { model.applyGraph(returned) }
                returned = nil
            }) {
                MusicStudioView(audio: audio, language: language, dubbing: project) { returned = $0 }
            }
            .sheet(item: $edit) { cue in
                DubLineEditor(project: project, cue: cue, profiles: audio.profiles.keys.sorted(), language: language) {
                    model.commit($0)
                }
            }
            .sheet(isPresented: $models) {
                DubModelsView(language: language, source: project.source, target: project.target)
            }
            .sheet(isPresented: $settings) {
                DubLanguages(project: project, language: language) { model.commit($0) }
            }
            .alert(t("Error"), isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) {
                Button(t("OK")) { model.issue = nil }
            } message: { Text(model.issue ?? "") }
            .confirmationDialog(t("Replace existing lines?"), isPresented: $replace, titleVisibility: .visible) {
                Button(t("Replace"), role: .destructive) {
                    if let picked { model.importing(picked) } else { model.transcribe() }
                    picked = nil
                }
                Button(t("Cancel"), role: .cancel) { picked = nil }
            }
            .confirmationDialog(t("Delete line?"), isPresented: Binding(get: { deleteCue != nil },
                set: { if !$0 { deleteCue = nil } }), titleVisibility: .visible, presenting: deleteCue) { item in
                Button(t("Delete"), role: .destructive) { deletingLine(item) }
            }
            .confirmationDialog(t("Delete project?"), isPresented: Binding(get: { deleting != nil },
                set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
                Button(t("Delete"), role: .destructive) { model.remove(item.id) }
            }
        }
        .task {
            if !audio.recording && !audio.busy { audio.releaseCache() }
            await model.loadList()
        }
        .onDisappear { model.cancel(); model.stopPlayback() }
    }

    private var library: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    Image(systemName: "captions.bubble").font(.system(size: 46, weight: .light))
                        .foregroundStyle(.tint).accessibilityHidden(true)
                    Text(t("Translate and dub")).font(.title2.weight(.semibold))
                    Text(t("Video, voice and subtitles stay on this device. Language packs may need a download."))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button { pick() } label: {
                        Label(t("Import video or subtitles"), systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.glassProminent)
                    Button(t("New subtitles")) { model.create(title: t("New subtitles")) }.frame(minHeight: 44)
                }.padding(.vertical, 18).frame(maxWidth: .infinity)
            }.listRowBackground(Color.clear)
            Section {
                Button { models = true } label: {
                    Label(language.arabic ? "تنزيل نماذج التفريغ والترجمة" : "Download speech and translation models", systemImage: "arrow.down.circle")
                        .frame(minHeight: 44)
                }
            }
            footer: {
                Text(language.arabic ? "افتح مشروعًا أو استورد فيديو لاستخدام عُقد ComfyUI AI." :
                    "Open a project or import a video to edit its ComfyUI AI workflow.")
            }
            if !model.entries.isEmpty {
                Section(t("Projects")) {
                    ForEach(model.entries) { entry in
                        Button { model.open(entry.id) } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.title).lineLimit(2).foregroundStyle(.primary)
                                    Text(entry.modified, style: .relative).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "film.stack")
                                    .matchedGeometryEffect(id: entry.id, in: projectTransition)
                            }
                        }
                        .swipeActions { Button(t("Delete"), role: .destructive) { deleting = entry } }
                        .listRowBackground(panel)
                    }
                }
            }
        }.scrollContentBackground(.hidden)
    }

    private func pick(video: Bool = false) {
        pickingBacking = false
        if !model.editing { pickerTypes = [.data] }
        else {
            let extensions = video ? ["mkv","avi","wmv","webm","flv","mpeg","ts","vob","m4v"] : ["srt","ass","vtt"]
            pickerTypes = (video ? [.movie] : []) + extensions.compactMap { UTType(filenameExtension: $0) }
        }
        importing = true
    }

    @ViewBuilder private func monitor(height: CGFloat) -> some View {
        VideoPlayer(player: model.player)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        DubTimeline(player: model.player, project: project, language: language, elapsed: $elapsed)
    }

    private var workspace: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700 && project.movie != nil
            HStack(alignment: .top, spacing: 0) {
                if wide {
                    ScrollView {
                        VStack(spacing: 14) {
                            monitor(height: max(150, min(geo.size.width * 0.33, geo.size.height - 155)))
                        }.padding(.leading, 18)
                    }.frame(width: geo.size.width * 0.51)
                }
                scriptList(inline: !wide)
            }
        }
    }

    private func scriptList(inline: Bool) -> some View {
        List {
            Section {
                if inline && project.movie != nil { monitor(height: 208) }
                Button { settings = true } label: {
                    HStack {
                        Image(systemName: "film.stack")
                            .matchedGeometryEffect(id: project.id, in: projectTransition)
                            .accessibilityHidden(true)
                        Text(project.source).font(.body.monospacedDigit())
                        Image(systemName: "arrow.forward").foregroundStyle(.secondary)
                        Text(project.target).font(.body.monospacedDigit())
                        Spacer()
                        Text(t("Languages")).font(.subheadline)
                    }.frame(minHeight: 44)
                }
                if let shared = model.shared {
                    ShareLink(item: shared) { Label(t("Share") + " · " + shared.lastPathComponent, systemImage: "square.and.arrow.up") }
                }
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            Section {
                Button {
                    model.stopPlayback()
                    nodes = true
                } label: {
                    Label {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("ComfyUI AI").font(.headline).foregroundStyle(.primary)
                                Text(language.arabic ? "حرّر مسار الدبلجة بالعُقد" : "Edit the dubbing workflow")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
                        }
                    } icon: { Image(systemName: "point.3.connected.trianglepath.dotted") }
                    .frame(minHeight: 48)
                }.disabled(audio.busy || audio.recording)
                if !project.cues.isEmpty { reviewMenu }
            }.listRowBackground(panel)
            if project.cues.isEmpty {
                Section {
                    Label(t("No lines yet"), systemImage: "text.line.first.and.arrowtriangle.forward")
                        .foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
            } else {
                if let engine = project.cues.first?.recoveryEngine {
                    Label(DubUpdate.display("Recovery · " + engine, arabic: language.arabic), systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                let pending = project.cues.filter(\.requiresReview)
                Section {
                    ForEach(pendingOnly ? pending : project.cues) { cue in row(cue) }
                } header: {
                    HStack {
                        Text(t("Subtitles") + " · " + String(project.cues.count))
                        Spacer()
                        if pendingOnly || !pending.isEmpty {
                            Button(pendingOnly ? (language.arabic ? "الكل" : "Show all") : t("Review") + " · " + String(pending.count)) {
                                pendingOnly.toggle()
                            }.frame(minHeight: 44)
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden)
    }

    private var reviewMenu: some View {
        Menu {
            Button(language.arabic ? "تدقيق شامل بالنماذج المثبّتة" : "Review with installed models", systemImage: "text.magnifyingglass") {
                var steps = [StepKind]()
                if project.movie != nil, DubRecognition.qwenLanguage(project.source) != nil, DubPack.qwen.installed,
                   project.cues.contains(where: { $0.uncertain == true && $0.qwenSuggestion == nil }) { steps.append(.verifySpeech) }
                if DubPack.marks.installed { steps.append(.punctuation) }
                if DubPack.proof.installed { steps.append(.proofread) }
                if steps.isEmpty { models = true } else { model.review(steps) }
            }
            ForEach([StepKind.verifySpeech,.punctuation,.proofread], id: \.self) { pass in
                if pass != .verifySpeech || project.movie != nil {
                    Button(language.arabic ? (pass == .verifySpeech ? "مراجعة المقاطع الصعبة" :
                        pass == .punctuation ? "ضبط الترقيم" : "تدقيق النص والترجمة") :
                        (pass == .verifySpeech ? "Verify difficult speech" : pass == .punctuation ? "Restore punctuation" : "Proofread both texts")) {
                        let pack: DubPack = pass == .verifySpeech ? .qwen : pass == .punctuation ? .marks : .proof
                        if pack.installed { model.review([pass]) } else { models = true }
                    }
                }
            }
            Button(language.arabic ? "نماذج الذكاء الاصطناعي" : "AI models", systemImage: "cpu") { models = true }
        } label: {
            Label(language.arabic ? "التدقيق الذكي" : "AI review", systemImage: "text.magnifyingglass").frame(minHeight: 44)
        }.disabled(audio.busy || audio.recording)
    }

    private func row(_ cue: DubCue) -> some View {
        HStack(alignment: .top) {
            Button {
                model.stopPlayback()
                elapsed = cue.start
                model.player.seek(to: CMTime(value: Int64(cue.start), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
            } label: {
                Text(String(DubCue.timestamp(cue.start).prefix(8))).font(.caption.monospacedDigit())
                    .environment(\.layoutDirection, .leftToRight).frame(minHeight: 44)
            }.accessibilityLabel(t("Jump to line") + " " + DubCue.timestamp(cue.start))
            Button { model.stopPlayback(); edit = cue } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(cue.speaker).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if cue.requiresReview {
                        Label(t("Review"), systemImage: "text.magnifyingglass").font(.caption).foregroundStyle(.tint)
                    }
                    Text(cue.source).foregroundStyle(.primary)
                    if !cue.translation.isEmpty { Text(cue.translation).foregroundStyle(.tint) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).contentShape(Rectangle())
            }
            Menu {
                Button(t("Edit"), systemImage: "pencil") { edit = cue }
                if project.movie != nil && DubRecognition.qwenLanguage(project.source) != nil && cue.uncertain != true {
                    Button(language.arabic ? "تحديد للمراجعة الصوتية" : "Flag for speech review", systemImage: "flag") {
                        var next = project
                        guard let index = next.cues.firstIndex(where: { $0.id == cue.id }) else { return }
                        next.cues[index].uncertain = true
                        model.commit(next)
                    }
                }
                Button(t("Preview dialogue"), systemImage: "play.fill") {
                    model.preview(cue, assets: audio.workflowAssets(), refresh: false)
                }
                Button(t("Re-dub line"), systemImage: "waveform") {
                    model.preview(cue, assets: audio.workflowAssets(), refresh: true)
                }
                Button(t("Delete"), systemImage: "trash", role: .destructive) { deleteCue = cue }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
            .accessibilityLabel(t("Edit"))
        }.buttonStyle(.borderless).listRowBackground(panel)
    }

    private func deletingLine(_ cue: DubCue) {
        var next = project
        next.cues.removeAll { $0.id == cue.id }
        model.commit(next)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Menu {
                if project.movie == nil { Button(t("Attach video"), systemImage: "film") { pick(video: true) } }
                if project.movie != nil && project.backing == nil {
                    Button(t("Add background stem"), systemImage: "waveform.badge.plus") {
                        pickingBacking = true
                        pickerTypes = [.audio]
                        importing = true
                    }
                }
                Button(t("Import subtitles"), systemImage: "text.bubble") { pick() }
                if !project.peaks.isEmpty {
                    Button(t("Transcribe"), systemImage: "waveform") {
                        picked = nil
                        if project.cues.isEmpty { model.transcribe() } else { replace = true }
                    }
                }
            } label: { Image(systemName: "square.and.arrow.down").frame(width: 48, height: 48) }
                .glassEffect().accessibilityLabel(t("Import"))
            if project.cues.isEmpty && !project.peaks.isEmpty {
                Button { model.transcribe() } label: {
                    Label(t("Transcribe"), systemImage: "waveform").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.glassProminent)
            } else {
                Menu {
                    Button(t("Offline translation"), systemImage: "translate") { model.beginTranslation() }
                    if DubLocalInterpreter.available {
                        Button(t("Context · Apple Intelligence"), systemImage: "apple.intelligence") { model.interpret() }
                    }
                } label: {
                    Label(t("Translate"), systemImage: "translate").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.glassProminent)
                .disabled(!project.needsTranslation || project.source == project.target)
            }
            Button {
                let a = project.movie == nil ? project.length : min(elapsed, max(0, project.duration - 1000))
                edit = DubCue(start: a, end: min(a + 3000, project.movie == nil ? 86400000 : project.duration), source: "")
            } label: { Image(systemName: "plus").frame(width: 48, height: 48) }
                .glassEffect().accessibilityLabel(t("Add line"))
        }
    }

    private var exportMenu: some View {
        Menu {
            if project.movie != nil {
                Section(t("Video")) {
                    Button(t("Voice only")) { model.export(.voice, assets: audio.workflowAssets()) }
                    if !project.peaks.isEmpty {
                        Button(t("Lower original during speech")) { model.export(.mix, assets: audio.workflowAssets()) }
                        Button(t("Two audio tracks")) { model.export(.alternate, assets: audio.workflowAssets()) }
                    }
                    if project.backing != nil {
                        Button(t("Mix with background stem")) { model.export(.backing, assets: audio.workflowAssets()) }
                    }
                    Button(t("Burn subtitles")) { model.export(.subtitles, assets: audio.workflowAssets()) }
                }
            }
            Section(t("Subtitles")) {
                ForEach(DubCaptionFormat.allCases) { format in
                    Button(format.ext.uppercased()) { model.export(format) }
                }
            }
        } label: { Label(t("Export"), systemImage: "square.and.arrow.up") }
    }

    private var progress: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if model.fraction == nil { ProgressView().controlSize(.small) }
                    Text(model.stopping ? (language.arabic ? "جارٍ الإيقاف" : "Stopping") :
                        DubUpdate.display(t(model.stage), arabic: language.arabic)).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if let value = model.fraction {
                        Spacer()
                        Text(value, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit())
                    } else if let start = model.stageBegan, !model.stopping {
                        Spacer(minLength: 0)
                        Text(start, style: .timer).font(.caption.monospacedDigit()).fixedSize()
                    }
                }
                if !model.provisional.isEmpty {
                    Text(model.stage == "Review" ? DubUpdate.display(model.provisional, arabic: language.arabic) : model.provisional).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        .contentTransition(.opacity)
                }
                if let value = model.fraction { ProgressView(value: value) }
            }
            Button { model.cancel() } label: { Image(systemName: "stop.fill").frame(width: 44, height: 44) }
                .accessibilityLabel(t("Cancel")).disabled(model.stopping)
        }.padding(16).glassEffect(.regular, in: .rect(cornerRadius: 26)).frame(maxWidth: 580)
    }
}
