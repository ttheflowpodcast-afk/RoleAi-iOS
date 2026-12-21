import Foundation

struct MatchProfile: Codable, Sendable {
    let samples: [String]
    let network: MatchNetwork
    let k: Int
    let windows: Int
    let baseline: Float
    let adjusted: Float
    let created: Date

    static func key(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent).sorted() }

    var valid: Bool {
        network.valid && !samples.isEmpty && windows > 0 && (2...8).contains(k)
            && baseline.isFinite && adjusted.isFinite && adjusted >= 0 && adjusted < baseline
    }
}

// The store contains only generated sample IDs, scores and learned scalars.
// No clips or embeddings are duplicated. Never reuse a fit on a subset.
struct MatchStore {
    private(set) var profiles: [MatchProfile] = []
    let url: URL

    init(url: URL) throws {
        self.url = url
        if FileManager.default.fileExists(atPath:url.path) {
            profiles = try JSONDecoder().decode([MatchProfile].self,from:Data(contentsOf:url)).filter(\.valid)
        }
    }

    mutating func commit(_ entries: [MatchProfile]) throws {
        guard entries.allSatisfy(\.valid) else { throw Issue("MatchProfile · invalid weights") }
        var directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        #if os(iOS)
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try directory.setResourceValues(metadata)
        #endif
        if entries.isEmpty {
            if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
        } else {
            let data = try JSONEncoder().encode(entries)
            #if os(iOS)
            try data.write(to:url,options:[.atomic,.completeFileProtection])
            #else
            try data.write(to:url,options:.atomic)
            #endif
        }
        profiles = entries
    }

    mutating func insert(_ entry: MatchProfile) throws {
        try commit(profiles.filter { $0.samples != entry.samples } + [entry])
    }
}
