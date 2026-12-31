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
    if pack == .whisper || pack == .omni {
        precondition(Set(pack.files.map(\.sha)).count == pack.files.count)
    }
    precondition(Set(pack.files.map(\.transferID)).count == pack.files.count)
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
var checkedBytes = 0
let matched = try asset.matches(scratch) { checkedBytes = $0 }
precondition(matched && checkedBytes == 3)
try Data("abd".utf8).write(to: scratch)
precondition((try? asset.verify(scratch)) == nil)
precondition((try? asset.matches(scratch)) == false)
try FileManager.default.removeItem(at: scratch)
precondition((try? asset.matches(scratch)) == nil)
var recovered = project
recovered.cues[0].recoveryEngine = DubRecognition.apple.rawValue
let restored = try JSONDecoder().decode(DubProject.self, from: JSONEncoder().encode(recovered))
precondition(restored.cues.first?.recoveryEngine == "Apple Speech")
print("Verified speech packs, damaged bytes, language routing, overlap, CTC and manual review")

let allAssets = DubPack.allCases.flatMap(\.files)
precondition(Set(allAssets.map(\.transferID)).count == allAssets.count)
precondition(allAssets.allSatisfy { $0.transferID.utf8.count < 220 })
precondition(DubPack.qwen.bytes == 2669697548 && DubPack.marks.bytes == 151859928 && DubPack.proof.bytes == 2912872831)
precondition((try? DubRecognition.qwen.resolve(whisper: true, omni: false, locale: "ar-MA", qwen: true)) == .qwen)
precondition((try? DubRecognition.qwen.resolve(whisper: true, omni: false, locale: "ar-MA")) == nil)
precondition((try? DubRecognition.qwen.resolve(whisper: true, omni: true, locale: "sw", qwen: true)) == nil)
precondition(DubReviewRules.addition(label: 2, probability: 0.98, word: "سلام", next: "عليك", locale: "ar-MA") == "،")
precondition(DubReviewRules.addition(label: 2, probability: 0.99, word: "1.2", next: "hello", locale: "en-US").isEmpty)
precondition(DubReviewRules.addition(label: 1, probability: 0.96, word: "hello", next: nil, locale: "en-US").isEmpty)
precondition(DubReviewRules.proposal("<|im_end|>", for: "Hello") == nil)
let timed = DubCue(start: 0, end: 1150, source: "واش  غادي", translation: "Ready 1.25",
                   words: [DubWord(text: "واش", start: 0, end: 600)])
var marked = timed
DubReviewRules.mark(&marked, value: "Ready 125", target: true)
DubReviewRules.mark(&marked, value: "Ready 1.25.", target: true)
DubReviewRules.mark(&marked, value: "هل ستذهب", target: false)
DubReviewRules.mark(&marked, value: "واشغادي", target: false)
precondition(marked == timed)
DubReviewRules.mark(&marked, value: "واش، غادي", target: false)
precondition(marked.source == "واش، غادي" && marked.words == timed.words)
marked.proofSource = "واش غادي؟"
marked.proofTranslation = "Going?"
precondition(marked.requiresReview)
var checked = DubProject(cues: [marked])
marked.source = "واش غادي؟"
try checked.edit(marked)
precondition(!checked.cues[0].requiresReview && checked.cues[0].words.isEmpty && checked.cues[0].translation.isEmpty)
var revert = try JSONDecoder().decode(DubCue.self, from: JSONEncoder().encode(checked.cues[0]))
revert.restore()
try checked.edit(revert)
precondition(checked.cues[0] == timed)
print("Review pack routing, punctuation safety, dialect preservation and timed undo passed")
for pack in [DubPack.whisper, .omni, .qwen] { precondition(pack.derivedBundles.isEmpty) }
precondition(DubPack.marks.derivedBundles.count == 1 && DubPack.proof.derivedBundles.count == 4)
for pack in DubPack.allCases {
    for cache in pack.derivedBundles {
        precondition(cache.pathExtension == "mlmodelc")
        precondition(!pack.files.contains { pack.path($0).path.hasPrefix(cache.path + "/") })
    }
}
print("Speech cache cleanup excludes every downloaded asset")
