@preconcurrency import AVFoundation
import QuartzCore
import CoreText

enum DubOutput: String { case voice, mix, alternate, subtitles, backing }

private func dubTime(_ ms: Int) -> CMTime { CMTime(value: Int64(ms), timescale: 1000) }

enum DubExport {
    private static let exports = MovieMemo()

    private static func key(_ project: DubProject, url: URL, takes: [DubTake], mode: DubOutput) throws -> String {
        var fields = [project.id.uuidString, String(project.duration), mode.rawValue, try MovieMemo.stamp(url)]
        if mode == .backing, let bed = project.backgroundTrack { fields.append(try MovieMemo.stamp(bed)) }
        if mode == .subtitles {
            for cue in project.ordered {
                try Task.checkCancellation()
                fields += [String(cue.start), String(cue.end), cue.script]
            }
        } else {
            for take in takes {
                try Task.checkCancellation()
                fields += [String(take.start), String(take.end), try MovieMemo.stamp(take.url)]
            }
        }
        return WorkflowFingerprint.digest(try JSONEncoder().encode(fields))
    }

    private static func valid(_ url: URL, duration: Int, mode: DubOutput) async throws -> Bool {
        let check = AVURLAsset(url: url)
        let seconds = try await check.load(.duration).seconds
        guard seconds.isFinite, abs(seconds - Double(duration) / 1000) < 0.3,
              try await check.load(.isPlayable), !(try await check.loadTracks(withMediaType: .video)).isEmpty,
              try await check.loadTracks(withMediaType: .audio).count >= (mode == .alternate ? 2 : mode == .subtitles ? 0 : 1)
        else { return false }
        return true
    }

