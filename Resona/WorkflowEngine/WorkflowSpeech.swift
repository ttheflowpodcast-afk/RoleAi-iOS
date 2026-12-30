@preconcurrency import AVFoundation
import Translation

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
        let total = project.duration
        let cues = try await DubSpeech().transcribe(project) { _, fraction in
            // Never copy the transcript to the activity or log.
            report(DubCue.timestamp(Int(fraction * Double(total))))
        }
        project.peaks = []
        project.cues = cues
        return project
    }

    static func translate(_ input: DubProject, to target: String,
                          report: @Sendable (String) -> Void) async throws -> DubProject {
        let source = Locale.Language(identifier: input.source)
        let destination = Locale.Language(identifier: target)
        guard await LanguageAvailability().status(from: source, to: destination) == .installed else {
            throw Issue("Check this language pair in AI models · تحقّق من حزم اللغتين في نماذج الذكاء الاصطناعي")
        }
        let session = TranslationSession(installedSource: source, target: destination)
        var output = input
        output.target = target
        var cursor = 0
        while cursor < input.cues.count {
            try DubLimits.check()
            let batch = cursor..<min(cursor + DubLimits.batch, input.cues.count)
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
            cursor = batch.upperBound
            report("\(cursor)/\(input.cues.count)")
        }
        return output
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
