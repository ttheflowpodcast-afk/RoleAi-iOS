import Foundation

struct DubAsset: Sendable {
    let path: String
    let bytes: Int
    let sha: String
    let remote: String

    // Identical Core ML metadata can appear under several required bundle paths.
    // Preserve the pre-115 transfer IDs for both original packs.
    var transferID: String {
        if remote.contains("/xpchu/") || remote.contains("/mlboydaisuke/") ||
            remote.contains("/Qwen/") || remote.contains("/aidsoid/") {
            let owner = remote.split(separator: "/").dropFirst(2).first.map(String.init) ?? "local"
            return owner + "-" + sha + "-" + path.replacingOccurrences(of: "/", with: "_")
        }
        return sha
    }

    func verify(_ location: URL) throws {
        guard try matches(location) else { throw Issue("SHA-256 · " + path) }
    }

    // Throw on unreadable files. Only a completed comparison can trigger repair.
    func matches(_ location: URL, progress: (Int) -> Void = { _ in }) throws -> Bool {
        let stream = try FileHandle(forReadingFrom: location)
        defer { try? stream.close() }
        var digest = ModelDigest()
        var length = 0
        while let data = try stream.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            data.withUnsafeBytes { digest.update($0) }
            length += data.count
            if length.isMultiple(of: 32 << 20) || length == bytes { progress(length) }
        }
        try Task.checkCancellation()
        return length == bytes && digest.finalize().map { String(format: "%02x", $0) }.joined() == sha
    }
}

enum DubPack: String, CaseIterable, Identifiable, Sendable {
    case whisper, omni, qwen, marks, proof
    var id: Self { self }
    var title: String {
        switch self {
        case .whisper: "Whisper Large v3"
        case .omni: "OmniASR CTC 1B · INT8"
        case .qwen: "Qwen3-ASR 1.7B"
        case .marks: "Horizon mmBERT"
        case .proof: "Qwen3.5 2B · INT8"
        }
    }
    var files: [DubAsset] {
        switch self {
        case .whisper: Self.whisperFiles
        case .omni: Self.omniFiles
        case .qwen: Self.qwenFiles
        case .marks: Self.marksFiles
        case .proof: Self.proofFiles
        }
    }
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

