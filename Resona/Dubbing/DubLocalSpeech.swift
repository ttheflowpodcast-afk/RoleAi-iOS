@preconcurrency import AVFoundation
@preconcurrency import WhisperKit
import Accelerate
import CoreML
import os

struct DubLocalSpeech {
    let project: DubProject
    let audio: URL
    let update: DubReport

    func run(_ mode: DubRecognition) async throws -> [DubCue] {
        try DubLimits.check()
        let pack: DubPack = mode == .omni ? .omni : .whisper
        DubNeural.prepare(pack)
        let required = DubNeural.fullyLoaded(pack) ? 805_306_368 :
            (mode == .omni || DubNeural.hasDecoder ? 1_300_000_000 : 2_150_000_000)
        guard os_proc_available_memory() > required else {
            DubNeural.releaseMemory()
            throw DubLoadError.failed(mode.rawValue, "Insufficient memory · الذاكرة المتاحة غير كافية")
        }
        var rows: [DubCue]
        if mode == .omni {
            rows = try await recognizeOmni()
        } else {
            rows = try await recognizeWhisper()
            if mode == .qwen {
                do { rows = try await secondOpinion(rows) }
                catch is CancellationError { throw CancellationError() }
                catch {
                    try Task.checkCancellation()
                    update(DubUpdate("Qwen3-ASR · Review unavailable · تعذّرت المراجعة"))
                }
            }
            if mode == .review {
                let uncertain = rows.indices.filter { rows[$0].uncertain == true }
                if !uncertain.isEmpty {
                    do { try await review(&rows, indices: uncertain) }
                    catch is CancellationError { throw CancellationError() }
                    catch {
                        try Task.checkCancellation()
                        // Keep the primary transcript and its review flags if the optional pass fails.
                        update(DubUpdate("OmniASR · Review unavailable · تعذّرت المراجعة"))
                    }
                }
            }
        }
        try Task.checkCancellation()
        guard !rows.isEmpty else { throw Issue("No speech detected · لم يتم رصد كلام") }
        return rows
    }

    func secondOpinion(_ rows: [DubCue]) async throws -> [DubCue] {
        guard let language = DubRecognition.qwenLanguage(project.source) else {
            throw Issue("Qwen3-ASR · Unsupported language · اللغة غير مدعومة")
        }
        let flagged = rows.indices.filter { rows[$0].uncertain == true && rows[$0].qwenSuggestion == nil && project.hasSignal(from: rows[$0].start, to: rows[$0].end) }
        guard !flagged.isEmpty else {
            update(DubUpdate("Qwen3-ASR · No flagged audio · لا مقاطع محددة للمراجعة"))
            return rows
        }
        guard DubPack.qwen.installed else { throw Issue("Download Qwen3-ASR · نزّل Qwen3-ASR") }
        let file = try AVAudioFile(forReading: audio)
        DubNeural.prepare(.qwen)
        let model = try await DubQwen { [update] status in update(DubUpdate(status, loading: true)) }
        var result = rows
        for (n, i) in flagged.enumerated() {
            try DubNeural.check()
            let line = rows[i]
            var pieces = [String]()
            var start = max(0, line.start - 100)
            let limit = min(Int(file.length / 16), line.end + 100)
            while start + 25 <= limit {
                var end = min(start + 8000, limit)
                if end < limit {
                    let lo = (end-1700)/50, hi = min(project.peaks.count, end/50)
                    if lo < hi, let quiet = (lo..<hi).min(by: { project.peaks[$0] < project.peaks[$1] }) { end = quiet * 50 }
                }
                let label = "Qwen3-ASR · \(n+1)/\(flagged.count) · \(start / 1000)s"
                update(DubUpdate(label))
                let value = try model.recognize(read(file, start: start, end: end), language: language) { position in
                    update(DubUpdate(label + " · \(position) tokens"))
                }
                guard !value.isEmpty else { pieces = []; break }
                pieces.append(value)
                start = end
            }
            let alt = pieces.joined(separator: ["Chinese","Cantonese","Japanese"].contains(language) ? "" : " ")
            if !alt.isEmpty && alt != line.source { result[i].qwenSuggestion = alt }
            update(DubUpdate("Qwen3-ASR · \(n+1)/\(flagged.count)", Double(n+1) / Double(flagged.count)))
        }
        return result
    }

