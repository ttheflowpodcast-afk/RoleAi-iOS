import Foundation
import CoreML

enum XVCInstall {
    static let root = URL.applicationSupportDirectory.appendingPathComponent("RoleXVC1",isDirectory:true)
    static func path(_ i: Int) -> URL { root.appendingPathComponent("Part"+String(i),isDirectory:true) }
    static var parts: [Int] {
        XVCFiles.numbers.filter { FileManager.default.fileExists(atPath:path($0).path) }
    }
    static var complete: Bool { parts.count == XVCFiles.groups.count }
    static var ready: Bool { complete && FileManager.default.fileExists(atPath:root.appendingPathComponent("checked").path) }
    static var classic: Bool { FileManager.default.fileExists(atPath:Inference.root.path) }
    static var active: Bool { ready && (!classic || !UserDefaults.standard.bool(forKey:"PreferClassic")) }

    static func model(_ name: String) throws -> URL {
        guard let part = XVCFiles.numbers.first(where:{ XVCFiles.models($0).contains(name) }) else { throw Issue(name) }
        return path(part).appendingPathComponent(name+".mlmodelc")
    }

    static func install(_ url: URL, progress: (String) -> Void) throws {
        let fm = FileManager.default
        guard url.isFileURL, fm.isReadableFile(atPath: url.path) else {
            throw Issue("تعذّرت قراءة نسخة الملف · Cannot read the copied ZIP")
        }
        let archive = try ModelArchive(url)
        let upgrade = XVCUpgrade.indices.first { archive.contains(XVCUpgrade.marker($0)) }
        let destination: URL
        let names: [String]
        let files: [XVCFiles.Entry]
        let label: String
        if let i = upgrade {
            destination = XVCUpgrade.path(i)
            names = XVCUpgrade.names(i)
            files = XVCUpgrade.groups[i]
            label = i < 3 ? "Hybrid · \(i+1)/3" : names[0]
        } else if let part = XVCFiles.numbers.first(where:{ archive.contains(XVCFiles.marker($0)) }) {
            destination = path(part)
            names = XVCFiles.models(part)
            files = XVCFiles.groups[part-1]
            label = "X-VC · \(part)/5"
        } else { throw Issue("اختر أرشيف X-VC أو إضافة متوافقة · Select an X-VC or add-on ZIP") }
        if fm.fileExists(atPath:destination.path) { return }
        try fm.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
        var location = root
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try location.setResourceValues(v)
        let capacity = try root.resourceValues(forKeys:[.volumeAvailableCapacityKey])
        if let free = capacity.volumeAvailableCapacity, free < 1_500_000_000 { throw Issue("حرّر 1.5 GB · Free 1.5 GB") }
        let stage = ModelSafety.stage
        if fm.fileExists(atPath:stage.path) { try fm.removeItem(at:stage) }
        defer { try? fm.removeItem(at:stage) }
        try XVCFiles.extract(archive,files:files,label:label,stage:stage,progress:progress)
        for name in names {
            try Task.checkCancellation()
            let text = "X-VC · Core ML · "+name
            progress(text)
            try ModelSafety.run(text) {
                try autoreleasepool {
                    let source = stage.appendingPathComponent(name+".mlpackage")
                    let compiled = try MLModel.compileModel(at:source)
                    defer { try? fm.removeItem(at:compiled) }
                    try fm.moveItem(at:compiled,to:stage.appendingPathComponent(name+".mlmodelc"))
                    try fm.removeItem(at:source)
                }
            }
        }
        try Task.checkCancellation()
        if let i = upgrade, i >= 3 {
            progress(label+" · QA")
            try ModelSafety.run("X-VC · "+label) {
                try XVCAddon(index:i,folder:stage).verify(stage)
            }
        }
        try Task.checkCancellation()
        try fm.moveItem(at:stage,to:destination)
    }
}
