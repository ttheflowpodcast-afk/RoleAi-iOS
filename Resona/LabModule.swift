import Foundation
import CoreML

enum LabModule: String, CaseIterable, Sendable {
    case speaker = "SpeakerPrint"
    case flow = "MeanStep"

    var root: URL { URL.applicationSupportDirectory.appendingPathComponent("Role" + rawValue + "1") }
    var installed: Bool { FileManager.default.fileExists(atPath:root.path) }
    var modelURL: URL { root.appendingPathComponent(rawValue+".mlmodelc") }
    var input: Int { self == .speaker ? 48000 : 21760 }
    var output: Int { self == .speaker ? 256 : 5120 }
    var inputName: String { self == .speaker ? "pcm" : "features" }
    var outputName: String { self == .speaker ? "embedding" : "mel" }

    func vector(_ suffix: String, count: Int) throws -> [Float] {
        let data = try Data(contentsOf:root.appendingPathComponent(rawValue+suffix+".f32"))
        guard data.count == count*4 else { throw Issue(rawValue+" · vector") }
        return data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }
}

final class LabPredictor {
    let module: LabModule
    let model: LocalModelStore.Network
    let input: MLMultiArray
    let provider: MLDictionaryFeatureProvider

    init(_ module: LabModule, mode: String) throws {
        self.module = module
        model = try LocalModelStore.Network(contentsOf:module.modelURL, configuration:ComputeReport.configuration(mode))
        let buffer = try MLMultiArray(shape:[1,NSNumber(value:module.input)],dataType:.float32)
        input = buffer
        provider = try MLDictionaryFeatureProvider(dictionary:[module.inputName:MLFeatureValue(multiArray:buffer)])
    }

    func call(_ pcm: [Float]) throws -> [Float] {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.thermalState != .critical else { throw Issue("اترك الهاتف يبرد · Device too hot") }
        return try autoreleasepool {
            guard pcm.count == module.input else { throw Issue(module.rawValue+" · input") }
            pcm.withUnsafeBytes { input.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
            let result = try model.prediction(from:provider)
            guard let out = result.featureValue(for:module.outputName)?.multiArrayValue,
                  out.dataType == .float32, out.shape.map({ $0.intValue }) == [1,module.output]
            else { throw Issue(module.rawValue+" · output") }
            let p = out.dataPointer.assumingMemoryBound(to:Float.self)
            let values = (0..<module.output).map { p[$0*out.strides[1].intValue] }
            guard values.allSatisfy({ $0.isFinite }) else { throw Issue(module.rawValue+" · nonfinite") }
            return values
        }
    }

    func verify() throws -> Float {
        let reference = try module.vector("Out",count:module.output)
        let values = try call(module.vector("In",count:module.input))
        let err = Signal.rms(zip(values,reference).map { $0.0-$0.1 }) / max(1e-8,Signal.rms(reference))
        guard err.isFinite, err < 0.01 else { throw Issue(module.rawValue+String(format:" · NRMSE %.5f",err)) }
        return err
    }
}

extension Inference {
    func discard(_ module: LabModule) throws {
        try FileManager.default.removeItem(at:module.root)
    }

    func review(_ urls: [URL], progress: @Sendable (String) -> Void) throws -> VoiceReview {
        reset()
        return try ModelSafety.run("SpeakerPrint · CPU") {
            let predictor = try LabPredictor(.speaker,mode:"CPU")
            _ = try predictor.verify()
            var rows = [VoiceReview.Scan]()
            var total = 0
            for (i,url) in urls.enumerated() {
                try Task.checkCancellation()
                let pcm = try Signal.read(url,reference:true)
                total += pcm.count
                guard total <= 4820000 else { throw Issue("اختر حتى خمس دقائق · Select up to five minutes") }
                let prefix = "WeSpeaker · \(i+1)/\(urls.count)"
                progress(prefix)
                var n = 0
                let scan = try VoiceReview.scan(url:url,pcm:pcm) { x in
                    let vector = try predictor.call(x)
                    n += 1
                    if n % 5 == 0 { progress(prefix + " · ×\(n)") }
                    return vector
                }
                rows.append(scan)
            }
            return try VoiceReview.combine(rows)
        }
    }

    func measureFlow(_ request: String) async throws -> String {
        reset()
        let module = LabModule.flow
        let result = try ModelSafety.run("MeanStep · " + request) {
            try autoreleasepool {
                let predictor = try LabPredictor(module,mode:request)
                let error = try predictor.verify()
                let vector = try module.vector("In",count:module.input)
                var times = [Double]()
                for _ in 0..<3 {
                    let start = ProcessInfo.processInfo.systemUptime
                    _ = try predictor.call(vector)
                    times.append(ProcessInfo.processInfo.systemUptime-start)
                }
                return "MeanStep · " + request + String(format:" · %.1f ms · NRMSE %.5f",times.sorted()[1]*1000,error)
            }
        }
        try Task.checkCancellation()
        guard UserDefaults.standard.bool(forKey:"InspectPlan") else { return result }
        let plan = try? await ModelSafety.inspect("MeanStep · MLComputePlan") {
            try await ComputeReport.plan(module.modelURL,mode:request)
        }
        return result + "\nANE · " + (plan ?? "—")
    }
}
