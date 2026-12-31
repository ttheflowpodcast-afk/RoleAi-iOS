import CoreML
import Foundation

struct SongCondition: Sendable {
    let states:[Float]
    let frames:Int
    let mode:String
}

struct SongLatent: Sendable {
    var samples:[Float] // time-major, 25 Hz, 64 channels
    var frames:Int { samples.count/64 }
}

struct SongNoise {
    var state:UInt64
    mutating func uniform() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return (Double(state >> 11)+0.5)/9007199254740992
    }
    mutating func normal() -> Float {
        Float(sqrt(-2*log(uniform()))*cos(2*Double.pi*uniform()))
    }
}

// Confined to the workflow actor. At most one compiled network is resident.
final class ACEStep {
    private var active:LocalModelStore.Network?
    private var key = ""
    private var silentTimbre:[Float]?
    // Single-entry, RAM-only caches scoped to the executor and installed SFT.
    // Editing lyrics or a reference must not repeat the 28-layer caption pass.
    private struct Encoding {
        let ids:[Int]
        let mode:String
        let states:[Float]
    }
    private var captionEncoding:Encoding?
    private var lyricEncoding:Encoding?

    func discardEncodings() {
        captionEncoding = nil
        lyricEncoding = nil
        silentTimbre = nil
    }

    func unload() { active = nil; key = "" }

    static func check() throws {
        try Task.checkCancellation()
        if ProcessInfo.processInfo.thermalState == .critical { throw Issue("Cool down the device · اترك الجهاز يبرد") }
    }

    private func load(_ name:String,_ mode:String) throws -> LocalModelStore.Network {
        try Self.check()
        if key == name+mode,let active { return active }
        unload()
        let network = try LocalModelStore.Network(contentsOf: ACEPackage.resolve(name),
            configuration: ComputeReport.configuration(mode), family: "ACE-Step")
        active = network
        key = name+mode
        return network
    }

    private func array<T>(_ data:[T],_ dims:[Int],_ type:MLMultiArrayDataType) throws -> MLMultiArray {
        guard dims.reduce(1,*) == data.count else { throw Issue("ACE-Step · input dimensions") }
        let value = try MLMultiArray(shape:dims.map { NSNumber(value:$0) },dataType:type)
        data.withUnsafeBytes { source in
            value.withUnsafeMutableBytes { bytes,_ in bytes.copyMemory(from:source) }
        }
        return value
    }
    private func tensor(_ data:[Float],_ dims:[Int]) throws -> MLMultiArray { try array(data,dims,.float32) }
    private func ids(_ data:[Int],_ dims:[Int]) throws -> MLMultiArray { try array(data.map(Int32.init),dims,.int32) }

    private func predict(_ model:LocalModelStore.Network,_ inputs:[String:MLMultiArray],_ name:String,_ dims:[Int]) throws -> [Float] {
        try Self.check()
        return try autoreleasepool {
            let provider = try MLDictionaryFeatureProvider(dictionary:inputs)
            let prediction = try model.prediction(from:provider)
            guard let value = prediction.featureValue(for:name)?.multiArrayValue,
                  value.shape.map(\.intValue) == dims else { throw Issue("ACE-Step · "+name+" dimensions") }
            var stride = 1
            var contiguous = true
            for i in dims.indices.reversed() {
                if dims[i] > 1 && value.strides[i].intValue != stride { contiguous = false }
                stride *= dims[i]
            }
            let result:[Float]
            if contiguous && value.dataType == .float16 {
                result = value.withUnsafeBytes { ACETensors.expandHalf($0,count:stride) }
            } else if contiguous && value.dataType == .float32 {
                result = value.withUnsafeBytes { Array($0.bindMemory(to:Float.self).prefix(stride)) }
            } else {
                result = (0..<stride).map { value[$0].floatValue }
            }
            guard result.count == stride,result.allSatisfy(\.isFinite) else { throw Issue("ACE-Step · "+name+" numerical error") }
            return result
        }
    }

