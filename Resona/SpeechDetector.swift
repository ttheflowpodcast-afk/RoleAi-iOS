import Foundation
import CoreML

// Lightweight recurrent detector, used only while indexing the reference.
// CPU execution avoids compiling an extra ANE graph for each 32 ms step.
final class SpeechDetector {
    private let model: LocalModelStore.Network
    private let array: MLMultiArray
    private let provider: MLDictionaryFeatureProvider

    init(root: URL) throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        model = try LocalModelStore.Network(contentsOf:root.appendingPathComponent("SpeechGate.mlmodelc"),configuration:config)
        let input = try MLMultiArray(shape:[1,896],dataType:.float32)
        array = input
        provider = try MLDictionaryFeatureProvider(dictionary:["audioState":MLFeatureValue(multiArray:input)])
        let data = try Data(contentsOf:root.appendingPathComponent("SpeechGateIn.f32"))
        let reference = try Data(contentsOf:root.appendingPathComponent("SpeechGateOut.f32"))
        var vector = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        let expected = reference.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
        guard vector.count == 896, expected.count == 257 else { throw Issue("Silero · vector") }
        let probability = try predict(&vector)
        let actual = [probability] + Array(vector.suffix(256))
        guard Signal.rms(zip(actual,expected).map { $0.0-$0.1 }) < 0.01 else { throw Issue("Silero · Core ML") }
    }

    private func predict(_ input: inout [Float]) throws -> Float {
        try autoreleasepool {
            input.withUnsafeBytes { array.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
            let result = try model.prediction(from:provider)
            guard let scores = result.featureValue(for:"speechState")?.multiArrayValue,
                  scores.dataType == .float32, scores.shape.map({ $0.intValue }) == [1,257]
            else { throw Issue("Silero · output") }
            let values = scores.dataPointer.assumingMemoryBound(to:Float.self)
            let stride = scores.strides[1].intValue
            guard (0...Float(1)).contains(values[0]) else { throw Issue("Silero · probability") }
            for i in 0..<256 {
                let v = values[(i+1)*stride]
                guard v.isFinite else { throw Issue("Silero · state") }
                input[640+i] = v
            }
            return values[0]
        }
    }

    func analyze(_ audio: [Float], progress: (Int) -> Void) throws -> [Float] {
        var buffer = [Float](repeating:0,count:896)
        var scores = [Float]()
        var reported = -1
        for start in stride(from:0,to:audio.count,by:512) {
            try Task.checkCancellation()
            SpeechContext.fill(&buffer,audio:audio,offset:start)
            scores.append(try predict(&buffer))
            let value = min(start+512,audio.count)*100/audio.count
            if value != reported { progress(value); reported = value }
        }
        return SpeechContext.penalties(scores)
    }
}
