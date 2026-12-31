@preconcurrency import AVFoundation
import Foundation

actor Library {
    static let shared = Library()
    private let fm = FileManager.default
    private var engine: Whisper?
    private var occupied = false

    func sessions() throws -> [Session] {
        try fm.createDirectory(at:Session.root,withIntermediateDirectories:true)
        let dirs = try fm.contentsOfDirectory(at:Session.root,includingPropertiesForKeys:nil)
        return dirs.compactMap { folder -> Session? in
            guard let data = try? Data(contentsOf:folder.appendingPathComponent("Session.json")),
                  let project = try? JSONDecoder().decode(Session.self,from:data),
                  project.id.uuidString == folder.lastPathComponent,
                  project.media == URL(fileURLWithPath:project.media).lastPathComponent else { return nil }
            return project
        }.sorted { $0.created > $1.created }
    }

    func save(_ session: Session) throws {
        let file = session.folder.appendingPathComponent("Session.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(session)
        if (try? Data(contentsOf:file)) != data {
            try data.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    func delete(_ session: Session) throws {
        guard !occupied else { throw Problem(copyText("Wait for processing","انتظر اكتمال المعالجة")) }
        try fm.removeItem(at:session.folder)
    }

    func importMedia(_ source: URL, from language: String, to target: String, progress: ProgressSink) async throws -> Session {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url:source)
        let duration = try await asset.load(.duration).seconds
        let videos = try await asset.loadTracks(withMediaType:.video)
        guard duration.isFinite, duration > 0, duration < 24*3600, try await asset.load(.isPlayable),
              try await !asset.loadTracks(withMediaType:.audio).isEmpty else {
            throw Problem(copyText("Choose a playable file with audio.", "اختر ملفًا قابلًا للتشغيل يحتوي على صوت."))
        }
        let item = Session(title:source.deletingPathExtension().lastPathComponent,media:"Media."+source.pathExtension,
                           duration:Int((duration*1000).rounded(.up)),hasVideo:!videos.isEmpty,source:language,target:target)
        var folder = item.folder
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var saved = false
        defer { if !saved { try? fm.removeItem(at:folder) } }
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let input = try FileHandle(forReadingFrom:source)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        try input.seek(toOffset:0)
        guard size > 0, size < UInt64(max(0,ModelVault.free(folder)-500_000_000)),
              fm.createFile(atPath:item.url.path,contents:nil) else {
            throw Problem(copyText("Check available storage.", "تحقّق من المساحة المتاحة."))
        }
        let output = try FileHandle(forWritingTo:item.url)
        defer { try? output.close() }
        var count = 0
        while let data = try input.read(upToCount:2<<20), !data.isEmpty {
            try Task.checkCancellation()
            try output.write(contentsOf:data)
            count += data.count
            progress(copyText("Importing","الاستيراد"),Double(count)/Double(size))
        }
        guard count == size else { throw Problem("Incomplete media") }
        try Task.checkCancellation()
        try save(item)
        saved = true
        return item
    }

    func clearMemory() { engine = nil }
    func handles() -> Int { engine?.residentCount ?? 0 }

    func transcribe(_ original: Session, progress: @escaping ProgressSink,
                    checkpoint: @Sendable (Session) -> Void) async throws -> Session {
        guard !occupied else { throw Problem(copyText("Still processing","تستمر المعالجة")) }
        occupied = true
        defer { occupied = false }
        let catalog = try await ModelVault.shared.acquire()
        do {
            var item = original
            let asset = AVURLAsset(url:item.url)
            guard let track = try await asset.loadTracks(withMediaType:.audio).first else { throw Problem("Audio") }
            if engine == nil { engine = try Whisper(root:ModelVault.root,catalog:catalog) }
            while item.cursor < item.duration {
                try Whisper.check()
                let a = item.cursor
                let b = min(item.duration,a+30000)
                let ratio = Double(a)/Double(item.duration)
                let status = Line.clock(a)+" / "+Line.clock(item.duration)
                progress(status,ratio)
                var pcm = try Self.samples(asset,track,a,b)
                let span = b == item.duration ? b-a : Self.breakPoint(pcm)
                if pcm.count > span*16 { pcm.removeLast(pcm.count-span*16) }
                if pcm.contains(where:{ abs($0) > 0.0004 }) {
                    guard let engine else { throw Problem(copyText("Resume recognition", "استأنف التفريغ")) }
                    let rows = try engine.recognize(pcm,language:item.source,offset:a) { label,_ in
                        progress(label+" · "+status,ratio)
                    }
                    item.lines.append(contentsOf:rows)
                }
                try Task.checkCancellation()
                item.cursor += span
                if item.complete && item.lines.isEmpty { throw Problem(copyText("No speech detected. Check the source language.", "لم يُرصد كلام. تحقّق من لغة المصدر.")) }
                try save(item)
                checkpoint(item)
            }
            await ModelVault.shared.release()
            return item
        } catch {
            await ModelVault.shared.release()
            throw error
        }
    }

    /// The original multilingual checkpoint supports direct speech translation
    /// into English. Only run this optional comparison for the selected line.
    func secondReading(_ row: Line, in project: Session) async throws -> String {
        guard !occupied, project.target == "en", project.source != "en", row.end > row.start,
              row.start >= 0, row.end <= project.duration, row.end - row.start <= 30000 else {
            throw Problem(copyText("Choose a line up to 30 seconds.","اختر جملة لا تتجاوز ٣٠ ثانية."))
        }
        occupied = true
        defer { occupied = false }
        let catalog = try await ModelVault.shared.acquire()
        do {
            let asset = AVURLAsset(url:project.url)
            guard let track = try await asset.loadTracks(withMediaType:.audio).first else { throw Problem("Audio") }
            let pcm = try Self.samples(asset,track,row.start,row.end)
            if engine == nil { engine = try Whisper(root:ModelVault.root,catalog:catalog) }
            guard let engine else { throw Problem("Whisper") }
            let rows = try engine.recognize(pcm,language:project.source,offset:0,englishTranslation:true) { _,_ in }
            let text = rows.map(\.original).joined(separator:" ")
            guard !text.isEmpty else { throw Problem(copyText("No translation for this line.","لا توجد ترجمة لهذه الجملة.")) }
            await ModelVault.shared.release()
            return text
        } catch {
            await ModelVault.shared.release()
            throw error
        }
    }

    // Prefer a low-energy boundary over cutting words at exactly 30 seconds.
    private static func breakPoint(_ pcm: [Float]) -> Int {
        var best = 29000, energy = Double.infinity
        for start in stride(from:24500,through:29800,by:50) {
            let sum = pcm[start*16..<(start+150)*16].reduce(0.0) { $0+Double($1*$1) }
            if sum <= energy { energy = sum; best = start+75 }
        }
        return best
    }

    private static func samples(_ asset: AVAsset, _ track: AVAssetTrack, _ a: Int, _ b: Int) throws -> [Float] {
        let reader = try AVAssetReader(asset:asset)
        reader.timeRange = CMTimeRange(start:time(a),end:time(b))
        let out = AVAssetReaderTrackOutput(track:track,outputSettings:[
            AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:16000,AVNumberOfChannelsKey:1,
            AVLinearPCMIsFloatKey:true,AVLinearPCMBitDepthKey:32,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { throw Problem("Audio stream unavailable") }
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? Problem("Audio decode") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var pcm = [Float](repeating:0,count:(b-a)*16)
        while let buffer = out.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { throw Problem("PCM") }
            let t = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            guard t.isFinite, abs(t)<100000 else { throw Problem("Invalid time") }
            let pos = Int((t*16000).rounded())-a*16
            let from = max(-pos,0), to = max(pos,0)
            let count = min(CMBlockBufferGetDataLength(block)/4-from,pcm.count-to)
            guard count > 0 else { continue }
            let result = pcm.withUnsafeMutableBytes { data in
                CMBlockBufferCopyDataBytes(block,atOffset:from*4,dataLength:count*4,destination:data.baseAddress!.advanced(by:to*4))
            }
            guard result == noErr else { throw Problem("PCM read") }
        }
        guard reader.status == .completed else { throw reader.error ?? Problem("Incomplete audio") }
        return pcm
    }
}

func time(_ milliseconds: Int) -> CMTime {
    CMTime(value:Int64(milliseconds),timescale:1000)
}
