for template in StudioTemplate.allCases {
    let graph = template.graph()
    let bytes = try JSONEncoder().encode(graph)
    let restored = try WorkflowGraph.read(bytes)
    precondition(restored == graph)
    let output = graph.nodes.filter { $0.kind == .preview }.map(\.id)
    let order = try restored.ordered(outputs:output)
    precondition(order.count == graph.nodes.count)
    for link in graph.links {
        let a = order.firstIndex { $0.id == link.from }!
        let b = order.firstIndex { $0.id == link.to }!
        precondition(a < b)
    }
}
var original = StudioTemplate.mastering.graph()
let first = original.nodes[1].id
let final = original.nodes.last!.id
let valid = original
do { try original.connect(final,first,0); fatalError("Accepted cycle") } catch {}
precondition(original == valid)
do { try original.connect(original.nodes[0].id,first,0); fatalError("Accepted duplicate") } catch {}
var music = StudioTemplate.song.graph()
do { try music.connect(music.nodes[0].id,music.nodes.last!.id,0); fatalError("Accepted wrong type") } catch {}
music.links.removeLast()
do { _ = try music.ordered(outputs:[music.nodes.last!.id]); fatalError("Missing input") } catch {}
var invalid = valid
invalid.nodes.append(invalid.nodes[0])
do { _ = try invalid.ordered(); fatalError("Duplicate ID") } catch {}
for count in [10,25,50,100,200] {
    var graph = WorkflowGraph()
    graph.nodes.append(WorkflowNode(.audio))
    for _ in 1..<count {
        let node = WorkflowNode(.gain)
        graph.links.append(NodeConnection(from:graph.nodes.last!.id,to:node.id,slot:0))
        graph.nodes.append(node)
    }
    let elapsed = ContinuousClock().measure {
        graph.layout()
        for frame in 0..<60 {
            let size = CGSize(width:390,height:690)
            graph.camera.center.x = CGFloat(frame)*30
            graph.camera.zoom = 0.15+CGFloat(frame)*0.025
            let p = graph.nodes[frame%count].port(nil)
            let world = graph.camera.world(graph.camera.screen(p,size),size)
            precondition(abs(p.x-world.x) < 0.001 && abs(p.y-world.y) < 0.001)
            _ = graph.bounds()
        }
    }
    let sorted = try graph.ordered(outputs:[graph.nodes.last!.id])
    precondition(sorted.count == count)
    print("Graph math only · \(count) nodes, layout and 60 camera/bounds iterations: \(elapsed)")
}
print("Workflow templates, round trips, dependency order and invalid edges passed")
let apiPrompt = Data(#"{"1":{"class_type":"LoadAudio","inputs":{"audio":"external.wav"}},"2":{"class_type":"AudioAdjustVolume","inputs":{"volume":-3,"audio":["1",0]}},"3":{"class_type":"PreviewAudio","inputs":{"audio":["2",0]}}}"#.utf8)
let imported = try ComfyAudioImport.read(apiPrompt)
precondition(imported.nodes.count == 3 && imported.links.count == 2)
precondition(imported.nodes[0].text("Recording").isEmpty && imported.nodes[1].number("Gain (dB)") == -3)
do {
    _ = try ComfyAudioImport.read(Data(#"{"1":{"class_type":"Unknown","inputs":{}}}"#.utf8))
    fatalError("Imported unsupported script")
} catch {}
print("ComfyUI audio mapping and unsupported-class rejection passed")

for template in [StudioTemplate.song,.instrumental,.remix,.arabic,.darija] {
    var g = template.graph()
    let encoder = g.nodes.first { $0.kind == .encode }!.id
    let originalLinks = g.links
    try g.attachMusic("reference.wav",to:encoder)
    let input = g.upstream(encoder,4)!
    precondition(g.node(input)?.text("Recording") == "reference.wav")
    precondition(g.links.dropLast().elementsEqual(originalLinks))
    let restored = try WorkflowGraph.read(JSONEncoder().encode(g))
    precondition(restored == g)
    let plan = try g.ordered(outputs:[encoder]).map(\.id)
    precondition(plan.contains(input) && plan.last == encoder)
    do { try g.attachMusic("other.wav",to:encoder); fatalError("Replaced reference") } catch {}
    precondition(restored == g)
}
var personal = StudioTemplate.personal.graph()
let originalVoice = personal
let conditioning = personal.nodes.first { $0.kind == .encode }!.id
do { try personal.attachMusic("other.wav",to:conditioning); fatalError("Replaced personal voice") } catch {}
precondition(personal == originalVoice)
print("Music reference binding, branch preservation and persistence passed")

let visual = Data(#"{"nodes":[{"id":7,"type":"LoadAudio","pos":[12,6]},{"id":9,"type":"AudioAdjustVolume","inputs":[{"name":"audio","link":3}],"widgets_values":[-6],"pos":[300,6]},{"id":11,"type":"PreviewAudio","inputs":[{"name":"audio","link":4}],"pos":[600,6]}],"links":[[3,7,0,9,0,"AUDIO"],[4,9,0,11,0,"AUDIO"]]}"#.utf8)
let converted = try ComfyAudioImport.read(visual)
precondition(converted.nodes.first(where: { $0.kind == .gain })?.position.x == 300)
let roundTrip = try ComfyAudioImport.read(ComfyAudioImport.export(converted))
precondition(roundTrip.links.count == 2 && roundTrip.nodes[1].number("Gain (dB)") == -6)
let visualV1 = Data(#"{"nodes":[{"id":4,"type":"EmptyAudio","widgets_values":[2,48000,2]},{"id":"p","type":"PreviewAudio","inputs":[{"name":"audio","link":6}]}],"links":[{"id":6,"origin_id":4,"origin_slot":0,"target_id":"p","target_slot":0}]}"#.utf8)
let clip = try ComfyAudioImport.read(visualV1)
precondition(clip.links.count == 1 && clip.nodes.first?.kind == .silence)
let split = try ComfyAudioImport.read(Data(#"{"1":{"class_type":"LoadAudio","inputs":{}},"2":{"class_type":"SplitAudioChannels","inputs":{"audio":["1",0]}},"3":{"class_type":"JoinAudioChannels","inputs":{"audio_left":["2",1],"audio_right":["2",0]}}}"#.utf8))
precondition(split.nodes.count == 4 && split.links.count == 4)
let stereo = try AudioRouting.combine([[1,0],[1,0]],[[0],[0.25]],node:WorkflowNode(.stereo))
precondition(stereo == [[1],[0.25]])
var merge = WorkflowNode(.audioMerge)
merge.values["Operation"] = "add"
let combined = try AudioRouting.combine([[1,1],[1,1]],[[1],[0]],node:merge)
precondition(combined == [[1,0.5],[0.5,0.5]])
print("ComfyUI visual links, API round trip, channel routing and peak normalization passed")

func testMemo() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:url) }
    var memo = WorkflowMemo(root:url)
    try memo.prepare()
    func key(_ input:String,_ gain:String) throws -> String {
        try WorkflowFingerprint(revision:"1",kind:.gain,values:["Gain (dB)":gain],bypass:false,inputs:["0":input],external:[]).key()
    }
    let first = try key("source","3"), same = try key("source","3"), edited = try key("source","4"), other = try key("new","3")
    precondition(first == same && first != edited && first != other)
    let input:[Float] = [0,0.123456,-1,Float.leastNonzeroMagnitude]
    try memo.store(input,frames:150,key:first)
    var reopened = WorkflowMemo(root:url)
    try reopened.prepare()
    precondition(reopened.tensor(first)?.samples == input && reopened.tensor(first)?.frames == 150)
    reopened.limit = 1
    try reopened.store(input,frames:150,key:edited)
    precondition(reopened.tensor(edited) == nil && reopened.tensor(first) != nil)
    try Data(repeating:0,count:84).write(to:url.appendingPathComponent(first+".tensor"))
    precondition(reopened.tensor(first) == nil)
    try reopened.purge()
    precondition(!FileManager.default.fileExists(atPath:url.path))
}
try testMemo()
print("Persistent render identity, restoration, capacity and corrupt tensor rejection passed")

let visualData = try ComfyAudioImport.visualExport(converted)
let fromVisual = try ComfyAudioImport.read(visualData)
precondition(fromVisual.links.count == 2 && fromVisual.nodes[1].number("Gain (dB)") == -6)
let foreign = try ComfyDocument(Data(#"{"prompt":{"1":{"class_type":"Custom","inputs":{"number":2}},"2":{"class_type":"Other","inputs":{"x":["1",0]}}},"extra":{"keep":true}}"#.utf8))
let changedDoc = try foreign.editing("1",change:["class_type":"Custom","inputs":["number":3]])
let reparsed = try ComfyDocument(changedDoc)
let object = try JSONSerialization.jsonObject(with:changedDoc) as! [String:Any]
precondition(reparsed.items[1].inputs == ["1"] && (object["extra"] as? [String:Bool])?["keep"] == true)
let settings = try ComfyDocument(Data(#"{"a":{"class_type":"TextEncodeAceStepAudio1.5","inputs":{"tags":"Oud","lyrics":"[Instrumental]","bpm":112,"seed":56,"duration":12,"language":"ar","timesignature":"4","keyscale":"D minor"}}}"#.utf8))
let adapted = try settings.song("a")
precondition(adapted.nodes.first(where:{$0.kind == .details})?.number("Duration") == 12)
precondition(adapted.nodes.first(where:{$0.kind == .lyrics})?.text("Language") == "ar")
print("Visual export, foreign metadata retention and ACE-Step control transfer passed")

for template in [StudioTemplate.narrator, .dubbing] {
    let graph = template.graph()
    for data in try [ComfyAudioImport.visualExport(graph), ComfyAudioImport.export(graph)] {
        let restored = try ComfyAudioImport.read(data)
        let sequence = try restored.ordered(outputs: restored.nodes.filter { $0.kind == .preview }.map(\.id))
        precondition(sequence.map(\.kind) == graph.nodes.map(\.kind))
        precondition(sequence[1].text("Recognition") == "Auto")
        precondition(!template.needsACE)
    }
}
var subtitleGraph = StudioTemplate.narrator.graph()
subtitleGraph.nodes.removeLast()
subtitleGraph.links.removeLast()
subtitleGraph.nodes[2] = WorkflowNode(.captions)
subtitleGraph.links[1] = NodeConnection(from: subtitleGraph.nodes[1].id, to: subtitleGraph.nodes[2].id, slot: 0)
let subtitles = try ComfyAudioImport.read(ComfyAudioImport.visualExport(subtitleGraph))
precondition(subtitles.nodes.last?.text("Format") == "srt")
subtitleGraph.nodes[2].values["Format"] = "../tmp"
precondition((try? subtitleGraph.ordered()) == nil)
subtitleGraph.nodes[2].values["Format"] = "ass"
subtitleGraph.links[1] = NodeConnection(from: subtitleGraph.nodes[0].id, to: subtitleGraph.nodes[2].id, slot: 0)
precondition((try? subtitleGraph.ordered()) == nil)
print("Speech graph types, templates, ComfyUI visual/API round trips and invalid wiring passed")

let dialogue = DubProject(title: "Private project", video: "Private movie.mov", source: "ar-MA", target: "fr-FR",
                          cues: [DubCue(start: 0, end: 710, source: "Private sentence")])
for preset in DubWorkflow.allCases {
    let graph = preset.graph(dialogue, installed: Set(DubPack.allCases))
    let order = try graph.ordered(outputs: [graph.nodes.last!.id])
    precondition(order.map(\.kind) == graph.nodes.map(\.kind))
    if preset == .translate {
        precondition(order.map(\.kind) == [.projectLines,.verifySpeech,.translate,.punctuation,.proofread,.reviewOutput])
    }
    for data in try [ComfyAudioImport.export(graph), ComfyAudioImport.visualExport(graph)] {
        let text = String(decoding: data, as: UTF8.self)
        precondition(!text.contains("Private") && !text.contains(dialogue.id.uuidString))
        let restored = try ComfyAudioImport.read(data)
        let plan = try restored.ordered(outputs: [restored.nodes.last!.id])
        precondition(plan.map(\.kind) == order.map(\.kind) && plan.map(\.values) == order.map(\.values))
    }
}
let noPacks = DubWorkflow.translate.graph(dialogue, installed: [])
precondition(noPacks.nodes.map(\.kind) == [.projectLines,.translate,.reviewOutput])
var unsafeVideo = DubWorkflow.movie.graph(dialogue, installed: [])
unsafeVideo.nodes[1].values["Video mix"] = "arbitrary"
precondition((try? unsafeVideo.ordered()) == nil)
print("Private dubbing presets, model-aware routing and both ComfyUI representations passed")
var contextual = DubWorkflow.produce.graph(dialogue, installed: [])
contextual.nodes[1].values["Translator"] = "Apple Intelligence"
let checkedContext = try ComfyAudioImport.read(ComfyAudioImport.visualExport(contextual))
precondition(checkedContext.nodes[1].text("Translator") == "Apple Intelligence")
contextual.nodes[1].values["Translator"] = "Remote"
precondition((try? contextual.ordered()) == nil)
precondition(!DubWorkflow.check.available(dialogue, installed: []))
precondition(!DubWorkflow.produce.available(DubProject(), installed: [.proof]))

var phone = DubWorkflow.produce.graph(dialogue, installed: Set(DubPack.allCases))
precondition(phone.dialogueChain && phone.bounds().width == WorkflowNode.width)
for (a, b) in zip(phone.nodes, phone.nodes.dropFirst()) {
    precondition(a.position.y + a.height + 40 <= b.position.y)
}
for i in phone.nodes.indices { phone.nodes[i].position = CGPoint(x: CGFloat(i)*310, y: 0) }
phone.camera = StudioCamera(center: CGPoint(x: phone.bounds().midX, y: phone.bounds().midY), zoom: 0.25)
var authored = phone
authored.nodes[2].position.x += 1
precondition(!authored.fitLegacyDialogue())
precondition(phone.fitLegacyDialogue() && phone.bounds().width == WorkflowNode.width)
precondition(!phone.fitLegacyDialogue())
print("Phone dialogue layout, automatic refit and preservation of edited positions passed")

do {
    let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: output) }
    let memo = MovieMemo()
    try Data([1, 2, 3]).write(to: output)
    memo.remember(output, key: "original")
    precondition(memo.matches(output, key: "original"))
    precondition(!memo.matches(output, key: "new-mix"))
    try Data([4, 5, 6]).write(to: output, options: .atomic)
    precondition(!memo.matches(output, key: "original"))
    print("Verified movie metadata reuse and invalidation passed")
}

do {
    let costly = WorkflowNode(.decode), clip = WorkflowNode(.silence), control = WorkflowNode(.toggle)
    let selector = WorkflowNode(.choose), sink = WorkflowNode(.preview)
    var g = WorkflowGraph()
    g.nodes = [sink, selector, control, costly, clip]
    g.nodes[2].values["Input"] = "B"
    try g.connect(costly.id, selector.id, 0)
    try g.connect(clip.id, selector.id, 1)
    try g.connect(control.id, selector.id, 2)
    try g.connect(selector.id, sink.id, 0)
    let selected = try g.executionPlan(outputs: [sink.id])
    precondition(selected.nodes.map(\.id) == [clip.id, control.id, selector.id, sink.id])
    precondition(selected.incoming[selector.id]?.map(\.slot) == [1, 2] && selected.uses[costly.id] == nil)
    precondition((try? g.executionPlan(outputs: [])) == nil)
    precondition((try? g.executionPlan(outputs: [UUID()])) == nil)
    precondition((try? g.executionPlan(outputs: [sink.id, costly.id])) == nil)
    var cyclic = g
    cyclic.nodes[3].kind = .gain
    cyclic.links.append(NodeConnection(from: selector.id, to: costly.id, slot: 0))
    precondition((try? cyclic.executionPlan(outputs: [sink.id])) == nil)
    g.nodes[2].values["Input"] = "C"
    precondition((try? g.executionPlan(outputs: [sink.id])) == nil)
    g.nodes[2].values["Input"] = "A"
    precondition((try? g.executionPlan(outputs: [sink.id])) == nil)
    try g.connect(clip.id, selector.id, 0)
    g.nodes[1].bypass = true
    let bypass = try g.executionPlan(outputs: [sink.id])
    precondition(bypass.nodes.map(\.id) == [clip.id, selector.id, sink.id])
    precondition(bypass.incoming[selector.id]?.map(\.slot) == [0])
    let gain = WorkflowNode(.gain)
    try g.insert(gain, at: sink.id, slot: 0)
    precondition(g.upstream(sink.id, 0) == gain.id && g.upstream(gain.id, 0) == selector.id)
    let previous = g
    do { try g.insert(WorkflowNode(.seed), at: sink.id, slot: 0); fatalError("Invalid splice") } catch {}
    precondition(g == previous)
    let other = WorkflowNode(.preview)
    try g.insert(other, at: clip.id, slot: nil)
    let shared = try g.executionPlan(outputs: [sink.id, other.id])
    precondition(shared.uses[clip.id] == 2)
    print("Branch selection, shared dependencies, bypass, hidden cycles and atomic insertion passed")
}

for template in StudioTemplate.allCases {
    var g = template.graph()
    if g.dialogueChain { continue }
    g.nodes.reverse()
    g.layout()
    var columns = [UUID: Int](), rows = [Int: CGFloat]()
    for node in try g.ordered() {
        let col = (g.links.filter { $0.to == node.id }.compactMap { columns[$0.from] }.max() ?? -1) + 1
        precondition(node.position == CGPoint(x: CGFloat(col) * 310, y: rows[col, default: 0]))
        columns[node.id] = col
        rows[col, default: 0] += node.height + 38
    }
}
print("Indexed layout agrees with reference traversal across reversed templates")

do {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var music = WorkflowMemo(root: root), dubbing = WorkflowMemo(root: root)
    music.limit = 80
    dubbing.limit = 80
    try music.prepare()
    try dubbing.prepare()
    let input: [Float] = [1, -0.2, 0]
    try music.store(input, frames: 1, key: "x")
    let file = root.appendingPathComponent("x.tensor")
    let stamp = try MovieMemo.stamp(file)
    try dubbing.store(input, frames: 1, key: "x")
    let repeated = try MovieMemo.stamp(file)
    precondition(repeated == stamp && dubbing.used == 80)
    try dubbing.store(input, frames: 1, key: "y")
    precondition(dubbing.tensor("y") == nil)
    try Data(repeating: 1, count: 8).write(to: file)
    precondition(music.tensor("x") == nil)
    try music.store(input, frames: 1, key: "x")
    precondition(music.used == 80 && music.tensor("x")?.samples == input)
    try music.store([1], frames: 2, key: "x")
    try dubbing.prepare()
    precondition(dubbing.used == 72 && dubbing.tensor("x")?.frames == 2)
    try dubbing.purge()
    try music.prepare()
    try music.store([.nan], frames: 3, key: "x")
    for invalid in [-1, 0, Int.max] { try music.store([0], frames: invalid, key: "x") }
    precondition(music.used == 0 && music.tensor("x") == nil)
    print("Shared quota, no-write reuse, repair at capacity, purge and invalid tensor rejection passed")
}

do {
    let key = try WorkflowFingerprint.dialogue(dialogue)
    var display = dialogue
    display.title = "Renamed"
    display.peaks = [0.5]
    let unchanged = try WorkflowFingerprint.dialogue(display)
    precondition(unchanged == key)
    for index in 0..<5 {
        var copy = dialogue
        switch index {
        case 0: copy.cues[0].source += "!"
        case 1: copy.cues[0].translation = "Translation"
        case 2: copy.cues[0].start += 1
        case 3: copy.voices["A"] = DubVoice(identifier: "voice")
        default: copy.denoise = true
        }
        let edited = try WorkflowFingerprint.dialogue(copy)
        precondition(edited != key)
    }
    print("Dialogue, timing, voice and recognition settings invalidate stale results")
}

do {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: dir) }
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    func file(_ ext: String) -> URL { dir.appendingPathComponent(UUID().uuidString + "." + ext) }
    let playing = file("wav"), obsolete = file("wav"), alias = file("m4a")
    let retained = [playing, file("mov"), file("tensor"), dir.appendingPathComponent("take.wav")]
    for file in retained + [obsolete] { try Data([1]).write(to: file) }
    try fm.createSymbolicLink(at: alias, withDestinationURL: playing)
    try RenderScratch.reclaim(in: dir, protecting: [playing])
    precondition(!fm.fileExists(atPath: obsolete.path))
    precondition((retained + [alias]).allSatisfy { fm.fileExists(atPath: $0.path) })
    print("Scratch cleanup preserves playback, unowned audio, symbolic links and non-audio output")
}

do {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    var p = DubProject(video: "Source.mov", duration: 3000, source: "ar-MA")
    let sig = WorkflowFingerprint.digest(Data([1]))
    let different = WorkflowFingerprint.digest(Data([2]))
    let lines = [DubCue(start: 0, end: 999, source: "A private fixture")]
    let checkpoint = DialogueCheckpoint(p, kind: .projectLines, signature: sig, root: dir)!
    precondition(checkpoint.restore() == nil)
    checkpoint.save(lines)
    let file = dir.appendingPathComponent("RecognizedSpeech.v1")
    let stamp = try WorkflowFingerprint.analysisStamp(file)
    for _ in 1...10 {
        let reopened = DialogueCheckpoint(p, kind: .projectLines, signature: sig, root: dir)!
        precondition(reopened.restore() == lines)
        reopened.save(lines)
    }
    precondition((try? WorkflowFingerprint.analysisStamp(file)) == stamp)
    precondition(DialogueCheckpoint(p, kind: .projectLines, signature: different, root: dir)?.restore() == nil)
    var recovered = lines
    recovered[0].recoveryEngine = "Substitute"
    checkpoint.save(recovered)
    precondition(checkpoint.restore() == lines)
    p.cues = lines
    precondition(DialogueCheckpoint(p, kind: .projectLines, signature: sig, root: dir) == nil)
    let reviewed = DialogueCheckpoint(p, kind: .verifySpeech, signature: different, root: dir)!
    reviewed.save(lines)
    var broken = try Data(contentsOf: file)
    broken[65] ^= 1
    try broken.write(to: file, options: .atomic)
    precondition(checkpoint.restore() == nil && reviewed.restore() == lines)
    precondition((try? WorkflowFingerprint.analysisStamp(file)) != stamp)
    print("Dialogue result reuse across 10 opens, replacement, review isolation and integrity passed")
}
