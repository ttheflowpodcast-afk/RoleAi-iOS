import Synchronization

// One producer and one consumer. A failed write drops the whole block.
// The producer never modifies the read cursor, including on overflow.
final class StreamBuffer: @unchecked Sendable {
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    private let storage: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let missed = Atomic<Bool>(false)

    init(_ capacity: Int) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    var available: Int {
        let start = tail.load(ordering: .acquiring)
        return max(0,head.load(ordering: .acquiring) - start)
    }

    func takeOverflow() -> Bool { missed.exchange(false, ordering: .acquiringAndReleasing) }

    @discardableResult
    func push(_ source: UnsafePointer<Float>, _ count: Int) -> Bool {
        let end = head.load(ordering: .relaxed)
        guard count <= capacity - (end - tail.load(ordering: .acquiring)) else {
            missed.store(true, ordering: .releasing)
            return false
        }
        let offset = end % capacity
        let first = min(count,capacity-offset)
        (storage+offset).update(from: source,count: first)
        if first < count { storage.update(from: source+first,count: count-first) }
        head.store(end+count, ordering: .releasing)
        return true
    }

    func pull(_ output: UnsafeMutablePointer<Float>, _ count: Int) -> Int {
        let start = tail.load(ordering: .relaxed)
        let size = min(count, head.load(ordering: .acquiring)-start)
        let offset = start % capacity
        let first = min(size,capacity-offset)
        output.update(from: storage+offset,count: first)
        if first < size { (output+first).update(from: storage,count: size-first) }
        tail.store(start+size, ordering: .releasing)
        return size
    }

    func discard() { tail.store(head.load(ordering: .acquiring), ordering: .releasing) }
}

// One render consumer. No allocation, Dispatch, actors or file access in
// render(). On starvation, rebuild a small timing reserve and ramp back in.
final class MonitorPlayout: @unchecked Sendable {
    static let capacity = 64000
    let queue = StreamBuffer(MonitorPlayout.capacity)
    let muted = Atomic<Bool>(false)
    let gaps = Atomic<Int>(0)
    private var priming = true
    private var reserve: Int
    private let minimum: Int
    private var fade = 0

    init(reserve: Int = 960) {
        self.reserve = reserve
        minimum = reserve
    }

    func render(_ pcm: UnsafeMutablePointer<Float>, _ n: Int) {
        if muted.load(ordering: .acquiring) {
            pcm.update(repeating: 0,count: n)
            return
        }
        var start = 0
        if priming {
            guard queue.available > 0 else {
                pcm.update(repeating: 0,count: n)
                return
            }
            start = min(n,reserve)
            pcm.update(repeating: 0,count: start)
            reserve -= start
            if reserve > 0 { return }
            priming = false
            fade = 64
        }
        let copied = queue.pull(pcm+start,n-start)
        for i in 0..<min(fade,copied) {
            pcm[start+i] *= Float(64-fade)/64
            fade -= 1
        }
        if copied+start < n {
            let length = min(64,copied)
            for i in 0..<length { pcm[start+copied-1-i] *= Float(i)/Float(length) }
            (pcm+start+copied).update(repeating: 0,count: n-start-copied)
            priming = true
            let misses = gaps.wrappingAdd(1,ordering: .relaxed).newValue
            reserve = min(minimum+2240,minimum+misses*320)
        }
    }
}
