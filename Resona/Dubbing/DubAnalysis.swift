import AVFoundation

enum DubAnalysis {
    static var canGroup: Bool { LabModule.speaker.installed || XVCUpgrade.installed.contains(4) }
    static var canClean: Bool { XVCUpgrade.installed.contains(3) }

    // One worker constructs each stateful processor. Only the requesting task uses it afterwards.
    private struct Processor<T>: @unchecked Sendable { let value: T }

    static func detector() async throws -> SpeechDetector {
        let opened = try await DubModelGate.shared.open("Silero", limit: .seconds(15)) {
            Processor(value: try SpeechDetector(root: Inference.root))
        }
        return opened.value
    }

    private static func addon(_ index: Int) throws -> XVCAddon {
        let root = XVCUpgrade.path(index)
        do {
            let candidate = try XVCAddon(index: index, folder: root, mode: "CPU + ANE")
            try candidate.verify(root)
            return candidate
        } catch let pause as ModelStoragePause { throw pause }
        catch {
            try DubLimits.check()
            let cpu = try XVCAddon(index: index, folder: root)
            try cpu.verify(root)
            return cpu
        }
    }

    static func clean(_ input: URL, to output: URL, report: DubProgress) async throws {
        let opened = try await DubModelGate.shared.open("GTCRN", limit: .seconds(45)) {
            Processor(value: try addon(3))
        }
        let model = opened.value
        let file = try AVAudioFile(forReading: input)
        let format = file.processingFormat
        guard format.channelCount == 1, format.sampleRate == 16000,
              let window = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 38400) else { throw Issue("GTCRN · PCM") }
        let writer = try AVAudioFile(forWriting: output, settings: format.settings)
        defer { writer.close() }
        let length = Int(file.length)
        var tail = [Float]()
        for i in stride(from: 0, to: length, by: XVCSignal.hop) {
            try DubLimits.check()
            let offset = max(0, i - 6400)
            file.framePosition = AVAudioFramePosition(offset)
            try file.read(into: window, frameCount: AVAudioFrameCount(min(38400, length - offset)))
            guard let channel = window.floatChannelData?[0], window.frameLength > 0 else { throw Issue("GTCRN · Read") }
            let region = Array(UnsafeBufferPointer(start: channel, count: Int(window.frameLength)))
            let wet = try model.clean(XVCSignal.context(region, at: i - offset), strength: 0.65)
            let samples = try XVCSignal.center(wet, offset: 6400, count: XVCSignal.hop, tail: &tail)
            let count = min(length - i, XVCSignal.hop)
            window.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { if let base = $0.baseAddress { channel.update(from: base, count: count) } }
            try writer.write(from: window)
            report(Double(i + count) / Double(length))
        }
    }

    private static func encoder() throws -> (([Float]) throws -> [Float], Float) {
        if LabModule.speaker.installed {
            let model: LabPredictor
            do {
                let preferred = try LabPredictor(.speaker, mode: "CPU + ANE")
                _ = try preferred.verify()
                model = preferred
            } catch let pause as ModelStoragePause { throw pause }
            catch {
                try DubLimits.check()
                model = try LabPredictor(.speaker, mode: "CPU")
                _ = try model.verify()
            }
            return (model.call, 0.52)
        }
        let model = try addon(4)
        return (model.embedding, 0.48)
    }

    static func speakers(_ lines: [DubCue], input: URL, report: DubProgress) async throws -> [DubCue] {
        let opened = try await DubModelGate.shared.open("Speaker", limit: .seconds(45)) {
            Processor(value: try encoder())
        }
        let (encode, limit) = opened.value
        let file = try AVAudioFile(forReading: input)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000) else {
            throw Issue("Speaker analysis · PCM")
        }
        var result = lines
        var groups = DubGrouping(threshold: limit)
        for (index, line) in lines.enumerated() {
            try DubLimits.check()
            defer { report(Double(index + 1) / Double(lines.count)) }
            result[index].speaker = "?"
            let total = min(Int(file.length), line.end * 16) - line.start * 16
            guard total >= 14400 else { continue }
            let start = line.start * 16 + max(0, (total - 48000) / 2)
            file.framePosition = AVAudioFramePosition(start)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(48000, total)))
            guard let p = buffer.floatChannelData?[0], buffer.frameLength >= 14400 else { continue }
            let chunk = Array(UnsafeBufferPointer(start: p, count: Int(buffer.frameLength)))
            guard VoiceActivity.rows(chunk, first: 0, count: chunk.count / 320).count >= 30 else { continue }
            // Tile only this utterance so nearby speakers never fill the three-second input.
            var pcm = chunk
            while pcm.count < 48000 { pcm.append(contentsOf: chunk.prefix(48000 - pcm.count)) }
            result[index].speaker = groups.assign(try encode(pcm)) ?? "?"
        }
        return result
    }
}
