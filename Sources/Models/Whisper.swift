import CoreML
import Foundation
import os

/// Owned by one inference actor. Only immutable MLModel handles survive a window.
final class Whisper {
    private let root: URL
    private let spectrum: Spectrum
    private let lexicon: Data
    private let locations: [Int]
    private let positions: [Float16]
    private let vocabulary: [Data]
    private let ignored: [Int]
    private var handles = [String: MLModel]()
    private let depth = 8, width = 1280, limit = 224

    init(root: URL, catalog: ModelCatalog) throws {
        self.root = root
        spectrum = try Spectrum(root:root)
        lexicon = try Data(contentsOf:root.appendingPathComponent("Lexicon.mlmodelc/weights/weight.bin"),options:.alwaysMapped)
        locations = catalog.offsets
        let bytes = try Data(contentsOf:root.appendingPathComponent("Position.bin"))
        guard bytes.count == 224*1280*2 else { throw Problem("Whisper · Position") }
        positions = bytes.withUnsafeBytes { Array($0.bindMemory(to:Float16.self)) }
        let tokens = try String(contentsOf:root.appendingPathComponent("Vocabulary.txt"),encoding:.utf8)
        var entries = [Data]()
        for line in tokens.split(separator:"\n") {
            let parts = line.split(separator:" ")
            guard parts.count == 2, Int(parts[1]) == entries.count, let data = Data(base64Encoded:parts[0] == "=" ? "" : String(parts[0])) else {
                throw Problem("Whisper · Vocabulary")
            }
            entries.append(data)
        }
        guard entries.count == TimestampDecoder.eot else { throw Problem("Whisper · Token count") }
        vocabulary = entries
        let special = Set(["♪", "♫", "♬", "♪♪", "♪♪♪", ">>", "<<", ">>>", "<<<", "[", "]", "(", ")", "{", "}", "<", ">", "##", "--", "---", "[[", "]]", "=", "#", "*", "_", "~", "|", "^"])
        ignored = entries.indices.filter { index in
            guard let text = String(data:entries[index],encoding:.utf8) else { return false }
            return special.contains(text.trimmingCharacters(in:.whitespaces)) || index == 50256
        }
    }

    static func check() throws {
        try Task.checkCancellation()
        #if os(iOS)
        guard ProcessInfo.processInfo.thermalState != .critical, os_proc_available_memory() > 270_000_000 else {
            throw Problem(copyText("Paused to protect memory or temperature. Resume after cooling.", "توقف لحماية الذاكرة والحرارة. استأنف بعد أن يبرد الجهاز."))
        }
        #endif
    }
    static func configuration() -> MLModelConfiguration {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        return config
    }
    var residentCount: Int { handles.count }
    func clear() { handles.removeAll() }

    private func load(_ name: String, report: ProgressSink) throws -> MLModel {
        try Self.check()
        if let loaded = handles[name] { return loaded }
        #if os(iOS)
        if os_proc_available_memory() < 1_200_000_000 {
            handles = handles.filter { $0.key.hasPrefix("Word") || $0.key == "Lexicon" }
        }
        guard os_proc_available_memory() > 540_000_000 else {
            clear()
            throw Problem(copyText("Memory pressure. Resume from the last scene.", "ضغط على الذاكرة. استأنف من آخر مشهد."))
        }
        #endif
        let path = root.appendingPathComponent(name+".mlmodelc")
        guard ModelVault.free(root) > 950_000_000 else {
            throw Problem(copyText("Less than 950 MB free. Model preparation paused.", "أقل من ٩٥٠ ميغابايت فارغة. توقّف تجهيز النموذج."))
        }
        report(copyText("Preparing","تجهيز")+" · "+name,nil)
        let model = try MLModel(contentsOf:path,configuration:Self.configuration())
        handles[name] = model
        try Self.check()
        return model
    }

    private func run(_ model: MLModel, _ fields: [String:MLMultiArray], _ names: [String]) throws -> [MLMultiArray] {
        try Self.check()
        return try autoreleasepool {
            let provider = try MLDictionaryFeatureProvider(dictionary:fields.mapValues { MLFeatureValue(multiArray:$0) })
            let out = try model.prediction(from:provider)
            return try names.map { name in
                guard let x = out.featureValue(for:name)?.multiArrayValue, x.dataType == .float16 else { throw Problem("Whisper · "+name) }
                return x
            }
        }
    }

    private func array(_ shape: [Int], _ value: Float16 = 0) throws -> MLMultiArray {
        let a = try MLMultiArray(shape:shape.map { NSNumber(value:$0) },dataType:.float16)
        a.dataPointer.assumingMemoryBound(to:Float16.self).initialize(repeating:value,count:a.count)
        return a
    }

