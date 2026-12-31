@preconcurrency import AVFoundation
import CryptoKit
import Foundation

/// The speech callback is serialized here. Nothing retains PCM after the write.
private final class VoiceFile: @unchecked Sendable {
    private let lock = NSLock()
    private var output: AVAudioFile?
    private var finished = false
    let file: URL
    let stream: AsyncThrowingStream<Void,Error>
    private let signal: AsyncThrowingStream<Void,Error>.Continuation

    init(_ file: URL) {
        self.file = file
        (stream,signal) = AsyncThrowingStream.makeStream(of:Void.self)
    }
    func stop(_ error: Error) {
        lock.withLock { finish(error) }
    }
    private func finish(_ failure: Error?) {
        guard !finished else { return }
        finished = true
        output?.close()
        output = nil
        signal.finish(throwing:failure)
    }
    func receive(_ audio: AVAudioBuffer) {
        lock.withLock {
            guard !finished else { return }
            guard let pcm = audio as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                finish(output == nil ? Problem(copyText("No speech from this voice","تعذّر إنشاء الصوت")) : nil)
                return
            }
            do {
                if output == nil {
                    output = try AVAudioFile(forWriting:file,settings:pcm.format.settings,
                                             commonFormat:pcm.format.commonFormat,interleaved:pcm.format.isInterleaved)
                }
                guard let output, Double(output.length) < 60*pcm.format.sampleRate else { throw Problem("Voice clip too long") }
                try output.write(from:pcm)
            } catch { finish(error) }
        }
    }
}

@MainActor
enum Narrator {
    static func write(_ text: String, language: String, voice: String, url: URL) async throws {
        let synthesizer = AVSpeechSynthesizer()
        guard let speaker = voice.isEmpty ? AVSpeechSynthesisVoice(language:Languages.speechCode(language)) :
                AVSpeechSynthesisVoice(identifier:voice), speaker.language.hasPrefix(language) else {
            throw Problem(copyText("Install a system voice for the translation language.","نزّل صوتًا للغة الترجمة من إعدادات النظام."))
        }
        let utterance = AVSpeechUtterance(string:text)
        utterance.voice = speaker
        let sink = VoiceFile(url)
        let timer = Task {
            try await Task.sleep(for:.seconds(70))
            sink.stop(Problem(copyText("Speech timed out","انتهت مهلة إنشاء الصوت")))
        }
        defer { timer.cancel(); synthesizer.stopSpeaking(at:.immediate) }
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            synthesizer.write(utterance) { @Sendable buffer in sink.receive(buffer) }
            for try await _ in sink.stream { try Task.checkCancellation() }
            try Task.checkCancellation()
        } onCancel: { sink.stop(CancellationError()) }
    }
}

