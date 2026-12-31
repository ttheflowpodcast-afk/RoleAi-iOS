import SwiftUI
import AVFoundation
@preconcurrency import Translation
import CoreML

@MainActor @Observable
final class Desk {
    enum TaskType { case importing, speech, translating, dubbing, preview, saving, install, plan }
    var sessions = [Session]()
    var project: Session?
    var error: String?
    var status = ""
    var fraction: Double?
    var job: TaskType?
    var result: URL?
    var catalogBytes: Int64 = 0
    var stored: Int64 = 0
    var installed = false
    var plan = ""
    var resident = 0
    var translation: TranslationSession.Configuration?
    var stopping = false
    private var generation = UUID()
    private var worker: Task<Void,Never>?
    private var currentTranslation: TranslationSession?
    private var player: AVAudioPlayer?
    private let studio = MovieMaker()
    private let library = Library.shared
    var busy: Bool { job != nil }
    var press = 0

    func refresh() async {
        do {
            sessions = try await library.sessions()
            let state = try await ModelVault.shared.status()
            catalogBytes = state.total
            stored = state.stored
            installed = state.ready
            resident = await library.handles()
        } catch { self.error = error.localizedDescription }
    }

    private func report(_ ticket: UUID) -> ProgressSink {
        { [weak self] label, progress in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.busy, !self.stopping else { return }
                self.status = label
                self.fraction = progress
            }
        }
    }

    func cancel() {
        guard busy else { return }
        player?.stop()
        stopping = true
        worker?.cancel()
        if job == .translating {
            currentTranslation?.cancel()
            if currentTranslation == nil { finish(generation) }
        }
    }

    func stopPreview() { player?.stop() }

    private func finish(_ ticket: UUID) {
        guard ticket == generation else { return }
        generation = UUID()
        stopping = false
        translation = nil
        currentTranslation = nil
        status = ""
        job = nil
        worker = nil
        fraction = nil
        Task { await refresh() }
    }

    private func begin(_ action: TaskType, _ label: String, operation: @escaping @MainActor (@escaping ProgressSink) async throws -> Void) {
        guard !busy else { return }
        player?.stop()
        let id = UUID()
        job = action
        generation = id
        status = label
        fraction = nil
        worker = Task {
            defer { finish(id) }
            do {
                try Task.checkCancellation()
                try await operation(report(id))
                try Task.checkCancellation()
                press += 1
            } catch {
                if !Task.isCancelled && !stopping { self.error = error.localizedDescription }
            }
        }
    }

    func install() {
        begin(.install,copyText("Checking files","التحقق من الملفات")) { [self] sink in
            await library.clearMemory()
            try await ModelVault.shared.install(sink)
        }
    }
    func removeModels() {
        begin(.install,copyText("Removing model","حذف النموذج")) { [self] _ in
            await library.clearMemory()
            try await ModelVault.shared.remove()
            plan = ""
        }
    }

    func inspectPlan() {
        begin(.plan,copyText("Inspecting Core ML plan","فحص خطة التشغيل")) { [self] sink in
            plan = try await DeviceAudit.read(sink)
        }
    }

    func create(_ file: URL, source: String, target: String) {
        begin(.importing,copyText("Importing","الاستيراد")) { [self] sink in
            let value = try await library.importMedia(file,from:source,to:target,progress:sink)
            project = value
            result = nil
        }
    }
    func remove(_ value: Session) {
        begin(.saving,copyText("Deleting","الحذف")) { [self] _ in try await library.delete(value) }
    }
    func save(_ next: Session) {
        begin(.saving,copyText("Saving","الحفظ")) { [self] _ in
            try await library.save(next)
            if project?.id == next.id { project = next }
            result = nil
        }
    }
    func recognize() {
        guard let item = project else { return }
        begin(.speech,copyText("Preparing speech","تجهيز الصوت")) { [self] sink in
            let ticket = generation
            let done = try await library.transcribe(item,progress:sink) { [weak self] saved in
                Task { @MainActor in
                    if let self, self.generation == ticket { self.project = saved }
                }
            }
            project = done
        }
    }
    func play(_ row: Line) {
        guard let item = project else { return }
        begin(.preview,copyText("Preparing voice","تجهيز الصوت")) { [self] _ in
            let url = try await studio.take(row,in:item)
            try Task.checkCancellation()
            player = try AVAudioPlayer(contentsOf:url)
            player?.play()
        }
    }
    func export(_ bed: Bool) {
        guard let item = project else { return }
        begin(.dubbing,copyText("Preparing voices","تجهيز الأصوات")) { [self] sink in
            result = try await studio.render(item,bed:bed,progress:sink)
        }
    }
    func captions(_ both: Bool) {
        guard let item = project else { return }
        begin(.saving,"SRT") { [self] _ in result = try await studio.subtitles(item,bilingual:both) }
    }

    func translate(high: Bool) {
        guard let project, project.complete, !busy else { return }
        let source = Locale.Language(identifier:project.source)
        let target = Locale.Language(identifier:project.target)
        generation = UUID()
        let ticket = generation
        job = .translating
        status = copyText("Checking language support","فحص دعم اللغتين")
        worker = Task {
            if #available(iOS 26.4,*), high {
                let supported = await LanguageAvailability(preferredStrategy:.highFidelity).status(from:source,to:target)
                guard !Task.isCancelled, ticket == generation else { return }
                if supported == .unsupported {
                    error = copyText("High fidelity is unavailable for these languages. Select standard translation.","الترجمة عالية الدقة غير متاحة لهذه اللغتين. اختر الترجمة العادية.")
                    finish(ticket)
                    return
                }
                translation = .init(source:source,target:target,preferredStrategy:.highFidelity)
            } else {
                let supported = await LanguageAvailability().status(from:source,to:target)
                guard !Task.isCancelled, ticket == generation else { return }
                guard supported != .unsupported else {
                    error = copyText("Apple Translation does not support this pair.","لا تدعم ترجمة Apple هاتين اللغتين.")
                    finish(ticket)
                    return
                }
                translation = .init(source:source,target:target)
            }
        }
    }

    nonisolated private static func requests(_ lines: [Line]) -> sending [TranslationSession.Request] {
        lines.map { TranslationSession.Request(sourceText:$0.original,clientIdentifier:$0.id.uuidString) }
    }
    func translate(with session: TranslationSession) async {
        guard job == .translating, currentTranslation == nil, var item = project else { return }
        let ticket = generation
        currentTranslation = session
        defer { finish(ticket) }
        do {
            status = copyText("Preparing translation","تجهيز الترجمة")
            try await session.prepareTranslation()
            let missing = item.lines.filter { $0.translated.isEmpty }
            for start in stride(from:0,to:missing.count,by:12) {
                guard !stopping, !Task.isCancelled, generation == ticket else { return }
                let rows = Array(missing[start..<min(start+12,missing.count)])
                status = copyText("Translation","الترجمة")+" · \(start+1)/\(missing.count)"
                fraction = Double(start)/Double(missing.count)
                let answers = try await session.translations(from:Self.requests(rows))
                guard !stopping, !Task.isCancelled, generation == ticket else { return }
                var mapped = [UUID:String]()
                for answer in answers {
                    guard let id = UUID(uuidString:answer.clientIdentifier ?? ""), mapped[id] == nil else { throw Problem("Translation identifiers") }
                    mapped[id] = answer.targetText
                }
                try item.apply(mapped,expected:Set(rows.map(\.id)))
                try await library.save(item)
                project = item
                result = nil
            }
            press += 1
        } catch {
            if !Task.isCancelled && !stopping { self.error = error.localizedDescription }
        }
    }
}

