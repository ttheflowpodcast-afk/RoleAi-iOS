import CoreML
import Foundation

enum ACEPackage {
    static let revision = "9e60852d3d5cb84334b712e0c1b34aef18724b54"
    static let root = URL.applicationSupportDirectory.appendingPathComponent("ACE-SFT/" + revision)
    static let access = ModelFileAccess()
    static let required = ["vae_encoder", "vae"]
    static let optional = ["dit", "text_encoder"]
    static func compiled(_ name: String) -> URL { root.appendingPathComponent(name+".mlmodelc") }
    static var installed: Bool {
        required.allSatisfy { FileManager.default.fileExists(atPath:compiled($0).path) } &&
            files.allSatisfy { $0.validSize }
    }

    struct File: Sendable {
        let name: String
        let size: Int
        let sha: String
        init(_ name: String,_ size: Int,_ sha: String) {
            self.name = name
            self.size = size
            self.sha = sha
        }
        var url: URL {
            let parts = name.split(separator:"/",maxSplits:1)
            let suffix = parts[1].hasPrefix("Data/") || parts[1] == "Manifest.json" ? ".mlpackage/" : "/"
            return root.appendingPathComponent(String(parts[0])+suffix+parts[1])
        }
        var source: URL {
            URL(string:"https://huggingface.co/ewchampion/acestep-sft-4bit/resolve/")!
                .appendingPathComponent(revision).appendingPathComponent(name)
        }
        var stage: URL { root.appendingPathComponent(sha+".download") }
        var staged: Bool { (try? stage.resourceValues(forKeys:[.fileSizeKey]).fileSize) == size }
        var validSize: Bool { (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize) == size }
        func verify(_ location: URL) throws -> Bool {
            guard (try location.resourceValues(forKeys:[.fileSizeKey])).fileSize == size else { return false }
            let stream = try FileHandle(forReadingFrom:location)
            defer { try? stream.close() }
            var digest = ModelDigest()
            while let bytes = try stream.read(upToCount:1<<20), !bytes.isEmpty {
                try Task.checkCancellation()
                bytes.withUnsafeBytes { digest.update($0) }
            }
            return digest.finalize().map { String(format:"%02x",$0) }.joined() == sha
        }
    }

    static let files = [
        File("dit/Data/com.apple.CoreML/model.mlmodel", 1248920, "436bfff3cd2abd09d732c15b38d39db5c9f0897529e2dcc3b1cac2b14c08e63b"),
        File("dit/Data/com.apple.CoreML/weights/weight.bin", 2400756160, "62d04f57f8fd13ccb7e14eea070e065e9aea800df4f7b2081e989cc4ad11483c"),
        File("dit/Manifest.json", 617, "bca70068e8b49aaf25ee1c0b58cc8f38a832ebe5d34d7c7deaf16b31a6bdf9e9"),
        File("dit/encoder.safetensors", 2433488392, "53865f3daa75f2670d2d7dfcd5a785e3b138ccd8a3aed40f43ac1e2cae43e4aa"),
        File("dit/null_condition_embedding.safetensors", 8288, "b3ecbb2442ae0b75df325555a144861501476dbb718cf03fbbc8660a56548fe6"),
        File("dit/silence_latent.safetensors", 3840088, "52f64179e5284a22f9a59d1b6d532c18ead2e8491376b2d5dcd2c25d5fab3240"),
        File("text_encoder/Data/com.apple.CoreML/model.mlmodel", 722330, "932c09a74ca6e4806b46f42c551ea066af790b17bac9eb1e9874cc4d563b848b"),
        File("text_encoder/Data/com.apple.CoreML/weights/weight.bin", 1980034496, "f96658d4a93172fa7d1dfdfb61b90cf30e76268e8fa43ed6837aab7983c918ef"),
        File("text_encoder/Manifest.json", 617, "4462cf1ceaf14a626a44ccf7f365aa5260640408f22b69a10d5203e3f2b48859"),
        File("text_encoder/embed_tokens.safetensors", 310618216, "39c21be03a3af0156719d1f4f0ef0ee24f767e549ef484dc375d1d11b277e82e"),
        File("text_encoder/tokenizer.json", 11423705, "def76fb086971c7867b829c23a26261e38d9d74e02139253b38aeb9df8b4b50a"),
        File("vae/Data/com.apple.CoreML/model.mlmodel", 106725, "5a6871219c95e9e69f2fbc473975c8897634e8487c335bc5cfaa524bc2b9b6e4"),
        File("vae/Data/com.apple.CoreML/weights/weight.bin", 162471488, "36ee4931849c1257096b66ad8848f5e04d37fdc96f9cbe1b8707f8373361fc2f"),
        File("vae/Manifest.json", 617, "78ef776100bf7616c7f739b9079c89517d119811c3bca5c2cfa59c49007ffc20"),
        File("vae_encoder/Data/com.apple.CoreML/model.mlmodel", 107217, "15b0d74a0f79f9c5c32fc5c45b16dcb03d749f7a835a2892eea3c430c2801684"),
        File("vae_encoder/Data/com.apple.CoreML/weights/weight.bin", 162221632, "3138129e82f122acf995122b7439d98e93cfefdb98277e3ca192f2a048a560b8"),
        File("vae_encoder/Manifest.json", 617, "f6649fc03664cec34142e3e6bc6bd76fe2e96a4f6d3419fdfc0db83a942e711e")    ]

