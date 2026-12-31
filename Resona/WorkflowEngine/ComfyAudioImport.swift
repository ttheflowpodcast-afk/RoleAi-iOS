import Foundation

/// The original JSON remains an independent document. Translate a copy only
/// when every node and connection can be represented by the local runtime.
enum ComfyAudioImport {
    typealias Object = [String:Any]
    static let mapping:[String:StepKind] = [
        "ResonaProjectDialogue":.projectLines,"ResonaVerifySpeech":.verifySpeech,"ResonaPunctuation":.punctuation,
        "ResonaProofread":.proofread,"ResonaReview":.reviewOutput,"ResonaDubMovie":.dubMovie,
        "ResonaTranscribe":.transcribe,"ResonaTranslate":.translate,"ResonaDialogue":.dub,"ResonaSubtitles":.captions,
        "LoadAudio":.audio,"RecordAudio":.audio,"PreviewAudio":.preview,
        "TrimAudioDuration":.trim,"AudioAdjustVolume":.gain,"AudioConcat":.join,
        "AudioMerge":.audioMerge,"EmptyAudio":.silence,"JoinAudioChannels":.stereo,
        "SplitAudioChannels":.leftChannel,"Reroute":.reroute
    ]
    static let widgets = [
        "ResonaDubMovie":["Video mix"],
        "ResonaTranscribe":["Recognition","Speech language"],"ResonaTranslate":["Target language","Translator"],"ResonaSubtitles":["Format"],
        "TrimAudioDuration":["start_index","duration"],"AudioAdjustVolume":["volume"],
        "AudioConcat":["direction"],"AudioMerge":["merge_method"],
        "EmptyAudio":["duration","sample_rate","channels"],"LoadAudio":["audio"]
    ]
    static let invalid = Issue("Invalid ComfyUI graph · مخطط ComfyUI غير صالح")
    static func identifier(_ value:Any?) throws -> String {
        if let id = value as? String,!id.isEmpty { return id }
        if let n = value as? Int { return String(n) }
        throw invalid
    }

    static func prompt(_ object:Object) throws -> [String:Object] {
        guard let nodes = object["nodes"] as? [Object] else {
            guard let api = (object["prompt"] ?? object) as? [String:Object],
                  !api.isEmpty,api.count <= 512 else { throw invalid }
            return api
        }
        guard !nodes.isEmpty, nodes.count <= 512, let links = object["links"] as? [Any],
              links.count <= 3072 else { throw invalid }
        var api = [String:Object]()
        var sockets = [String:[Object]]()
        for raw in nodes {
            let id = try identifier(raw["id"])
            guard api[id] == nil, let name = raw["type"] as? String,
                  (raw["mode"] as? Int ?? 0) == 0 else { throw invalid }
            var inputs = Object()
            if let values = raw["widgets_values"] as? [Any] {
                for (key,value) in zip(widgets[name] ?? [],values) { inputs[key] = value }
            } else if let values = raw["widgets_values"] as? Object { inputs = values }
            sockets[id] = raw["inputs"] as? [Object] ?? []
            api[id] = ["class_type":name,"inputs":inputs,"_meta":["title":raw["title"] as? String ?? name]]
        }
        var seen = Set<String>()
        for raw in links {
            let fields: [Any]
            if let link = raw as? Object {
                fields = try ["id","origin_id","origin_slot","target_id","target_slot"].map {
                    guard let item = link[$0] else { throw invalid }
                    return item
                }
            } else if let row = raw as? [Any], row.count >= 5 { fields = row }
            else { throw invalid }
            let id = try identifier(fields[0]), from = try identifier(fields[1]), to = try identifier(fields[3])
            guard seen.insert(id).inserted, api[from] != nil, let out = fields[2] as? Int,
                  let slot = fields[4] as? Int, let ports = sockets[to], ports.indices.contains(slot),
                  let name = ports[slot]["name"] as? String, var inputs = api[to]?["inputs"] as? Object,
                  try identifier(ports[slot]["link"]) == id else { throw invalid }
            let port = api[to]?["class_type"] as? String == "Reroute" ? "audio" : name
            guard inputs[port] == nil else { throw invalid }
            inputs[port] = [from,out] as [Any]
            api[to]?["inputs"] = inputs
        }
        for socket in sockets.values.flatMap({$0}) {
            if let link = socket["link"], !(link is NSNull), !seen.contains(try identifier(link)) { throw invalid }
        }
        return api
    }

