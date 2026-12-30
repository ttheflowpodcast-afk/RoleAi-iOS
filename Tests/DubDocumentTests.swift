var dub = DubProject()
let first = DubCue(start: 0, end: 1200, source: "Test", translation: "اختبار",
                   words: [DubWord(text: "Test", start: 0, end: 1000)])
try dub.edit(first)
try dub.edit(DubCue(start: 1100, end: 2700, source: "Next"))
precondition(dub.length == 2700 && dub.needsTranslation)
let disk = try JSONEncoder().encode(dub)
let restored = try JSONDecoder().decode(DubProject.self, from: disk)
precondition(restored == dub)
var changed = first
changed.source = "Correction"
try dub.edit(changed)
precondition(dub.cues.allSatisfy { $0.translation.isEmpty } && dub.cues[0].words.isEmpty)
dub.peaks = [0,0,0,0.1,0]
precondition(!dub.hasSignal(from: 0, to: 150))
precondition(dub.hasSignal(from: 140, to: 200))
precondition(DubProject.speechRanges([3000..<9000, 100..<800, 700..<1100, 1460..<1890], duration: 5000) == [100..<1890,3000..<5000])
precondition(DubCue.timestamp(3600123) == "01:00:00.123")
do {
    try dub.edit(DubCue(start: 200, end: 200, source: "Bad"))
    fatalError("Empty interval")
} catch {}
print("Dubbing document and mix tests passed")
var groups = DubGrouping(threshold: 0.55)
precondition(groups.assign([0, 0]) == nil)
precondition(groups.assign([1, 0]) == "A")
precondition(groups.assign([0, 3]) == "B")
precondition(groups.assign([1, 0.1]) == "A")
precondition(groups.assign([.nan, 0]) == nil)
precondition(groups.assign([1, 2, 3]) == nil)
print("Speaker centroid updates, labels and rejection checks passed")
