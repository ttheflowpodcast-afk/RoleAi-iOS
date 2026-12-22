import Foundation

// RoleAi Connect v1 · local, one-way, consent-based audio streaming.
// The pairing secret lives only in memory. No microphone audio is sent here;
// callers provide only model output or a locally synthesized test tone.
struct ConnectDestination: Sendable {
    let host: String
    let secret: Data
    static let port: UInt16 = 8765

    init(host: String, key: String) throws {
        let octets = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4, octets.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
        }) else { throw Issue("عنوان IPv4 غير صالح · Invalid IPv4 address") }
        let bytes = octets.compactMap { UInt8($0) }
        guard bytes.count == 4,
              bytes[0] == 10 ||
              (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
              (bytes[0] == 192 && bytes[1] == 168) ||
              (bytes[0] == 169 && bytes[1] == 254)
        else { throw Issue("أدخل عنوان الشبكة المحلية الخاص · Enter a private LAN IPv4 address") }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = Self.hex(trimmed), decoded.count == 16
        else { throw Issue("رمز الاقتران يجب أن يكون 32 خانة سداسية · Enter the 32-digit hexadecimal pairing key") }
        self.host = bytes.map { String($0) }.joined(separator: ".")
        self.secret = decoded
    }

    static func hex(_ value: String) -> Data? {
        let chars = Array(value.utf8)
        guard chars.count.isMultiple(of: 2) else { return nil }
        func digit(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var result = Data()
        result.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let hi = digit(chars[i]), let lo = digit(chars[i+1]) else { return nil }
            result.append((hi << 4) | lo)
        }
        return result
    }
}

struct ConnectPCM {
    static let sampleRate = 16_000
    static let frameSamples = 320
    static let frameBytes = frameSamples * 2
    private var remainder = [Float]()

    mutating func append(_ samples: [Float]) -> [Data] {
        var all = remainder
        all.append(contentsOf: samples)
        let full = all.count / Self.frameSamples * Self.frameSamples
        var packets = [Data]()
        packets.reserveCapacity(full / Self.frameSamples)
        for start in stride(from: 0, to: full, by: Self.frameSamples) {
            packets.append(Self.encode(all[start..<(start+Self.frameSamples)]))
        }
        remainder = Array(all.dropFirst(full))
        return packets
    }

    mutating func finish() -> Data? {
        guard !remainder.isEmpty else { return nil }
        remainder.append(contentsOf: repeatElement(0, count: Self.frameSamples - remainder.count))
        let result = Self.encode(remainder[...])
        remainder.removeAll()
        return result
    }

    private static func encode(_ samples: ArraySlice<Float>) -> Data {
        var bytes = Data()
        bytes.reserveCapacity(Self.frameBytes)
        for sample in samples {
            let finite = sample.isFinite ? sample : 0
            let value = Int16(min(32767, max(-32768, (Double(min(1, max(-1, finite))) * 32768).rounded())))
            let pattern = UInt16(bitPattern: value)
            bytes.append(UInt8(truncatingIfNeeded: pattern))
            bytes.append(UInt8(truncatingIfNeeded: pattern >> 8))
        }
        return bytes
    }

    static func testTone() -> [Float] {
        // Two-second, low-amplitude 440 Hz sine. Exact signed PCM fixture.
        var output = [Float]()
        output.reserveCapacity(sampleRate * 2)
        for index in 0..<(sampleRate * 2) {
            let radians = 2 * Double.pi * 440 * Double(index) / Double(sampleRate)
            let pcm = (5000 * sin(radians)).rounded()
            output.append(Float(pcm) / 32768)
        }
        return output
    }
}
