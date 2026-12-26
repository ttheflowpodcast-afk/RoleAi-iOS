import Foundation

/// Durable marker for a permission request that did not return. It never
/// grants access or changes a system setting. A normal result clears it.
struct CallPermissionJournal {
    let url: URL

    var hasUnfinishedRequest: Bool { FileManager.default.fileExists(atPath: url.path) }

    func begin() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("pending".utf8).write(to: url, options: .atomic)
    }

    func finish() {
        try? FileManager.default.removeItem(at: url)
    }

    static func installed() -> Self {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return Self(url: directory.appendingPathComponent("ResonaCallPermission.pending"))
    }
}
