import Foundation
import AVFoundation

@main struct InferenceCheck {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let catalog = try ModelCatalog.read(root.appendingPathComponent("Catalog.json"))
        let engine = try Whisper(root:root,catalog:catalog)
        let input = try AVAudioFile(forReading:root.appendingPathComponent("Speech.wav"))
        guard input.processingFormat.sampleRate == 16000, input.processingFormat.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat:input.processingFormat,frameCapacity:AVAudioFrameCount(input.length)) else { throw Problem("Fixture") }
        try input.read(into:buffer)
        let samples = Array(UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength)))
        for n in 1...2 {
            let lines = try engine.recognize(samples,language:"en",offset:0) { label,_ in print(label) }
            let text = lines.map(\.original).joined(separator:" ").lowercased()
            print("TRANSCRIPT",n,text,engine.residentCount)
            guard text.contains("morning"),text.contains("station"),engine.residentCount == 13,
                  lines.allSatisfy({ $0.end > $0.start && $0.start >= 0 && $0.end <= samples.count/16 }) else {
                throw Problem("Speech smoke check failed")
            }
        }
    }
}