    #if compiler(>=6.2)
    @concurrent
    #endif
    static func movie(_ project: DubProject, takes: [DubTake], mode: DubOutput, destination: URL? = nil,
                      progress: @escaping DubProgress) async throws -> URL {
        guard let url = project.movie else { throw Issue("Select a video · اختر فيديو") }
        let start = ModelStorageTrace.shared.snapshot()
        var completed = false
        defer { ModelStorageTrace.shared.finishJob("MOV", from: start, completed: completed) }
        let asset = AVURLAsset(url: url)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw Issue("Video track") }
        let result = destination ?? project.folder.appendingPathComponent("Resona.mov")
        let fingerprint = try? key(project, url: url, takes: takes, mode: mode)
        if let fingerprint, exports.matches(result, key: fingerprint),
           (try? await valid(result, duration: project.duration, mode: mode)) == true {
            try Task.checkCancellation()
            completed = true
            progress(1)
            return result
        }
        try Task.checkCancellation()
        let temp = project.folder.appendingPathComponent(UUID().uuidString + ".mov")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        if mode == .subtitles {
            try await burn(asset, video: video, project: project, output: temp, progress: progress)
        } else {
            try await mux(asset, video: video, takes: takes, mode: mode, project: project, output: temp, progress: progress)
        }
        try Task.checkCancellation()
        guard try await valid(temp, duration: project.duration, mode: mode)
        else { throw Issue("Output verification failed · تعذّر التحقق من الملف") }
        if fm.fileExists(atPath: result.path) { _ = try fm.replaceItemAt(result, withItemAt: temp) }
        else { try fm.moveItem(at: temp, to: result) }
        if let fingerprint { exports.remember(result, key: fingerprint) }
        completed = true
        return result
    }

    private static func mux(_ asset: AVAsset, video: AVAssetTrack, takes: [DubTake], mode: DubOutput,
                            project: DubProject, output: URL, progress: @escaping DubProgress) async throws {
        let timeline = AVMutableComposition()
        let duration = try await asset.load(.duration)
        let original = try await asset.loadTracks(withMediaType: .audio).first
        var params: [AVAudioMixInputParameters] = []
        var lanes = [(AVMutableCompositionTrack, Int)]()
        if mode == .mix || mode == .alternate || mode == .backing {
            let bed: AVAssetTrack?
            if mode == .backing, let file = project.backgroundTrack {
                let stem = AVURLAsset(url: file)
                bed = try await stem.loadTracks(withMediaType: .audio).first
            } else { bed = original }
            guard let original = bed, let track = timeline.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw Issue("No audio track · لا يوجد مسار صوتي") }
            let range = try await original.load(.timeRange).intersection(CMTimeRange(start: .zero, duration: duration))
            try track.insertTimeRange(range, of: original, at: range.start)
            let gain = AVMutableAudioMixInputParameters(track: track)
            let lowered: Float = mode == .backing ? 0.32 : 0.12
            gain.setVolume(0.92, at: .zero)
            for segment in DubProject.speechRanges(takes.map { $0.start..<$0.end }, duration: project.duration) {
                let a = segment.lowerBound, b = segment.upperBound
                if a > 0 {
                    gain.setVolumeRamp(fromStartVolume: 0.92, toEndVolume: lowered,
                        timeRange: CMTimeRange(start: dubTime(max(0, a - 110)), end: dubTime(a)))
                } else { gain.setVolume(lowered, at: .zero) }
                if b < project.duration {
                    gain.setVolumeRamp(fromStartVolume: lowered, toEndVolume: 0.92,
                        timeRange: CMTimeRange(start: dubTime(b), end: dubTime(min(project.duration, b + 270))))
                }
            }
            params.append(gain)
        }
        for take in takes.sorted(by: { $0.start < $1.start }) {
            try DubLimits.check()
            let source = AVURLAsset(url: take.url)
            guard let track = try await source.loadTracks(withMediaType: .audio).first else { throw Issue("Missing voice") }
            let lane = lanes.firstIndex { $0.1 <= take.start } ?? lanes.count
            if lane == lanes.count {
                guard lane < 8, let next = timeline.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw Issue("Too many overlapping lines · جمل متداخلة كثيرة") }
                lanes.append((next, 0))
            }
            let span = try await track.load(.timeRange)
            let start = dubTime(take.start)
            let length = CMTimeMinimum(span.duration, CMTimeSubtract(duration, start))
            guard length > .zero else { throw Issue("Check cue timing · تحقق من التوقيت") }
            try lanes[lane].0.insertTimeRange(CMTimeRange(start: span.start, duration: length), of: track, at: start)
            lanes[lane].1 = take.end
        }
        guard !lanes.isEmpty else { throw Issue("No dialogue · لا يوجد حوار") }
        for (lane, _) in lanes {
            let gain = AVMutableAudioMixInputParameters(track: lane)
            gain.setVolume(1 / Float(lanes.count), at: .zero)
            params.append(gain)
        }
        if timeline.duration < duration {
            timeline.insertEmptyTimeRange(CMTimeRange(start: timeline.duration, end: duration))
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        let reader = try AVAssetReader(asset: asset)
        let speech = try AVAssetReader(asset: timeline)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        var streams = [(AVAssetReaderOutput, AVAssetWriterInput)]()
        func attach(_ from: AVAssetReader, _ src: AVAssetReaderOutput, _ dst: AVAssetWriterInput) throws {
            guard from.canAdd(src), writer.canAdd(dst) else { throw Issue("Unsupported stream · مسار غير مدعوم") }
            src.alwaysCopiesSampleData = false
            from.add(src)
            writer.add(dst)
            streams.append((src, dst))
        }
        guard let description = try await video.load(.formatDescriptions).first else { throw Issue("Video format") }
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: description)
        picture.transform = try await video.load(.preferredTransform)
        try attach(reader, AVAssetReaderTrackOutput(track: video, outputSettings: nil), picture)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
                                      AVSampleRateKey: 48000, AVEncoderBitRateKey: 256000]
        let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2,
                                 AVSampleRateKey: 48000, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                                 AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let mixed = AVAssetReaderAudioMixOutput(audioTracks: timeline.tracks(withMediaType: .audio), audioSettings: pcm)
        mixed.audioMix = mix
        let dub = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        dub.extendedLanguageTag = project.target
        try attach(speech, mixed, dub)
        if mode == .alternate, let original {
            let alt = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            alt.extendedLanguageTag = project.source
            try attach(reader, AVAssetReaderTrackOutput(track: original, outputSettings: pcm), alt)
            let group = AVAssetWriterInputGroup(inputs: [dub, alt], defaultInput: dub)
            guard writer.canAdd(group) else { throw Issue("MOV · Audio track selection") }
            writer.add(group)
        }
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            if reader.status == .reading { reader.cancelReading() }
            if speech.status == .reading { speech.cancelReading() }
        }
        guard writer.startWriting(), reader.startReading(), speech.startReading() else {
            throw writer.error ?? reader.error ?? speech.error ?? Issue("AVAssetWriter")
        }
        writer.startSession(atSourceTime: .zero)
        var last = ProcessInfo.processInfo.systemUptime
        while !streams.isEmpty {
            try DubLimits.check()
            guard writer.status == .writing, reader.status != .failed, speech.status != .failed else {
                throw writer.error ?? reader.error ?? speech.error ?? Issue("Video export")
            }
            var moved = false
            for i in streams.indices.reversed() {
                let (source, input) = streams[i]
                guard input.isReadyForMoreMediaData else { continue }
                moved = true
                guard let sample = source.copyNextSampleBuffer() else {
                    input.markAsFinished()
                    streams.remove(at: i)
                    continue
                }
                guard input.append(sample) else { throw writer.error ?? Issue("Cannot copy this codec · تعذّر نسخ الترميز") }
                if input === picture {
                    let t = CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration.seconds
                    if t.isFinite { progress(min(1, max(0, t))) }
                }
            }
            if moved { last = ProcessInfo.processInfo.systemUptime }
            else {
                guard ProcessInfo.processInfo.systemUptime - last < 30 else { throw Issue("Video writer stalled · توقّف التصدير") }
                try await Task.sleep(for: .milliseconds(4))
            }
        }
        if let error = reader.error ?? speech.error { throw error }
        writer.endSession(atSourceTime: duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Issue("MOV") }
    }

    private static func burn(_ asset: AVAsset, video: AVAssetTrack, project: DubProject, output: URL,
                             progress: @escaping DubProgress) async throws {
        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: size).applying(transform)
        let duration = try await asset.load(.duration)
        let fps = try await video.load(.nominalFrameRate)
        let edit = AVMutableVideoComposition()
        edit.renderSize = bounds.size
        edit.frameDuration = CMTime(seconds: 1 / Double(fps > 0 ? min(fps, 60) : 30), preferredTimescale: 60000)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        edit.instructions = [instruction]
        let parent = CALayer(), picture = CALayer()
        parent.frame = CGRect(origin: .zero, size: bounds.size)
        picture.frame = parent.bounds
        parent.addSublayer(picture)
        let font = max(14, min(bounds.width * 0.055, bounds.height * 0.062))
        var ends: [Int] = []
        for cue in project.ordered {
            try DubLimits.check()
            let slot = ends.firstIndex { $0 <= cue.start } ?? ends.count
            if slot == ends.count { ends.append(cue.end) } else { ends[slot] = cue.end }
            let caption = CATextLayer()
            caption.frame = CGRect(x: bounds.width * 0.055, y: bounds.height * 0.045 + CGFloat(slot) * font * 3,
                                   width: bounds.width * 0.89, height: font * 2.95)
            guard caption.frame.maxY <= bounds.height else { throw Issue("Too many overlapping lines · تداخل في الأسطر") }
            caption.font = CTFontCreateUIFontForLanguage(.system, font, nil)
            caption.fontSize = font
            caption.foregroundColor = CGColor(gray: 1, alpha: 1)
            caption.backgroundColor = CGColor(gray: 0, alpha: 0.64)
            caption.cornerRadius = font * 0.23
            caption.alignmentMode = .center
            caption.isWrapped = true
            caption.string = cue.script
            caption.opacity = 0
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 1
            appear.toValue = 1
            appear.beginTime = AVCoreAnimationBeginTimeAtZero + Double(cue.start) / 1000
            appear.duration = Double(cue.end - cue.start) / 1000
            appear.isRemovedOnCompletion = false
            caption.add(appear, forKey: "caption")
            parent.addSublayer(caption)
        }
        edit.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: picture, in: parent)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality)
        else { throw Issue("Video encoder") }
        session.videoComposition = edit
        let states = session.states(updateInterval: 0.35)
        let watch = Task {
            for await state in states {
                if case .exporting(let current) = state { progress(current.fractionCompleted) }
            }
        }
        defer { watch.cancel() }
        try await session.export(to: output, as: .mov)
    }
}