    private func read(_ file: AVAudioFile, start: Int, end: Int) throws -> [Float] {
        try DubLimits.check()
        guard os_proc_available_memory() > 240_000_000, file.processingFormat.sampleRate == 16000,
              file.processingFormat.channelCount == 1, start >= 0, end > start, end - start <= 30000,
              let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount((end - start) * 16))
        else { throw Issue("Speech · Check PCM or available RAM · تحقّق من الصوت والذاكرة") }
        file.framePosition = AVAudioFramePosition(start * 16)
        try file.read(into: pcm)
        guard let data = pcm.floatChannelData?[0], pcm.frameLength > 0 else { throw Issue("Speech · PCM") }
        return Array(UnsafeBufferPointer(start: data, count: Int(pcm.frameLength)))
    }

    private func recognizeWhisper() async throws -> [DubCue] {
        update(DubUpdate("Whisper Large v3", loading: true))
        let root = DubPack.whisper.root
        let config = WhisperKitConfig(modelFolder: root.path, tokenizerFolder: root,
            computeOptions: ModelComputeOptions(melCompute: .cpuOnly, audioEncoderCompute: DubLoadPolicy.requestANEEncoder ? .cpuAndNeuralEngine : .cpuOnly,
                                                textDecoderCompute: DubLoadPolicy.requestANEDecoder ? .cpuAndNeuralEngine : .cpuOnly),
            verbose: false, prewarm: false, load: false, download: false)
        let kit = try await DubWhisper(config)
        kit.notify = update
        do {
            try Task.checkCancellation()
            do { try await kit.loadModels() }
            catch let pause as ModelStoragePause { throw pause }
            catch let failure as DubLoadError { throw failure }
            catch {
                try DubLimits.check()
                throw DubLoadError.failed("Whisper", error.localizedDescription)
            }
            try DubLimits.check()
            guard kit.tokenizer != nil, kit.modelState == .loaded else {
                throw DubLoadError.failed("Whisper", "Tokenizer")
            }
            let file = try AVAudioFile(forReading: audio)
            let duration = min(project.duration, Int(file.length / 16))
            let options = DecodingOptions(language: DubRecognition.language(project.source),
                temperatureFallbackCount: 3, skipSpecialTokens: true, wordTimestamps: true, concurrentWorkerCount: 1)
            var cues = [DubCue]()
            for cursor in stride(from: 0, to: duration, by: 26000) {
                try DubLimits.check()
                let region = cursor..<min(duration, cursor + 26000)
                let start = max(0, cursor - 1000), end = min(duration, region.upperBound + 1000)
                let completed = Double(region.upperBound) / Double(duration)
                guard project.hasSignal(from: cursor, to: region.upperBound) else {
                    update(DubUpdate("Whisper · Silence · صمت", completed))
                    continue
                }
                let pcm = try read(file, start: start, end: end)
                let window = DubWindow()
                let segment = "Whisper · \(cursor/26000 + 1)/\((duration+25999)/26000)"
                let fraction = Double(cursor) / Double(duration)
                update(DubUpdate(segment, fraction))
                let results: [TranscriptionResult] = try await withTaskCancellationHandler {
                    defer { window.stop() }
                    try Task.checkCancellation()
                    return try await kit.transcribe(audioArray: pcm, decodeOptions: options, callback: { [update] result in
                        let count = result.tokens.count
                        return window.accept(count) {
                            update(DubUpdate(segment + " · \(count) tokens", fraction))
                        }
                    })
                } onCancel: { window.stop() }
                try DubLimits.check()
                func time(_ value: Float) -> Int {
                    guard value.isFinite else { return start }
                    return min(end, start + Int(min(30, max(0, value)) * 1000))
                }
                for result in results {
                    for part in result.segments {
                        if part.noSpeechProb > 0.6 && part.avgLogprob < -1 { continue }
                        let aligned = (part.words ?? []).map { DubWord(text: $0.word, start: time($0.start), end: time($0.end)) }
                        let owned = DubRecognition.owned(aligned, in: region)
                        if owned.isEmpty && (!aligned.isEmpty || !region.contains((time(part.start) + time(part.end)) / 2)) { continue }
                        let phrase = (owned.isEmpty ? part.text : owned.map(\.text).joined()).trimmingCharacters(in: .whitespacesAndNewlines)
                        let a = owned.first?.start ?? time(part.start), b = owned.last?.end ?? time(part.end)
                        guard project.hasSignal(from: a, to: b), !phrase.isEmpty else { continue }
                        let uncertain = part.avgLogprob < -0.8 || part.compressionRatio > 2.4 || part.noSpeechProb > 0.5
                        DubRecognition.append(DubCue(start: a, end: b, source: phrase, words: owned, uncertain: uncertain), to: &cues)
                    }
                }
                update(DubUpdate("Whisper", completed, preview: cues.last?.source ?? ""))
            }
            try Task.checkCancellation()
            await kit.unloadModels()
            return cues
        } catch {
            await kit.unloadModels()
            throw error
        }
    }

    private func recognizeOmni() async throws -> [DubCue] {
        let model = try await OmniDecoder { [update] detail in update(DubUpdate("OmniASR · " + detail, loading: true)) }
        let file = try AVAudioFile(forReading: audio)
        let duration = min(project.duration, Int(file.length / 16))
        var lines = [DubCue]()
        for cursor in stride(from: 0, to: duration, by: 9000) {
            try DubLimits.check()
            let region = cursor..<min(duration, cursor + 9000)
            guard project.hasSignal(from: cursor, to: region.upperBound) else {
                update(DubUpdate("OmniASR · Silence · صمت", Double(region.upperBound) / Double(duration)))
                continue
            }
            update(DubUpdate("OmniASR · \(cursor/9000+1)/\((duration+8999)/9000)"))
            let start = max(0, cursor - 500), end = min(duration, region.upperBound + 500)
            let tokens = try model.decode(read(file, start: start, end: end), offset: start)
            let owned = DubRecognition.owned(tokens, in: region)
            let phrase = owned.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            if let a = owned.first?.start, let b = owned.last?.end, !phrase.isEmpty {
                DubRecognition.append(DubCue(start: max(cursor, a - 100), end: min(region.upperBound, b + 200),
                                              source: phrase, words: owned), to: &lines)
                update(DubUpdate("OmniASR", Double(region.upperBound) / Double(duration), preview: phrase))
            }
        }
        return lines
    }
    private func review(_ cues: inout [DubCue], indices: [Int]) async throws {
        try DubLimits.check()
        DubNeural.prepare(.omni)
        guard os_proc_available_memory() > (DubNeural.fullyLoaded(.omni) ? 805_306_368 : 1_300_000_000) else { throw Issue("RAM") }
        let model = try await OmniDecoder { [update] detail in update(DubUpdate("OmniASR · " + detail, loading: true)) }
        let file = try AVAudioFile(forReading: audio)
        for (n, i) in indices.enumerated() {
            let a = max(0, cues[i].start - 200), b = min(project.duration, cues[i].end + 200)
            var tokens = [DubWord]()
            for start in stride(from: a, to: b, by: 9000) {
                let lo = max(a, start - 500), hi = min(b, start + 9500)
                let pass = try model.decode(read(file, start: lo, end: hi), offset: lo)
                tokens += DubRecognition.owned(pass, in: start..<min(b, start + 9000))
            }
            let alt = tokens.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            if !alt.isEmpty && alt != cues[i].source { cues[i].alternative = alt }
            update(DubUpdate("OmniASR · \(n + 1)/\(indices.count)", Double(n + 1) / Double(indices.count)))
        }
    }
}

