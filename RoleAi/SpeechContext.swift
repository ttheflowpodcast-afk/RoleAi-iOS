import Foundation

// The detector consumes the preceding 64 samples and the next 512 samples.
// Its STFT reflects 64 samples at the right edge. The remaining two rows
// of 128 values carry the LSTM hidden and cell states between blocks.
enum SpeechContext {
    static func fill(_ input: inout [Float], audio: [Float], offset: Int) {
        for index in 0..<576 {
            let source = offset - 64 + index
            input[index] = audio.indices.contains(source) ? audio[source] : 0
        }
        for i in 0..<64 { input[576+i] = input[574-i] }
    }

    // Only penalize sustained non-speech, keeping an extra 128 ms at both
    // ends of a speech region. Never hard-gate a syllable or the live mic.
    static func penalties(_ probabilities: [Float]) -> [Float] {
        guard probabilities.filter({ $0 >= 0.50 }).count >= 6 else { return [] }
        return probabilities.indices.map { i in
            let region = max(0,i-4)...min(probabilities.count-1,i+4)
            let p = probabilities[region].max() ?? 0
            return max(0,0.40-p)*0.085
        }
    }
}
