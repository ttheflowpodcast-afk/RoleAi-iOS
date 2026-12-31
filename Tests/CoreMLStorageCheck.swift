// Optional macOS smoke test with the pinned Whisper bundles and zero-valued
// tensors. Never read a recording. The runner has no iPhone storage or ANE.
import CoreML
import Foundation

@main
struct CoreMLStorageCheck {
    struct Loaded: @unchecked Sendable { let model: MLModel }

    static func predict(_ model: MLModel) throws {
        var fields = [String: MLFeatureValue]()
        for (key, input) in model.modelDescription.inputDescriptionsByName {
            guard let constraint = input.multiArrayConstraint else { throw Issue("Unsupported test input") }
            let tensor = try MLMultiArray(shape: constraint.shape, dataType: constraint.dataType)
            _ = tensor.withUnsafeMutableBytes { bytes, _ in
                bytes.initializeMemory(as: UInt8.self, repeating: 0)
            }
            fields[key] = MLFeatureValue(multiArray: tensor)
        }
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: fields))
        guard !result.featureNames.isEmpty else { throw Issue("Missing outputs") }
    }

    static func test(_ name: String, root: URL, trace: ModelStorageTrace) async throws {
        let slot = DubWarmSlot<Loaded>()
        let url = root.appendingPathComponent("SpeechModels/" + name + ".mlmodelc")
        let gate = DubModelGate()
        for i in 1...4 {
            if i == 4 { slot.clear() }
            let before = trace.snapshot()
            let loaded = try await gate.component(name, key: "CPU", slot: slot, limit: .seconds(160),
                                                  trace: trace, retain: { _ in true }) {
                let config = MLModelConfiguration()
                config.computeUnits = .cpuOnly
                return Loaded(model: try LocalModelStore.speech(url, configuration: config))
            }
            let reused = trace.entries.first?.outcome == .reused
            guard reused == (i == 2 || i == 3) else { throw Issue("Wrong cache state") }
            try autoreleasepool { try predict(loaded.model) }
            let after = trace.snapshot()
            func delta(_ area: ModelStorageTrace.Area) -> String {
                after.change(from: before, in: area).map { String($0) } ?? "unknown"
            }
            print("StorageProbe", name, i, reused ? "warm" : "cold", "model", delta(.speech),
                  "cache", delta(.cache), "tmp", delta(.temporary))
            guard after.change(from: before, in: .speech) == 0 else { throw Issue("Bundle size changed") }
        }
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let trace = ModelStorageTrace(support: root)
        var failures = [String]()
        for name in ["MelSpectrogram", "TextDecoder", "AudioEncoder"] {
            do { try await test(name, root: root, trace: trace) }
            catch {
                failures.append(name)
                print("StorageProbe unavailable", name, error.localizedDescription)
            }
        }
        guard failures.isEmpty else { throw Issue("Incomplete storage probe: " + failures.joined(separator: ", ")) }
    }
}
