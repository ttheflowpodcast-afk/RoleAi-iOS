import Foundation

// Accept only the documented audio subset of ComfyUI's API prompt format.
// A partial import would silently change the routing, so reject it atomically.
enum ComfyAudioImport {
    static func read(_ data:Data) throws -> WorkflowGraph {
        guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let dictionary = (object["prompt"] ?? object) as? [String:[String:Any]],
              !dictionary.isEmpty,dictionary.count <= 512 else { throw Issue("Expected API JSON · مطلوب ملف API JSON") }
        let mapping:[String:StepKind] = ["LoadAudio":.audio,"RecordAudio":.audio,"PreviewAudio":.preview,
                                         "TrimAudioDuration":.trim,"AudioAdjustVolume":.gain,"AudioConcat":.join]
        var graph = WorkflowGraph()
        graph.name = "ComfyUI · Audio"
        let ids = dictionary.mapValues { _ in UUID() }
        for key in dictionary.keys.sorted() {
            guard let raw = dictionary[key],let name = raw["class_type"] as? String,
                  let input = raw["inputs"] as? [String:Any],let id = ids[key] else { throw Issue("ComfyUI · "+key) }
            guard let kind = mapping[name] else { throw Issue("Unsupported node · عقدة غير مدعومة · "+name) }
            var node = WorkflowNode(kind)
            node.id = id
            node.note = (raw["_meta"] as? [String:String])?["title"] ?? name
            var ports = ["audio"]
            switch kind {
            case .audio:ports = []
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
                guard let pair = input[port] as? [Any],pair.count == 2,let src = pair[0] as? String,
                      let from = ids[src],pair[1] as? Int == 0 else { throw Issue(name+" · "+port) }
                graph.links.append(NodeConnection(from:from,to:id,slot:slot))
            }
            graph.nodes.append(node)
        }
        _ = try graph.ordered()
        graph.layout()
        return graph
    }
}
