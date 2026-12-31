import Foundation
import CoreML

// One instance per inference worker. No signal or speaker vector leaves this actor.
final class XVCAddon {
    private let name: String
    private let input: MLMultiArray
    private let provider: MLDictionaryFeatureProvider
    private let model: LocalModelStore.Network
    private let outputCount: Int

    init(index: Int, folder: URL, mode: String = "CPU") throws {
        guard index == 3 || index == 4 else { throw Issue("Add-on index") }
        name = index == 3 ? "GTCRN" : "ECAPA"
        outputCount = index == 3 ? 38400 : 192
        model = try LocalModelStore.Network(contentsOf:folder.appendingPathComponent(name+".mlmodelc"),
                            configuration:ComputeReport.configuration(mode))
        let buffer = try MLMultiArray(shape:[1,NSNumber(value:index == 3 ? 38400 : 48000)],dataType:.float32)
        input = buffer
        provider = try MLDictionaryFeatureProvider(dictionary:["pcm":MLFeatureValue(multiArray:buffer)])
    }

    func verify(_ folder: URL) throws {
        func read(_ suffix: String) throws -> [Float] {
            try Data(contentsOf:folder.appendingPathComponent(name+suffix+".f32")).withUnsafeBytes {
                Array($0.bindMemory(to:Float.self))
            }
        }
        let error = try XVCSignal.error(call(read("In")),read("Out"))
        guard error <= 0.01 else { throw Issue(name+" · QA · "+String(error)) }
    }

    private func call(_ pcm: [Float]) throws -> [Float] {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.thermalState != .critical else { throw Issue("اترك الجهاز يبرد · Thermal limit") }
        return try autoreleasepool {
            guard pcm.count == input.count else { throw Issue(name+" · input") }
            pcm.withUnsafeBytes { input.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
            let result = try model.prediction(from:provider)
            guard let y = result.featureValue(for:"result")?.multiArrayValue, y.dataType == .float32,
                  y.shape.map({$0.intValue}) == [1,outputCount] else { throw Issue(name+" · output") }
            let p = y.dataPointer.assumingMemoryBound(to:Float.self)
            let step = y.strides[1].intValue
            let samples = (0..<outputCount).map { p[$0*step] }
            guard samples.allSatisfy({ $0.isFinite }) else { throw Issue(name+" · nonfinite") }
            return samples
        }
    }

    func clean(_ pcm: [Float], strength: Float) throws -> [Float] {
        guard name == "GTCRN", strength > 0 else { return pcm }
        let wet = try call(pcm)
        let amount = min(1,strength)
        return zip(pcm,wet).map { $0 + amount*($1-$0) }
    }

    func cleanReference(_ samples: [Float], strength: Float) throws -> [Float] {
        var tail = [Float](), result = [Float]()
        for start in stride(from:0,to:samples.count,by:XVCSignal.hop) {
            let y = try clean(XVCSignal.context(samples,at:start),strength:strength)
            let block = try XVCSignal.center(y,offset:6400,count:XVCSignal.hop,tail:&tail)
            result += block.prefix(samples.count-start)
        }
        return result
    }

    // ECAPA ranks actual contiguous excerpts. Its embedding is never substituted
    // for an ERes2Net embedding, even though both have 192 components.
    func embedding(_ samples: [Float]) throws -> [Float] {
        guard name == "ECAPA", samples.count >= 48000 else { throw Issue("ECAPA · 3 s") }
        let start = (samples.count-48000)/2
        let vector = try call(Array(samples[start..<(start+48000)]))
        let length = vector.reduce(Float(0)) { $0+$1*$1 }.squareRoot()
        guard length > 1e-6 else { throw Issue("ECAPA · signal") }
        return vector.map { $0/length }
    }
}

enum XVCReferenceRank {
    // The same voice should be present at both ends of a candidate.
    // Inputs have unit length. Avoid amplifying a near-zero centroid.
    static func summarize(_ first:[Float], _ last:[Float]) -> (vector:[Float], consistency:Float) {
        let similarity = zip(first,last).reduce(Float(0)) { $0 + $1.0*$1.1 }
        let sum = zip(first,last).map { $0 + $1 }
        let length = sum.reduce(Float(0)) { $0+$1*$1 }.squareRoot()
        return (length < 1e-5 ? first : sum.map { $0/length }, min(1,max(-1,similarity)))
    }

    static func best(scores:[Float], vectors:[[Float]]) -> Int? {
        guard !scores.isEmpty else { return nil }
        var combined = scores
        if vectors.count == scores.count && vectors.count > 1 {
            for i in vectors.indices {
                let matches = vectors.indices.filter { $0 != i }.map { j in
                    zip(vectors[i],vectors[j]).reduce(Float(0)) { $0 + $1.0*$1.1 }
                }.sorted()
                combined[i] += 0.65*matches[(matches.count-1)/2]
            }
        }
        return combined.indices.max { combined[$0] < combined[$1] }
    }
}
