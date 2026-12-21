// Streaming SHA-256 for model installation. The Appwright SDK slice varies
// between installations. No third-party package or network access is needed.
#if canImport(CommonCrypto)
import CommonCrypto

struct ModelDigest {
    private var context = CC_SHA256_CTX()

    init() {
        _ = CC_SHA256_Init(&context)
    }

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        // Inference reads at most 1 MiB per call.
        guard !bytes.isEmpty else { return }
        _ = CC_SHA256_Update(&context, bytes.baseAddress, CC_LONG(bytes.count))
    }

    mutating func finalize() -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: 32)
        _ = CC_SHA256_Final(&digest, &context)
        return digest
    }
}
#else
// FIPS 180-4, sections 5.1.1, 5.3.3 and 6.2. Retain the partial
// block across read boundaries and across the eight encoder parts.
struct ModelDigest {
    private var state: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]
    private static let constants: [UInt32] = [
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
        0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
        0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
        0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
        0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
        0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
        0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
    ]
    private var words = [UInt32](repeating: 0, count: 64)
    private var pending = [UInt8]()
    private var length: UInt64 = 0

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        length &+= UInt64(bytes.count)
        var offset = 0
        if !pending.isEmpty {
            offset = min(64 - pending.count, bytes.count)
            pending.append(contentsOf: bytes.prefix(offset))
            if pending.count == 64 {
                let block = pending
                block.withUnsafeBytes { compress($0, 0) }
                pending.removeAll(keepingCapacity: true)
            }
        }
        while offset + 64 <= bytes.count {
            compress(bytes, offset)
            offset += 64
        }
        pending.append(contentsOf: bytes.dropFirst(offset))
    }

    mutating func finalize() -> [UInt8] {
        var tail = pending
        tail.append(0x80)
        while tail.count % 64 != 56 { tail.append(0) }
        withUnsafeBytes(of: (length &* 8).bigEndian) { tail.append(contentsOf: $0) }
        tail.withUnsafeBytes {
            compress($0, 0)
            if $0.count == 128 { compress($0, 64) }
        }
        return state.flatMap { word in withUnsafeBytes(of: word.bigEndian) { Array($0) } }
    }

    private func rotate(_ x: UInt32, _ n: Int) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }

    private mutating func compress(_ bytes: UnsafeRawBufferPointer, _ offset: Int) {
        for i in 0..<16 {
            words[i] = bytes.loadUnaligned(fromByteOffset: offset + 4*i, as: UInt32.self).bigEndian
        }
        for i in 16..<64 {
            let x = words[i-15], y = words[i-2]
            let s0 = rotate(x,7) ^ rotate(x,18) ^ (x >> 3)
            let s1 = rotate(y,17) ^ rotate(y,19) ^ (y >> 10)
            words[i] = words[i-16] &+ s0 &+ words[i-7] &+ s1
        }
        var a = state[0], b = state[1], c = state[2], d = state[3]
        var e = state[4], f = state[5], g = state[6], h = state[7]
        for i in 0..<64 {
            let choice = (e & f) ^ (~e & g)
            let majority = (a & b) ^ (a & c) ^ (b & c)
            let sum1 = rotate(e,6) ^ rotate(e,11) ^ rotate(e,25)
            let sum0 = rotate(a,2) ^ rotate(a,13) ^ rotate(a,22)
            let t1 = h &+ sum1 &+ choice &+ Self.constants[i] &+ words[i]
            let t2 = sum0 &+ majority
            (a,b,c,d,e,f,g,h) = (t1 &+ t2,a,b,c,d &+ t1,e,f,g)
        }
        for (i, value) in [a,b,c,d,e,f,g,h].enumerated() {
            state[i] &+= value
        }
    }
}
#endif