    private func silence(_ count:Int) throws -> [Float] {
        let raw = try ACETensors("dit/silence_latent").floats("latent",[1,64,15000])
        return (0..<(count*64)).map { raw[($0%64)*15000+$0/64] }
    }

    func encodeAudio(_ audio:StudioPCM,mode:String,seconds:Int) throws -> SongLatent {
        let model = try load("vae_encoder",mode)
        let count = seconds*48000
        var result = [Float]()
        // Decode bounded windows with context; avoid keeping a full track of VAE activations.
        for start in stride(from:0,to:count,by:192000) {
            let lo = max(0,start-48000), hi = min(count,start+240000)
            let n = hi-lo
            var input = [Float](repeating:0,count:2*n)
            for c in 0...1 {
                for i in lo..<hi where i < audio.count { input[c*n+i-lo] = audio.channels[c][i] }
            }
            let frames = n/1920
            let out = try predict(model,["audio":tensor(input,[1,2,n])],"latent_mean",[1,64,frames])
            for i in ((start-lo)/1920)..<((min(count,start+192000)-lo)/1920) {
                for c in 0..<64 { result.append(out[c*frames+i]) }
            }
        }
        return SongLatent(samples:result)
    }

    private func captionStates(_ textIDs:[Int],mode:String,report:(String)->Void) throws -> [Float] {
        let count = textIDs.count
        let states: [Float]
        // Stream the same sparse FP32 model on CPU for CPU/ANE jobs. Do not
        // expand the full Qwen table alongside the other networks on iPhone.
        if mode == "CPU + ANE" || mode == "CPU" {
            report("Qwen3 · CPU · 0/28")
            let url = ACEPackage.root.appendingPathComponent("text_encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin")
            let encoder = try ModelStorageTrace.shared.open("ACE-Step · Qwen3 · CPU", minimumFree: 0) { try ACEText(url:url) }
            states = try encoder.encode(textIDs) { layer in
                report("Qwen3 · CPU · \(layer)/28")
            }
        } else {
            report("Qwen3 · "+mode)
            states = try autoreleasepool {
                defer { unload() }
                let model = try load("text_encoder",mode)
                return try predict(model,["input_ids":ids(textIDs,[1,count]),"attention_mask":ids(Array(repeating:1,count:count),[1,count])],"hidden_states",[1,count,1024])
            }
        }
        try Self.check()
        return states
    }

