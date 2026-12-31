import SwiftUI

private struct StorageReport: Sendable {
    var free: Int64?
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
            if let report {
                if let free = report.free {
                    Section {
                        LabeledContent(arabic ? "المتاح على الجهاز" : "Free on device", value: size(free))
                            .font(.headline.monospacedDigit())
                    } footer: {
                        Text(arabic ? "المساحات تقديرية وقد تتشارك بعض الملفات المساحة نفسها. لا تقيس هذه الأرقام إجمالي الكتابة على شريحة التخزين." :
                            "These estimates can include shared blocks. They do not measure lifetime writes to flash storage.")
                    }
                }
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