    private final class Bank {
        let model: MLModel
        let key: MLMultiArray
        let value: MLMultiArray
        let oldK: MLMultiArray
        let oldV: MLMultiArray
        init(_ model: MLModel, _ a: [MLMultiArray], _ k: MLMultiArray, _ v: MLMultiArray) {
            self.model = model; key = a[0]; value = a[1]; oldK = k; oldV = v
        }
    }

    private func remember(_ x: MLMultiArray, _ y: MLMultiArray, _ index: Int) throws {
        guard x.shape.map(\.intValue) == [depth,width,1,1], index < limit else { throw Problem("Whisper · KV shape") }
        let from = x.dataPointer.assumingMemoryBound(to:Float16.self)
        let to = y.dataPointer.assumingMemoryBound(to:Float16.self)
        let s = x.strides.map(\.intValue)
        for j in 0..<depth {
            for c in 0..<width { to[(j*width+c)*limit+index] = from[j*s[0]+c*s[1]] }
        }
    }

    private func embed(_ token: Int, _ index: Int) throws -> MLMultiArray {
        let offset = locations[token/8192] + token%8192 * width * 2
        guard offset+width*2 <= lexicon.count, offset%2 == 0 else { throw Problem("Whisper · Embedding table") }
        let input = try array([1,width,1,1])
        let out = input.dataPointer.assumingMemoryBound(to:Float16.self)
        lexicon.withUnsafeBytes { bytes in
            let data = bytes.bindMemory(to:Float16.self)
            for c in 0..<width { out[c] = data[offset/2+c] + positions[index*width+c] }
        }
        return input
    }

    func recognize(_ samples: [Float], language: String, offset: Int, englishTranslation: Bool = false, report: ProgressSink) throws -> [Line] {
        guard let locale = Languages.codes.firstIndex(of:language) else { throw Problem("Whisper · Language") }
        let mel = try spectrum.logMel(samples)
        var encoded = try array([1,128,1,3000])
        let signal = encoded.dataPointer.assumingMemoryBound(to:Float16.self)
        for i in mel.indices { signal[i] = Float16(mel[i]) }
        for i in 0..<4 {
            let part = try load("Ear\(i)",report:report)
            report(copyText("Listening","الاستماع")+" · \(i+1)/4",nil)
            encoded = try run(part,["signal":encoded],["encoded"])[0]
        }
        var banks = [Bank]()
        for i in 0..<4 {
            let memory = try load("Memory\(i)",report:report)
            let cross = try run(memory,["encoded":encoded],["keyAudio","valueAudio"])
            let model = try load("Word\(i)",report:report)
            let shape = [depth,width,1,limit]
            banks.append(try Bank(model,cross,array(shape),array(shape)))
        }
        let lex = try load("Lexicon",report:report)
        let mask = try array([1,1,1,limit+1],-10000)
        let valid = mask.dataPointer.assumingMemoryBound(to:Float16.self)
        valid[limit] = 0
        var decoder = TimestampDecoder(milliseconds:samples.count/16)
        let prefix = [TimestampDecoder.sot,50259+locale,englishTranslation ? TimestampDecoder.translate : TimestampDecoder.transcribe]
        var token = prefix[0]
        for index in 0..<limit {
            var state = try embed(token,index)
            for bank in banks {
                let result = try run(bank.model,["hidden":state, "keyAudio":bank.key,"valueAudio":bank.value,
                                                 "keyPast":bank.oldK,"valuePast":bank.oldV,"mask":mask],
                                     ["nextState","keyNow","valueNow"])
                try remember(result[1],bank.oldK,index)
                try remember(result[2],bank.oldV,index)
                state = result[0]
            }
            valid[index] = 0
            if index != 1 {
                let logits = try run(lex,["hidden":state],["scores"])[0]
                guard logits.shape.map(\.intValue) == [1,TimestampDecoder.count,1,1] else { throw Problem("Whisper · Vocabulary projection") }
                let a = logits.dataPointer.assumingMemoryBound(to:Float16.self)
                let stride = logits.strides[1].intValue
                var scores = (0..<logits.count).map { Float(a[$0*stride]) }
                if index == 0 { decoder.lowSpeech = TimestampDecoder.probability(50363,in:scores) > 0.6 }
                else {
                    for id in ignored { scores[id] = -10000 }
                    for id in TimestampDecoder.sot..<TimestampDecoder.first { scores[id] = -10000 }
                    token = try decoder.choose(scores)
                    if token == TimestampDecoder.eot { break }
                    if index.isMultiple(of:4) { report(copyText("Decoding","تفريغ")+" · \(index-1)",nil) }
                }
            }
            if index < prefix.count-1 { token = prefix[index+1] }
        }
        return decoder.lines(vocabulary:vocabulary,offset:offset)
    }
}
