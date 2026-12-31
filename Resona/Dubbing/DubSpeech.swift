@preconcurrency import AVFoundation
import Speech

protocol DubRecognizer: Sendable {
    func transcribe(_ project: DubProject, update: @escaping DubReport) async throws -> [DubCue]
}

struct DubSpeech: DubRecognizer {
    #if compiler(>=6.2)
    @concurrent
    #endif
    func transcribe(_ project: DubProject, update: @escaping DubReport) async throws -> [DubCue] {
        try await DubRun<[DubCue]>.perform(report: update) { report in
            try await DubDownloads.shared.acquire()
            do {
                try Task.checkCancellation()
                let lines = try await recognize(project, update: report)
                await DubDownloads.shared.release()
                return lines
            } catch {
                await DubDownloads.shared.release()
                throw error
            }
        }
    }

    private func recognize(_ project: DubProject, update: @escaping DubReport) async throws -> [DubCue] {
        update(DubUpdate("PCM · 16 kHz"))
        try DubLimits.check()
        let input = try AVAudioFile(forReading: project.analysis)
        guard input.length > 0, project.duration > 0, input.processingFormat.sampleRate == 16000,
              input.processingFormat.channelCount == 1 else { throw Issue("Check input audio · تحقق من ملف الصوت") }
        let mode = try (DubRecognition(rawValue: project.recognition ?? "") ?? .automatic)
            .resolve(whisper: DubPack.whisper.installed, omni: DubPack.omni.installed, locale: project.source, qwen: DubPack.qwen.installed)
        let clean = project.denoise == true && DubAnalysis.canClean
        let group = project.groupSpeakers == true && DubAnalysis.canGroup
        let cleaned = project.folder.appendingPathComponent("Clean.caf")
        if clean && !FileManager.default.fileExists(atPath: cleaned.path) {
            let temp = project.folder.appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: temp) }
            update(DubUpdate("GTCRN", loading: true))
            try DubAnalysis.clean(project.analysis, to: temp) { update(DubUpdate("GTCRN", $0)) }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temp, to: cleaned)
        }
        let audio = clean ? cleaned : project.analysis
        let locale = Locale(identifier: project.source)
        let lines: [DubCue]
        if mode == .apple { update(DubUpdate("Apple Speech · " + project.source, loading: true)) }
        if mode != .apple {
            lines = try await DubLocalSpeech(project: project, audio: audio, update: update).run(mode)
        } else if SpeechTranscriber.isAvailable, let language = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let module = SpeechTranscriber(locale: language, transcriptionOptions: [],
                reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
            lines = try await listen(module, project, audio, update, text: { $0.text })
        } else if let language = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let module = DictationTranscriber(locale: language, contentHints: [],
                transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
            lines = try await listen(module, project, audio, update, text: { $0.text })
        } else {
            throw Issue("Speech language unavailable on this device · لغة التفريغ غير متاحة على هذا الجهاز")
        }
        if group {
            return try DubAnalysis.speakers(lines, input: audio) { update(DubUpdate("Speaker · المتحدث", $0)) }
        }
        return lines
    }

    // Reuse the validated local Silero weights when installed. Bound working PCM to 32 s.
    private func speechActivity(_ url: URL, update: @escaping DubReport) throws -> [Float] {
        guard FileManager.default.fileExists(atPath: Inference.root.appendingPathComponent("SpeechGate.mlmodelc").path),
              let detector = try? SpeechDetector(root: Inference.root) else { return [] }
        let file = try AVAudioFile(forReading: url)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 512000) else { return [] }
        var scores = [Float]()
        while file.framePosition < file.length {
            try DubLimits.check()
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { break }
            let chunk = Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
            let end = file.framePosition
            let count = Int64(buffer.frameLength)
            let total = Double(max(1, file.length))
            let result = try detector.analyze(chunk) { percent in
                if percent.isMultiple(of: 10) {
                    update(DubUpdate("Silero · VAD", (Double(end - count) + Double(count) * Double(percent) / 100) / total))
                }
            }
            scores += result.isEmpty ? Array(repeating: 0, count: (chunk.count + 511) / 512) : result
        }
        return scores
    }

    private func listen<M: SpeechModule>(_ module: M, _ project: DubProject, _ audio: URL,
        _ update: @escaping DubReport,
        text: (M.Result) -> AttributedString) async throws -> [DubCue] {
        let modules: [any SpeechModule] = [module]
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            update(DubUpdate("Apple Speech · حزمة اللغة", loading: true))
            let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { progress, _ in
                if !progress.isIndeterminate { update(DubUpdate("Apple Speech · حزمة اللغة", progress.fractionCompleted)) }
            }
            defer { observation.invalidate() }
            try await withTaskCancellationHandler {
                try await request.downloadAndInstall()
            } onCancel: { request.progress.cancel() }
        }
        try DubLimits.check()
        let gate = try speechActivity(audio, update: update)
        update(DubUpdate("Apple Speech · " + project.source))
        let analyzer = SpeechAnalyzer(modules: modules)
        return try await withTaskCancellationHandler {
            do {
                try await analyzer.start(inputAudioFile: AVAudioFile(forReading: audio), finishAfterFile: true)
                var cues: [DubCue] = []
                for try await item in module.results {
                    try DubLimits.check()
                    let range = item.range
                    guard range.isValid, range.start.seconds.isFinite, range.end.seconds.isFinite else { continue }
                    let value = text(item)
                    let phrase = String(value.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let a = max(0, Int(range.start.seconds * 1000))
                    let b = min(project.duration, Int(range.end.seconds * 1000))
                    guard !phrase.isEmpty, project.hasSignal(from: a, to: b) else { continue }
                    if !gate.isEmpty, a / 32 < gate.count {
                        let span = gate[(a / 32)..<min(gate.count, (b + 31) / 32)]
                        if span.allSatisfy({ $0 > 0.024 }) { continue }
                    }
                    update(DubUpdate("Apple Speech", min(1, Double(b) / Double(project.duration)), preview: phrase))
                    guard item.isFinal else { continue }
                    var words = [DubWord]()
                    for run in value.runs {
                        guard let time = run.audioTimeRange, time.start.seconds.isFinite, time.end.seconds.isFinite else { continue }
                        let part = String(value[run.range].characters)
                        let first = max(a, Int(time.start.seconds * 1000))
                        let last = min(b, Int(time.end.seconds * 1000))
                        if last > first { words.append(DubWord(text: part, start: first, end: last)) }
                    }
                    cues.append(DubCue(start: a, end: b, source: phrase, words: words))
                }
                try Task.checkCancellation()
                guard !cues.isEmpty else { throw Issue("No speech detected · لم يتم رصد كلام") }
                return cues
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
