import ResonaContainers
@preconcurrency import AVFoundation
import Accelerate
import os

typealias DubProgress = @Sendable (Double) -> Void

enum DubLimits {
    static func check() throws {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.thermalState != .critical, os_proc_available_memory() > 96 * 1024 * 1024 else {
            throw Issue("Pause for cooling or free memory · انتظر حتى يبرد الجهاز أو حرّر الذاكرة")
        }
    }
    static var batch: Int {
        ProcessInfo.processInfo.thermalState == .serious || os_proc_available_memory() < 400 * 1024 * 1024 ? 4 : 24
    }
}

actor DubMedia {
    private let fm = FileManager.default

    private func copy(_ url: URL, to native: URL, progress: DubProgress) throws {
        let src = try FileHandle(forReadingFrom: url)
        defer { try? src.close() }
        let size = try src.seekToEnd()
        try src.seek(toOffset: 0)
        guard size <= UInt64(Int.max) else { throw Issue("Media · Storage") }
        try StorageBudget.require(Int(size), at: native.deletingLastPathComponent())
        guard size > 0, fm.createFile(atPath: native.path, contents: nil) else { throw Issue("Media · Storage") }
        let dst = try FileHandle(forWritingTo: native)
        defer { try? dst.close() }
        var bytes: UInt64 = 0
        while let block = try src.read(upToCount: 1024 * 1024), !block.isEmpty {
            try DubLimits.check()
            try dst.write(contentsOf: block)
            bytes += UInt64(block.count)
            progress(Double(bytes) / Double(size))
        }
        guard bytes == size else { throw Issue("Incomplete file · الملف غير مكتمل") }
    }

    func backing(_ url: URL, project: DubProject, progress: @escaping DubProgress) async throws -> DubProject {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = "Background-" + UUID().uuidString + "." + String(url.pathExtension.prefix(10))
        let destination = project.folder.appendingPathComponent(name)
        do {
            try copy(url, to: destination, progress: progress)
            let asset = AVURLAsset(url: destination)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, abs(seconds * 1000 - Double(project.duration)) <= 500,
                  try await asset.load(.isPlayable), !(try await asset.loadTracks(withMediaType: .audio)).isEmpty else {
                throw Issue("Choose background audio matching the full video length · اختر خلفية بطول الفيديو بالكامل")
            }
            try Task.checkCancellation()
            var next = project
            next.backing = name
            return next
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    func importing(_ url: URL, into project: DubProject, progress: @escaping DubProgress) async throws -> DubProject {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var result = project
        let ext = url.pathExtension.lowercased()
        if result.title.isEmpty { result.title = url.deletingPathExtension().lastPathComponent }
        if DubCaptionFormat.allCases.contains(where: { $0.ext == ext }) {
            let lines = try DubCaptions.read(url)
            guard project.video == nil || lines.allSatisfy({ $0.end <= project.duration + 100 }) else {
                throw Issue("Captions exceed video duration · توقيت الترجمة يتجاوز الفيديو")
            }
            result.cues = lines
            return result
        }
        guard project.video == nil else { throw Issue("Create a new project · أنشئ مشروعًا جديدًا") }
        let name = "Source." + (ext.isEmpty ? "mov" : String(ext.prefix(10)))
        let native = project.folder.appendingPathComponent(name)
        var output = native
        var success = false
        defer {
            if !success {
                try? fm.removeItem(at: output)
                try? fm.removeItem(at: project.analysis)
            }
        }
        let input = AVURLAsset(url: url)
        if (try? await input.load(.isPlayable)) == true,
           let tracks = try? await input.loadTracks(withMediaType: .video), !tracks.isEmpty {
            try copy(url, to: native) { progress(0.4 * $0) }
        } else {
            output = project.folder.appendingPathComponent("Source.mov")
            try DubRemux.copy(url, to: output) { progress(0.4 * $0) }
        }
        let asset = AVURLAsset(url: output)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0, seconds <= 86400, try await asset.load(.isPlayable),
              !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
            throw Issue("Cannot decode video · تعذّر فك ترميز الفيديو")
        }
        result.duration = Int((seconds * 1000).rounded())
        guard project.cues.allSatisfy({ $0.end <= result.duration + 100 }) else {
            throw Issue("Captions exceed video duration · توقيت الترجمة يتجاوز الفيديو")
        }
        result.video = output.lastPathComponent
        if let audio = try await asset.loadTracks(withMediaType: .audio).first {
            try StorageBudget.require(Int(seconds * 64_000) + 4096, at: result.folder)
            let sink = try DubPCMWriter(url: result.analysis)
            try DubPCM.read(asset, track: audio, rate: 16000, duration: seconds) { block, frame in
                try sink.append(block, at: frame)
                progress(0.4 + 0.6 * min(1, Double(frame) / (seconds * 16000)))
            }
            result.peaks = try sink.finish()
        }
        try Task.checkCancellation()
        success = true
        return result
    }
}

enum DubPCM {
    static func read(_ asset: AVAsset, track: AVAssetTrack, rate: Int, duration: Double,
                     consume: (UnsafeBufferPointer<Float>, Int) throws -> Void) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw Issue("PCM · Unsupported audio format") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Issue("PCM reader") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var storage = [Float]()
        while let buffer = output.copyNextSampleBuffer() {
            try DubLimits.check()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { throw Issue("PCM data") }
            let size = CMBlockBufferGetDataLength(block)
            let pts = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            guard pts.isFinite, pts >= -2, pts <= duration + 2, size <= 4_194_304, size % 4 == 0 else {
                throw Issue("Invalid audio timestamps · خلل في توقيت الصوت")
            }
            if storage.count < size / 4 { storage = Array(repeating: 0, count: size / 4) }
            if size == 0 { continue }
            try storage.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress,
                      CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: base) == noErr else {
                    throw Issue("PCM read")
                }
                let samples = UnsafeBufferPointer(start: base.assumingMemoryBound(to: Float.self), count: size / 4)
                try consume(samples, Int((pts * Double(rate)).rounded()))
            }
        }
        guard reader.status == .completed else { throw reader.error ?? Issue("Audio decode") }
    }
}