    func condition(_ prompt:String,_ lyrics:WorkflowNode,_ details:WorkflowNode,_ reference:URL?,mode:String,edit:Bool,
                   report:(String)->Void) throws -> SongCondition {
        let seconds = Int(details.number("Duration"))
        let caption = ([prompt]+["Genre","Mood","Instruments"].map(details.text)).filter { !$0.isEmpty }.joined(separator:", ")
        let instruction = edit ? "Repaint the mask area based on the given conditions:" : "Fill the audio semantic mask based on the given conditions:"
        let keyName = details.text("Key").isEmpty ? "N/A" : details.text("Key")
        let text = "# Instruction\n\(instruction)\n\n# Caption\n\(caption)\n\n# Metas\n- bpm: \(Int(details.number("BPM")))\n- timesignature: 4\n- keyscale: \(keyName)\n- duration: \(seconds) seconds\n"
        let words = "# Languages\n\(lyrics.text("Language"))\n\n# Lyric\n\(lyrics.text("Lyrics"))"
        unload()
        let (textIDs,lyricIDs) = try autoreleasepool {
            let tokenizer = try ACETokenizer(ACEPackage.root.appendingPathComponent("text_encoder/tokenizer.json"))
            return try (tokenizer.encode(text,limit:254)+[198,151643],tokenizer.encode(words,limit:767)+[151643])
        }
        try Self.check()
        let count = textIDs.count
        let weights = try ACETensors("dit/encoder")
        let projected:[Float]
        if let hit = captionEncoding, hit.ids == textIDs, hit.mode == mode {
            report("Qwen3 · Cached · محفوظ")
            projected = hit.states
        } else {
            let states = try captionStates(textIDs,mode:mode,report:report)
            projected = try weights.project(states,"encoder.text_projector",1024,2048)
        }
        try Self.check()
        let encodedLyrics:[Float]
        if let hit = lyricEncoding, hit.ids == lyricIDs, hit.mode == mode {
            report("Lyrics · Cached · محفوظ")
            encodedLyrics = hit.states
        } else {
            report("Lyrics · كلمات")
            let tokenVectors = try ACETensors("text_encoder/embed_tokens").lookup(lyricIDs)
            encodedLyrics = try weights.encode(tokenVectors,lyrics:true)
        }
        var packed = encodedLyrics
        if let reference {
            report("Reference · VAE · "+mode)
            let latent = try autoreleasepool {
                defer { unload() }
                let clip = try StudioPCM.read(reference,referenceWindow:true)
                return try encodeAudio(clip,mode:mode,seconds:30)
            }
            report("Timbre · خامة الصوت")
            packed += try weights.encode(latent.samples,lyrics:false)
        } else {
            report("Timbre · خامة الصوت")
            if silentTimbre == nil { silentTimbre = try weights.encode(silence(750),lyrics:false) }
            packed += silentTimbre ?? []
        }
        packed += projected
        guard packed.count == (lyricIDs.count+1+count)*2048,packed.allSatisfy(\.isFinite) else { throw Issue("ACE-Step · conditioning") }
        try Self.check()
        if ACEDiTWeights.canRetain((encodedLyrics.count+projected.count)*MemoryLayout<Float>.stride) {
            captionEncoding = Encoding(ids:textIDs,mode:mode,states:projected)
            lyricEncoding = Encoding(ids:lyricIDs,mode:mode,states:encodedLyrics)
        } else {
            discardEncodings()
        }
        return SongCondition(states:packed,frames:seconds*25,mode:mode)
    }

    // Core ML may materialize the entire sparse transformer at load time.
    static func streamsDiT(_ mode:String) -> Bool {
        mode == "CPU" || mode == "CPU + ANE" || ProcessInfo.processInfo.physicalMemory <= 9 * 1024 * 1024 * 1024
    }

