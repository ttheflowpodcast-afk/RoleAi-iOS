import SwiftUI

private struct StorageReport: Sendable {
    var free: Int64?
    var important: Int64?
    var packs = [DubPack: Int64]()
    var music: Int64 = 0
    var derived: Int64 = 0
    var projects: Int64 = 0
    var renders: Int64 = 0
    var documents: Int64 = 0
    var other: Int64 = 0
    var caches: Int64 = 0
    var temporary: Int64 = 0
}

private actor StorageReader {
    func scan() throws -> StorageReport {
        var report = StorageReport()
        let support = URL.applicationSupportDirectory
        report.free = StorageBudget.free(at: .temporaryDirectory)
        report.important = StorageBudget.importantCapacity(at: .temporaryDirectory)
        let folders = FileManager.default.fileExists(atPath: support.path)
            ? try FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) : []
        for folder in folders {
            switch folder.lastPathComponent {
            case "SpeechModels":
                for pack in DubPack.allCases { report.packs[pack] = try StorageBudget.bytes(in: pack.root) }
            case "ACE-SFT":
                report.music = try StorageBudget.bytes(in: folder)
                for name in ACEPackage.optional {
                    report.derived += try StorageBudget.bytes(in: ACEPackage.compiled(name))
                }
            case "Dubbing": report.projects = try StorageBudget.bytes(in: folder)
            case "StudioRenders-v1": report.renders = try StorageBudget.bytes(in: folder)
            default: report.other += try StorageBudget.bytes(in: folder)
            }
        }
        report.documents = try StorageBudget.bytes(in: .documentsDirectory)
        report.caches = try StorageBudget.bytes(in: .cachesDirectory)
        report.temporary = try StorageBudget.bytes(in: .temporaryDirectory)
        return report
    }

    func trim() throws { try ACEPackage.trimOptional() }
}

struct ResonaStorageView: View {
    let arabic: Bool
    @State private var reader = StorageReader()
    @State private var report: StorageReport?
    @State private var confirming = false
    @State private var cleaning = false
    @State private var error: String?
    @State private var operation: Task<Void, Never>?
    @AppStorage("StudioRenderLimitGiB") private var limit = 1

