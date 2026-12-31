import CoreML
import Foundation

struct ComputeReport {
    let summary: String
    let fastest: String

    static func configuration(_ mode: String) -> MLModelConfiguration {
        let config = MLModelConfiguration()
        switch mode {
        case "CPU": config.computeUnits = .cpuOnly
        case "CPU + ANE": config.computeUnits = .cpuAndNeuralEngine
        case "CPU + GPU": config.computeUnits = .cpuAndGPU
        default: config.computeUnits = .all
        }
        config.allowLowPrecisionAccumulationOnGPU = false
        return config
    }

    // Report the plan for top-level operations only. This does not measure
    // runtime ANE utilization or estimate time from a count of operations.
    static func plan(_ url: URL, mode: String, detailed: Bool = false) async throws -> String {
        let plan = try await LocalModelStore.plan(url, mode: mode, configuration: configuration(mode))
        guard case .program(let program) = plan.modelStructure else { return "—" }
        var supported = 0, preferred = 0, known = 0
        var cpu = 0, gpu = 0, cpuSupport = 0, gpuSupport = 0
        for function in program.functions.values {
            for op in function.block.operations {
                guard let usage = plan.deviceUsage(for:op) else { continue }
                known += 1
                if case .neuralEngine = usage.preferred { preferred += 1 }
                if case .cpu = usage.preferred { cpu += 1 }
                if case .gpu = usage.preferred { gpu += 1 }
                var hasANE = false, hasCPU = false, hasGPU = false
                for device in usage.supported {
                    if case .neuralEngine = device { hasANE = true }
                    if case .cpu = device { hasCPU = true }
                    if case .gpu = device { hasGPU = true }
                }
                if hasANE { supported += 1 }
                if hasCPU { cpuSupport += 1 }
                if hasGPU { gpuSupport += 1 }
            }
        }
        guard known > 0 else { return "—" }
        if detailed {
            return "CPU \(cpu)/\(cpuSupport) · GPU \(gpu)/\(gpuSupport) · ANE \(preferred)/\(supported) · Σ \(known)"
        }
        return "\(preferred) / \(supported) / \(known)"
    }
}
