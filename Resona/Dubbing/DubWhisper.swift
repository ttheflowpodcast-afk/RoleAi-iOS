import CoreML
import Foundation
@preconcurrency import WhisperKit

/// The pinned WhisperKit extension point keeps variant detection, tokenizer
/// setup and unloading in the library. Each component is loaded exactly once.
/// The decoder goes first so specialization of the largest component does
/// not compete with a resident encoder. Core ML owns physical memory residency.
final class DubWhisper: WhisperKit {
    var notify: DubReport = { _ in }

    override func loadModelComponents(prewarmMode: Bool) async throws {
        guard let folder = modelFolder,
              let mel = featureExtractor as? any WhisperMLModel,
              let decoder = textDecoder as? any WhisperMLModel,
              let encoder = audioEncoder as? any WhisperMLModel else {
            throw Issue("Whisper · Missing Core ML components")
        }
        let components: [(String, any WhisperMLModel, MLComputeUnits)] = [
            ("MelSpectrogram", mel, .cpuOnly),
            ("TextDecoder", decoder, .cpuAndNeuralEngine),
            ("AudioEncoder", encoder, .cpuAndNeuralEngine)
        ]
        for (i, component) in components.enumerated() {
            let (name, part, units) = component
            try DubNeural.check(headroom: i == 2 ? 640 : 320)
            let stage = "Whisper · \(i+1)/4 · " + name
            notify(DubUpdate(stage, loading: true))
            do {
                let path = folder.appendingPathComponent(name + ".mlmodelc", isDirectory: true)
                try await part.loadModel(at: path, computeUnits: units, prewarmMode: prewarmMode)
                try Task.checkCancellation()
                guard prewarmMode || part.model != nil else { throw Issue("Core ML") }
            } catch {
                try Task.checkCancellation()
                throw Issue(stage + " · " + error.localizedDescription)
            }
        }
        if !prewarmMode {
            try DubNeural.check()
            notify(DubUpdate("Whisper · 4/4 · Tokenizer", loading: true))
        }
    }
}