actor MovieMaker {
    private let fm = FileManager.default
    private func key(_ value: String) -> String {
        SHA256.hash(data:Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    func take(_ row: Line, in session: Session) async throws -> URL {
        try Task.checkCancellation()
        let text = row.translated
        guard !text.isEmpty, text.count < 1400 else { throw Problem(copyText("Check the translated line.","تحقق من نص الترجمة.")) }
        let prefix = row.id.uuidString+"-"
        let id = key([text,session.voice,session.target].joined(separator:"\0"))
        let folder = session.folder.appendingPathComponent("Takes")
        let output = folder.appendingPathComponent(prefix+id+".caf")
        if let file = try? AVAudioFile(forReading:output), file.length > 0 { return output }
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let tmp = folder.appendingPathComponent(UUID().uuidString+".caf")
        defer { try? fm.removeItem(at:tmp) }
        try await Narrator.write(text,language:session.target,voice:session.voice,url:tmp)
        try Task.checkCancellation()
        if fm.fileExists(atPath:output.path) { try fm.removeItem(at:output) }
        try fm.moveItem(at:tmp,to:output)
        if let contents = try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) {
            for prior in contents where prior.lastPathComponent.hasPrefix(prefix) && prior.lastPathComponent != output.lastPathComponent {
                try? fm.removeItem(at:prior)
            }
        }
        return output
    }

    func render(_ session: Session, bed: Bool, progress: @escaping ProgressSink) async throws -> URL {
        guard session.ready, session.complete else { throw Problem(copyText("Finish the translation first.","أكمل الترجمة أولًا.")) }
        let suffix = session.hasVideo ? "mov" : "m4a"
        let encoded = JSONEncoder()
        encoded.outputFormatting = .sortedKeys
        let signature = key((try encoded.encode(session)).base64EncodedString()+String(bed))
        let output = session.folder.appendingPathComponent("Resona-"+signature.prefix(12)+"."+suffix)
        if fm.fileExists(atPath:output.path) { return output }
        let input = AVURLAsset(url:session.url)
        let duration = try await input.load(.duration)
        let timeline = AVMutableComposition()
        let available = ModelVault.free(session.folder)
        let bytes = (try? session.url.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
        guard available > Int64(bytes) + 400_000_000 else { throw Problem(copyText("Free storage for the export.","حرّر مساحة للتصدير.")) }
        let full = CMTimeRange(start:.zero,duration:duration)
        if session.hasVideo {
            guard let video = try await input.loadTracks(withMediaType:.video).first,
                  let track = timeline.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw Problem("Video track") }
            let range = try await video.load(.timeRange).intersection(full)
            try track.insertTimeRange(range,of:video,at:range.start)
            track.preferredTransform = try await video.load(.preferredTransform)
        }
        guard let voice = timeline.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else { throw Problem("Voice track") }
        var params = [AVAudioMixInputParameters]()
        let voiceMix = AVMutableAudioMixInputParameters(track:voice)
        voiceMix.audioTimePitchAlgorithm = .spectral
        params.append(voiceMix)
        if bed, let original = try await input.loadTracks(withMediaType:.audio).first,
           let music = timeline.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) {
            let range = try await original.load(.timeRange).intersection(full)
            try music.insertTimeRange(range,of:original,at:range.start)
            let gain = AVMutableAudioMixInputParameters(track:music)
            gain.setVolume(0.8,at:.zero)
            var regions = [Range<Int>]()
            for row in session.lines {
                if let last = regions.last, row.start-last.upperBound < 430 {
                    regions[regions.count-1] = last.lowerBound..<row.end
                } else { regions.append(row.start..<row.end) }
            }
            for region in regions {
                let a = time(region.lowerBound), b = time(region.upperBound)
                if region.lowerBound > 0 {
                    gain.setVolumeRamp(fromStartVolume:0.8,toEndVolume:0.09,timeRange:CMTimeRange(start:time(max(0,region.lowerBound-120)),end:a))
                } else { gain.setVolume(0.09,at:.zero) }
                if b < duration {
                    gain.setVolumeRamp(fromStartVolume:0.09,toEndVolume:0.8,timeRange:CMTimeRange(start:b,end:CMTimeMinimum(duration,time(region.upperBound+270))))
                }
            }
            params.append(gain)
        }
        for (i,row) in session.lines.enumerated() {
            try Task.checkCancellation()
            progress(copyText("Dubbing","الدبلجة")+" · \(i+1)/\(session.lines.count)",Double(i)/Double(session.lines.count))
            let url = try await take(row,in:session)
            let clip = AVURLAsset(url:url)
            guard let track = try await clip.loadTracks(withMediaType:.audio).first else { throw Problem("Missing take") }
            let range = try await track.load(.timeRange)
            let start = time(row.start)
            let room = CMTimeMinimum(time(row.end),duration)-start
            guard room > .zero, range.duration > .zero else { throw Problem("Check timing") }
            try voice.insertTimeRange(range,of:track,at:start)
            if range.duration > room {
                voice.scaleTimeRange(CMTimeRange(start:start,duration:range.duration),toDuration:room)
            }
        }
        if timeline.duration < duration { timeline.insertEmptyTimeRange(CMTimeRange(start:timeline.duration,end:duration)) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        guard let exporter = AVAssetExportSession(asset:timeline,presetName:session.hasVideo ? AVAssetExportPresetHighestQuality : AVAssetExportPresetAppleM4A) else { throw Problem("Export unavailable") }
        exporter.audioMix = mix
        exporter.audioTimePitchAlgorithm = .spectral
        let tmp = session.folder.appendingPathComponent(UUID().uuidString+"."+suffix)
        defer { try? fm.removeItem(at:tmp) }
        progress(copyText("Exporting","التصدير"),nil)
        try await exporter.export(to:tmp,as:session.hasVideo ? .mov : .m4a)
        try Task.checkCancellation()
        try fm.moveItem(at:tmp,to:output)
        if let old = try? fm.contentsOfDirectory(at:session.folder,includingPropertiesForKeys:nil) {
            for url in old where url.lastPathComponent.hasPrefix("Resona-") && url.pathExtension == suffix && url.lastPathComponent != output.lastPathComponent {
                try? fm.removeItem(at:url)
            }
        }
        return output
    }

    func subtitles(_ session: Session, bilingual: Bool) throws -> URL {
        let file = session.folder.appendingPathComponent(bilingual ? "Bilingual.srt" : "Captions.srt")
        let content = Data(session.captions(bilingual:bilingual).utf8)
        if (try? Data(contentsOf:file)) != content { try content.write(to:file,options:.atomic) }
        return file
    }
}
