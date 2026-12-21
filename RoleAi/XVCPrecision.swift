import Foundation

// A path describes only the optional overlays. All other stages stay FP32.
// Never pass a result based on these probes alone. They localize a failed
// end-to-end waveform test so the next attempt can retain unrelated stages.
struct XVCPrecision {
    static let layers = (1...7).map { "Layer" + String($0) }
    static let synthesis = ["Adapt","Fuse","Convert"]
    static let stages = layers + synthesis
    private(set) var protected: Set<String>

    init(hybrid: Bool, excluding: [String] = []) {
        protected = hybrid ? Set(excluding).intersection(Self.stages) : Set(Self.stages)
    }

    var hybrid: Bool { protected.count < Self.stages.count }

    func mixed(_ name: String) -> Bool {
        Self.stages.contains(name) && !protected.contains(name)
    }

    var title: String {
        if !hybrid { return "FP32" }
        return "Hybrid · \(Self.stages.count-protected.count)/10"
    }

    var detail: String {
        guard hybrid, !protected.isEmpty else { return "" }
        return "\nFP32 + " + Self.stages.filter(protected.contains).joined(separator:", ")
    }

    static func acceptable(reference: Float, wave: Float, hybrid: Bool) -> Bool {
        reference.isFinite && wave.isFinite && (0...0.001).contains(reference)
            && wave >= 0 && wave <= (hybrid ? 0.01 : 0.001)
    }

    // Every attempt restores at least one new stage. A token boundary
    // crossing requires changing the encoder before testing the decoder.
    mutating func recover(_ probes: [String:Float]) {
        if (probes["Codes"] ?? 0) > 0.001, Self.layers.contains(where:mixed) {
            if mixed("Layer1") {
                protected.formUnion(["Layer1","Layer2"])
            } else {
                protected.formUnion(Self.layers)
            }
            return
        }
        if let suspect = Self.synthesis.first(where:{ mixed($0) && (probes[$0] ?? 0) > 0.008 }) {
            protected.insert(suspect)
        } else if let stage = Self.synthesis.reversed().first(where:mixed) {
            protected.insert(stage)
        } else {
            protected.formUnion(Self.layers)
        }
    }
}