    static func read(_ data:Data) throws -> WorkflowGraph {
        guard data.count <= 4_000_000, let object = try JSONSerialization.jsonObject(with:data) as? Object else { throw invalid }
        let dictionary = try prompt(object)
        var graph = WorkflowGraph()
        graph.name = "ComfyUI · Audio"
        let ids = dictionary.mapValues { _ in UUID() }
        var right = [String:UUID]()
        for (key,raw) in dictionary where raw["class_type"] as? String == "SplitAudioChannels" { right[key] = UUID() }
        var positions = [String:CGPoint]()
        for raw in object["nodes"] as? [Object] ?? [] {
            if let pos = raw["pos"] as? [Double],pos.count == 2 {
                positions[try identifier(raw["id"])] = CGPoint(x:pos[0],y:pos[1])
            }
        }
        for key in dictionary.keys.sorted() {
            guard let raw = dictionary[key],let name = raw["class_type"] as? String,
                  let input = raw["inputs"] as? Object,let id = ids[key] else { throw invalid }
            guard let kind = mapping[name] else { throw Issue("Editor only · للتحرير فقط · "+name) }
            var node = WorkflowNode(kind)
            node.id = id
            node.position = positions[key] ?? .zero
            node.note = (raw["_meta"] as? Object)?["title"] as? String ?? name
            var ports = ["audio"]
            switch kind {
            case .projectLines:
                guard input.isEmpty else { throw invalid }
                ports = []
            case .verifySpeech,.punctuation,.proofread,.reviewOutput,.dubMovie,.transcribe,.translate,.captions,.dub:
                ports = kind == .transcribe ? ["audio"] : ["transcript"]
                guard Set(input.keys).isSubset(of: Set(ports + Array(kind.defaults.keys))) else { throw invalid }
                for property in kind.defaults.keys {
                    if let setting = input[property] {
                        guard let value = setting as? String else { throw invalid }
                        node.values[property] = value
                    }
                }
            case .audio:ports = []
            case .stereo:ports = ["audio_left","audio_right"]
            case .audioMerge:
                guard let op = input["merge_method"] as? String else { throw invalid }
                node.values["Operation"] = op
                ports = ["audio1","audio2"]
            case .silence:
                guard let duration = input["duration"] as? Double,(0.01...20).contains(duration) else { throw Issue("0.01–20 s") }
                node.values["Seconds"] = String(duration)
                ports = []
            case .join:
                guard let direction = input["direction"] as? String,["before","after"].contains(direction) else { throw Issue(name) }
                ports = direction == "before" ? ["audio2","audio1"] : ["audio1","audio2"]
            case .gain:
                guard let volume = input["volume"] as? Int else { throw Issue(name) }
                node.values["Gain (dB)"] = String(volume)
            case .trim:
                guard let start = input["start_index"] as? Double,let duration = input["duration"] as? Double,duration>0 else { throw Issue(name) }
                node.values["Start"] = String(start)
                node.values["End"] = String(start+duration)
            default:break
            }
            guard !input.contains(where:{ $0.value is [Any] && !ports.contains($0.key) }) else { throw Issue(name) }
            for (slot,port) in ports.enumerated() {
                guard let pair = input[port] as? [Any],pair.count == 2,let output = pair[1] as? Int else { throw Issue(name+" · "+port) }
                let src = try identifier(pair[0])
                guard let from = output == 0 ? ids[src] : (output == 1 ? right[src] : nil) else { throw invalid }
                graph.links.append(NodeConnection(from:from,to:id,slot:slot))
                if let other = right[key] { graph.links.append(NodeConnection(from:from,to:other,slot:slot)) }
            }
            graph.nodes.append(node)
            if let other = right[key] {
                node.id = other
                node.kind = .rightChannel
                node.position.y += 180
                graph.nodes.append(node)
            }
        }
        _ = try graph.ordered()
        if positions.count != dictionary.count { graph.layout() }
        return graph
    }