enum DeviceAudit {
    #if compiler(>=6.2)
    @concurrent
    #endif
    static func read(_ progress: ProgressSink) async throws -> String {
        let names = ["Ear0","Memory0","Word0","Lexicon"]
        var summary = [String]()
        for (i,name) in names.enumerated() {
            try Whisper.check()
            guard ModelVault.free(ModelVault.root) > 1_500_000_000 else { throw Problem(copyText("Insufficient free storage","المساحة غير كافية")) }
            progress(name,Double(i)/Double(names.count))
            let url = ModelVault.root.appendingPathComponent(name+".mlmodelc")
            let plan = try await MLComputePlan.load(contentsOf:url,configuration:Whisper.configuration())
            guard case .program(let program) = plan.modelStructure else { continue }
            var preferred = 0, supported = 0, known = 0
            for f in program.functions.values {
                for op in f.block.operations {
                    guard let usage = plan.deviceUsage(for:op) else { continue }
                    known += 1
                    if case .neuralEngine = usage.preferred { preferred += 1 }
                    if usage.supported.contains(where:{ if case .neuralEngine = $0 { return true }; return false }) { supported += 1 }
                }
            }
            summary.append("\(name)   \(preferred) / \(supported) / \(known)")
        }
        return summary.joined(separator:"\n")
    }
}