    func sample(_ condition:SongCondition,seed:UInt64,schedule:WorkflowNode,node:WorkflowNode,
                source:SongLatent?,mode:String,layerProgress:(Int,Int,Int)->Void,
                progress:(Int,Int)->Void) throws -> SongLatent {
        let length = condition.frames
        let n = length + length%2
        let patches = n/2
        let count = condition.states.count/2048
        unload()
        try Self.check()
        let silent = try silence(n)
        let start = Int(node.number("Start")*25), end = Int(node.number("End")*25)
        let repaint = source != nil && end > 0
        if repaint && (end <= start || end > length || start > (source?.frames ?? 0)) {
            throw Issue("Check edit range and duration · تحقق من نطاق التعديل والمدة")
        }
        var original = silent
        if let source { for i in 0..<min(original.count,source.samples.count) { original[i] = source.samples[i] } }
        var context = [Float](repeating:1,count:n*128)
        for i in 0..<n {
            let preserve = repaint && !(start..<end).contains(i)
            for j in 0..<64 {
                context[i*128+j] = preserve ? original[i*64+j] : silent[i*64+j]
                if preserve { context[i*128+64+j] = 0 }
            }
        }
        let empty = try ACETensors("dit/null_condition_embedding").floats("null_condition_emb",[1,1,2048])
        let steps = Int(schedule.number("Steps"))
        let shift = Float(schedule.number("Shift")), guidance = Float(schedule.number("Guidance"))
        let velocity:([Float],Float,Int,(Int,Int,Int)->Void) throws -> [Float]
        if Self.streamsDiT(mode) {
            let file = ACEPackage.root.appendingPathComponent("dit.mlpackage/Data/com.apple.CoreML/weights/weight.bin")
            let dit = try ModelStorageTrace.shared.open("ACE-Step · DiT · CPU", minimumFree: 0) {
                try ACEDiT(url:file,states:condition.states,empty:empty,guidance:guidance)
            }
            velocity = { latent,t,step,report in
                try dit.velocity(latent,context:context,time:t) { report(step,steps,$0) }
            }
        } else {
            let model = try load("dit",mode)
            var mask = [Float](repeating:0,count:patches*patches)
            for i in mask.indices where abs(i/patches-i%patches) > 128 { mask[i] = -65504 }
            let pos = Array(0..<patches)
            var inputs = try [
                "position_ids":ids(pos,[1,patches]),"cache_position":ids(pos,[patches]),
                "attention_mask":tensor(Array(repeating:1,count:n),[1,n]),
                "context_latents":tensor(context,[1,n,128]),
                "sliding_window_mask":tensor(mask,[1,1,patches,patches]),
                "encoder_attention_mask":tensor(Array(repeating:1,count:count),[1,count])
            ]
            let states = try tensor(condition.states,[1,count,2048])
            let unconditional = try tensor(Array(repeating:empty,count:count).flatMap { $0 },[1,count,2048])
            var projector = ACEGuidance()
            velocity = { [self] x,t,_,_ in
                let stamp = try tensor([t],[1])
                inputs["timestep"] = stamp
                inputs["timestep_r"] = stamp
                inputs["hidden_states"] = try tensor(x,[1,n,64])
                inputs["encoder_hidden_states"] = states
                let v = try predict(model,inputs,"velocity",[1,n,64])
                if guidance > 1 {
                    inputs["encoder_hidden_states"] = unconditional
                    let u = try predict(model,inputs,"velocity",[1,n,64])
                    return try projector.combine(v,u,scale:guidance)
                }
                return v
            }
        }
        let strength = source == nil || repaint ? Float(1) : Float(node.number("Strength"))
        func time(_ i:Int) -> Float {
            let t = 1-Float(i)/Float(steps)
            return strength*shift*t/(1+(shift-1)*t)
        }
        var rng = SongNoise(state:seed)
        let noise = original.map { _ in rng.normal() }
        var x = noise
        if strength < 1 { for i in x.indices { x[i] = noise[i]*strength+original[i]*(1-strength) } }
        for step in 0..<steps {
            try autoreleasepool {
                let t = time(step), next = time(step+1)
                let v = try velocity(x,t,step+1,layerProgress)
                for i in x.indices {
                    x[i] -= (t-next)*v[i]
                    if repaint && !(start..<end).contains(i/64) {
                        x[i] = next*noise[i]+(1-next)*original[i]
                    }
                }
                guard x.allSatisfy(\.isFinite) else { throw Issue("ACE-Step · velocity") }
            }
            progress(step+1,steps)
        }
        return SongLatent(samples:Array(x.prefix(length*64)))
    }

    func decode(_ latent:SongLatent,mode:String) throws -> StudioPCM {
        let n = latent.frames
        guard (16...1500).contains(n),latent.samples.count == n*64 else { throw Issue("ACE-Step · latent size") }
        let model = try load("vae",mode)
        var assembly = ACEStereoAssembly()
        let block = ACEStereoAssembly.block, context = ACEStereoAssembly.context
        for start in stride(from:0,to:n,by:block) {
            let lo = max(0,start-context), hi = min(n,start+block+context)
            let size = hi-lo
            var input = [Float](repeating:0,count:size*64)
            for c in 0..<64 {
                for i in lo..<hi { input[c*size+i-lo] = latent.samples[i*64+c] }
            }
            let samples = size*ACEStereoAssembly.hop
            let y = try predict(model,["latents":tensor(input,[1,64,size])],"audio",[1,2,samples])
            try assembly.append(y,origin:lo,frames:size,start:start,total:n)
        }
        try assembly.protectPeaks()
        return StudioPCM(channels:assembly.channels)
    }
}
