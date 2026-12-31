import Foundation

// Force new local Core ML entry points through the shared storage policy.
let root = URL(fileURLWithPath: "Resona", isDirectory: true)
let boundary = root.appendingPathComponent("LocalModelStore.swift")
let construction = try NSRegularExpression(
    pattern: #"\b(?:MLModel|MLModelAsset|MLComputePlan)\s*(?:\(|\.\s*(?:init|load|compileModel)\s*\()"#
)
guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
    fatalError("Missing application sources")
}
var scanned = 0
var failed = false
for case let file as URL in files where file.pathExtension == "swift" && file.path != boundary.path {
    scanned += 1
    let source = try String(contentsOf: file, encoding: .utf8)
    let range = NSRange(source.startIndex..., in: source)
    for call in construction.matches(in: source, range: range) {
        let start = String.Index(utf16Offset: call.range.location, in: source)
        let line = source[..<start].filter { $0 == "\n" }.count + 1
        print("\(file.path):\(line): use LocalModelStore for Core ML model access")
        failed = true
    }
}
guard scanned > 0 && !failed else { exit(1) }
print("Model access boundary passed in \(scanned) source files")
