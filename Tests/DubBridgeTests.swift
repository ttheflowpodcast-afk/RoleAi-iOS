import Foundation
@main
struct DubBridgeTests {
    static func main() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cue = DubCue(start: 100, end: 3220, source: "اختبار\n多言語", speaker: "A")
        for format in DubCaptionFormat.allCases {
            let result = try DubCaptions.export([cue], as: format)
            let path = dir.appendingPathComponent("test." + format.ext)
            try result.write(to: path)
            let imported = try DubCaptions.read(path)
            precondition(imported.count == 1 && imported[0].source == cue.source &&
                         imported[0].start == 100 && imported[0].end == 3220)
        }
        let input = (0..<24000).map { sin(Float($0) * 0.025) }
        var output = [Float](repeating: 0, count: 20000)
        let ok = input.withUnsafeBufferPointer { p in
            output.withUnsafeMutableBufferPointer { resona_dialogue(p.baseAddress,p.count,$0.baseAddress,$0.count) }
        }
        precondition(ok == 1 && output.allSatisfy(\.isFinite))
        print("Swift/Rust ABI round-trip passed")
    }
}
