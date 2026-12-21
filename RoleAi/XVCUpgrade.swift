import Foundation

// Pinned overlay and optional add-ons. Base FP32 archives remain untouched.
enum XVCUpgrade {
    static let groups: [[XVCFiles.Entry]] = [
        [
            .init("Layer1.mlpackage/Data/com.apple.CoreML/model.mlmodel", "80884c08bd4aa2e0f81b4951394e63161d22b503babd55744a7d62ade65c4f4f", 20165, 1),
            .init("Layer1.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "e34247b5c2c7179f2b84e756e73d07b302007617ad25efe521e32845bd9fffc3", 78709248, 2),
            .init("Layer1.mlpackage/Manifest.json", "9d5a16c235004d7aa563d1459a2e00268a32f8cbe48a4a0ea2e35ee61e118791", 617, 1),
            .init("Layer2.mlpackage/Data/com.apple.CoreML/model.mlmodel", "80884c08bd4aa2e0f81b4951394e63161d22b503babd55744a7d62ade65c4f4f", 20165, 1),
            .init("Layer2.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "acedf3e6058b69a8293e2988f781dfc8047eaa2e3fe2fbd7da6fbad35b9dc705", 78709248, 2),
            .init("Layer2.mlpackage/Manifest.json", "e9d06deacf7dd6755014221c1003812598f8eb9eddcbf0eced15394c376d69b0", 617, 1),
            .init("Layer3.mlpackage/Data/com.apple.CoreML/model.mlmodel", "80884c08bd4aa2e0f81b4951394e63161d22b503babd55744a7d62ade65c4f4f", 20165, 1),
            .init("Layer3.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "5d21b1705db67761e058645dc968d80b0c09a9c89aff176169deb03b557a5760", 78709248, 2),
            .init("Layer3.mlpackage/Manifest.json", "6dc51d1befa2393002b1091bfdb38ef8b3468a869b608020917c7c3c1889c627", 617, 1),
        ],
        [
            .init("Layer4.mlpackage/Data/com.apple.CoreML/model.mlmodel", "80884c08bd4aa2e0f81b4951394e63161d22b503babd55744a7d62ade65c4f4f", 20165, 1),
            .init("Layer4.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "88d8e31aca9abe4ed2623b7a42f0bba2ecb5d29e9a1676a3399bd28952e4f0a4", 78709248, 2),
            .init("Layer4.mlpackage/Manifest.json", "a7b2428ea540a0740e5369f4cc06c8aa209d957f8976f5197406aeb955fe2e95", 617, 1),
            .init("Layer5.mlpackage/Data/com.apple.CoreML/model.mlmodel", "ff87f6573fce45c761041797ee075b5607ea9d786c2e39262b17f5dfa3b9da1d", 20165, 1),
            .init("Layer5.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "28a411d1b2ba6deb96c0c81b526e8072b5a82db98cf9f8b92de19552f800d3f4", 78709248, 2),
            .init("Layer5.mlpackage/Manifest.json", "25909f166570a8071c38a88fc5bc2b1a8e4cb6d78be1917d8b502a053f35a717", 617, 1),
            .init("Layer6.mlpackage/Data/com.apple.CoreML/model.mlmodel", "2a11af0b50731be4ad174e6790aac5d0de6fecaea56d9d5bbff723205665f424", 20165, 1),
            .init("Layer6.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "4d84c81984d851fe5c604d0e2ccda75ca6cf5258f48face9127c2d46a0a52a32", 78709248, 2),
            .init("Layer6.mlpackage/Manifest.json", "d5ee086d65f28e521350acc81f07651f79c8fff376d516ea7279fb78f2f93f32", 617, 1),
            .init("Layer7.mlpackage/Data/com.apple.CoreML/model.mlmodel", "2a11af0b50731be4ad174e6790aac5d0de6fecaea56d9d5bbff723205665f424", 20165, 1),
            .init("Layer7.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "2753e095d77fafe2077272c74750eac39a5d0d00218631e61c13f423f56d0ddc", 78709248, 2),
            .init("Layer7.mlpackage/Manifest.json", "6d5492d0deb804f41d9ed9594836acdfcfe2a14f2c050034b047a35d78646c84", 617, 1),
        ],
        [
            .init("Adapt.mlpackage/Data/com.apple.CoreML/model.mlmodel", "8de569078430a95e30056fc2240938d4ee5db1a781e5225eb2a21bce95951598", 100099, 1),
            .init("Adapt.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "3c02911eacb4cb1fd63ea08594cc1ffcad508d6870a340aba639dd98579bc110", 58540224, 1),
            .init("Adapt.mlpackage/Manifest.json", "7a30ab6ff65448c7adc6641ff5ea1589d29560939a2363ffe7e26f94993f476b", 617, 1),
            .init("Fuse.mlpackage/Data/com.apple.CoreML/model.mlmodel", "cd3c5011d9a3323fcc028a1e80808fbb75289089a8a4b0e8b7e3dd8d550857f6", 94983, 1),
            .init("Fuse.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "e777feb4d9305b198e0452c3edd86b312b5a69dc1d8ee58b6e70432673a59a77", 130552256, 2),
            .init("Fuse.mlpackage/Manifest.json", "a58303e91360c68a591173a2277e48cf90a0c92420988fffe20baa44117d1cdf", 617, 1),
            .init("Convert.mlpackage/Data/com.apple.CoreML/model.mlmodel", "399eb870236415a97f75568c9825668ac96ca7bd8b0ed4cf70ee380b5f0a8c51", 244924, 1),
            .init("Convert.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "005f2ca314901c8f736c02dbd00c40ae0f50ad82cc960f7201511a141c40b799", 85087616, 2),
            .init("Convert.mlpackage/Manifest.json", "fa46e769838bdbba140b609e318da32c5f3203b4a2a1e5b89ab5f06c473f5865", 617, 1),
        ],
        [
            .init("GTCRN.mlpackage/Data/com.apple.CoreML/model.mlmodel", "be53a2f26432b4100311f621c32577fa413563be4083c5da5a761a7e7a4d2f17", 292964, 1),
            .init("GTCRN.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "5c090bf6f3bcdd1a9854d60d63e43ff029e06feb4dfbe4447d27440d7ce2406d", 2568768, 1),
            .init("GTCRN.mlpackage/Manifest.json", "90641b36a2ede5d554e314981ae36f0dc3fb2fc2b8016be13f4a95fbefb3ab1a", 617, 1),
            .init("GTCRNIn.f32", "eb238887d34bfcbcf7ab031ea7835d809c03281b19690289fbb273fb4e3e5670", 153600, 1),
            .init("GTCRNOut.f32", "2643d8f9020d15b1c943de0c3de1a8c4300e7bd08c857ad86d7b4d6ebb6cd7e1", 153600, 1),
        ],
        [
            .init("ECAPA.mlpackage/Data/com.apple.CoreML/model.mlmodel", "05df48454cf4e8c1ebd1d7a449b53bd1c1a0cc5b8c6695a4b0c90ab590a16f37", 123993, 1),
            .init("ECAPA.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "6e5a1de8965f91ad37148a2be189b2f8777bd444826f2eca73ec9548ea5b08a5", 83945972, 2),
            .init("ECAPA.mlpackage/Manifest.json", "bd5ade96c53d2a0709251bf121181ab0d18ac35a2e096ade5916940aa1628724", 617, 1),
            .init("ECAPAIn.f32", "2475e7d652de9851bbb99aa3f5dcbb2fca1bcb85a22dbf600e0f61ae2ad5353f", 192000, 1),
            .init("ECAPAOut.f32", "8c6fe8eb225acc6026661a56469a78585cc7bcae012e5948c797c899ca379e30", 768, 1),
        ],
    ]
    static let indices = Array(groups.indices)
    static func marker(_ i: Int) -> String { "RoleAiH1-\(i+1).txt" }
    static let items = Set(groups.flatMap { $0 }.flatMap { $0.keys } + indices.map(marker))
    static func names(_ i: Int) -> [String] {
        groups[i].filter { $0.path.hasSuffix(".mlpackage/Manifest.json") }
            .map { String($0.path.dropLast(".mlpackage/Manifest.json".count)) }
    }
}

extension XVCUpgrade {
    static var root: URL { XVCInstall.root.appendingPathComponent("Hybrid1",isDirectory:true) }
    static func path(_ i: Int) -> URL { root.appendingPathComponent("Set\(i)",isDirectory:true) }
    static var recipes: URL { XVCInstall.root.appendingPathComponent("speaker-fits.json") }
    static var check: URL { root.appendingPathComponent("verified") }
    static var installed: [Int] { indices.filter { FileManager.default.fileExists(atPath:path($0).path) } }
    static var complete: Bool { Set(installed).isSuperset(of:[0,1,2]) }
    static var ready: Bool { complete && FileManager.default.fileExists(atPath:check.path) }
    static var enabled: Bool { ready && UserDefaults.standard.bool(forKey:"HybridEnabled") }
    static var compute: String { UserDefaults.standard.string(forKey:"H1Compute") == "CPU" ? "CPU" : "CPU + ANE" }
    static func location(_ name: String, hybrid: Bool) throws -> URL {
        if hybrid, let part = (0...2).first(where:{ names($0).contains(name) }) {
            return path(part).appendingPathComponent(name+".mlmodelc")
        }
        return try XVCInstall.model(name)
    }
    static func remove(_ index: Int) throws {
        let fm = FileManager.default
        if index == 3 || index == 4 {
            try fm.removeItem(at:path(index))
            UserDefaults.standard.set(false,forKey:index == 3 ? "H1Clean" : "H1Speaker")
        } else if index == 0 {
            UserDefaults.standard.set(false,forKey:"HybridEnabled")
            if fm.fileExists(atPath:check.path) { try fm.removeItem(at:check) }
            for i in installed where i < 3 { try fm.removeItem(at:path(i)) }
        }
    }
}
