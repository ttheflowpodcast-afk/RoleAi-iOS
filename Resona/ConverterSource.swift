import AVFoundation
import Foundation

// AVAudioConverter asks synchronously for successive packets on one conversion
// worker. The worker owns this object for the lifetime of that conversion.
// The buffer is never shared with an AVAudioEngine callback or a second converter.
final class ConverterSource: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    private let file: AVAudioFile?
    private var plan: AudioReadPlan?
    private(set) var failure: Error?
    private var ended = false

    init(_ buffer: AVAudioPCMBuffer, file: AVAudioFile? = nil, plan: AudioReadPlan? = nil) {
        self.buffer = buffer
        self.file = file
        self.plan = plan
    }

    func next(_ requested: AVAudioFrameCount) throws -> Bool {
        guard let file, var cursor = plan else { return false }
        let count = cursor.request(min(requested,buffer.frameCapacity))
        guard count > 0 else { return false }
        buffer.frameLength = 0
        do {
            try file.read(into: buffer, frameCount: count)
        } catch {
            let reason = error as NSError
            guard reason.domain == NSOSStatusErrorDomain, reason.code == -39,
                  cursor.nearEnd, buffer.frameLength == 0 else { throw error }
            return false
        }
        try cursor.accept(buffer.frameLength)
        plan = cursor
        return buffer.frameLength > 0
    }

    func supply(_ count: AVAudioPacketCount, _ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        if !ended {
            do {
                if try next(count) {
                    status.pointee = .haveData
                    return buffer
                }
            } catch { failure = error }
            ended = true
        }
        status.pointee = .endOfStream
        return nil
    }

    var finished: Bool { ended }

    func verify(_ samples: Int) throws {
        guard let plan else { throw Issue("Missing audio cursor") }
        try plan.verify(outputCount:samples)
    }
}
