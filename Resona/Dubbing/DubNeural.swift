import Foundation
import CoreML
import os

// Model opening runs on a dedicated queue. Each prediction stays with one non-UI worker.
// A state belongs to one model function, one utterance and one decoding pass.
enum DubNeural {
    static func check(headroom: Int = 220) throws {
        try DubLimits.check()
        if os_proc_available_memory() < headroom * 1_048_576 {
            throw Issue("Free memory before reviewing · حرّر بعض الذاكرة قبل المراجعة")
        }
    }

    // Only immutable handles cross the loader queue. No prediction state, audio,
    // WhisperKit instance or callback is retained. DubDownloads owns the run lease.
    private struct Opened: @unchecked Sendable { let model: MLModel }
    private static let components = DubComponentBank<Opened>()

    static func prepare(_ pack: DubPack) {
        LocalModelStore.releaseIdle()
        components.select(pack.key)
    }
    static func releaseMemory() { components.select("") }
    static func dropWhisper(_ name: String) { components.cached(name)?.clear() }

    static var hasDecoder: Bool {
        components.cached("TextDecoder.mlmodelc")?.contains(DubLoadPolicy.requestANEDecoder ? "CPU + ANE" : "CPU") == true
    }

    static var whisperReady: Bool {
        hasDecoder && components.cached("MelSpectrogram.mlmodelc")?.contains("CPU") == true &&
            components.cached("AudioEncoder.mlmodelc")?.contains(DubLoadPolicy.requestANEEncoder ? "CPU + ANE" : "CPU") == true
    }

    private static func reusable(_ model: MLModel, pack: DubPack, name: String) -> Bool {
        guard ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              os_proc_available_memory() >= 768 * 1_048_576 else { return false }
        if pack != .whisper {
            return !model.modelDescription.inputDescriptionsByName.isEmpty &&
                !model.modelDescription.outputDescriptionsByName.isEmpty
        }
        let contract: (String, [Int])
        switch name {
        case "TextDecoder.mlmodelc": contract = ("logits", [1, 1, 51866])
        case "AudioEncoder.mlmodelc": contract = ("encoder_output_embeds", [1, 1280, 1, 1500])
        case "MelSpectrogram.mlmodelc": contract = ("melspectrogram_features", [1, 128, 1, 3000])
        default: return false
        }
        let output = model.modelDescription.outputDescriptionsByName[contract.0]
        return output?.multiArrayConstraint?.shape.map(\.intValue) == contract.1
    }

    static func load(_ pack: DubPack, _ name: String, function: String? = nil,
                     cpu: Bool = false, report: @Sendable (String) -> Void) async throws -> MLModel {
        try check()
        components.select(pack.key)
        let key = pack.key + ".cpu." + name + "." + ProcessInfo.processInfo.operatingSystemVersionString
        let cpuFirst = cpu || (pack != .whisper && UserDefaults.standard.bool(forKey: key))
        func preferCPU() {
            if pack == .whisper {
                let preference = name == "TextDecoder.mlmodelc" ? DubLoadPolicy.decoderPreference : DubLoadPolicy.encoderPreference
                UserDefaults.standard.set(false, forKey: preference)
            } else {
                UserDefaults.standard.set(true, forKey: key)
            }
        }
        let component = name.components(separatedBy: ".").first ?? name
        let source = pack.root.appendingPathComponent(name)
        let label = pack.title + " · " + component
        func attempt(_ cpuOnly: Bool) async throws -> MLModel {
            try check()
            let units = cpuOnly ? "CPU" : "CPU + ANE"
            let slot = components.slot(name + (function.map { "#" + $0 } ?? ""), family: pack.key)
            report(component + " · " + units + (slot?.contains(units) == true ? " · RAM" : ""))
            let result: Opened = try await DubModelGate.shared.component(
                label, key: units, slot: slot, limit: DubLoadPolicy.limit(name),
                retain: { reusable($0.model, pack: pack, name: name) }
            ) {
                try autoreleasepool {
                    let configuration = MLModelConfiguration()
                    configuration.computeUnits = cpuOnly ? .cpuOnly : .cpuAndNeuralEngine
                    if let function { configuration.functionName = function }
                    if source.pathExtension == "mlpackage" { try check(headroom: 640) }
                    return Opened(model: try LocalModelStore.speech(source, configuration: configuration))
                }
            }
            try Task.checkCancellation()
            return result.model
        }
        do { return try await attempt(cpuFirst) }
        catch let error as DubLoadError {
            try Task.checkCancellation()
            // A driver that has not returned still owns the slot. Never open
            // another copy while waiting for it, even on a different device.
            if case .expired = error, !cpuFirst { preferCPU() }
            guard DubLoadPolicy.retryOnCPU(error, alreadyCPU: cpuFirst) else { throw error }
            if source.pathExtension == "mlpackage" {
                let compiled = source.deletingPathExtension().appendingPathExtension("mlmodelc")
                guard FileManager.default.fileExists(atPath: compiled.path) else { throw error }
            }
            let recovered = try await attempt(true)
            preferCPU()
            return recovered
        }
    }

