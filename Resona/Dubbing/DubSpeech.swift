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
            let start = ModelStorageTrace.shared.snapshot()
            var completed = false
            defer { ModelStorageTrace.shared.finishJob("Speech", from: start, completed: completed) }
            do {
                try Task.checkCancellation()
                let lines = try await recognize(project, update: report)
                await DubDownloads.shared.release()
                completed = true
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
        if mode == .apple { DubNeural.releaseIfNeeded() }
        else if let pending = DubModelGate.shared.current {
            update(DubUpdate("Finishing previous load · " + pending, loading: true))
            try await DubModelGate.shared.waitUntilIdle(limit: .seconds(12))
        }
        guard project.hasSignal(from: 0, to: project.duration) else {
            throw Issue("No audible signal in the analysis track · تحقّق من مستوى صوت المسار الأصلي")
        }
        var clean = project.denoise == true && DubAnalysis.canClean
        let group = project.groupSpeakers == true && DubAnalysis.canGroup
        let cleaned = project.folder.appendingPathComponent("Clean.caf")
        if clean && !FileManager.default.fileExists(atPath: cleaned.path) {
            let temp = project.folder.appendingPathComponent(UUID().uuidString + ".caf")
            defer { try? FileManager.default.removeItem(at: temp) }
            update(DubUpdate("GTCRN", loading: true))
            do {
                try await DubAnalysis.clean(project.analysis, to: temp) { update(DubUpdate("GTCRN", $0)) }
                try Task.checkCancellation()
                try FileManager.default.moveItem(at: temp, to: cleaned)
            } catch is DubLoadError {
                try DubLimits.check()
                clean = false
                update(DubUpdate("GTCRN · Using original audio · استخدام الصوت الأصلي"))
            }
        }
        let audio = clean ? cleaned : project.analysis
        let lines: [DubCue]
        if mode == .apple {
            lines = try await apple(project, audio: audio, update: update)
        } else {
            do {
                lines = try await DubLocalSpeech(project: project, audio: audio, update: update).run(mode)
            } catch let error as DubLoadError {
                try DubLimits.check()
                if case .busy = error { throw error }
                lines = try await recover(from: error, mode: mode, project: project, audio: audio, update: update)
            }
        }
        if group {
            update(DubUpdate("Speaker · المتحدث", loading: true))
            do {
                return try await DubAnalysis.speakers(lines, input: audio) { update(DubUpdate("Speaker · المتحدث", $0)) }
            } catch is DubLoadError {
                try DubLimits.check()
                update(DubUpdate("Speaker · Review unavailable · تعذّرت المراجعة"))
                var ungrouped = lines
                for index in ungrouped.indices { ungrouped[index].speaker = "?" }
                return ungrouped
            }
        }
        return lines
    }

    private func recover(from original: DubLoadError, mode: DubRecognition, project: DubProject, audio: URL,
                         update: @escaping DubReport) async throws -> [DubCue] {
        let options = DubLoadPolicy.alternatives(primary: mode, omni: DubPack.omni.installed,
                                                  occupied: DubModelGate.shared.current != nil)
        var last: Error = original
        var lastEngine = ""
        for alternative in options {
            try DubLimits.check()
            let title = alternative.rawValue
            lastEngine = title
            update(DubUpdate("Recovery · " + title, loading: true))
            do {
                var recovered: [DubCue]
                if alternative == .omni {
                    recovered = try await DubLocalSpeech(project: project, audio: audio, update: update).run(.omni)
                } else {
                    recovered = try await apple(project, audio: audio, allowDownload: false, update: update)
                }
                try Task.checkCancellation()
                for index in recovered.indices { recovered[index].recoveryEngine = title }
                return recovered
            } catch is CancellationError { throw CancellationError() }
            catch { last = error }
        }
        try Task.checkCancellation()
        throw Issue(original.localizedDescription + "\n" + lastEngine + " · " + last.localizedDescription)
    }

    private func apple(_ project: DubProject, audio: URL, allowDownload: Bool = true, update: @escaping DubReport) async throws -> [DubCue] {
        var identifiers = [project.source]
        if DubRecognition.language(project.source) == "ar", project.source != "ar-SA" { identifiers.append("ar-SA") }
        for code in identifiers {
            try Task.checkCancellation()
            let locale = Locale(identifier: code)
            update(DubUpdate("Apple Speech · " + code, loading: true))
            if SpeechTranscriber.isAvailable, let language = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                let module = SpeechTranscriber(locale: language, transcriptionOptions: [],
                    reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
                return try await listen(module, project, audio, update, allowDownload: allowDownload, text: { $0.text })
            }
            if let language = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
                let module = DictationTranscriber(locale: language, contentHints: [],
                    transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange])
                return try await listen(module, project, audio, update, allowDownload: allowDownload, text: { $0.text })
            }
        }
        throw Issue("Speech language unavailable on this device · لغة التفريغ غير متاحة على هذا الجهاز")
    }

    // Reuse the validated local Silero weights when installed. Bound working PCM to 32 s.
    private func speechActivity(_ url: URL, update: @escaping DubReport) async throws -> [Float] {
        guard DubModelGate.shared.current == nil,
              FileManager.default.fileExists(atPath: Inference.root.appendingPathComponent("SpeechGate.mlmodelc").path) else { return [] }
        update(DubUpdate("Silero · VAD · CPU", loading: true))
        guard let detector = try? await DubAnalysis.detector() else {
            try Task.checkCancellation()
            return []
        }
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
        _ update: @escaping DubReport, allowDownload: Bool,
        text: (M.Result) -> AttributedString) async throws -> [DubCue] {
        let modules: [any SpeechModule] = [module]
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            guard allowDownload else {
                throw Issue("Select Apple Speech to install the language · اختر تفريغ Apple لتنزيل حزمة اللغة")
            }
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
        // A previous Core ML load can outlive its waiter. In that case use
        // the existing RMS gate without opening another Core ML detector.
        let gate = try await speechActivity(audio, update: update)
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
