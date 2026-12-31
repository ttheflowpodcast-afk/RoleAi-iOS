import CoreML
import Foundation
import os
@preconcurrency import WhisperKit

/// The pinned WhisperKit extension point keeps variant detection, tokenizer
/// setup and unloading in the library. Each component uses the bounded local loader.
/// The decoder goes first so specialization of the largest component does
/// not compete with a resident encoder. Core ML owns physical memory residency.
final class DubWhisper: WhisperKit {
    // Hold only immutable model handles. Each job gets its own WhisperKit,
    // tokenizer, decoder state, callbacks and audio. DubDownloads gates inference.
    private struct Networks: @unchecked Sendable {
        let mel: MLModel
        let decoder: MLModel
        let encoder: MLModel
    }
    private static let pool = DubWarmSlot<Networks>()
    private var ticket: UInt64?
    static var ready: Bool { pool.contains(DubLoadPolicy.configuration) }
    static func releaseMemory() { pool.clear() }
    var notify: DubReport = { _ in }

    func keepForReuse() {
        guard let ticket, !Task.isCancelled, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue,
              os_proc_available_memory() >= 768 * 1_048_576,
              let mel = (featureExtractor as? any WhisperMLModel)?.model,
              let decoder = (textDecoder as? any WhisperMLModel)?.model,
              let encoder = (audioEncoder as? any WhisperMLModel)?.model else { return }
        Self.pool.store(Networks(mel: mel, decoder: decoder, encoder: encoder),
                        key: DubLoadPolicy.configuration, ticket: ticket)
    }

    override func loadModelComponents(prewarmMode: Bool) async throws {
        guard let folder = modelFolder,
              let mel = featureExtractor as? any WhisperMLModel,
              let decoder = textDecoder as? any WhisperMLModel,
              let encoder = audioEncoder as? any WhisperMLModel else {
            throw Issue("Whisper · Missing Core ML components")
        }
        let components: [(String, any WhisperMLModel, MLComputeUnits)] = [
            ("MelSpectrogram", mel, .cpuOnly),
            ("TextDecoder", decoder, modelCompute.textDecoderCompute),
            ("AudioEncoder", encoder, modelCompute.audioEncoderCompute)
        ]
        guard folder.standardizedFileURL.path == DubPack.whisper.root.standardizedFileURL.path else {
            throw Issue("Whisper · Unexpected model folder")
        }
        let lease = Self.pool.take(DubLoadPolicy.configuration)
        ticket = lease.ticket
        if let warm = lease.value, !prewarmMode {
            try Task.checkCancellation()
            mel.model = warm.mel
            decoder.model = warm.decoder
            encoder.model = warm.encoder
            notify(DubUpdate("Whisper · Reusing loaded models", loading: true))
            notify(DubUpdate("Whisper · 4/4 · Tokenizer", loading: true))
            return
        }
        for (i, component) in components.enumerated() {
            let (name, part, units) = component
            try DubNeural.check(headroom: i == 2 ? 640 : 320)
            let loaded = try await DubNeural.load(.whisper, name + ".mlmodelc", cpu: units == .cpuOnly) { [notify] detail in
                notify(DubUpdate("Whisper · \(i+1)/4 · " + detail, loading: true))
            }
            try Task.checkCancellation()
            if !prewarmMode { part.model = loaded }
        }
        if !prewarmMode {
            try DubNeural.check()
            guard textDecoder.logitsSize == 51866, audioEncoder.embedSize == 1280 else {
                throw DubLoadError.failed("Whisper Large v3", "Unexpected model dimensions · أبعاد النموذج غير متوافقة")
            }
            notify(DubUpdate("Whisper · 4/4 · Tokenizer", loading: true))
        }
    }
}