    static func half(_ dims: [Int], repeating value: Float16 = 0) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: dims.map { NSNumber(value: $0) }, dataType: .float16)
        a.dataPointer.assumingMemoryBound(to: Float16.self).update(repeating: value, count: a.count)
        return a
    }
    static func ints(_ values: [Int]) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: values.count == 1 ? [1] : [1, NSNumber(value: values.count)], dataType: .int32)
        let raw = a.dataPointer.assumingMemoryBound(to: Int32.self)
        for i in values.indices { raw[i] = Int32(values[i]) }
        return a
    }
    static func rotation(_ position: Int, width: Int, theta: Double) throws -> (MLMultiArray, MLMultiArray) {
        let shape = width == 128 ? [1,1,1,128] : [1,1,64]
        let c = try half(shape), s = try half(shape)
        let cp = c.dataPointer.assumingMemoryBound(to: Float16.self), sp = s.dataPointer.assumingMemoryBound(to: Float16.self)
        for i in 0..<(width / 2) {
            let angle = Double(position) / pow(theta, 2 * Double(i) / Double(width))
            cp[i] = Float16(cos(angle)); cp[i + width/2] = cp[i]
            sp[i] = Float16(sin(angle)); sp[i + width/2] = sp[i]
        }
        return (c, s)
    }
    static func mask(_ position: Int, limit: Int) throws -> MLMultiArray {
        guard (0..<limit).contains(position) else { throw Issue("Review context full · قسّم الجملة الطويلة") }
        let array = try half([1,1,1,limit], repeating: -10000)
        array.dataPointer.assumingMemoryBound(to: Float16.self).update(repeating: 0, count: position + 1)
        return array
    }
    static func embedding(_ data: Data, token: Int) throws -> MLMultiArray {
        guard token >= 0, token < data.count / 4096 else { throw Issue("Embedding index") }
        let array = try half([1,1,2048])
        data.copyBytes(to: array.dataPointer.assumingMemoryBound(to: UInt8.self),
                           from: (token * 4096)..<((token + 1) * 4096))
        return array
    }
    static func output(_ results: any MLFeatureProvider, _ key: String, count: Int? = nil) throws -> MLMultiArray {
        guard let value = results.featureValue(for: key)?.multiArrayValue, value.dataType == .float16,
              count.map({ $0 == value.count }) ?? true else { throw Issue("Model contract · " + key) }
        return value
    }
    static func token(_ scores: MLMultiArray) throws -> Int {
        guard scores.dataType == .float16, scores.strides.last?.intValue == 1 else { throw Issue("Logit layout") }
        let data = scores.dataPointer.assumingMemoryBound(to: Float16.self)
        var index = -1, best = -Float.infinity
        for i in 0..<scores.count {
            let v = Float(data[i])
            if v.isFinite && v > best { index = i; best = v }
        }
        guard index >= 0 else { throw Issue("Invalid model output · ناتج غير صالح") }
        return index
    }
}

