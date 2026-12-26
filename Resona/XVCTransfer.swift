import Foundation

// Files can finish copying after UIKit has already dismissed the sheet.
// A nil selection means Files hasn't replied. An empty one means cancellation.
struct XVCTransfer {
    private(set) var dismissed = false
    private(set) var finished = false
    private var selection: [URL]?

    mutating func receive(_ urls: [URL]) -> [URL]? {
        guard !finished, selection == nil else { return nil }
        selection = urls
        return takeIfReady()
    }

    mutating func close() -> [URL]? {
        dismissed = true
        return takeIfReady()
    }

    private mutating func takeIfReady() -> [URL]? {
        guard dismissed, !finished, let selection else { return nil }
        finished = true
        self.selection = nil
        return selection
    }
}

enum XVCImportCopy {
    // Only remove regular files from the two locations iOS uses for imported
    // copies. Never remove a provider URL, folder, symlink or original ZIP.
    static func discard(_ urls: [URL], manager: FileManager = .default) {
        let roots = [manager.temporaryDirectory] +
            manager.urls(for: .documentDirectory, in: .userDomainMask).map { $0.appendingPathComponent("Inbox") }
        for url in urls where url.isFileURL {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard roots.contains(where: {
                resolved.hasPrefix($0.resolvingSymlinksInPath().standardizedFileURL.path + "/")
            }), let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
               info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            try? manager.removeItem(at: url)
        }
    }
}
