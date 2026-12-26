import Foundation
import AVFoundation
import UniformTypeIdentifiers
import CoreMedia

// Keep originals when they are readable. If the file decoder fails, use
// the asset's first audio track, independently of AVAudioFile's input path.
struct AudioImport: Sendable {
    func exportForSharing(_ source: URL) async throws -> URL {
        let name = "Resona-" + UUID().uuidString + ".m4a"
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let asset = AVURLAsset(url: source)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)
        else { throw Issue("تعذّر تجهيز الملف للمشاركة") }
        do {
            try Task.checkCancellation()
            try await exporter.export(to: output, as: .m4a)
            try Task.checkCancellation()
            let duration = try AVAudioPlayer(contentsOf: output).duration
            guard duration.isFinite, duration > 0 else { throw Issue("M4A · تعذّرت قراءة الملف الناتج") }
            return output
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }

    struct Result {
        let url: URL
        let info: ClipInfo?
        let converted: Bool
    }

    private func inspect(_ url: URL, reference: Bool) throws -> ClipInfo? {
        let duration = try AVAudioPlayer(contentsOf: url).duration
        try AudioReadPlan.validateDuration(duration, reference: reference)
        if !reference && duration > 301 { return nil }
        return try ClipInfo(url, reference: reference, seconds: duration)
    }

    private func decode(_ asset: AVAsset, track: AVAssetTrack, into url: URL) throws {
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Issue("تعذّر فك ترميز المسار الصوتي") }
        reader.add(output)
        guard reader.startReading() else {
            if let error = reader.error { throw error }
            throw Issue("تعذّر بدء قراءة الصوت")
        }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var file: AVAudioFile?
        var frameCount: Int64 = 0
        while reader.status == .reading {
            try Task.checkCancellation()
            let advanced = try autoreleasepool { () throws -> Bool in
                guard let sample = output.copyNextSampleBuffer() else { return false }
                guard let description = CMSampleBufferGetFormatDescription(sample),
                      let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                      let data = CMSampleBufferGetDataBuffer(sample),
                      format.mFormatID == kAudioFormatLinearPCM,
                      format.mBitsPerChannel == 16, format.mChannelsPerFrame > 0,
                      format.mBytesPerFrame == 2 * format.mChannelsPerFrame,
                      format.mSampleRate > 0 else { throw Issue("تعذّرت قراءة إطارات PCM") }
                if file == nil {
                    var wav = settings
                    wav[AVSampleRateKey] = format.mSampleRate
                    wav[AVNumberOfChannelsKey] = Int(format.mChannelsPerFrame)
                    file = try AVAudioFile(forWriting: url, settings: wav, commonFormat: .pcmFormatInt16, interleaved: true)
                }
                let frames = CMSampleBufferGetNumSamples(sample)
                if frames == 0 { return true }
                guard let writer = file, frames > 0, frames <= 4_194_304,
                      writer.processingFormat.channelCount == format.mChannelsPerFrame,
                      writer.processingFormat.sampleRate == format.mSampleRate,
                      let buffer = AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: AVAudioFrameCount(frames)),
                      let destination = buffer.int16ChannelData?[0] else { throw Issue("تغيّرت صيغة المسار الصوتي") }
                let bytes = frames * Int(format.mBytesPerFrame)
                buffer.frameLength = AVAudioFrameCount(frames)
                guard bytes == CMBlockBufferGetDataLength(data),
                      CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes, destination: destination) == 0
                else { throw Issue("بيانات الصوت غير مكتملة") }
                try writer.write(from: buffer)
                frameCount += Int64(frames)
                return true
            }
            if !advanced { break }
        }
        if let error = reader.error { throw error }
        guard reader.status == .completed, frameCount > 0 else { throw Issue("لم تكتمل قراءة الصوت") }
        file = nil
    }

    private func recover(_ local: URL, in temp: URL, reference: Bool) async throws -> (URL, ClipInfo?) {
        let asset = AVURLAsset(url: local)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else { throw Issue("لا يوجد مسار صوتي قابل للقراءة") }
        let wav = temp.appendingPathComponent(UUID().uuidString + ".wav")
        do {
            try decode(asset, track: track, into: wav)
            return (wav, try inspect(wav, reference: reference))
        } catch {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: wav)
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw error }
            let m4a = temp.appendingPathComponent(UUID().uuidString + ".m4a")
            try await exporter.export(to: m4a, as: .m4a)
            return (m4a, try inspect(m4a, reference: reference))
        }
    }

    func store(_ source: URL, at destination: URL, reference: Bool) async throws -> Result {
        let fm = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let local = temp.appendingPathComponent(source.lastPathComponent)
        try Task.checkCancellation()
        try fm.copyItem(at: source, to: local)
        try Task.checkCancellation()
        guard (try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
            throw Issue("الملف فارغ. انتظر اكتمال تنزيله في تطبيق الملفات.")
        }
        let movie = UTType(filenameExtension: local.pathExtension)?.conforms(to: .movie) == true
        var candidate = local
        var metadata: ClipInfo?
        do {
            if movie { throw Issue("Extract audio") }
            metadata = try inspect(local, reference: reference)
        } catch {
            try Task.checkCancellation()
            do {
                (candidate, metadata) = try await recover(local, in: temp, reference: reference)
            } catch {
                try Task.checkCancellation()
                if let issue = error as? Issue { throw issue }
                let reason = error as NSError
                if reason.code == -39 {
                    throw Issue("انتهت قراءة الملف مبكرًا. احفظه كاملًا على iPhone ثم أعد المحاولة (‎−39).")
                }
                throw Issue("تعذّر فك الصوت. قد يكون الملف محميًا أو غير مكتمل أو بترميز غير مدعوم. " + reason.localizedDescription)
            }
        }
        try Task.checkCancellation()
        let output = candidate == local ? destination : destination.deletingPathExtension().appendingPathExtension(candidate.pathExtension)
        try fm.moveItem(at: candidate, to: output)
        return Result(url: output, info: metadata, converted: candidate != local)
    }
}
