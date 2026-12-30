// swift-tools-version: 6.0
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let built = FileManager.default.fileExists(atPath: root.appendingPathComponent("LocalAV.xcframework").path)
let package = Package(
    name: "ResonaContainers", platforms: [.iOS(.v18)],
    products: [.library(name: "ResonaContainers", targets: ["ResonaContainers"])],
    targets: [.target(name: "ResonaContainers", dependencies: built ? ["LocalAV"] : [],
                      linkerSettings: [.linkedFramework("VideoToolbox"), .linkedFramework("CoreMedia"),
                                       .linkedFramework("CoreVideo"), .linkedFramework("CoreFoundation")])] +
        (built ? [.binaryTarget(name: "LocalAV", path: "LocalAV.xcframework")] : [])
)