// Text-only Qwen3.5. The four bundles have independent KV stores. Linear attention
// exposes its recurrent and convolution states as ordinary inputs and outputs.
final class DubProofModel {
    private let codec: DubTextCodec
    private let embedding: Data
    private let models: [MLModel]

    init(report: @Sendable (String) -> Void) async throws {
        report("Loading · Qwen3.5 · Tokenizer")
        try DubNeural.check(headroom: 1850)
        let root = DubPack.proof.root
        codec = try DubTextCodec(folder: root, speech: false)
        embedding = try Data(contentsOf: root.appendingPathComponent("embed_weight.bin"), options: .alwaysMapped)
        var loaded = [MLModel]()
        for (index, suffix) in ["a","b","c","d"].enumerated() {
            try DubNeural.check(headroom: index == 3 ? 760 : 480)
            let model = try await DubNeural.load(.proof, "chunk_" + suffix + ".mlpackage") {
                report("Loading · Qwen3.5 · \(index+1)/4 · " + $0)
            }
            loaded.append(model)
        }
        models = loaded
    }

    func correct(_ instruction: String, _ dialogue: String, progress: (Int) -> Void) throws -> String {
        let question = try codec.encode("system\n" + instruction)
        let data = try codec.encode("user\n" + dialogue)
        var prompt = [248045] + question
        prompt += [248046,198,248045]
        prompt += data
        prompt += [248046,198,248045]
        prompt += try codec.encode("assistant\n")
        prompt += [248068,198,198,248069,198,198]
        guard prompt.count <= 1792 else { throw Issue("Split long lines · قسّم الجملة الطويلة") }
        let states = models.map { $0.makeState() }
        var memory = try models.map { model in
            var values = [String: MLMultiArray]()
            for (name, input) in model.modelDescription.inputDescriptionsByName where name.contains("_state_") {
                guard let constraint = input.multiArrayConstraint else { throw Issue("Qwen3.5 · State") }
                values[name] = try DubNeural.half(constraint.shape.map(\.intValue))
            }
            return values
        }
        var output = [Int]()
        var id = 0
        for position in 0..<2048 {
            try DubNeural.check()
            if position < prompt.count { id = prompt[position] }
            id = try autoreleasepool {
                let (cosine, sine) = try DubNeural.rotation(position, width: 64, theta: 10000000)
                let mask = try DubNeural.mask(position, limit: 2048)
                let pos = try DubNeural.ints([position])
                var hidden = try DubNeural.embedding(embedding, token: id)
                for i in models.indices {
                    try Task.checkCancellation()
                    var inputs = memory[i]
                    inputs["hidden_in"] = hidden
                    inputs["cos"] = cosine
                    inputs["sin"] = sine
                    inputs["causal_mask"] = mask
                    inputs["current_pos"] = pos
                    let features = try MLDictionaryFeatureProvider(dictionary: inputs)
                    let result = try models[i].prediction(from: features, using: states[i])
                    for key in Array(memory[i].keys) {
                        memory[i][key] = try DubNeural.output(result, "new_" + key)
                    }
                    if i == 3 {
                        if position + 1 < prompt.count { return 0 }
                        return try DubNeural.token(DubNeural.output(result, "logits", count: 248320))
                    }
                    hidden = try DubNeural.output(result, "hidden", count: 2048)
                }
                throw Issue("Qwen3.5")
            }
            if (position + 1).isMultiple(of: 8) || position + 1 == prompt.count { progress(position + 1) }
            if position + 1 < prompt.count { continue }
            if id == 248046 || id == 248044 {
                return try codec.decode(output).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard id < 248044, output.count < min(512, data.count + 64) else { return "" }
            output.append(id)
        }
        return ""
    }
}
