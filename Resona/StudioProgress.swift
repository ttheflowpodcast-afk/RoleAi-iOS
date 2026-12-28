import Foundation

/// Restrict lock-screen data to bounded numeric measurements. Never forward a
/// log line, model path, user input or an arbitrary server response.
struct StudioProgress: Equatable {
    let completed: Int
    let total: Int

    init?(_ measurement: String) {
        let value = measurement.replacingOccurrences(of:" ",with:"")
        if value.hasSuffix("%"), let percent = Int(value.dropLast()), (0...100).contains(percent) {
            completed = percent
            total = 100
        } else {
            let parts = value.split(separator:"/",omittingEmptySubsequences:false)
            guard parts.count == 2, let n = Int(parts[0]), let count = Int(parts[1]),
                  (1...1_000_000).contains(count), (0...count).contains(n) else { return nil }
            completed = n
            total = count
        }
    }

    var label: String { total == 100 ? "\(completed)%" : "\(completed)/\(total)" }
}

/// This is the app's share of physical RAM, not system-wide RAM usage
/// or the separate, dynamic jetsam limit imposed by iOS.
struct StudioMemory {
    let bytes: UInt64
    let fraction: Double

    init?(footprint: UInt64, physical: UInt64) {
        guard physical > 0, footprint > 0, footprint <= physical else { return nil }
        bytes = footprint
        fraction = Double(footprint) / Double(physical)
    }
}