    static func export(_ graph:WorkflowGraph) throws -> Data {
        let order = try graph.ordered(outputs:graph.nodes.map(\.id))
        guard !order.isEmpty else { throw invalid }
        var api = [String:Object]()
        var outputs = [UUID:[Any]]()
        for (index,node) in order.enumerated() {
            let id = String(index+1)
            func source(_ slot:Int) throws -> [Any] {
                guard let parent = graph.upstream(node.id,slot),let port = outputs[parent] else { throw invalid }
                return port
            }
            let name:String
            var inputs = Object()
            if node.bypass || node.kind == .reroute { outputs[node.id] = try source(0); continue }
            switch node.kind {
            case .projectLines: name = "ResonaProjectDialogue"
            case .verifySpeech,.punctuation,.proofread,.reviewOutput,.dubMovie,.transcribe,.translate,.captions,.dub:
                guard let kind = mapping.first(where: { $0.value == node.kind })?.key else { throw invalid }
                name = kind
                inputs[node.kind == .transcribe ? "audio" : "transcript"] = try source(0)
                for key in node.kind.defaults.keys { inputs[key] = node.text(key) }
            case .audio:
                name = "LoadAudio"
                inputs["audio"] = "input-"+id+".wav"
            case .silence:
                name = "EmptyAudio"
                inputs = ["duration":node.number("Seconds"),"sample_rate":48000,"channels":2]
            case .gain:
                let gain = node.number("Gain (dB)")
                guard gain.rounded() == gain, graph.upstream(node.id,1) == nil else { throw Issue("Integer dB") }
                name = "AudioAdjustVolume"
                inputs = ["volume":Int(gain),"audio":try source(0)]
            case .trim:
                let start = node.number("Start"), duration = node.number("End")-start
                guard duration > 0 else { throw Issue("End > Start") }
                name = "TrimAudioDuration"
                inputs = ["start_index":start,"duration":duration,"audio":try source(0)]
            case .preview: name = "PreviewAudio"; inputs["audio"] = try source(0)
            case .leftChannel,.rightChannel: name = "SplitAudioChannels"; inputs["audio"] = try source(0)
            case .stereo: name = "JoinAudioChannels"; inputs = ["audio_left":try source(0),"audio_right":try source(1)]
            case .audioMerge,.join:
                name = node.kind == .join ? "AudioConcat" : "AudioMerge"
                inputs = ["audio1":try source(0),"audio2":try source(1)]
                if node.kind == .join { inputs["direction"] = "after" }
                else { inputs["merge_method"] = node.text("Operation") }
            default:throw Issue("Resona only · عقدة خاصة بـ Resona · "+node.kind.title)
            }
            api[id] = ["class_type":name,"inputs":inputs]
            outputs[node.id] = [id,node.kind == .rightChannel ? 1 : 0]
        }
        return try JSONSerialization.data(withJSONObject:api,options:[.prettyPrinted,.sortedKeys])
    }
}

extension ComfyAudioImport {
    /// ComfyUI 0.4 workflow JSON is distinct from the execution API prompt.
    /// Build both ends of each numbered link and preserve canvas coordinates.
    static func visualExport(_ graph:WorkflowGraph) throws -> Data {
        let order = try graph.ordered(outputs:graph.nodes.map(\.id))
        guard !order.contains(where:{ $0.bypass || $0.kind == .reroute }),
              let api = try JSONSerialization.jsonObject(with:export(graph)) as? [String:Object] else {
            throw Issue("Use API JSON for bypass and reroute · استخدم API JSON لعقد التجاوز وإعادة التوجيه")
        }
        var links = [[Any]]()
        var rows = [Object]()
        var connections = [Int:[Int:[Int]]]()
        for (index,node) in order.enumerated() {
            let id = index+1
            guard let entry = api[String(id)],let name = entry["class_type"] as? String,
                  let values = entry["inputs"] as? Object else { throw invalid }
            var inputs = [Object]()
            for key in values.keys.sorted() {
                guard let pair = values[key] as? [Any],pair.count == 2,let src = pair[0] as? String,
                      let parent = Int(src),let slot = pair[1] as? Int else { continue }
                let link = links.count+1
                let wire = key == "transcript" ? "RESONA_TRANSCRIPT" : "AUDIO"
                links.append([link,parent,slot,id,inputs.count,wire])
                inputs.append(["name":key,"type":wire,"link":link])
                connections[parent,default:[:]][slot,default:[]].append(link)
            }
            let parameters = (widgets[name] ?? []).compactMap { values[$0] }
            rows.append(["id":id,"type":name,"pos":[Double(node.position.x),Double(node.position.y)],
                         "size":[260,140],"flags":["collapsed":node.collapsed],"order":index,"mode":0,
                         "inputs":inputs,"properties":["Node name for S&R":name],"widgets_values":parameters])
        }
        for i in rows.indices {
            let split = rows[i]["type"] as? String == "SplitAudioChannels"
            let wire = order[i].kind == .dubMovie ? "RESONA_MOVIE" : order[i].kind.output == .transcript ? "RESONA_TRANSCRIPT" : "AUDIO"
            let outputs:[Object] = (0..<(split ? 2 : 1)).map { slot in
                ["name":wire,"type":wire,"links":connections[i+1]?[slot] ?? [],"slot_index":slot]
            }
            rows[i]["outputs"] = outputs
        }
        let object:Object = ["version":0.4,"last_node_id":rows.count,"last_link_id":links.count,
                             "nodes":rows,"links":links,"groups":[Object](),"config":Object(),"extra":Object()]
        return try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys,.prettyPrinted])
    }
}