    private func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private func refresh() async {
        do {
            let snapshot = try await reader.scan()
            try Task.checkCancellation()
            self.error = nil
            report = snapshot
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func clean() {
        guard !cleaning else { return }
        cleaning = true
        operation = Task {
            defer { cleaning = false; operation = nil }
            do { try await reader.trim() }
            catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            await refresh()
        }
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ModelStorageHistory(arabic: arabic)
                } label: {
                    Label(arabic ? "التخزين أثناء تشغيل النماذج" : "Model storage activity", systemImage: "chart.bar.xaxis")
                }
            }
            if let report {
                if let free = report.free {
                    Section {
                        LabeledContent(arabic ? "فارغ الآن" : "Free now", value: size(free))
                            .font(.headline.monospacedDigit())
                        if let important = report.important, important > free {
                            LabeledContent(arabic ? "متاح للملفات المهمة" : "Available for important files", value: size(important))
                        }
                    } footer: {
                        Text(arabic ? "قد يحتسب iOS مساحة يمكنه استعادتها. يعتمد فتح النماذج على المساحة الفارغة فعليًا. لا تقيس هذه الأرقام الكتابة على شريحة التخزين." :
                            "iOS may include reclaimable space. Model checks use immediately free space. These estimates do not measure flash writes.")
                    }
                }
                ModelMemorySection(arabic: arabic)
                Section(arabic ? "نماذج الدبلجة" : "Dubbing models") {
                    ForEach(DubPack.allCases) { pack in
                        LabeledContent(pack.title, value: size(report.packs[pack] ?? 0))
                    }
                }
                Section {
                    LabeledContent("ACE-Step", value: size(report.music))
                    if report.derived > 0 {
                        LabeledContent(arabic ? "منها نسخ قابلة لإعادة البناء" : "Includes rebuildable models", value: size(report.derived))
                        if cleaning {
                            ProgressView(arabic ? "التحقق من الأصول" : "Verifying originals")
                            Button(arabic ? "إلغاء" : "Cancel") { operation?.cancel() }
                        } else {
                            Button(arabic ? "إزالة النسخ الإضافية فقط" : "Remove optional compiled copies", role: .destructive) {
                                confirming = true
                            }
                        }
                    }
                } header: { Text(arabic ? "نموذج الموسيقى" : "Music model") }
                footer: {
                    Text(arabic ? "يقرأ مسار CPU + ANE أوزان DiT ومشفّر النص الأصلية مباشرةً. قد تعيد أوضاع أخرى بناء نسخة عند الحاجة." :
                        "CPU + ANE reads original DiT and text encoder weights directly. Other modes may rebuild an optional copy on demand.")
                }
                Section(arabic ? "ملفات التطبيق" : "App files") {
                    LabeledContent(arabic ? "مشاريع الدبلجة" : "Dubbing projects", value: size(report.projects))
                    LabeledContent(arabic ? "المستندات والتسجيلات" : "Documents and recordings", value: size(report.documents))
                    LabeledContent(arabic ? "نماذج الصوت وبيانات أخرى" : "Voice models and other data", value: size(report.other))
                    LabeledContent(arabic ? "ذاكرة التخزين المؤقت" : "Library caches", value: size(report.caches))
                    LabeledContent(arabic ? "ملفات مؤقتة" : "Temporary files", value: size(report.temporary))
                }
                Section {
                    LabeledContent(arabic ? "نتائج الموسيقى المحفوظة" : "Render cache", value: size(report.renders))
                    Picker(arabic ? "حد التخزين" : "Storage limit", selection: $limit) {
                        Text(arabic ? "إيقاف التخزين الجديد" : "No new cache").tag(-1)
                        Text("512 MiB").tag(1)
                        ForEach([2,4,8,16], id: \.self) { Text("\($0) GiB").tag($0) }
                        Text(arabic ? "حسب المساحة المتاحة" : "Available space").tag(0)
                    }
                } footer: {
                    Text(arabic ? "خفض الحد لا يمسح ملفاتك. يمكن مسح النتائج يدويًا من استوديو الموسيقى." :
                        "Lowering the limit keeps existing files. Clear cached renders in Music Studio.")
                }
            } else if error == nil { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle(arabic ? "مساحة التخزين" : "Storage")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { if !cleaning { await refresh() } }
        .onDisappear { operation?.cancel() }
        .confirmationDialog(arabic ? "إزالة نسخ DiT ومشفّر النص الإضافية؟" : "Remove derived DiT and text encoder copies?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button(arabic ? "تحقق وأزل النسخ الإضافية" : "Verify and remove copies", role: .destructive) { clean() }
        } message: {
            Text(arabic ? "سيتم التحقق من بصمات الملفات الأصلية أولًا. ستبقى الأوزان والمشاريع والتسجيلات محفوظة." :
                "Original files are verified first. Your weights, projects and recordings stay in place.")
        }
    }
}

private struct ModelMemorySection: View {
    let arabic: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            if phase == .active {
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    VStack(spacing: 12) {
                        if let reading = StudioMemoryReading.current() {
                            LabeledContent(arabic ? "بصمة التطبيق" : "App footprint",
                                           value: Int64(reading.footprint.bytes).formatted(.byteCount(style: .memory)))
                            LabeledContent(arabic ? "الذاكرة المقيمة" : "Resident memory",
                                           value: Int64(reading.resident).formatted(.byteCount(style: .memory)))
                        }
                        let count = DubNeural.retainedCount + LocalModelStore.idleCount
                        LabeledContent(arabic ? "مكوّنات جاهزة لإعادة الاستخدام" : "Reusable model components",
                                       value: count.formatted())
                    }
                    .monospacedDigit()
                }
            }
        } header: {
            Text(arabic ? "ذاكرة التطبيق" : "App memory")
        } footer: {
            Text(arabic ? "تشمل الذاكرة المقيمة صفحات الملفات المحمّلة في RAM. يتحكّم iOS في بقائها. لا تجمع الرقمين. عند إنهاء التطبيق تتحرّر ذاكرته." :
                "Resident memory includes mapped pages in RAM. iOS controls their lifetime. The figures overlap. Terminating the app releases its memory.")
        }
    }
}

private struct ModelStorageHistory: View {
    let arabic: Bool
    @State private var entries: [ModelStorageTrace.Entry] = []
    @State private var paused: [String] = []

    private func refresh() {
        entries = ModelStorageTrace.shared.entries
        paused = ModelStorageTrace.shared.paused
    }

    private func title(_ stage: String) -> String {
        guard arabic else { return stage }
        switch stage {
        case "Speech": return "التفريغ الصوتي"
        case "Voice conversion": return "تحويل الصوت"
        case "Apple Translation": return "ترجمة Apple"
        case "Apple Intelligence": return "ذكاء Apple"
        case "Restore punctuation": return "ضبط علامات الترقيم"
        case "Proofread both texts": return "تدقيق النصّين"
        case "Verify difficult speech": return "مراجعة المقاطع الصعبة"
        case "Node Studio": return "تشغيل العقد"
        case "MOV": return "تصدير الفيديو"
        default: return stage.replacingOccurrences(of: " · Compile", with: " · ترجمة النموذج")
        }
    }

    private func name(_ area: ModelStorageTrace.Area) -> String {
        switch area {
        case .speech: arabic ? "نماذج الدبلجة" : "Speech models"
        case .music: "ACE-Step"
        case .cache: arabic ? "ذاكرة التخزين المؤقت" : "Caches"
        case .temporary: arabic ? "ملفات مؤقتة" : "Temporary files"
        case .projects: arabic ? "مشاريع الدبلجة" : "Dubbing projects"
        case .renders: arabic ? "نتائج الموسيقى" : "Render cache"
        case .other: arabic ? "نماذج الصوت ودعم التطبيق" : "Voice models and other support files"
        }
    }

