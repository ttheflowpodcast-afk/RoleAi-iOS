import Foundation

enum ModelSafety {
    static let stage = URL.applicationSupportDirectory.appendingPathComponent("RoleAiModelStaging",isDirectory:true)
    private static let checkpoint = URL.applicationSupportDirectory.appendingPathComponent("RoleAiLastStep.txt")

    // A process termination cannot be caught in Swift. Persist only the
    // operation name, never file names, voice data or prediction inputs.
    static func run<T>(_ name: String, operation: () throws -> T) throws -> T {
        try name.write(to:checkpoint,atomically:true,encoding:.utf8)
        defer { try? FileManager.default.removeItem(at:checkpoint) }
        return try operation()
    }

    static func inspect(_ name: String, operation: @Sendable () async throws -> String) async throws -> String {
        try name.write(to:checkpoint,atomically:true,encoding:.utf8)
        defer { try? FileManager.default.removeItem(at:checkpoint) }
        return try await operation()
    }

    static func recover() -> String? {
        guard let step = try? String(contentsOf:checkpoint,encoding:.utf8) else { return nil }
        try? FileManager.default.removeItem(at:checkpoint)
        let defaults = UserDefaults.standard
        if step.hasPrefix("X-VC") {
            defaults.set("CPU",forKey:"H1Compute")
            defaults.set(false,forKey:"HybridEnabled")
            defaults.set(false,forKey:"InspectXVC")
            return step
        }
        defaults.set("CPU",forKey:"Compute")
        defaults.set(false,forKey:"CalibratedCompute")
        defaults.set(false,forKey:"InspectPlan")
        defaults.set(false,forKey:"CompareRenders")
        defaults.set(false,forKey:"WideLive")
        defaults.set(false,forKey:"FocusLive")
        defaults.set(false,forKey:"LongStudio")
        defaults.set(false,forKey:"AlignVoice")
        defaults.set(false,forKey:"TemporalMatching")
        if step.hasPrefix("Silero") { defaults.set(false,forKey:"Silero") }
        return step
    }
}
