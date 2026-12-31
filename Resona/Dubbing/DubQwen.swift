import AVFoundation
import Accelerate
import CoreML

// One fixed 8 s encoder window. The feature extractor uses a periodic Hann,
// reflected padding, power spectra and area-normalized Slaney triangles.
struct DubMel {
    private let basis: [Float]
    private let filters: [Float]

    init() {
        var matrix = [Float](repeating: 0, count: 402 * 400)
        for k in 0...200 {
            for t in 0..<400 {
                let angle = 2 * Double.pi * Double(t) / 400
                let hann = 0.5 - 0.5 * cos(angle)
                matrix[k*400+t] = Float(hann * cos(Double(k)*angle))
                matrix[(201+k)*400+t] = Float(-hann * sin(Double(k)*angle))
            }
        }
        basis = matrix
        let top = 15 + log(8.0) * 27 / log(6.4)
        let edges: [Double] = (0...129).map { i in
            let mel = top * Double(i) / 129
            return mel < 15 ? mel * 200 / 3 : 1000 * exp((mel-15) * log(6.4) / 27)
        }
        var weights = [Float](repeating: 0, count: 128 * 201)
        for k in 0..<128 {
            let low = edges[k], mid = edges[k+1], high = edges[k+2]
            for bin in 0...200 {
                let hz = Double(bin * 40)
                let slope = min((hz - low) / (mid - low), (high - hz) / (high - mid))
                weights[k*201+bin] = Float(max(0, slope) * 2 / (high - low))
            }
        }
        filters = weights
    }

    func features(_ pcm: [Float]) throws -> (MLMultiArray, Int) {
        guard pcm.count >= 400, pcm.count <= 128000 else { throw Issue("Qwen3-ASR · Audio length") }
        let count = (pcm.count + 159) / 160
        var windows = [Float](repeating: 0, count: 400 * count)
        for t in 0..<count {
            for i in 0..<400 {
                let j = abs(t * 160 + i - 200)
                windows[i*count+t] = pcm[j < pcm.count ? j : 2*pcm.count-2-j]
            }
        }
        var spectra = [Float](repeating: 0, count: 402*count)
        vDSP_mmul(basis, 1, windows, 1, &spectra, 1, 402, vDSP_Length(count), 400)
        for i in 0..<(201*count) {
            let re = spectra[i], im = spectra[201*count+i]
            spectra[i] = re*re + im*im
        }
        var mel = [Float](repeating: 0, count: 128*count)
        vDSP_mmul(filters, 1, spectra, 1, &mel, 1, 128, vDSP_Length(count), 201)
        let floor = log10f(max(1e-10, mel.max() ?? 0)) - 8
        let tensor = try DubNeural.half([1,1,128,800])
        let dst = tensor.dataPointer.assumingMemoryBound(to: Float16.self)
        for i in 0..<128 {
            for t in 0..<count {
                let logPower = log10f(max(1e-10, mel[i*count+t]))
                dst[i*800+t] = Float16((max(floor, logPower) + 4) / 4)
            }
        }
        return (tensor, count / 100 * 13 + (count % 100 + 7) / 8)
    }
}

final class DubQwen {
    private let codec: DubTextCodec
    private let embedding: Data
    private let encoder: MLModel
    private let blocks: [MLModel]
    private let mel = DubMel()

    init(report: @Sendable (String) -> Void) async throws {
        report("Qwen3-ASR · Tokenizer")
        try DubNeural.check(headroom: DubNeural.fullyLoaded(.qwen) ? 800 : 1980)
        let root = DubPack.qwen.root
        codec = try DubTextCodec(folder: root, speech: true)
        embedding = try Data(contentsOf: root.appendingPathComponent("embeddings.bin"), options: .alwaysMapped)
        encoder = try await DubNeural.load(.qwen, "encoder.mlmodelc") {
            report("Qwen3-ASR · 1/5 · " + $0)
        }
        var loaded = [MLModel]()
        for index in 1...4 {
            try DubNeural.check(headroom: index == 4 ? 640 : 480)
            let model = try await DubNeural.load(.qwen, "decoder_part\(index).mlmodelc", function: "decode") {
                report("Qwen3-ASR · \(index+1)/5 · " + $0)
            }
            loaded.append(model)
        }
        blocks = loaded
    }

    func recognize(_ pcm: [Float], language: String, progress: (Int) -> Void) throws -> String {
        try DubNeural.check()
        let (features, length) = try mel.features(pcm)
        let mask = try DubNeural.half([1,1,1,104], repeating: -10000)
        mask.dataPointer.assumingMemoryBound(to: Float16.self).update(repeating: 0, count: length)
        let input = try MLDictionaryFeatureProvider(dictionary: ["mel": features, "token_mask": mask])
        let encoded = try DubNeural.output(encoder.prediction(from: input), "audio_embeddings", count: 104*2048)
        guard encoded.strides.last?.intValue == 1 else { throw Issue("Qwen3-ASR · Layout") }
        let prefix = [151644,8948,198,151645,198,151644,872,198,151669]
        var suffix = [151670,151645,198,151644,77091,198]
        suffix += try codec.encode("language " + language)
        suffix.append(151704)
        let end = prefix.count + length + suffix.count
        let states = blocks.map { $0.makeState() }
        var generated = [Int]()
        var next = 0
        for position in 0..<min(512, end + 180) {
            try DubNeural.check()
            next = try autoreleasepool {
                var hidden: MLMultiArray
                if position < prefix.count {
                    hidden = try DubNeural.embedding(embedding, token: prefix[position])
                } else if position < prefix.count + length {
                    hidden = try DubNeural.half([1,1,2048])
                    let offset = (position - prefix.count) * encoded.strides[1].intValue
                    hidden.dataPointer.copyMemory(from: encoded.dataPointer.advanced(by: offset * 2), byteCount: 4096)
                } else {
                    let id = position < end ? suffix[position-prefix.count-length] : next
                    hidden = try DubNeural.embedding(embedding, token: id)
                }
                let (c, s) = try DubNeural.rotation(position, width: 128, theta: 1000000)
                let attention = try DubNeural.mask(position, limit: 512)
                let write = try DubNeural.half([1,1,512,1])
                write.dataPointer.assumingMemoryBound(to: Float16.self)[position] = 1
                for i in blocks.indices {
                    try Task.checkCancellation()
                    let inputs = try MLDictionaryFeatureProvider(dictionary: [
                        "input_embeds": hidden, "rope_cos": c, "rope_sin": s,
                        "write_mask": write, "attention_mask": attention])
                    let result = try blocks[i].prediction(from: inputs, using: states[i])
                    if i == 3 {
                        guard position + 1 >= end else { return 0 }
                        return try DubNeural.token(DubNeural.output(result, "logits", count: 151936))
                    }
                    hidden = try DubNeural.output(result, "hidden_state", count: 2048)
                }
                throw Issue("Qwen3-ASR")
            }
            if (position + 1).isMultiple(of: 8) || position + 1 == end { progress(position + 1) }
            guard position + 1 >= end else { continue }
            if next == 151645 || next == 151643 {
                return try codec.decode(generated).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard next < 151643 else { return "" }
            generated.append(next)
        }
        return ""
    }
}