    private func state(_ outcome: ModelStorageTrace.Outcome) -> String {
        switch outcome {
        case .reused: arabic ? "إعادة استخدام من RAM" : "Reused from RAM"
        case .completed: arabic ? "اكتمل" : "Completed"
        case .cancelled: arabic ? "أُلغي" : "Cancelled"
        case .blocked: arabic ? "توقف قبل الفتح" : "Stopped before opening"
        case .failed: arabic ? "فشل" : "Failed"
        }
    }

    private func size(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return value.formatted(.byteCount(style: .file))
    }
    private func difference(_ value: Int64?) -> String {
        guard let value else { return "—" }
        if value == 0 { return "0 B" }
        return (value > 0 ? "+" : "−") + size(abs(value))
    }

    @ViewBuilder private func row(_ entry: ModelStorageTrace.Entry) -> some View {
        let label = VStack(alignment: .leading, spacing: 5) {
            Text(title(entry.stage)).font(.subheadline.weight(.medium))
            HStack {
                Text(entry.date, format: .dateTime.hour().minute().second())
                Text(state(entry.outcome))
            }.font(.caption).foregroundStyle(.secondary)
        }
        if let a = entry.before, let b = entry.after {
            let delta = a.total.flatMap { first in b.total.map { $0 - first } }
            DisclosureGroup {
                LabeledContent(arabic ? "قبل" : "Before", value: size(a.total))
                LabeledContent(arabic ? "بعد" : "After", value: size(b.total))
                ForEach(ModelStorageTrace.Area.allCases, id: \.rawValue) { area in
                    LabeledContent(name(area), value: difference(b.change(from: a, in: area)))
                }
                if let old = a.free, let new = b.free {
                    LabeledContent(arabic ? "فارغ قبل العملية" : "Free before", value: size(old))
                    LabeledContent(arabic ? "فارغ بعد العملية" : "Free after", value: size(new))
                    LabeledContent(arabic ? "تغيّر المساحة الحرة للجهاز" : "Change in device free space",
                                   value: difference(new - old))
                }
            } label: {
                HStack {
                    label
                    Spacer()
                    Text(difference(delta))
                        .foregroundStyle((delta ?? 0) >= ModelStorageTrace.threshold ? Color.orange : Color.primary)
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
        } else {
            HStack { label; Spacer(); Image(systemName: "memorychip").foregroundStyle(.tint) }
        }
    }

    var body: some View {
        List {
            if !paused.isEmpty {
                Section {
                    ForEach(paused, id: \.self) { stage in
                        VStack(alignment: .leading) {
                            Text(title(stage))
                            Button(arabic ? "السماح بمحاولة أخرى" : "Allow another attempt") {
                                ModelStorageTrace.shared.resume(stage)
                                refresh()
                            }
                        }
                    }
                } header: { Text(arabic ? "حماية التخزين" : "Storage protection") }
                footer: {
                    Text(arabic ? "أوقفنا الفتح من القرص بعد زيادة بمقدار 512 MiB أو أكثر رافقت فشل التحميل أو تراكمت مرتين أو تكرّرت ثلاث مرات حتى بعد تفريغ الذاكرة المؤقتة. لم تُحذَف ملفاتك." :
                        "Cold loading paused after a cache increase of at least 512 MiB during a failed load, two cumulative increases or three rebuilds of that size. All files are preserved.")
                }
            }
            Section {
                if entries.isEmpty {
                    Text(arabic ? "شغّل نموذجًا ثم ارجع هنا لمقارنة المساحة." : "Run a model and return to compare storage.")
                        .foregroundStyle(.secondary)
                }
                ForEach(entries.filter { !$0.summary }) { entry in row(entry) }
                let summaries = entries.filter { $0.summary }
                if !summaries.isEmpty {
                    DisclosureGroup(arabic ? "ملخّصات متداخلة" : "Overlapping job totals") {
                        ForEach(summaries) { entry in row(entry) }
                    }
                }
            } header: { Text(arabic ? "الجلسة الحالية" : "Current session") }
            footer: {
                Text(arabic ? "يعرض كل سطر تغيّر حجم المجلدات المقاسة أثناء العملية. قد تتداخل المراحل، فلا تجمع الأرقام. تتأثر المساحة الحرة بتطبيقات أخرى أيضًا. هذه القياسات لا تحصي الكتابة الفعلية على شريحة التخزين." :
                    "Each row measures changes in the listed folders during an operation. Overlapping rows cannot be added. Other apps affect device free space. These values do not measure flash writes.")
            }
        }
        .font(.footnote.monospacedDigit())
        .navigationTitle(arabic ? "نشاط التخزين" : "Storage activity")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .refreshable { refresh() }
    }
}
