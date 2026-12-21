import Foundation

enum ModelInstall {
    static func unpack(_ source: URL, into stage: URL, isFolder: Bool,
                       progress: (String) -> Void) throws {
        let fm = FileManager.default
        let archive = isFolder ? nil : try ModelArchive(source)
        var folder = source
        if isFolder && fm.fileExists(atPath: source.appendingPathComponent("Models/features.f32").path) {
            folder = source.appendingPathComponent("Models")
        }
        let extended = AdditionalModels.hashes.keys.contains { key in
            archive?.contains(key) ?? fm.fileExists(atPath: folder.appendingPathComponent(key).path)
        }
        let pro = PremiumModels.hashes.keys.contains { key in
            guard key.contains("Pro") else { return false }
            return archive?.contains(key) ?? fm.fileExists(atPath: folder.appendingPathComponent(key).path)
        }
        let premium = PremiumModels.hashes.keys.contains { key in
            guard key.contains("Fast") else { return false }
            return archive?.contains(key) ?? fm.fileExists(atPath: folder.appendingPathComponent(key).path)
        }
        let wide = StudioModels.hashes.keys.contains { key in
            archive?.contains(key) ?? fm.fileExists(atPath: folder.appendingPathComponent(key).path)
        }
        let master = pro && wide
        guard !pro || premium || master else { throw Issue("Incomplete Pro archive") }
        guard !wide || extended else { throw Issue("V4 · الأرشيف غير مكتمل") }
        guard !(premium && extended) else { throw Issue("اختر أرشيف إصدار واحد فقط") }
        var extra = premium ? PremiumModels.hashes : (extended ? AdditionalModels.hashes : [:])
        if wide { extra.merge(StudioModels.hashes) { first,_ in first } }
        if master { extra.merge(PremiumModels.hashes.filter { $0.key.contains("Pro") }) { first,_ in first } }
        let speaker = archive?.contains("SpeakerPrintIn.f32") == true
        let flow = archive?.contains("MeanStepIn.f32") == true
        guard !(speaker || flow) || !(extended || premium || wide) else { throw Issue("Mixed ZIP") }
        let hashes = speaker ? SpeakerFiles.hashes : flow ? FlowFiles.hashes : ModelFiles.hashes.merging(extra) { first,_ in first }
        let total = speaker ? SpeakerFiles.bytes : flow ? FlowFiles.bytes : 422_855_220 + (master ? 13703657 : 0) + (wide ? StudioModels.bytes : 0) + (premium ? PremiumModels.bytes : extended ? AdditionalModels.bytes : 0)
        var processed = 0
        var last = -1
        for path in hashes.keys.sorted() {
            try Task.checkCancellation()
            let url = stage.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let present = archive?.contains(path) ?? fm.fileExists(atPath: folder.appendingPathComponent(path).path)
            let split = !present && path == "Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
            let names = split ? (0..<8).map { path + ".part0" + String($0) } : [path]
            guard fm.createFile(atPath: url.path, contents: nil) else { throw Issue("تعذر إنشاء " + path) }
            let sink = try FileHandle(forWritingTo: url)
            defer { try? sink.close() }
            var hash = ModelDigest()
            func accept(_ data: Data) throws {
                try Task.checkCancellation()
                processed += data.count
                guard processed <= total else { throw Issue("حجم غير متوقع · " + path) }
                data.withUnsafeBytes { hash.update($0) }
                try sink.write(contentsOf: data)
                let percent = processed * 100 / total
                if percent != last {
                    last = percent
                    progress("SHA-256 · \(percent)%")
                }
            }
            for name in names {
                if let archive {
                    try archive.stream(name, consume: accept)
                } else {
                    let file = try FileHandle(forReadingFrom: folder.appendingPathComponent(name))
                    defer { try? file.close() }
                    while let data = try file.read(upToCount: 1048576), !data.isEmpty { try accept(data) }
                }
            }
            let digest = hash.finalize().map { String(format: "%02x",$0) }.joined()
            guard digest == hashes[path] else { throw Issue("فشل التحقق من الملف · " + path) }
        }
        guard processed == total else { throw Issue("ملفات النماذج غير مكتملة") }
        if extended || premium {
            var recipes = premium ? PremiumModels.weights : AdditionalModels.weights
            if wide { recipes.merge(StudioModels.weights) { first,_ in first } }
            if master { recipes.merge(PremiumModels.weights.filter { $0.key.hasSuffix("Pro") }) { first,_ in first } }
            for key in recipes.keys.sorted() {
                progress((master ? "V5 · " : wide ? "V4 · " : premium ? "V3 · " : "V2 · ") + key)
                try assemble(stage,name: key)
            }
        }
    }
}
