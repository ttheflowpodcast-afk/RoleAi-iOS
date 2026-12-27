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
