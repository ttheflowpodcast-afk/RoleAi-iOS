@preconcurrency import AVFoundation
import Foundation

// AVSpeechSynthesizer delivers buffers on a private queue. Both the callback and
// cancellation can finish the continuation, but only one can take it under this lock.
private final class DubCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var continuation: CheckedContinuation<Void, Error>?
    private var done = false
    private let url: URL

    init(url: URL) { self.url = url }

    func begin(_ waiter: CheckedContinuation<Void, Error>) -> Bool {
        lock.withLock {
            if done { waiter.resume(throwing: CancellationError()); return false }
            continuation = waiter
            return true
        }
    }

    func cancel() { lock.withLock { finish(CancellationError()) } }
    func expire() { lock.withLock { finish(Issue("System voice timed out · انتهت مهلة صوت النظام")) } }

    private func finish(_ error: Error?) {
        done = true
        file?.close()
        file = nil
        if let error { continuation?.resume(throwing: error) }
        else { continuation?.resume() }
        continuation = nil
    }

    func receive(_ buffer: AVAudioBuffer) {
        lock.withLock {
            guard !done else { return }
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                finish(file == nil ? Issue("Voice unavailable · الصوت غير متاح") : nil)
                return
            }
            do {
                if file == nil {
                    file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                           commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                guard let file, Double(file.length + Int64(pcm.frameLength)) <= pcm.format.sampleRate * 60 else {
                    throw Issue("Split long lines · قسّم الجملة الطويلة")
                }
                try file.write(from: pcm)
            } catch { finish(error) }
        }
    }
}

@MainActor
private final class DubSpeaker {
    private let synth = AVSpeechSynthesizer()

    func speak(_ script: String, locale: String, voice: String, to url: URL) async throws {
        let line = AVSpeechUtterance(string: script)
        guard let selected = voice.isEmpty ? AVSpeechSynthesisVoice(language: locale)
                                          : AVSpeechSynthesisVoice(identifier: voice) else {
            throw Issue("Install an iOS voice · نزّل صوت اللغة من إعدادات iOS")
        }
        if selected.language.prefix(2) != locale.prefix(2) {
            guard let local = AVSpeechSynthesisVoice(language: locale) else {
                throw Issue("Choose a voice for this language · اختر صوتًا لهذه اللغة")
            }
            line.voice = local
        } else { line.voice = selected }
        let capture = DubCapture(url: url)
        defer { if synth.isSpeaking { synth.stopSpeaking(at: .immediate) } }
        let timeout = Task {
            do {
                try await Task.sleep(for: .seconds(90))
                capture.expire()
            } catch {}
        }
        defer { timeout.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
                guard capture.begin(waiter) else { return }
                synth.write(line) { @Sendable buffer in capture.receive(buffer) }
            }
        } onCancel: { capture.cancel() }
    }
}

struct DubTake: Sendable {
    let url: URL
    let start: Int
    let end: Int
}

actor DubVoices {
    private let fm = FileManager.default

    func render(_ cue: DubCue, project: DubProject, assets: WorkflowAssets, refresh: Bool = false) async throws -> DubTake {
        try DubLimits.check()
        let voice = project.voices[cue.speaker] ?? DubVoice()
        let references = assets.profiles[voice.profile] ?? []
        let locale = cue.translation.isEmpty ? project.source : project.target
        let duration = cue.end - cue.start
        guard cue.valid, cue.script.count < 1400 else { throw Issue("Split long lines · قسّم الجملة الطويلة") }
        if !voice.profile.isEmpty && (references.isEmpty || !assets.engine.hasPrefix("X-VC")) {
            throw Issue("Select an available voice and install X-VC · اختر صوتًا متاحًا وثبّت X-VC")
        }
        let versions = try references.map { file in
            let info = try file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return file.lastPathComponent + String(info.fileSize ?? 0) + String(info.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        let key = ["v1", cue.script, locale, String(duration), voice.identifier, voice.profile, assets.engine] + versions
        let token = WorkflowFingerprint.digest(try JSONEncoder().encode(key))
        let output = project.folder.appendingPathComponent(token + ".caf")
        func take() throws -> DubTake {
            let file = try AVAudioFile(forReading: output)
            guard file.length > 0, file.processingFormat.sampleRate == 48000 else { throw Issue("PCM cache") }
            return DubTake(url: output, start: cue.start, end: min(cue.end, cue.start + (Int(file.length) + 47) / 48))
        }
        if !refresh, fm.fileExists(atPath: output.path), let cached = try? take() { return cached }
        let raw = project.folder.appendingPathComponent(UUID().uuidString + ".caf")
        let converted = raw.deletingPathExtension().appendingPathExtension("wav")
        let staging = project.folder.appendingPathComponent(UUID().uuidString + ".caf")
        defer { for file in [raw, converted, staging] { try? fm.removeItem(at: file) } }
        try await DubSpeaker().speak(cue.script, locale: locale, voice: voice.identifier, to: raw)
        try DubLimits.check()
        if !voice.profile.isEmpty {
            _ = try await assets.inference.render(raw, refs: references, output: converted,
                                                   mode: "CPU + ANE", k: 4, progress: { _ in })
        }
        let asset = AVURLAsset(url: voice.profile.isEmpty ? raw : converted)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Issue("TTS") }
        var pcm = [Float]()
        try DubPCM.read(asset, track: track, rate: 48000, duration: 60) { block, _ in
            guard pcm.count + block.count <= 60 * 48000 else { throw Issue("60 s · Split line") }
            pcm.append(contentsOf: block)
        }
        guard let first = pcm.firstIndex(where: { abs($0) > 0.0003 }),
              let last = pcm.lastIndex(where: { abs($0) > 0.0003 }) else { throw Issue("Silent voice · الصوت صامت") }
        let lo = max(0, first - 480), hi = min(pcm.count, last + 1440)
        let frames = min(duration * 48, hi - lo)
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames)),
              let dst = buffer.floatChannelData?[0] else { throw Issue("Speech PCM") }
        #if RESONA_RUST
        let ok = pcm.withUnsafeBufferPointer { src in
            resona_dialogue(src.baseAddress?.advanced(by: lo), hi - lo, dst, frames)
        }
        guard ok == 1 else {
            throw Issue("Shorten this line or extend its time · اختصر الجملة أو زد مدّتها · " + DubCue.timestamp(cue.start))
        }
        #else
        guard hi - lo == frames else { throw Issue("WSOLA requires RESONA_RUST") }
        pcm.withUnsafeBufferPointer { src in
            if let base = src.baseAddress { dst.update(from: base.advanced(by: lo), count: frames) }
        }
        #endif
        buffer.frameLength = AVAudioFrameCount(frames)
        let file = try AVAudioFile(forWriting: staging, settings: fmt.settings)
        try file.write(from: buffer)
        file.close()
        try Task.checkCancellation()
        if fm.fileExists(atPath: output.path) { _ = try fm.replaceItemAt(output, withItemAt: staging) }
        else { try fm.moveItem(at: staging, to: output) }
        return try take()
    }
}