private struct OmniDecoder {
    private let net: MLModel
    private let vocab: [String]
    init(report: @Sendable (String) -> Void) async throws {
        let root = DubPack.omni.root
        vocab = try JSONDecoder().decode([String].self, from: Data(contentsOf: root.appendingPathComponent("vocabulary.json")))
        net = try await DubNeural.load(.omni, "OmniASR_CTC_1B_int8.mlmodelc", report: report)
        guard vocab.count == 9812, net.modelDescription.inputDescriptionsByName["audio"]?.multiArrayConstraint?.dataType == .float16
        else { throw Issue("OmniASR · Model contract") }
    }

    func decode(_ pcm: [Float], offset: Int) throws -> [DubWord] {
        try autoreleasepool {
            guard pcm.count <= 160000 else { throw Issue("OmniASR · Window") }
            let input = try MLMultiArray(shape: [1,160000], dataType: .float16)
            let samples = input.dataPointer.assumingMemoryBound(to: Float16.self)
            for i in 0..<160000 { samples[i] = i < pcm.count ? Float16(pcm[i]) : 0 }
            let output = try net.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio":input]))
            guard let scores = output.featureValue(for: "logits")?.multiArrayValue, scores.dataType == .float16,
                  scores.shape.count == 3, scores.shape[0].intValue == 1, scores.shape[2].intValue == vocab.count,
                  scores.strides[2].intValue == 1 else { throw Issue("OmniASR · Logits") }
            let src = scores.dataPointer.assumingMemoryBound(to: Float16.self)
            var ids = [Int]()
            var row = [Float](repeating: 0, count: vocab.count)
            for frame in 0..<min(scores.shape[1].intValue, (pcm.count + 319) / 320) {
                try Task.checkCancellation()
                let base = src.advanced(by: frame * scores.strides[1].intValue)
                for i in row.indices { row[i] = Float(base[i]) }
                var maximum: Float = 0, index: vDSP_Length = 0
                vDSP_maxvi(row, 1, &maximum, &index, vDSP_Length(row.count))
                ids.append(Int(index))
            }
            return DubRecognition.decode(ids, vocabulary: vocab, offset: offset, limit: offset + pcm.count / 16)
        }
    }
}