    // CPU and CPU + ANE use the verified source weights for both transformers.
    // Build a derived bundle only for a path that actually opens it in Core ML.
    static func resolve(_ name: String) throws -> URL {
        let output = compiled(name)
        let fm = FileManager.default
        if fm.fileExists(atPath: output.path) { return output }
        guard optional.contains(name) else { throw Issue("Missing model · " + name) }
        let bytes = files.filter { $0.name.hasPrefix(name + "/Data/") }.reduce(0) { $0 + $1.size }
        try StorageBudget.require(bytes + 512_000_000, at: root)
        try Task.checkCancellation()
        let result = try MLModel.compileModel(at: root.appendingPathComponent(name + ".mlpackage"))
        defer { try? fm.removeItem(at: result) }
        try Task.checkCancellation()
        try fm.moveItem(at: result, to: output)
        return output
    }

    static func trimOptional() throws {
        try access.acquire()
        defer { access.release() }
        let fm = FileManager.default
        let targets = optional.filter { fm.fileExists(atPath: compiled($0).path) }
        guard !targets.isEmpty else { return }
        for file in files where targets.contains(where: { file.name.hasPrefix($0 + "/") }) {
            guard try file.verify(file.url) else {
                throw Issue("Original model failed verification · تعذّر التحقق من النموذج الأصلي")
            }
        }
        try Task.checkCancellation()
        for target in targets { try fm.removeItem(at: compiled(target)) }
    }

    static func install(_ report: @Sendable (String) -> Void) async throws {
        try await install(progress:{ _,_,_ in },report)
    }

    static func install(progress: @escaping @MainActor @Sendable (String,Int,Int) -> Void,
                        _ report: @Sendable (String) -> Void) async throws {
        try access.acquire()
        defer { access.release() }
        let fm = FileManager.default
        var folder = root
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try folder.setResourceValues(metadata)
        var required = [File]()
        for (i,file) in files.enumerated() {
            try Task.checkCancellation()
            if file.validSize {
                await progress("SHA-256",i,files.count)
                if try file.verify(file.url) { continue }
            }
            required.append(file)
        }
        let remaining = required.filter { !$0.staged }.reduce(0) { $0+$1.size }
        let pendingSpeech = await DubDownloads.shared.pendingBytes
        try StorageBudget.require(remaining + 1_000_000_000, at: folder, pending: pendingSpeech)
        #if os(iOS)
        try await ModelTransfers.shared.fetch(required) { bytes,total in
            progress("Downloading",bytes,total)
        }
        #else
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        #endif
        for (i,file) in required.enumerated() {
            try Task.checkCancellation()
            await progress("SHA-256",i,required.count)
            #if os(iOS)
            let tmp = file.stage
            #else
            let (tmp,response) = try await session.download(from:file.source)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue(file.name) }
            #endif
            guard try file.verify(tmp) else {
                try? fm.removeItem(at:tmp)
                throw Issue("SHA256 · "+file.name)
            }
            let model = compiled(String(file.name.split(separator:"/")[0]))
            if fm.fileExists(atPath:model.path) { try fm.removeItem(at:model) }
            try fm.createDirectory(at:file.url.deletingLastPathComponent(),withIntermediateDirectories:true)
            if fm.fileExists(atPath:file.url.path) { try fm.removeItem(at:file.url) }
            try fm.moveItem(at:tmp,to:file.url)
        }
        let pending = Self.required.filter { !fm.fileExists(atPath:compiled($0).path) }
        for (index,name) in pending.enumerated() {
            try Task.checkCancellation()
            await progress("Core ML",index,pending.count)
            report("Core ML · "+name)
            try StorageBudget.require(400_000_000, at: root)
            let result = try await MLModel.compileModel(at:root.appendingPathComponent(name+".mlpackage"))
            defer { try? fm.removeItem(at: result) }
            try Task.checkCancellation()
            try fm.moveItem(at:result,to:compiled(name))
        }
    }
}
