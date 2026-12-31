import CoreML
import Foundation
import os

/// Sole Core ML construction boundary. Call from an inference worker, never
/// from an audio callback. Labels are internal component names, never media paths.
enum LocalModelStore {
    static func compile(_ source: URL, to destination: URL, fresh: Bool = false) throws {
        let fm = FileManager.default
        if !fresh, fm.fileExists(atPath: destination.path) { return }
        try Task.checkCancellation()
        let bytes = try StorageBudget.bytes(in: source)
        try StorageBudget.require(Int(bytes) + 256_000_000, at: source)
        let stage = "Core ML · " + source.deletingPathExtension().lastPathComponent + " · Compile"
        try ModelStorageTrace.shared.open(stage) {
            let compiled = try MLModel.compileModel(at: source)
            defer { try? fm.removeItem(at: compiled) }
            try Task.checkCancellation()
            try fm.moveItem(at: compiled, to: destination)
        }
    }

    static func plan(_ url: URL, mode: String, configuration: MLModelConfiguration) async throws -> MLComputePlan {
        let label = "MLComputePlan · " + url.deletingPathExtension().lastPathComponent + " · " + mode
        let trace = ModelStorageTrace.shared
        let before = try trace.beginColdOpen(label, minimumFree: StorageBudget.openingReserve(weightBytes: StorageBudget.modelWeights(url)))
        var outcome = ModelStorageTrace.Outcome.failed
        defer { trace.finish(label, from: before, outcome: outcome, cold: true) }
        let plan = try await MLComputePlan.load(contentsOf: url, configuration: configuration)
        outcome = .completed
        return plan
    }

    // Speech opens already run inside the measured, serialized component gate.
    static func speech(_ source: URL, configuration: MLModelConfiguration) throws -> MLModel {
        if source.pathExtension == "mlmodelc" {
            return try MLModel(contentsOf: source, configuration: configuration)
        }
        let cache = source.deletingPathExtension().appendingPathExtension("mlmodelc")
        try compile(source, to: cache)
        return try MLModel(contentsOf: cache, configuration: configuration)
    }

    static func whisperContract(_ model: MLModel, name: String) -> Bool {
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

    static var shouldTrim: Bool {
        #if os(iOS)
        let state = ProcessInfo.processInfo.thermalState
        return state == .critical || os_proc_available_memory() < 640 * 1_048_576
        #else
        return false
        #endif
    }

    static var canRetain: Bool {
        #if os(iOS)
        !shouldTrim
        #else
        true
        #endif
    }

    static var idleCount: Int { Network.pool.count }

    static func releaseIdle() {
        Network.pool.clear()
    }

    /// Exclusive leases for the voice, lab and music workers. Returning a
    /// network never shares live prediction buffers between two jobs.
    final class Network {
        fileprivate static let pool = IdleModelPool<Handle>(limit: ModelRetention.poolLimit(physical: ProcessInfo.processInfo.physicalMemory))
        fileprivate struct Handle: @unchecked Sendable { let model: MLModel }
        private let handle: Handle
        private let lease: IdleModelPool<Handle>.Lease?
        private var healthy = false
        var modelDescription: MLModelDescription { handle.model.modelDescription }

        init(contentsOf url: URL, configuration: MLModelConfiguration, family: String = "Voice",
             reuse: Bool = true, liveWindow: Bool = false) throws {
            let units: String
            switch configuration.computeUnits {
            case .cpuOnly: units = "CPU"
            case .cpuAndNeuralEngine: units = "CPU + ANE"
            case .cpuAndGPU: units = "CPU + GPU"
            default: units = "Auto"
            }
            let stage = family + " · " + url.deletingPathExtension().lastPathComponent + " · " + units
            let trace = ModelStorageTrace.shared
            if liveWindow {
                // Emergency low-memory reload. No folder scans in live windows.
                guard !trace.paused.contains(stage) else { throw ModelStoragePause(stage: stage) }
                lease = nil
                handle = Handle(model: try MLModel(contentsOf: url, configuration: configuration))
                return
            }
            // Try a compatible handle before considering a new specialization.
            let request = reuse ? Self.pool.checkout(url, variant: stage) : nil
            if LocalModelStore.shouldTrim { Self.pool.clear() }
            lease = request?.lease
            if let hit = request?.value {
                trace.reuse(stage)
                handle = hit
            } else {
                let reserve = StorageBudget.openingReserve(weightBytes: StorageBudget.modelWeights(url))
                handle = try trace.open(stage, minimumFree: reserve) {
                    Handle(model: try MLModel(contentsOf: url, configuration: configuration))
                }
            }
        }

        func prediction(from input: any MLFeatureProvider) throws -> any MLFeatureProvider {
            healthy = false
            let output = try handle.model.prediction(from: input)
            healthy = true
            return output
        }

        deinit {
            if healthy, let lease, LocalModelStore.canRetain { Self.pool.checkin(handle, lease: lease) }
        }
    }
}