    // Only .mlpackage sources have a disposable sibling. Downloaded .mlmodelc
    // directories (including Whisper) are original signed-off assets.
    var derivedBundles: Set<URL> {
        Set(files.compactMap { file in
            guard let name = file.path.split(separator: "/").first, name.hasSuffix(".mlpackage") else { return nil }
            let derived = String(name.dropLast(".mlpackage".count)) + ".mlmodelc"
            guard !files.contains(where: { $0.path.hasPrefix(derived + "/") }) else { return nil }
            return root.appendingPathComponent(derived)
        })
    }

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
    private static let qwenFiles: [DubAsset] = [
        .init(path: "LICENSE", bytes: 11358, sha: "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/LICENSE"),
        .init(path: "NOTICE", bytes: 810, sha: "b3d0e11407be3a93667524e6264144ee469fc4314127741423e3c9eaf0cf6b50", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/NOTICE"),
        .init(path: "config.json", bytes: 291, sha: "bc9e7ed4b39e8d58f10741a74f38bcc1da7990ab30e0c24057a2be7caec5ffb9", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/config.json"),
        .init(path: "decoder_part1.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "6c865cf3f9405f79992fa990157a257c5631e23d6cd369b70387c5947dbf2bde", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part1.mlmodelc/analytics/coremldata.bin"),
        .init(path: "decoder_part1.mlmodelc/coremldata.bin", bytes: 1378, sha: "e0087f7c67ac6e9c5446a2fd123c64d9c42e7c6266608491f178b32a301b0b2b", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part1.mlmodelc/coremldata.bin"),
        .init(path: "decoder_part1.mlmodelc/model.mil", bytes: 394758, sha: "e92ac33345fd30cefec8e99bfdda7063f2c8ce5ebeff2c9f7439b826d8b09e8e", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part1.mlmodelc/model.mil"),
        .init(path: "decoder_part1.mlmodelc/weights/weight.bin", bytes: 352695936, sha: "3e463a2fdc18ad79acb2af52ae4fb8aa713792993f75c1df0b3942a3d112314b", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part1.mlmodelc/weights/weight.bin"),
        .init(path: "decoder_part2.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "6c865cf3f9405f79992fa990157a257c5631e23d6cd369b70387c5947dbf2bde", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part2.mlmodelc/analytics/coremldata.bin"),
        .init(path: "decoder_part2.mlmodelc/coremldata.bin", bytes: 1378, sha: "e0087f7c67ac6e9c5446a2fd123c64d9c42e7c6266608491f178b32a301b0b2b", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part2.mlmodelc/coremldata.bin"),
        .init(path: "decoder_part2.mlmodelc/model.mil", bytes: 394758, sha: "e92ac33345fd30cefec8e99bfdda7063f2c8ce5ebeff2c9f7439b826d8b09e8e", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part2.mlmodelc/model.mil"),
        .init(path: "decoder_part2.mlmodelc/weights/weight.bin", bytes: 352695936, sha: "8ff02d96749cbbb4b4b51d01f5bd0f1cf6dbacac870195d36f9a6411cb8c2bc1", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part2.mlmodelc/weights/weight.bin"),
        .init(path: "decoder_part3.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "6c865cf3f9405f79992fa990157a257c5631e23d6cd369b70387c5947dbf2bde", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part3.mlmodelc/analytics/coremldata.bin"),
        .init(path: "decoder_part3.mlmodelc/coremldata.bin", bytes: 1378, sha: "e0087f7c67ac6e9c5446a2fd123c64d9c42e7c6266608491f178b32a301b0b2b", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part3.mlmodelc/coremldata.bin"),
        .init(path: "decoder_part3.mlmodelc/model.mil", bytes: 394758, sha: "e92ac33345fd30cefec8e99bfdda7063f2c8ce5ebeff2c9f7439b826d8b09e8e", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part3.mlmodelc/model.mil"),
        .init(path: "decoder_part3.mlmodelc/weights/weight.bin", bytes: 352695936, sha: "88fbfc6cfe9b6a6014c1917e9d77d98b23cc382b22737f6d216eb011787d46e1", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part3.mlmodelc/weights/weight.bin"),
        .init(path: "decoder_part4.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "3e14853adac2992d98538e30785a5efc791046a104bf8ae13ff2db4eacb04066", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part4.mlmodelc/analytics/coremldata.bin"),
        .init(path: "decoder_part4.mlmodelc/coremldata.bin", bytes: 1367, sha: "7cabdf5586bb3096be6b37e3f6e09d321a35ed6136e07e7f4a19bef4148cd3c2", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part4.mlmodelc/coremldata.bin"),
        .init(path: "decoder_part4.mlmodelc/model.mil", bytes: 402529, sha: "fb5909d419305f2c4f6ef4c17e91104ce76c5906d2940ce4175b0feef31579c0", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part4.mlmodelc/model.mil"),
        .init(path: "decoder_part4.mlmodelc/weights/weight.bin", bytes: 664472960, sha: "166c7328246b86eca443321c09bcbe26347e02e872387e158cbc7b8fff8dda40", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/decoder_part4.mlmodelc/weights/weight.bin"),
        .init(path: "embeddings.bin", bytes: 622329856, sha: "1489075dbd08fcd6b87bc69c5feca278014d29fa5693bd4aa61e47c1a3a160d4", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/embeddings.bin"),
        .init(path: "encoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha: "676bcc652602a973b7ead0edf1b6565dbc6f96f828b2be387a435b0296b40a74", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/encoder.mlmodelc/analytics/coremldata.bin"),
        .init(path: "encoder.mlmodelc/coremldata.bin", bytes: 410, sha: "227f41f0af0801ada0ad326e4f5e2b332003300914c1847311db05c9ea7a4460", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/encoder.mlmodelc/coremldata.bin"),
        .init(path: "encoder.mlmodelc/model.mil", bytes: 338595, sha: "930f31ca360bff45d242ae26ac6ad7e30cb80ea585881b4358a0e0f60c5aeffa", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/encoder.mlmodelc/model.mil"),
        .init(path: "encoder.mlmodelc/weights/weight.bin", bytes: 318400768, sha: "e9c72ee5ad61a60e4d02c17de61e58a1630488be759bc6593247a74f8f2075f4", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/encoder.mlmodelc/weights/weight.bin"),
        .init(path: "merges.txt", bytes: 1671853, sha: "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/merges.txt"),
        .init(path: "tokenizer_config.json", bytes: 12487, sha: "4942d005604266809309cabc9f4e9cb89ce855d59b14681fdc0e1cc62ea26c4c", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/tokenizer_config.json"),
        .init(path: "vocab.json", bytes: 2776833, sha: "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910", remote: "https://huggingface.co/xpchu/Qwen3-ASR-1.7B-CoreML-ANE/resolve/1225a856d5bd588229b8951aa60318792da252f3/vocab.json"),
    ]
    private static let marksFiles: [DubAsset] = [
        .init(path: "LICENSE", bytes: 11358, sha: "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/LICENSE"),
        .init(path: "NOTICE", bytes: 1567, sha: "74b3592d7abe959e9f2c3693203a60e3844d482742aaffb599105ec063b30af3", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/NOTICE"),
        .init(path: "PunctuationRestorationSmall-int8.mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 278040, sha: "8781af93a5abec71ec5f6e7154da0f457fd28f9ab6a0307c9b5c34579538be3b", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/PunctuationRestorationSmall-int8.mlpackage/Data/com.apple.CoreML/model.mlmodel"),
        .init(path: "PunctuationRestorationSmall-int8.mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 142157184, sha: "83c7748a3a7ad6ebc490681cf2ee547420f4f58d2dd6143b413bc0602a57bcd5", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/PunctuationRestorationSmall-int8.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
        .init(path: "PunctuationRestorationSmall-int8.mlpackage/Manifest.json", bytes: 617, sha: "c786e22c74d4b9f0c7cea7966e9817c38a0518d82a7039b37491d18af86f7a5f", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/PunctuationRestorationSmall-int8.mlpackage/Manifest.json"),
        .init(path: "vocabulary.bin", bytes: 9411162, sha: "4f0f41a04a113044df3ead0ea0d98521aaa956529ec88e0290271377fa4e227e", remote: "https://huggingface.co/aidsoid/punctuation-restoration-small-CoreML-int8/resolve/a5b64c9317f0757fa7120f26e89088ee4e0303f6/vocabulary.bin"),
    ]
    private static let proofFiles: [DubAsset] = [
        .init(path: "chunk_a.mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 205386, sha: "d282f8b795f524ebf7889851df9bf072aff8a441ef5495b5bcbf00516a781154", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_a.mlpackage/Data/com.apple.CoreML/model.mlmodel"),
        .init(path: "chunk_a.mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 346567936, sha: "2b9e04bf1be011ea65f47941e8f364460df543b2631507988889046c8d820d33", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_a.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
        .init(path: "chunk_a.mlpackage/Manifest.json", bytes: 617, sha: "96953b200254115ecf68ce4bcf9a25699cb5e5549990406c0401131cfafb38ae", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_a.mlpackage/Manifest.json"),
        .init(path: "chunk_b.mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 213258, sha: "e2ccb4c00f84a30ac9e7581ad56a1d63b89cc3619414f40b4a4b3c5219847414", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_b.mlpackage/Data/com.apple.CoreML/model.mlmodel"),
        .init(path: "chunk_b.mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 340185664, sha: "f3197a86b6a6fafe88c25d95ae1b6535fa20faa3f8dffa07c184ccbd85fe16ae", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_b.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
        .init(path: "chunk_b.mlpackage/Manifest.json", bytes: 617, sha: "0a63dec555c9d5258acd8696c5aaf87f6149dda173ab9f6a49f3f6ed0ea9ac59", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_b.mlpackage/Manifest.json"),
        .init(path: "chunk_c.mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 205456, sha: "f2607904cc00326288c1d0d480acfe103c3507d741200345291d7c4f6fb6b252", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_c.mlpackage/Data/com.apple.CoreML/model.mlmodel"),
        .init(path: "chunk_c.mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 346567936, sha: "3dfc41e5279fcf87c907f1bd13c15df6ade197886d749ec92abe4dc5891ebdc8", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_c.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
        .init(path: "chunk_c.mlpackage/Manifest.json", bytes: 617, sha: "97956b6cdd4f68d7498e71fe113aba046b20f79c1290e7806fc2d662d907592b", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_c.mlpackage/Manifest.json"),
        .init(path: "chunk_d.mlpackage/Data/com.apple.CoreML/model.mlmodel", bytes: 217040, sha: "c05dc139220a895e70576c8d02f9fd200ba8738befdc0876ce02e16276c069d0", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_d.mlpackage/Data/com.apple.CoreML/model.mlmodel"),
        .init(path: "chunk_d.mlpackage/Data/com.apple.CoreML/weights/weight.bin", bytes: 848749824, sha: "bad779920ce08828fbd5460ae3f80f798c275a563cd97d34d8886fc15ab92d0d", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_d.mlpackage/Data/com.apple.CoreML/weights/weight.bin"),
        .init(path: "chunk_d.mlpackage/Manifest.json", bytes: 617, sha: "b4f974b4f600f4c319cfd79fd6474e88e10b44068087da0598abf33de6fd2c2f", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/chunk_d.mlpackage/Manifest.json"),
        .init(path: "embed_weight.bin", bytes: 1017118720, sha: "1014821eb1ecd1554be53855305701a402daced03fbc108ef7105223cdcd5d36", remote: "https://huggingface.co/mlboydaisuke/qwen3.5-2B-CoreML/resolve/cfa3569c98b1560c2a7b43cb5dc793753f509875/qwen3_5_2b_decode_chunks_mlkv/embed_weight.bin"),
        .init(path: "LICENSE", bytes: 11544, sha: "bbedc3fda3305820b977265f01b8619d87570a6739de3a5582c3464840f1e57a", remote: "https://huggingface.co/Qwen/Qwen3.5-2B/resolve/15852e8c16360a2fea060d615a32b45270f8a8fc/LICENSE"),
        .init(path: "config.json", bytes: 2908, sha: "ed1c1723241f23f7f4e23430759cbd7dcfb4103cbdfe052bfe7626b57c2615b4", remote: "https://huggingface.co/Qwen/Qwen3.5-2B/resolve/15852e8c16360a2fea060d615a32b45270f8a8fc/config.json"),
        .init(path: "tokenizer.json", bytes: 12807982, sha: "5f9e4d4901a92b997e463c1f46055088b6cca5ca61a6522d1b9f64c4bb81cb42", remote: "https://huggingface.co/Qwen/Qwen3.5-2B/resolve/15852e8c16360a2fea060d615a32b45270f8a8fc/tokenizer.json"),
        .init(path: "tokenizer_config.json", bytes: 16709, sha: "49e2b6e395f959f077f1e992b338919c0d4a9732fc6e613995e06557f843500c", remote: "https://huggingface.co/Qwen/Qwen3.5-2B/resolve/15852e8c16360a2fea060d615a32b45270f8a8fc/tokenizer_config.json"),
    ]
}
