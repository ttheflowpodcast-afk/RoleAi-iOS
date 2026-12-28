import Foundation

enum WorkflowValue:Sendable {
    case setting(WorkflowNode)
    case audio(URL)
    case voice([URL])
    case condition(SongCondition)
    case latent(SongLatent)

    var url:URL? { if case .audio(let url) = self { return url }; return nil }
    var voice:[URL]? { if case .voice(let refs) = self { return refs }; return nil }
    func setting() throws -> WorkflowNode {
        guard case .setting(let node) = self else { throw Issue("Input") }
        return node
    }
    var cost:Int {
        switch self {
        case .latent(let data):data.samples.count*4
        case .condition(let data):data.states.count*4
        default:1024
        }
    }
}

struct WorkflowAssets: Sendable {
    let takes:[URL]
    let profiles:[String:[URL]]
    let inference:Inference
    let engine:String
}

struct RunEvent:Sendable {
    let id:UUID
    let state:String
    var detail = ""
    var url:URL?
    var peaks:[Float] = []
}

actor WorkflowExecutor {
    private struct Signature:Equatable {
        let kind:StepKind
        let values:[String:String]
        let bypass:Bool
        let inputs:[Int:UUID]
        let external:[String]
    }
    private struct Entry {
        let signature:Signature
        let value:WorkflowValue
        var token = UUID()
        var wave = [Float]()
    }
    private var cache = [UUID:Entry]()
    private let ace = ACEStep()
    private let directory = URL.temporaryDirectory.appendingPathComponent("ResonaMusic-"+UUID().uuidString)
    private var active = false
    private var previousVoice = false
    func resetModels() { ace.unload(); cache.removeAll() }
    // Serialized on the executor: never tear down a model in a prediction,
    // invalidate user previews or cancel a graph on a memory warning.
    func trimCache() {
        cache = cache.filter { $0.value.value.cost <= 1024 }
        if !active { ace.unload() }
    }

    func clear() {
        ace.unload()
        cache.removeAll()
        if !active { try? FileManager.default.removeItem(at:directory) }
    }

    func execute(_ graph:WorkflowGraph,target:UUID?,assets:WorkflowAssets,
                 report:@Sendable @escaping (RunEvent)->Void) async throws {
        guard !active else { throw Issue("Busy") }
        active = true
        defer { active = false; ace.unload() }
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        _ = try graph.ordered()
        let outputs = target.map { [$0] } ?? graph.nodes.filter { $0.kind.category == "Outputs" }.map(\.id)
        let plan = try graph.ordered(outputs:outputs)
        var results = [UUID:Entry]()
        let planned = Set(plan.map(\.id))
        var uses = [UUID:Int]()
        for link in graph.links where planned.contains(link.to) {
            uses[link.from,default:0] += 1
        }
        cache = cache.filter { graph.node($0.key) != nil }
        for n in plan { report(RunEvent(id:n.id,state:"Waiting")) }
        for node in plan {
            let id = node.id
            defer {
                for link in graph.links where link.to == id {
                    uses[link.from,default:1] -= 1
                    if uses[link.from] == 0 { results.removeValue(forKey:link.from) }
                }
            }
            do {
                try ACEStep.check()
                var deps = [Int:Entry]()
                for link in graph.links where link.to == id { deps[link.slot] = results[link.from] }
                let refs = assets.profiles[node.text("Profile")] ?? []
                let external = node.kind == .voice ? refs.map(\.lastPathComponent) :
                    node.kind == .conversion ? [assets.engine] : []
                let signature = Signature(kind:node.kind,values:node.values,bypass:node.bypass,inputs:deps.mapValues(\.token),external:external)
                if let hit = cache[id],hit.signature == signature,
                   hit.value.url.map({ fm.fileExists(atPath:$0.path) }) ?? true {
                    results[id] = hit
                    report(RunEvent(id:id,state:"Cached",url:hit.value.url,peaks:hit.wave))
                    continue
                }
                report(RunEvent(id:id,state:[StepKind.encode,.sample,.decode,.vaeEncode].contains(node.kind) ? "Loading model" : "Processing"))
                let value = try await evaluate(node,deps.mapValues(\.value),assets:assets,refs:refs) { message in
                    report(RunEvent(id:id,state:"Processing",detail:message))
                }
                try Task.checkCancellation()
                var wave:[Float] = []
                if let url = value.url,node.kind == .preview || node.kind == .spectrum {
                    let pcm = try StudioPCM.read(url)
                    wave = node.kind == .spectrum ? pcm.spectrum() : pcm.peaks()
                }
                let entry = Entry(signature:signature,value:value,wave:wave)
                results[id] = entry
                cache[id] = entry
                report(RunEvent(id:id,state:node.bypass ? "Bypassed" : "Completed",url:value.url,peaks:wave))
                if cache.values.reduce(0,{ $0+$1.value.cost }) > 64*1024*1024 {
                    cache = cache.filter { $0.value.value.cost <= 1024 || $0.key == id }
                }
                guard results.values.reduce(0,{ $0+$1.value.cost }) <= 128*1024*1024 else {
                    throw Issue("Run a smaller branch · شغّل فرعًا أصغر")
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report(RunEvent(id:id,state:"Cancelled"))
                    throw CancellationError()
                }
                report(RunEvent(id:id,state:"Failed",detail:error.localizedDescription))
                throw error
            }
        }
    }

    private func evaluate(_ node:WorkflowNode,_ input:[Int:WorkflowValue],assets:WorkflowAssets,refs:[URL],
                          progress:@Sendable @escaping (String)->Void) async throws -> WorkflowValue {
        func setting(_ slot:Int) throws -> WorkflowNode {
            guard let value = input[slot] else { throw Issue("Input") }
            return try value.setting()
        }
        func audio(_ slot:Int) throws -> URL {
            guard let url = input[slot]?.url else { throw Issue("Audio") }
            return url
        }
        if node.bypass, let first = input[0] { return first }
        let kind = node.kind
        let ext = kind == .aac || kind == .alac ? "m4a" : "wav"
        let url = directory.appendingPathComponent(UUID().uuidString+"."+ext)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at:url) } }
        if [.encode,.sample,.vaeEncode,.decode].contains(kind),previousVoice {
            await assets.inference.reset()
            previousVoice = false
        }
        var resolved = node
        for (slot,value) in input {
            guard case .setting(let other) = value,let key = other.kind.parameter else { continue }
            let port = kind.inputs[slot].name
            let destination = port == "Switch" ? "Input" : port
            guard kind.defaults[destination] != nil else { continue }
            let text = other.text(key)
            if let range = StepKind.ranges[destination], !range.contains(Double(text) ?? .nan) {
                throw Issue("Invalid input · قيمة غير صالحة · "+destination)
            }
            resolved.values[destination] = text
        }
        switch kind {
        case .model:
            guard ACEPackage.installed else { throw Issue("Download ACE-Step first · نزّل ACE-Step أولًا") }
            return .setting(node)
        case .prompt,.lyrics,.details,.schedule,.seed,.bpm,.duration,.key,.language,.scalar,.toggle:return .setting(resolved)
        case .voice:
            guard !refs.isEmpty else { throw Issue("Select a voice · اختر ملفًا صوتيًا شخصيًا") }
            return .voice(refs)
        case .audio:
            guard let source = assets.takes.first(where:{ $0.lastPathComponent == node.text("Recording") }) else {
                throw Issue("Choose a recording · اختر تسجيلًا")
            }
            return .audio(source)
        case .encode:
            let reference = input[4]?.url ?? input[5]?.voice?.first
            guard input[4] == nil || input[5] == nil else { throw Issue("Choose one reference · اختر مرجعًا واحدًا") }
            return .condition(try ace.condition(setting(1).text("Description"),setting(2),setting(3),reference,
                                               mode:setting(0).text("Compute"),edit:node.text("Edit") == "1",report:progress))
        case .vaeEncode:
            defer { ace.unload() }
            let pcm = try StudioPCM.read(audio(1))
            return .latent(try ace.encodeAudio(pcm,mode:setting(0).text("Compute"),seconds:min(60,max(1,(pcm.count+47999)/48000))))
        case .sample:
            guard case .condition(let condition) = input[1] else { throw Issue("Conditioning") }
            var source:SongLatent?
            if case .latent(let value) = input[4] { source = value }
            defer { ace.unload() }
            let compute = try setting(0).text("Compute")
            progress(ACEStep.streamsDiT(compute) ? "DiT · CPU · FP32" : "DiT · "+compute)
            let data = try ace.sample(condition,seed:UInt64(setting(2).number("Seed")),schedule:setting(3),node:node,
                                      source:source,mode:compute,layerProgress:{ step,total,layer in
                if layer < 24 && layer.isMultiple(of:4) {
                    progress("DiT · \(step)/\(total) · \(layer)/24")
                }
            }) { progress("\($0) / \($1)") }
            return .latent(data)
        case .decode:
            guard case .latent(let latent) = input[1] else { throw Issue("Latent") }
            defer { ace.unload() }
            try ace.decode(latent,mode:setting(0).text("Compute")).save(url)
        case .conversion:
            guard let voice = input[1]?.voice,!assets.engine.isEmpty else { throw Issue("Install X-VC or Classic · ثبّت محرّك تحويل الصوت") }
            ace.unload()
            previousVoice = true
            _ = try await assets.inference.render(audio(0),refs:voice,output:url,mode:"CPU + ANE",k:4,progress:progress)
        case .pitch,.stretch:try StudioPCM.read(audio(0)).processTimePitch(node).save(url)
        case .spectrum,.preview,.reroute:return .audio(try audio(0))
        case .choose:return .audio(try audio(resolved.text("Input") == "B" ? 1 : 0))
        case .library:
            let folder = URL.documentsDirectory.appendingPathComponent("ResonaAudio")
            let target = folder.appendingPathComponent("Take-"+UUID().uuidString+".wav")
            try StudioPCM.read(audio(0)).save(url)
            try Task.checkCancellation()
            try FileManager.default.moveItem(at:url,to:target)
            return .audio(target)
        case .wav,.aac,.alac:try StudioPCM.read(audio(0)).save(url,kind:kind)
        default:
            var pcm = try StudioPCM.read(audio(0))
            let second = try input[1]?.url.map { try StudioPCM.read($0) }
            try pcm.apply(resolved,second:second)
            try pcm.save(url)
        }
        keep = true
        return .audio(url)
    }
}
