let words = DubRecognition.decode([0,4,4,0,4,5,6,7,1,99], vocabulary: ["","","","","أ","ه","ل","ا"], offset: 1000, limit: 1150)
precondition(words.map(\.text).joined() == "أأهلا")
precondition(words.first?.start == 1020 && words.first?.end == 1060 && words.last?.end == 1150)
let left = DubRecognition.owned(words, in: 0..<1090)
let right = DubRecognition.owned(words, in: 1090..<1200)
precondition(left + right == words)
let mode = try DubRecognition.automatic.resolve(whisper: true, omni: false, locale: "ar-MA")
precondition(mode == .whisper)
let fallback = try DubRecognition.automatic.resolve(whisper: false, omni: true, locale: "fr-FR")
precondition(fallback == .apple)
precondition((try? DubRecognition.review.resolve(whisper: true, omni: false, locale: "en-US")) == nil)
precondition(Set(DubRecognition.locales).count == DubRecognition.locales.count)
var project = DubProject()
let line = DubCue(start: 0, end: 800, source: "Hello", translation: "مرحبا", alternative: "Hallo", uncertain: true)
DubRecognition.append(line, to: &project.cues)
DubRecognition.append(line, to: &project.cues)
precondition(project.cues.count == 1)
var fixed = line
fixed.source = "Hallo"
try project.edit(fixed)
precondition(project.cues.first?.alternative == nil && project.cues.first?.translation == "")
for pack in DubPack.allCases {
    precondition(Set(pack.files.map(\.sha)).count == pack.files.count)
    precondition(Set(pack.files.map(\.path)).count == pack.files.count)
    for file in pack.files {
        precondition(file.sha.count == 64 && file.sha.allSatisfy(\.isHexDigit) && file.bytes > 0)
        precondition(file.remote.hasPrefix("https://huggingface.co/") && !file.remote.contains("main/"))
        precondition(!file.path.contains("..") && !file.path.hasPrefix("/"))
    }
}
precondition(DubPack.whisper.bytes == 3093085431 && DubPack.omni.bytes == 977951625)
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: scratch) }
let asset = DubAsset(path: "test", bytes: 3, sha: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", remote: "")
try Data("abc".utf8).write(to: scratch)
try asset.verify(scratch)
try Data("abd".utf8).write(to: scratch)
precondition((try? asset.verify(scratch)) == nil)
print("Verified speech packs, damaged bytes, language routing, overlap, CTC and manual review")
