import Foundation

// Raw DEFLATE (RFC 1951) for model ZIP entries. The caller verifies the
// final assembled file against a pinned SHA-256 before handing it to Core ML.
enum ZipInflate {
    private static let invalid = Issue("بيانات ZIP تالفة أو غير مكتملة")
    private static let lengthBase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
    private static let distanceBase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]

    private struct Bits {
        let data: UnsafeRawBufferPointer
        var offset = 0
        var buffer = 0
        var count = 0

        mutating func peek(_ n: Int) -> Int {
            while count < n && offset < data.count {
                buffer |= Int(data[offset]) << count
                count += 8
                offset += 1
            }
            return buffer & ((1 << n) - 1)
        }

        mutating func read(_ n: Int) throws -> Int {
            let value = peek(n)
            guard n <= count else { throw invalid }
            buffer >>= n
            count -= n
            return value
        }
    }

    private struct Codes {
        let width: Int
        let table: [Int]

        init(_ lengths: [Int]) throws {
            let bits = lengths.max() ?? 0
            guard bits <= 15 else { throw invalid }
            width = bits
            var lookup = [Int](repeating: 0, count: 1 << bits)
            var next = 0
            for length in 1..<(bits+1) {
                next <<= 1
                for symbol in lengths.indices where lengths[symbol] == length {
                    guard next < 1 << length else { throw invalid }
                    var reversed = 0
                    for i in 0..<length { reversed = (reversed << 1) | ((next >> i) & 1) }
                    for key in stride(from: reversed, to: lookup.count, by: 1 << length) {
                        lookup[key] = symbol << 4 | length
                    }
                    next += 1
                }
            }
            table = lookup
        }

        func decode(_ bits: inout Bits) throws -> Int {
            let packed = table[bits.peek(width)]
            let n = packed & 15
            guard n != 0 && n <= bits.count else { throw invalid }
            bits.buffer >>= n
            bits.count -= n
            return packed >> 4
        }
    }

    private static func trees(_ bits: inout Bits, _ kind: Int) throws -> (Codes,Codes) {
        if kind == 1 {
            let lengths = (0..<288).map { i -> Int in
                if i < 144 { return 8 }
                if i < 256 { return 9 }
                return i < 280 ? 7 : 8
            }
            return try (Codes(lengths), Codes(Array(repeating: 5, count: 32)))
        }
        let literals = try bits.read(5) + 257
        let distances = try bits.read(5) + 1
        let count = try bits.read(4) + 4
        guard literals <= 286 else { throw invalid }
        let order = [16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15]
        var widths = [Int](repeating: 0, count: 19)
        for i in order.prefix(count) { widths[i] = try bits.read(3) }
        let codes = try Codes(widths)
        var values = [Int]()
        while values.count < literals + distances {
            let code = try codes.decode(&bits)
            switch code {
            case 16:
                guard let previous = values.last else { throw invalid }
                values.append(contentsOf: repeatElement(previous,count: try bits.read(2)+3))
            case 17: values.append(contentsOf: repeatElement(0,count: try bits.read(3)+3))
            case 18: values.append(contentsOf: repeatElement(0,count: try bits.read(7)+11))
            default: values.append(code)
            }
        }
        guard values.count == literals + distances, values[256] > 0 else { throw invalid }
        return try (Codes(Array(values.prefix(literals))), Codes(Array(values.suffix(distances))))
    }

    static func decode(_ input: Data, size: Int, consume: (Data) throws -> Void) throws {
        try input.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var bits = Bits(data: bytes)
            var final = false
            var written = 0
            let history = 32768
            let limit = 1 << 20
            var block = [UInt8]()
            block.reserveCapacity(limit + history + 65536)
            var skip = 0
            while !final {
                try Task.checkCancellation()
                final = try bits.read(1) != 0
                let kind = try bits.read(2)
                guard kind != 3 else { throw invalid }
                if kind == 0 {
                    _ = try bits.read(bits.count % 8)
                    let n = try bits.read(16)
                    let inverse = try bits.read(16)
                    guard n ^ inverse == 65535, written+n <= size else { throw invalid }
                    for _ in 0..<n { block.append(UInt8(try bits.read(8))) }
                    written += n
                } else {
                    let (literal, distance) = try trees(&bits, kind)
                    while true {
                        let symbol = try literal.decode(&bits)
                        if symbol == 256 { break }
                        if symbol < 256 {
                            guard written < size else { throw invalid }
                            block.append(UInt8(symbol))
                            written += 1
                        } else {
                            let index = symbol - 257
                            guard index < lengthBase.count else { throw invalid }
                            let extra = index == 28 ? 0 : max(0,index/4-1)
                            let length = try lengthBase[index] + bits.read(extra)
                            let key = try distance.decode(&bits)
                            guard key < distanceBase.count else { throw invalid }
                            let back = try distanceBase[key] + bits.read(max(0,key/2-1))
                            guard back <= block.count, written+length <= size else { throw invalid }
                            for _ in 0..<length { block.append(block[block.count-back]) }
                            written += length
                        }
                        if block.count-skip >= limit {
                            try consume(Data(block.dropFirst(skip)))
                            block = Array(block.suffix(history))
                            skip = history
                        }
                    }
                }
                if block.count-skip >= limit {
                    try consume(Data(block.dropFirst(skip)))
                    block = Array(block.suffix(history))
                    skip = history
                }
            }
            guard written == size, bits.offset == bytes.count, bits.count < 8 else { throw invalid }
            if block.count > skip { try consume(Data(block.dropFirst(skip))) }
        }
    }
}
