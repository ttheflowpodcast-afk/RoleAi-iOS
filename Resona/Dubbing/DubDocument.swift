import Foundation

struct DubWord: Codable, Sendable, Equatable {
    var text: String
    var start: Int
    var end: Int
}

struct DubOriginal: Codable, Sendable, Equatable {
    let source: String
    let translation: String
    let words: [DubWord]
    let start: Int
    let end: Int
}

struct DubCue: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    var start: Int
    var end: Int
    var source: String
    var translation = ""
    var speaker = "A"
    var words: [DubWord] = []
    var alternative: String?
    var uncertain: Bool?
    var qwenSuggestion: String?
    var proofSource: String?
    var proofTranslation: String?
    var original: DubOriginal?
    var recoveryEngine: String?

    var requiresReview: Bool {
        uncertain == true || alternative != nil || qwenSuggestion != nil || proofSource != nil || proofTranslation != nil
    }
    mutating func remember() {
        if original == nil {
            original = DubOriginal(source: source, translation: translation, words: words, start: start, end: end)
        }
    }
    mutating func dismissSuggestions() {
        uncertain = nil
        alternative = nil
        qwenSuggestion = nil
        proofSource = nil
        proofTranslation = nil
    }
    mutating func restore() {
        guard let original else { return }
        source = original.source
        translation = original.translation
        words = original.start == start && original.end == end ? original.words : []
        self.original = nil
        dismissSuggestions()
    }


    var script: String { translation.isEmpty ? source : translation }
    var valid: Bool {
        start >= 0 && start < end && end <= 86_400_000 &&
        !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var budget: Int { max(1, (end - start) * 14 / 1000) }

    static func timestamp(_ time: Int) -> String {
        String(format: "%02d:%02d:%02d.%03d", time / 3600000, time / 60000 % 60,
               time / 1000 % 60, time % 1000)
    }
}

struct DubVoice: Codable, Sendable, Equatable {
    var identifier = ""
    var profile = ""
}

struct DubProject: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    var title = ""
    var video: String?
    var backing: String?
    var duration = 0
    var source = "en-US"
    var target = "ar-SA"
    var voices: [String: DubVoice] = [:]
    var cues: [DubCue] = []
    var peaks: [Float] = []
    var revision = 1
    var recognition: String?
    var denoise: Bool?
    var groupSpeakers: Bool?

    var folder: URL { Self.root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static var root: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Dubbing", isDirectory: true) }
    var movie: URL? { video.map { folder.appendingPathComponent($0) } }
    var backgroundTrack: URL? { backing.map { folder.appendingPathComponent($0) } }
    var analysis: URL { folder.appendingPathComponent("Speech.caf") }
    var length: Int { video == nil ? cues.map(\.end).max() ?? 0 : duration }
    var needsTranslation: Bool { cues.contains { $0.translation.isEmpty } }
    var ordered: [DubCue] { cues.sorted { $0.start < $1.start } }

    mutating func edit(_ item: DubCue) throws {
        guard item.valid, video == nil || item.end <= duration else {
            throw Issue("Check the text and time range · تحقق من النص والتوقيت")
        }
        var line = item
        if let i = cues.firstIndex(where: { $0.id == line.id }) {
            let old = cues[i]
            let restored = old.original.map { line.original == nil && $0.source == line.source && $0.translation == line.translation } ?? false
            if old.start != line.start || old.end != line.end || (old.source != line.source && !restored) { line.words = [] }
            if !restored && (old.source != line.source || old.translation != line.translation) {
                var saved = old
                saved.remember()
                line.original = saved.original
            }
            if old.source != line.source || old.start != line.start || old.end != line.end { line.dismissSuggestions() }
            if old.translation != line.translation { line.proofTranslation = nil }
            if !restored && old.source != line.source && old.translation == line.translation { line.translation = "" }
            cues[i] = line
        } else { cues.append(line) }
        cues = ordered
    }

    // Bridge short pauses so the music does not pump between adjacent syllables.
    static func speechRanges(_ intervals: [Range<Int>], duration: Int) -> [Range<Int>] {
        var merged: [Range<Int>] = []
        for interval in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let a = max(0, interval.lowerBound), b = min(duration, interval.upperBound)
            guard a < b else { continue }
            if let last = merged.last, last.upperBound + 400 >= a {
                merged[merged.count - 1] = last.lowerBound..<max(b, last.upperBound)
            } else { merged.append(a..<b) }
        }
        return merged
    }

    func hasSignal(from start: Int, to end: Int) -> Bool {
        guard start >= 0, end > start, start / 50 < peaks.count else { return false }
        let region = peaks[(start / 50)..<min(peaks.count, (end + 49) / 50)]
        return region.contains { $0 >= 0.002 }
    }
}

enum DubCaptionFormat: UInt32, CaseIterable, Identifiable {
    case srt = 1, vtt, ass
    var id: UInt32 { rawValue }
    var ext: String { String(describing: self) }
}

