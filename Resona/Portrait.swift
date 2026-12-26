import Foundation

// Only a preset number or a generated UUID can ever reach this store.
struct Portrait: Codable, Equatable, Sendable {
    var style: Int
    var photo: UUID?
    static let characterCount = 10
    static let count = characterCount + 12

    static func preset(_ key: String) -> Self {
        let index = key.utf8.reduce(0) { ($0 * 31 + Int($1)) % characterCount }
        return Self(style:index)
    }

    private static var directory: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("RolePortraits",isDirectory:true)
    }
    static func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("jpg")
    }

    static func store(_ data: Data) throws -> UUID {
        var root = directory
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        #if os(iOS)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try root.setResourceValues(attributes)
        #endif
        let id = UUID()
        #if os(iOS)
        try data.write(to:file(id),options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:file(id),options:.atomic)
        #endif
        return id
    }

    static func load() -> [String:Self] {
        guard let data = UserDefaults.standard.data(forKey:"VoicePortraits1"),
              let values = try? JSONDecoder().decode([String:Self].self,from:data) else { return [:] }
        return values.filter { (0..<count).contains($0.value.style) }
    }

    static func prune(_ items: inout [String:Self], profiles: [String:[String]]) {
        items = items.filter { profiles[$0.key] != nil }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data,forKey:"VoicePortraits1")
            let kept = Set(items.values.compactMap(\.photo))
            let fm = FileManager.default
            for file in (try? fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? [] {
                guard file.pathExtension == "jpg",
                      let id = UUID(uuidString:file.deletingPathExtension().lastPathComponent),
                      !kept.contains(id) else { continue }
                try? fm.removeItem(at:file)
            }
        }
    }
}
