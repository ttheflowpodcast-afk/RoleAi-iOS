@preconcurrency import AVFoundation
import Translation
import FoundationModels

/// Only a timed transcript crosses graph edges. PCM and synthesized clips stay private to one stage.
enum WorkflowSpeech {
    static func transcribe(_ url: URL, node: WorkflowNode,
                           report: @escaping @Sendable (String) -> Void) async throws -> DubProject {
        let asset = AVURLAsset(url: url)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0, seconds <= 300,
              let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw Issue("Audio nodes · 5 min maximum · حدّ عقد الصوت خمس دقائق")
        }
        var project = DubProject()
        project.duration = Int((seconds * 1000).rounded())
        project.source = node.text("Speech language")
        project.recognition = node.text("Recognition")
        try await DubStore().prepare(project)
        defer { try? FileManager.default.removeItem(at: project.folder) }
        let sink = try DubPCMWriter(url: project.analysis)
        try DubPCM.read(asset, track: track, rate: 16000, duration: seconds) { try sink.append($0, at: $1) }
        project.peaks = try sink.finish()
        let cues = try await DubSpeech().transcribe(project) { event in
            // Never copy the transcript to the activity or log.
            report(event.label)
        }
        project.peaks = []
        project.cues = cues
        return project
    }

    static func translate(_ input: DubProject, to target: String, contextual: Bool,
                          report: @Sendable (String) -> Void) async throws -> DubProject {
        let stage = contextual ? "Apple Intelligence" : "Apple Translation"
        report(stage)
        let needed = input.cues.indices.filter { input.target != target || input.cues[$0].translation.isEmpty }
        if needed.isEmpty { return input }
        let trace = ModelStorageTrace.shared
        let before = trace.snapshot()
        var completed = false
        defer { trace.finishJob(stage, from: before, completed: completed) }
        var output = input
        if input.target != target {
            output.target = target
            for key in Array(output.voices.keys) { output.voices[key]?.identifier = "" }
            for i in output.cues.indices {
                output.cues[i].original = nil
                output.cues[i].proofTranslation = nil
            }
        }
        if contextual {
            guard DubLocalInterpreter.available, SystemLanguageModel.default.supportsLocale(Locale(identifier: input.source)),
                  SystemLanguageModel.default.supportsLocale(Locale(identifier: target)) else {
                throw Issue("Apple Intelligence is unavailable for this pair · ذكاء Apple غير متاح لهاتين اللغتين")
            }
            let interpreter = DubLocalInterpreter()
            for (index, i) in needed.enumerated() {
                try DubLimits.check()
                let before = i > 0 ? input.cues[i-1].source : ""
                let after = i+1 < input.cues.count ? input.cues[i+1].source : ""
                let text = try await interpreter.translate(input.cues[i], before: before, after: after, from: input.source, to: target)
                guard !text.isEmpty else { throw Issue("Incomplete translation · ترجمة غير مكتملة") }
                output.cues[i].translation = text
                report("\(index+1)/\(needed.count)")
            }
            completed = true
            return output
        }
        let source = Locale.Language(identifier: input.source)
        let destination = Locale.Language(identifier: target)
        guard await LanguageAvailability().status(from: source, to: destination) == .installed else {
            throw Issue("Check this language pair in AI models · تحقّق من حزم اللغتين في نماذج الذكاء الاصطناعي")
        }
        let session = TranslationSession(installedSource: source, target: destination)
        var cursor = 0
        while cursor < needed.count {
            try DubLimits.check()
            let end = min(cursor + DubLimits.batch, needed.count)
            let batch = needed[cursor..<end]
            let answers = try await session.translations(from: batch.map {
                TranslationSession.Request(sourceText: input.cues[$0].source, clientIdentifier: String($0))
            })
            var missing = Set(batch)
            for answer in answers {
                guard let i = Int(answer.clientIdentifier ?? ""), missing.remove(i) != nil,
                      !answer.targetText.isEmpty else { throw Issue("Translation · الترجمة") }
                output.cues[i].translation = answer.targetText
            }
            guard missing.isEmpty else { throw Issue("Incomplete translation · ترجمة غير مكتملة") }
            cursor = end
            report("\(cursor)/\(needed.count)")
        }
        completed = true
        return output
    }

    static func movie(_ project: DubProject, mix: String, assets: WorkflowAssets, to url: URL,
                      report: @escaping @Sendable (String) -> Void) async throws -> URL {
        guard project.movie != nil else { throw Issue("Attach a video · أرفق فيديو") }
        let mode: DubOutput
        switch mix {
        case "Voice only": mode = .voice
        case "Duck original": mode = .mix
        case "Two audio tracks": mode = .alternate
        case "Burn subtitles": mode = .subtitles
        case "Background stem":
            guard project.backgroundTrack != nil else { throw Issue("Add background stem · أضف مسار خلفية") }
            mode = .backing
        default: throw Issue("Video mix")
        }
        var takes = [DubTake]()
        if mode != .subtitles {
            let voices = DubVoices()
            for line in project.ordered {
                try DubLimits.check()
                takes.append(try await voices.render(line, project: project, assets: assets))
                report("\(takes.count)/\(project.cues.count)")
            }
        }
        let gate = DubProgressGate()
        return try await DubExport.movie(project, takes: takes, mode: mode, destination: url) { value in
            if gate.accept(value) { report("MOV · " + String(Int(100 * value)) + "%") }
        }
    }

    static func render(_ speech: DubProject, assets: WorkflowAssets, to url: URL,
                       report: @Sendable (String) -> Void) async throws {
        var project = speech
        project.id = UUID()
        try await DubStore().prepare(project)
        defer { try? FileManager.default.removeItem(at: project.folder) }
        let voices = DubVoices()
        guard (1...300000).contains(project.duration),
              let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let samples = buffer.floatChannelData?[0] else { throw Issue("Dialogue PCM") }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        defer { file.close() }
        func silence(to end: Int) throws {
            while file.framePosition < end {
                try Task.checkCancellation()
                let n = min(Int(buffer.frameCapacity), end - Int(file.framePosition))
                samples.update(repeating: 0, count: n)
                buffer.frameLength = AVAudioFrameCount(n)
                try file.write(from: buffer)
            }
        }
        for (index, cue) in project.ordered.enumerated() {
            try DubLimits.check()
            let take = try await voices.render(cue, project: project, assets: assets)
            let clip = try AVAudioFile(forReading: take.url)
            guard take.start * 48 >= file.framePosition else { throw Issue("Overlapping dialogue · تداخل الجمل") }
            try silence(to: take.start * 48)
            while clip.framePosition < clip.length {
                try Task.checkCancellation()
                try clip.read(into: buffer)
                guard buffer.frameLength > 0 else { throw Issue("Dialogue PCM") }
                try file.write(from: buffer)
            }
            report("\(index + 1)/\(project.cues.count)")
        }
        try silence(to: project.duration * 48)
    }
}