enum DubCaptions {
    static func transform(_ input: Data, _ format: UInt32) throws -> Data {
        #if RESONA_RUST
        let error = Issue("Invalid captions, timing or encoding · تعذّرت قراءة النص أو التوقيت")
        return try input.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: UInt8.self)
            let n = resona_captions(src.baseAddress, src.count, format, nil, 0)
            guard n > 0 else { throw error }
            var bytes = Data(count: n)
            let written = bytes.withUnsafeMutableBytes { dst in
                resona_captions(src.baseAddress, src.count, format, dst.bindMemory(to: UInt8.self).baseAddress, n)
            }
            guard written == n else { throw error }
            return bytes
        }
        #else
        throw Issue("Build with Scripts/rust.sh and RESONA_RUST")
        #endif
    }

    static func read(_ url: URL) throws -> [DubCue] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: 8_388_609) ?? Data()
        guard data.count <= 8_388_608 else { throw Issue("Subtitles · 8 MB maximum") }
        let utf8 = data.starts(with: [0xfe,0xff]) || data.starts(with: [0xff,0xfe])
            ? String(data: data, encoding: .utf16).map { Data($0.utf8) } ?? data : data
        let result = try transform(utf8, 0)
        return try String(decoding: result, as: UTF8.self).split(separator: "\n").map { line in
            let row = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard row.count == 4, let start = Int(row[0]), let end = Int(row[1]) else { throw Issue("Subtitles") }
            return DubCue(start: start, end: end, source: row[3].replacingOccurrences(of: "\u{2028}", with: "\n"),
                          speaker: row[2].isEmpty ? "A" : String(row[2]))
        }.sorted { $0.start < $1.start }
    }

    static func export(_ cues: [DubCue], as format: DubCaptionFormat) throws -> Data {
        func field(_ text: String) -> String {
            text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "\u{2028}")
        }
        let rows = cues.map { "\($0.start)\t\($0.end)\t\(field($0.speaker))\t\(field($0.script))" }
        return try transform(Data(rows.joined(separator: "\n").utf8), format.rawValue)
    }
}

actor DubStore {
    struct Entry: Identifiable, Sendable {
        let id: UUID
        let title: String
        let modified: Date
    }
    private let fm = FileManager.default
    func prepare(_ project: DubProject) throws {
        var folder = project.folder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }
    func save(_ project: DubProject) throws {
        try prepare(project)
        var document = project
        if !document.peaks.isEmpty {
            let envelope = project.folder.appendingPathComponent("Envelope.f32")
            if !fm.fileExists(atPath: envelope.path) {
                try project.peaks.withUnsafeBytes { try Data($0).write(to: envelope, options: .atomic) }
            }
            document.peaks = []
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        let target = project.folder.appendingPathComponent("project.json")
        if (try? Data(contentsOf: target, options: .mappedIfSafe)) != data {
            try data.write(to: target, options: .atomic)
        }
    }
    func open(_ id: UUID) throws -> DubProject {
        let url = DubProject.root.appendingPathComponent(id.uuidString).appendingPathComponent("project.json")
        var project = try JSONDecoder().decode(DubProject.self, from: Data(contentsOf: url))
        guard project.id == id, project.revision == 1,
              project.backing.map({ $0.hasPrefix("Background-") && !$0.contains("/") }) ?? true,
              project.video.map({ $0.hasPrefix("Source.") && !$0.contains("/") }) ?? true else { throw Issue("Project format") }
        let envelope = project.folder.appendingPathComponent("Envelope.f32")
        if project.peaks.isEmpty && project.video != nil && fm.fileExists(atPath: envelope.path) {
            let data = try Data(contentsOf: envelope, options: .mappedIfSafe)
            guard data.count % 4 == 0 && data.count < 8_000_000 else { throw Issue("Waveform") }
            project.peaks = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        return project
    }
    func list() throws -> [Entry] {
        if !fm.fileExists(atPath: DubProject.root.path) { return [] }
        let folders = try fm.contentsOfDirectory(at: DubProject.root, includingPropertiesForKeys: nil)
        return folders.compactMap { url -> Entry? in
            struct Title: Decodable { let title: String }
            guard let id = UUID(uuidString: url.lastPathComponent),
                  let data = try? Data(contentsOf: url.appendingPathComponent("project.json"), options: .mappedIfSafe),
                  let project = try? JSONDecoder().decode(Title.self, from: data) else { return nil }
            let date = try? url.appendingPathComponent("project.json").resourceValues(forKeys: [.contentModificationDateKey])
            return Entry(id: id, title: project.title, modified: date?.contentModificationDate ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }
    func remove(_ id: UUID) throws {
        try fm.removeItem(at: DubProject.root.appendingPathComponent(id.uuidString))
    }
    func export(_ project: DubProject, format: DubCaptionFormat) throws -> URL {
        let url = project.folder.appendingPathComponent("Resona." + format.ext)
        try DubCaptions.export(project.ordered, as: format).write(to: url, options: .atomic)
        return url
    }
}