// Keep PTS gaps and priming offsets. The waveform stores one RMS value per 50 ms.
final class DubPCMWriter {
    private let file: AVAudioFile
    private let buffer: AVAudioPCMBuffer
    private var frames = 0
    private var peaks: [Float] = []
    init(url: URL) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 800) else { throw Issue("PCM format") }
        buffer = pcm
        file = try AVAudioFile(forWriting: url, settings: format.settings)
    }
    func append(_ block: UnsafeBufferPointer<Float>, at start: Int) throws {
        guard let channel = buffer.floatChannelData?[0], let base = block.baseAddress else { throw Issue("PCM channel") }
        while frames < start + block.count {
            if frames % 16000 == 0 { try Task.checkCancellation() }
            let cursor = frames % 800
            let count = min(800 - cursor, frames < start ? start - frames : start + block.count - frames)
            if frames < start { channel.advanced(by: cursor).update(repeating: 0, count: count) }
            else { channel.advanced(by: cursor).update(from: base.advanced(by: frames - start), count: count) }
            frames += count
            if frames % 800 == 0 {
                buffer.frameLength = 800
                try file.write(from: buffer)
                var rms: Float = 0
                vDSP_rmsqv(channel, 1, &rms, 800)
                peaks.append(rms.isFinite ? rms : 0)
            }
        }
    }
    func finish() throws -> [Float] {
        if frames % 800 != 0, let channel = buffer.floatChannelData?[0] {
            buffer.frameLength = AVAudioFrameCount(frames % 800)
            try file.write(from: buffer)
            var rms: Float = 0
            vDSP_rmsqv(channel, 1, &rms, vDSP_Length(buffer.frameLength))
            peaks.append(rms.isFinite ? rms : 0)
        }
        file.close()
        return peaks
    }
}
