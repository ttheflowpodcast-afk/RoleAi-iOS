import Foundation

// RoleAi Connect v2 · local, one-way, consent-based audio streaming.
// The ephemeral session key lives only in memory. No microphone audio is sent here;
// callers provide only model output or a locally synthesized test tone.
struct ConnectDestination: Sendable {
    let host: String
    static let port: UInt16 = 8765

    init(host: String) throws {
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
        self.host = bytes.map { String($0) }.joined(separator: ".")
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
    static let sampleRate = 48_000
    static let frameSamples = 960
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

// Integer-ratio, band-limited 3x streaming resampling for the existing 16 kHz
// model output. 33-tap Blackman-windowed sinc per phase, DC-normalised;
// filter delay is removed; chunks share state and the final tail is drained.
// It preserves the 16 kHz source bandwidth; it cannot create missing detail.
struct ConnectUpsampler {
    private static let radius = 16
    private static let taps = radius*2+1
    private static let coefficients: [[Float]] = (0..<3).map { phase in
        let weights = (0..<taps).map { i -> Double in
            let t = Double(i-radius)+Double(phase)/3
            guard abs(t) <= Double(radius) else { return 0 }
            let x = Double.pi*t
            let sinc = abs(x)<1e-10 ? 1 : sin(x)/x
            let edge = t/Double(radius)
            return sinc*(0.42+0.5*cos(Double.pi*edge)+0.08*cos(2*Double.pi*edge))
        }
        let sum = weights.reduce(0,+)
        return weights.map { Float($0/sum) }
    }
    private var history = [Float](repeating:0,count:ConnectUpsampler.taps)
    private var cursor = 0
    private var pending = 0
    private var drained = false

    mutating func append(_ samples:[Float]) -> [Float] {
        guard !drained else { return [] }
        var result = [Float]()
        result.reserveCapacity(samples.count*3)
        for s in samples {
            process(s.isFinite ? s : 0, into:&result)
            if pending < Self.radius { pending += 1 }
        }
        return result
    }

    private mutating func process(_ sample:Float, into output:inout [Float], flush:Bool = false) {
        cursor = (cursor+1)%Self.taps
        history[cursor] = sample
        guard pending >= Self.radius || flush else { return }
        for phase in 0..<3 {
            let weights = Self.coefficients[phase]
            var idx = cursor
            var sum:Float = 0
            for tap in 0..<Self.taps {
                sum += history[idx]*weights[tap]
                idx = idx == 0 ? Self.taps-1 : idx-1
            }
            output.append(sum)
        }
    }

    mutating func finish() -> [Float] {
        guard !drained else { return [] }
        drained = true
        let count = pending
        guard count>0 else { return [] }
        // If shorter than the filter delay, advance silently to the first output.
        if pending < Self.radius {
            var unused = [Float]()
            while pending < Self.radius {
                process(0,into:&unused)
                pending += 1
            }
        }
        var tail = [Float]()
        tail.reserveCapacity(count*3)
        for _ in 0..<count { process(0,into:&tail,flush:true) }
        return tail
    }
}


// Diagnostic labels contain no private address, comparison code, key or audio.
enum ConnectStage: String, Sendable {
    case preparingModel, connecting, tcpWaiting, receiverCommit, senderCommit, receiverReveal, senderReveal
    case compare, waitingPeer, authenticated, preparingMic, sending, draining, complete, stopped, failed
    var title: String {
        switch self {
        case .preparingModel:return "تهيئة النموذج أولاً · Preparing model"
        case .connecting:return "جارٍ اتصال Wi-Fi · Connecting TCP"
        case .tcpWaiting:return "انتظار الشبكة · Waiting for LAN"
        case .receiverCommit:return "انتظار بداية الاقتران · Waiting for receiver commitment"
        case .senderCommit:return "إرسال بداية الاقتران · Sending commitment"
        case .receiverReveal:return "فحص مفتاح المستقبل · Verifying receiver key"
        case .senderReveal:return "إرسال مفتاح الآيفون · Sending iPhone key"
        case .compare:return "قارن الرقم على الهاتفين · Compare both codes"
        case .waitingPeer:return "تأكيد الآيفون تم · Waiting for Android confirmation"
        case .authenticated:return "الاقتران ناجح · Pairing authenticated"
        case .preparingMic:return "تهيئة الميكروفون الداخلي · Preparing built-in microphone"
        case .sending:return "إرسال الصوت المشفّر · Sending audio"
        case .draining:return "إنهاء الصوت المتبقي · Finishing audio"
        case .complete:return "اكتمل الإرسال · Session finished"
        case .stopped:return "أُوقفت الجلسة · Session stopped"
        case .failed:return "توقفت الجلسة بسبب خطأ · Session failed"
        }
    }
    var terminal:Bool { self == .complete || self == .stopped || self == .failed }
}

struct ConnectFailure: LocalizedError, Sendable {
    let stage:ConnectStage
    let reason:String // only fixed/sanitised diagnostic strings
    var errorDescription:String? { stage.title + " · " + reason }
}
