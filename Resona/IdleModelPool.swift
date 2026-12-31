import Foundation

/// One idle instance per installed bundle and compute configuration. Limits
/// use weight bytes as a budget only. The OS decides physical residency.
final class IdleModelPool<Value: Sendable>: @unchecked Sendable {
    struct Lease: Sendable {
        fileprivate let key: String
        fileprivate let generation: UInt64
        fileprivate let cost: Int
    }
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var idle = [(Lease, Value)]()
    private let limit: Int
    init(limit: Int) { self.limit = limit }

    func checkout(_ url: URL, variant: String) -> (lease: Lease, value: Value?)? {
        let file = url.appendingPathComponent("weights/weight.bin")
        guard let info = try? FileManager.default.attributesOfItem(atPath: file.path),
              let size = (info[.size] as? NSNumber)?.intValue, size > 0, size <= limit,
              let inode = info[.systemFileNumber] as? NSNumber,
              let modified = info[.modificationDate] as? Date else { return nil }
        let key = [url.path, variant, inode.stringValue, String(size),
                   String(modified.timeIntervalSince1970.bitPattern)].joined(separator: "|")
        return lock.withLock {
            let lease = Lease(key: key, generation: generation, cost: max(size, 8 * 1_048_576))
            let value = idle.firstIndex { $0.0.key == key }.map { idle.remove(at: $0).1 }
            return (lease, value)
        }
    }

    func checkin(_ value: Value, lease: Lease) {
        var removed = [Value]()
        lock.withLock {
            guard lease.generation == generation, lease.cost <= limit,
                  !idle.contains(where: { $0.0.key == lease.key }) else { return }
            var used = idle.reduce(0) { $0 + $1.0.cost }
            while used + lease.cost > limit || idle.count >= 16 {
                let oldest = idle.removeFirst()
                removed.append(oldest.1)
                used -= oldest.0.cost
            }
            idle.append((lease, value))
        }
        withExtendedLifetime(removed) {}
    }

    func clear() {
        let discarded = lock.withLock {
            generation &+= 1
            defer { idle.removeAll() }
            return idle
        }
        if !discarded.isEmpty && Thread.isMainThread {
            DispatchQueue.global(qos: .userInitiated).async { withExtendedLifetime(discarded) {} }
        }
    }
}
