import Foundation

struct DubAsset: Sendable {
    let path: String
    let bytes: Int
    let sha: String
    let remote: String

    func verify(_ location: URL) throws {
        let stream = try FileHandle(forReadingFrom: location)
        defer { try? stream.close() }
        var digest = ModelDigest()
        var length = 0
        while let data = try stream.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            data.withUnsafeBytes { digest.update($0) }
            length += data.count
        }
        guard length == bytes, digest.finalize().map({ String(format: "%02x", $0) }).joined() == sha else {
            throw Issue("SHA-256 · " + path)
        }
    }
}

enum DubPack: String, CaseIterable, Identifiable, Sendable {
    case whisper, omni
    var id: Self { self }
    var title: String { self == .whisper ? "Whisper Large v3" : "OmniASR CTC 1B · INT8" }
    var files: [DubAsset] { self == .whisper ? Self.whisperFiles : Self.omniFiles }
    var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
    var key: String { "DubPack.v1." + rawValue }
    var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpeechModels/" + key, isDirectory: true)
    }
    func path(_ file: DubAsset) -> URL { root.appendingPathComponent(file.path) }
    func complete(_ file: DubAsset) -> Bool {
        (try? path(file).resourceValues(forKeys: [.fileSizeKey]).fileSize) == file.bytes
    }
    var installed: Bool { files.allSatisfy(complete) }

    // Only verified files are promoted to their final paths. Never trust a URL from a workflow.
    private static let whisperFiles: [DubAsset] = [
        .init(path: "AudioEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "195e35e9fbaa218cd59eca69988a2165245e5bfccc4a5d9776847e8955d1625a", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/analytics/coremldata.bin"),
        .init(path: "AudioEncoder.mlmodelc/coremldata.bin", bytes: 348, sha: "273d6cd004f95763e9d03e5d36622f11038819a81b9eafed64b1d95444e04f62", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/coremldata.bin"),
        .init(path: "AudioEncoder.mlmodelc/metadata.json", bytes: 1826, sha: "db0d80a1046e03e211928cd2918d5e5924947f4ecbcee5232b125f0f59757fbc", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/metadata.json"),
        .init(path: "AudioEncoder.mlmodelc/model.mil", bytes: 581035, sha: "3e7737df445ef8fc13238970e3e518c0c6455bcadb6371df2ede1f22dcb8a8e0", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/model.mil"),
        .init(path: "AudioEncoder.mlmodelc/model.mlmodel", bytes: 408667, sha: "bf0987c0d8c3fe180877b12ba5b4ac1d890e011f2103926e53186089feced575", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/model.mlmodel"),
        .init(path: "AudioEncoder.mlmodelc/weights/weight.bin", bytes: 1273974400, sha: "eb07bab32dcd62ce653b5b288bd6c27bdc5a538be309f242e33ed05e1cb53457", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/AudioEncoder.mlmodelc/weights/weight.bin"),
        .init(path: "MelSpectrogram.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "091a361134891f94e613562771beea0d93a9aefbc6984ba86c60f856e07a508f", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/MelSpectrogram.mlmodelc/analytics/coremldata.bin"),
        .init(path: "MelSpectrogram.mlmodelc/coremldata.bin", bytes: 329, sha: "f3c5778c86d6fbc6a9817a56dbcac05a946a4d95c77f6db8355572f3be9e9a68", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/MelSpectrogram.mlmodelc/coremldata.bin"),
        .init(path: "MelSpectrogram.mlmodelc/metadata.json", bytes: 1850, sha: "1a94f4dfaec25549cbb386fe59b68c67a7a5af4a1c672a5998e5a84b9111135b", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/MelSpectrogram.mlmodelc/metadata.json"),
        .init(path: "MelSpectrogram.mlmodelc/model.mil", bytes: 10187, sha: "17977ed2332430c6cc4c1da2516f2cd4deb662d65ae38d72725ab157f32d4949", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/MelSpectrogram.mlmodelc/model.mil"),
        .init(path: "MelSpectrogram.mlmodelc/weights/weight.bin", bytes: 373376, sha: "97a66b915cd3fc97dcba6806d92381e1a56024b8f68c1a1cd370d4c92505fe87", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/MelSpectrogram.mlmodelc/weights/weight.bin"),
        .init(path: "TextDecoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "7c151c6259c279aa7922d60e82c7851bbad1df10018b1cebc566aa6c2aee5e0f", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/analytics/coremldata.bin"),
        .init(path: "TextDecoder.mlmodelc/coremldata.bin", bytes: 637, sha: "f41a7939b47f7cf127aa69dfd8c552a141dc773b936bf8621aeffcd201fb9e30", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/coremldata.bin"),
        .init(path: "TextDecoder.mlmodelc/metadata.json", bytes: 4770, sha: "de900a968f7640e9775c28268e348a0bc6559a4a92defae07d91e7effa838246", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/metadata.json"),
        .init(path: "TextDecoder.mlmodelc/model.mil", bytes: 1010477, sha: "f8273cbf61aac4a43118a9090fc4d580678ea04abda473b4cb9dda2647d25c27", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/model.mil"),
        .init(path: "TextDecoder.mlmodelc/model.mlmodel", bytes: 745579, sha: "680d8dfb7c7d8f1f852071ac7bdc96e55c696d0b822e70861045efb426b0a27b", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/model.mlmodel"),
        .init(path: "TextDecoder.mlmodelc/weights/weight.bin", bytes: 1813201716, sha: "680f398925225a313c62da0221aa0a58c9f1bffac5c36f20c449a70a7c9b1e55", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/TextDecoder.mlmodelc/weights/weight.bin"),
        .init(path: "config.json", bytes: 1163, sha: "798b69c08cf93b2b03d94bea6eb3eb25fd4712259712d8a62ed2483fdf818a9e", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/config.json"),
        .init(path: "generation_config.json", bytes: 2810, sha: "d24f9cca0f448609a71ae044b736023706382f45e9700e0dffb2559d10cf1fea", remote: "https://huggingface.co/argmaxinc/whisperkit-coreml/resolve/0f63a7800b00dd0226abd051b906c246e1907482/openai_whisper-large-v3/generation_config.json"),
        .init(path: "special_tokens_map.json", bytes: 2072, sha: "1c70773c078cb2ca96e0fcff113102f1d3e2b1504272c3bb63b035d4a6700d87", remote: "https://huggingface.co/openai/whisper-large-v3/resolve/06f233fe06e710322aca913c1bc4249a0d71fce1/special_tokens_map.json"),
        .init(path: "tokenizer.json", bytes: 2480617, sha: "6d8cbd7cd0d8d5815e478dac67b85a26bbe77c1f5e0c6d76d1ce2abc0e5f21ca", remote: "https://huggingface.co/openai/whisper-large-v3/resolve/06f233fe06e710322aca913c1bc4249a0d71fce1/tokenizer.json"),
        .init(path: "tokenizer_config.json", bytes: 282843, sha: "844b642c73a91359722f47b35705f7174686df33d252695d8572cf9ac03a6389", remote: "https://huggingface.co/openai/whisper-large-v3/resolve/06f233fe06e710322aca913c1bc4249a0d71fce1/tokenizer_config.json"),
    ]
    private static let omniFiles: [DubAsset] = [
        .init(path: "OmniASR_CTC_1B_int8.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "b95dbb3aeff48f18e4e28eadcae599ec89ca06fba7cbb5a224f8bde558074db6", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/OmniASR_CTC_1B_int8.mlmodelc/analytics/coremldata.bin"),
        .init(path: "OmniASR_CTC_1B_int8.mlmodelc/coremldata.bin", bytes: 393, sha: "735afbbd8d887f3f32f62fb6fa92fc6e727ddb3999254bc4b74438b2c1abe62e", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/OmniASR_CTC_1B_int8.mlmodelc/coremldata.bin"),
        .init(path: "OmniASR_CTC_1B_int8.mlmodelc/metadata.json", bytes: 2086, sha: "68ed0ee44be38693422df9f1fd2d1e992caa6db7f6b1482993eea7438de0a086", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/OmniASR_CTC_1B_int8.mlmodelc/metadata.json"),
        .init(path: "OmniASR_CTC_1B_int8.mlmodelc/model.mil", bytes: 745167, sha: "9abfa09ecb11d1dea8c2e5f6a03eea4952d5339a10ddb27dc5be5a77eac4ad45", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/OmniASR_CTC_1B_int8.mlmodelc/model.mil"),
        .init(path: "OmniASR_CTC_1B_int8.mlmodelc/weights/weight.bin", bytes: 977116200, sha: "5f9448d319295a68a35766a99182703ee132d914b19f8c230ffabcbfab51094b", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/OmniASR_CTC_1B_int8.mlmodelc/weights/weight.bin"),
        .init(path: "vocabulary.json", bytes: 87536, sha: "a3b21fec5981ad1da8f7155a78e369c2be93970ae628544e75ff2d2ecc6da21e", remote: "https://huggingface.co/aoiandroid/omniASR_CTC_1B_int8_CoreML/resolve/fb49b810bd65a284f822c5549d87877cb8c97707/vocabulary.json"),
    ]
}
