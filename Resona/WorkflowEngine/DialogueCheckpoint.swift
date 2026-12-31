import Foundation

/// One small, replaceable result per expensive speech stage. The project
/// owns the checkpoint, so deleting the project also removes the transcript.
/// Never retain audio, embeddings, model weights or a substitute recognizer.
struct DialogueCheckpoint {
    private static let capacity = 4 * 1_048_576
    private let file: URL
    private let key: String
    private let duration: Int

    init?(_ project: DubProject, kind: StepKind, signature: String, root: URL? = nil) {
        guard project.video != nil, project.duration > 0,
              (kind == .projectLines && project.cues.isEmpty) || kind == .verifySpeech else { return nil }
        let folder = root ?? project.folder
        let review = kind == .verifySpeech
        file = folder.appendingPathComponent(review ? "CheckedSpeech.v1" : "RecognizedSpeech.v1")
        key = signature
        duration = project.duration
    }

    private func valid(_ cues: [DubCue]) -> Bool {
        !cues.isEmpty && cues.count <= 20_000 &&
        cues.allSatisfy { $0.valid && $0.end <= duration && $0.recoveryEngine == nil } &&
        Set(cues.map(\.id)).count == cues.count
    }

    func restore() -> [DubCue]? {
        guard !Task.isCancelled, let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (129...Self.capacity).contains(bytes), let data = try? Data(contentsOf: file), data.count == bytes,
              data.prefix(64).elementsEqual(key.utf8),
              data.suffix(64).elementsEqual(WorkflowFingerprint.digest(data.dropLast(64)).utf8),
              let cues = try? JSONDecoder().decode([DubCue].self, from: data[64..<(bytes-64)]),
              valid(cues) else { return nil }
        return cues
    }

    func save(_ cues: [DubCue]) {
        guard !Task.isCancelled, key.utf8.count == 64, valid(cues) else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let body = try? encoder.encode(cues), body.count <= Self.capacity - 128 else { return }
        var data = Data(key.utf8)
        data.append(body)
        data.append(contentsOf: WorkflowFingerprint.digest(data).utf8)
        guard !Task.isCancelled, (try? Data(contentsOf: file, options: .mappedIfSafe)) != data else { return }
        #if os(iOS)
        guard let free = StorageBudget.free(at: file.deletingLastPathComponent()),
              free >= 512_000_000 + Int64(data.count) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: file, options: .atomic)
        #endif
    }
}
