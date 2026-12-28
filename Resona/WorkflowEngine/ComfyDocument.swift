import Foundation

/// Edit a foreign document without granting its nodes any execution rights.
/// Only ComfyAudioImport can produce a runnable audio graph.
struct ComfyDocument {
    typealias Object = [String:Any]
    struct Item: Identifiable {
        let id: String
        let name: String
        let position: CGPoint?
        let inputs: [String]
    }
    let data:Data
    let items:[Item]
    let visual:Bool
    let wrapped:Bool

    init(_ data:Data) throws {
        let invalid = ComfyAudioImport.invalid
        guard data.count <= 4_000_000,let root = try JSONSerialization.jsonObject(with:data) as? Object else { throw invalid }
        self.data = data
        var list = [Item]()
        visual = root["nodes"] is [Object]
        wrapped = !visual && root["prompt"] is [String:Object]
        if let nodes = root["nodes"] as? [Object] {
            guard nodes.count <= 512, let links = root["links"] as? [Any],links.count <= 3072 else { throw invalid }
            var sources = [String:[String]]()
            for link in links {
                let a:String,b:String
                if let row = link as? [Any],row.count >= 5 {
                    a = try ComfyAudioImport.identifier(row[1])
                    b = try ComfyAudioImport.identifier(row[3])
                } else if let row = link as? Object {
                    a = try ComfyAudioImport.identifier(row["origin_id"])
                    b = try ComfyAudioImport.identifier(row["target_id"])
                } else { throw invalid }
                sources[b,default:[]].append(a)
            }
            for node in nodes {
                let id = try ComfyAudioImport.identifier(node["id"])
                guard let name = node["type"] as? String else { throw invalid }
                var point:CGPoint?
                if let p = node["pos"] as? [Double],p.count == 2,abs(p[0]) < 1e7,abs(p[1]) < 1e7 {
                    point = CGPoint(x:p[0],y:p[1])
                }
                list.append(Item(id:id,name:name,position:point,inputs:sources[id] ?? []))
            }
        } else {
            guard let api = (wrapped ? root["prompt"] : root) as? [String:Object],api.count <= 512 else { throw invalid }
            for id in api.keys.sorted() {
                guard let node = api[id], let name = node["class_type"] as? String,
                      let inputs = node["inputs"] as? Object else { throw invalid }
                let refs = inputs.values.compactMap { value -> String? in
                    guard let pair = value as? [Any],pair.count == 2,pair[1] is Int else { return nil }
                    return try? ComfyAudioImport.identifier(pair[0])
                }
                list.append(Item(id:id,name:name,position:nil,inputs:refs))
            }
        }
        guard Set(list.map(\.id)).count == list.count,list.reduce(0,{$0+$1.inputs.count}) <= 3072 else { throw invalid }
        items = list
    }

    func editing(_ id:String?,change:Object? = nil) throws -> Data {
        let invalid = ComfyAudioImport.invalid
        guard let id else { return data }
        guard var root = try JSONSerialization.jsonObject(with:data) as? Object else { throw invalid }
        let existing:Object
        if visual {
            guard var nodes = root["nodes"] as? [Object],let index = items.firstIndex(where:{ $0.id == id }) else { throw invalid }
            existing = nodes[index]
            if let change {
                guard try ComfyAudioImport.identifier(change["id"]) == id else { throw invalid }
                nodes[index] = change
                root["nodes"] = nodes
            }
        } else {
            guard var api = (wrapped ? root["prompt"] : root) as? [String:Object],let node = api[id] else { throw invalid }
            existing = node
            if let change {
                api[id] = change
                if wrapped { root["prompt"] = api } else { root = api }
            }
        }
        return try JSONSerialization.data(withJSONObject:change == nil ? existing : root,options:[.prettyPrinted,.sortedKeys])
    }

    // Explicitly copy compatible controls into a new SFT project. The original
    // model, sampler, code planner and any custom branches stay in the source.
    func song(_ id:String) throws -> WorkflowGraph {
        let raw = try JSONSerialization.jsonObject(with:editing(id)) as? Object
        var input = raw?["inputs"] as? Object ?? [:]
        if let values = raw?["widgets_values"] as? [Any] {
            var fields = ["tags","lyrics","seed","bpm","duration","timesignature","language","keyscale"]
            if values.count > 3,values[3] is String { fields.insert("control",at:3) }
            for (key,value) in zip(fields,values) { input[key] = value }
        }
        guard let tags = input["tags"] as? String,let words = input["lyrics"] as? String,
              let bpm = input["bpm"] as? Int,let length = input["duration"] as? Int,
              let lang = input["language"] as? String,let key = input["keyscale"] as? String,
              let seed = input["seed"] as? Int, (0...2147483647).contains(seed),
              (6...60).contains(length),(30...240).contains(bpm),input["timesignature"] as? String == "4"
        else { throw Issue("ACE-Step · 6–60 s · 30–240 BPM · 4/4 · Seed 0–2147483647") }
        var graph = StudioTemplate.song.graph()
        graph.name = "ComfyUI · ACE-Step"
        for i in graph.nodes.indices {
            switch graph.nodes[i].kind {
            case .prompt:graph.nodes[i].values["Description"] = tags
            case .lyrics:graph.nodes[i].values = ["Lyrics":words,"Language":lang]
            case .seed:graph.nodes[i].values["Seed"] = String(seed)
            case .details:
                graph.nodes[i].values["Key"] = key
                graph.nodes[i].values["BPM"] = String(bpm)
                graph.nodes[i].values["Duration"] = String(length)
            default:break
            }
        }
        _ = try graph.ordered()
        return graph
    }
}
