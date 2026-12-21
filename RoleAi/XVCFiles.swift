import Foundation

// Generated from the exported FP32 packages and nonpersonal test fixtures.
enum XVCFiles {
    struct Entry {
        let path: String
        let hash: String
        let bytes: Int
        let pieces: Int
        init(_ path: String,_ hash: String,_ bytes: Int,_ pieces: Int) {
            self.path = path
            self.hash = hash
            self.bytes = bytes
            self.pieces = pieces
        }
        var keys: [String] {
            pieces == 1 ? [path] : (0..<pieces).map { path+".segment"+String($0) }
        }
    }
    static let groups: [[Entry]] = [
        [
            Entry("Reference.mlpackage/Data/com.apple.CoreML/model.mlmodel", "44af5f14260825a8d505a5abad5226c448afae191044cbcc2501c63a5940d4a3", 178958, 1),
            Entry("Reference.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "55be03f0021db543701c1f295ee9b7afb0033fef32fc989cb37820246262c504", 31774848, 1),
            Entry("Reference.mlpackage/Manifest.json", "23513f337c21f73a5d08b6e766868ae193f6032f978254be6fb4a2d140555554", 617, 1),
            Entry("Head.mlpackage/Data/com.apple.CoreML/model.mlmodel", "a49f383de7ad3aad7500df9dbddb1a9d75587be6e251d6ed1755aad1cca5e2c5", 10961, 1),
            Entry("Head.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "32b67c575e3bbe127958e6c4d97e4835ba10803562d90f30fb40f6c32217e431", 22998144, 1),
            Entry("Head.mlpackage/Manifest.json", "d2352c95dc7a68bb0feed0dd211af743cb20c00a8d355277ae2866c64a46379d", 617, 1),
            Entry("Codes.mlpackage/Data/com.apple.CoreML/model.mlmodel", "d2780781f9544116d3606b38fe0c7c20d877eeb2f5e13a1139a9a2d9e0a45903", 5112, 1),
            Entry("Codes.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "c62c2c05c70b5cc0e23a64af2842218a9045a081e42deb18ee27ba7906b6df3e", 84017408, 2),
            Entry("Codes.mlpackage/Manifest.json", "d18542baf654a3d49525eea7fc9469f95c1a1ddcf2f041cc5da7c4017fdc63ef", 617, 1),
            Entry("Layer0.mlpackage/Data/com.apple.CoreML/model.mlmodel", "34103d34b05c83374fd2e55b2ed6c60a97d00f784298fbd933ec0474bea5191c", 17567, 1),
            Entry("Layer0.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "7e16c07231590e503190ec530c16623a00fb0f2fbad376cd3a44820ca69fb7f6", 157416448, 3),
            Entry("Layer0.mlpackage/Manifest.json", "da026a6a773e19a172662d041066450a9cb2442d52b133104f4feb427b04628a", 617, 1),
            Entry("Layer1.mlpackage/Data/com.apple.CoreML/model.mlmodel", "f8b159c6269a26a5e1d66fb6a6a6e2b101a1d6fb395fdafcad674c04a6e1b398", 17567, 1),
            Entry("Layer1.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "fa70f27d2ca071a5fe1d4a152991da7d13548f691cb6eedc763e33357c3ddb5d", 157416448, 3),
            Entry("Layer1.mlpackage/Manifest.json", "14fc308b626b03563a575a8e28bc669a055f65f9c14e5b2590f33d85f89c3051", 617, 1),
            Entry("QA/condition.f32", "9e59c065f92e49f49e5984f6d103ef0948a44cd85d4e45dc3788663044843676", 132352, 1),
            Entry("QA/expected.f32", "63152f212f75322c1755cd481ed377dcde5a81537434f50b1ea2ae24bd20eaa1", 153600, 1),
            Entry("QA/reference.f32", "186be0ee8f0245db6f1f5ea7b36c5b0209b861e193b80d21db1623f7c5c99ea4", 327680, 1),
            Entry("QA/source.f32", "5276c1a4bf89ec21097400aef64a2994798c5e980ca07ba0e23b9c42e3cd04fd", 153600, 1),
        ],
        [
            Entry("Layer2.mlpackage/Data/com.apple.CoreML/model.mlmodel", "f8b159c6269a26a5e1d66fb6a6a6e2b101a1d6fb395fdafcad674c04a6e1b398", 17567, 1),
            Entry("Layer2.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "a2fda0e8cd4a090134d85ba29680d2d944c2de5cdabd6d37f27ba4833830a87d", 157416448, 3),
            Entry("Layer2.mlpackage/Manifest.json", "3898bb0b9cf583823e59e9de6597bdc7bb041a8043cd9aed6bf5c37f7260029b", 617, 1),
            Entry("Layer3.mlpackage/Data/com.apple.CoreML/model.mlmodel", "f8b159c6269a26a5e1d66fb6a6a6e2b101a1d6fb395fdafcad674c04a6e1b398", 17567, 1),
            Entry("Layer3.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "eaf6d06414f2e1ecf5a562704061355dc0abd1138c428271bc86268633dea4c7", 157416448, 3),
            Entry("Layer3.mlpackage/Manifest.json", "e0c46996639dcc45c2d2755fc2af44a733ae8c456bd9c46b3627506f45f30937", 617, 1),
            Entry("Layer4.mlpackage/Data/com.apple.CoreML/model.mlmodel", "3ea124123b9cb4a665ad3a493e1ddf5f47e35f51493812e01cf9480cc4cb50ef", 17567, 1),
            Entry("Layer4.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "98a47f3b2ec79934a351a3ef205bfe0a3fc611dba9ec7581937d64572e70bd67", 157416448, 3),
            Entry("Layer4.mlpackage/Manifest.json", "b8e070edce25f03fad14e969293886bad2e202ea07228086a30617e3f0395a5b", 617, 1),
        ],
        [
            Entry("Layer5.mlpackage/Data/com.apple.CoreML/model.mlmodel", "033fde759c1e126220a43656b3cb40681d5be6902490bd53ff812d4e28e5e05d", 17567, 1),
            Entry("Layer5.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "0d2b021e301094663ea3111aca2b35bf2f2948655ece2dd9e90de2ed8d013284", 157416448, 3),
            Entry("Layer5.mlpackage/Manifest.json", "2bfb199f10109e5dc01600aedf298184180694ed8c5af969ae2ecf0536f274c0", 617, 1),
            Entry("Layer6.mlpackage/Data/com.apple.CoreML/model.mlmodel", "767345129976ed0e4bd0e61fc019f30453f7a76b6818c7348b7d382521b0d7d8", 17567, 1),
            Entry("Layer6.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "af68664aa6bfcf161666c634750ce4e31e317248ca9a0ae8ffb8822f38f714e4", 157416448, 3),
            Entry("Layer6.mlpackage/Manifest.json", "e955f831c8679f7f60481115ca0dfa4e199e46c3dbaa7aeb84bde8df64147ca2", 617, 1),
            Entry("Layer7.mlpackage/Data/com.apple.CoreML/model.mlmodel", "484fefa7648a83265882f597323047ff2fa7a149bfd48bbcc827189f6b1f5c8f", 17567, 1),
            Entry("Layer7.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "c8e68a6bc3837147942fadbf211cd18fc3978910f4b204ae8d5a177cf0dc4ca5", 157416448, 3),
            Entry("Layer7.mlpackage/Manifest.json", "4f9d02e167a0e7402002daa2874643a3a618c56fd176f26f370cc8d2a3e38fec", 617, 1),
        ],
        [
            Entry("Adapt.mlpackage/Data/com.apple.CoreML/model.mlmodel", "f4f4873bafceff6d4e4ce53181b7a03e59c310c539078873c7ba602c427df3b3", 89669, 1),
            Entry("Adapt.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "acd4f5852f58bac41c5fa11d59edcb282d863efb4960a4f9efd8d0e9d93f9e47", 117069504, 2),
            Entry("Adapt.mlpackage/Manifest.json", "4b0697bee01d81d8d4dff11526356d5873eb106ddbb5bd6b83e013d74ca45606", 617, 1),
            Entry("Acoustic.mlpackage/Data/com.apple.CoreML/model.mlmodel", "2537fa561364d568d4a403dec703bd8c3723a4fa9c7a8f6e8c829c52006697ca", 71833, 1),
            Entry("Acoustic.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "a4e199431ab721f14f0c53aa63941acf8e6ca59436cf331c8821eb70eecb6f7e", 87339392, 2),
            Entry("Acoustic.mlpackage/Manifest.json", "5a3aafc1d539b03ac1c39e858e67cd62758373982802229ca86422918f7f3c24", 617, 1),
            Entry("Fuse.mlpackage/Data/com.apple.CoreML/model.mlmodel", "9e60f4452d07b2fa57b6ebd83e9638119fd74b66841877156eb0a3ce165618c7", 84880, 1),
            Entry("Fuse.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "b639a2492b7853597bf39d5918c79274f769a7de49407bc985546df91b7ea652", 261093824, 4),
            Entry("Fuse.mlpackage/Manifest.json", "db8fa0ed3a3e4c95ebfe06187f808fad27cada4c954f03d9f8e1434082bc750b", 617, 1),
        ],
        [
            Entry("Convert.mlpackage/Data/com.apple.CoreML/model.mlmodel", "4dd7c69b24c9ef2bf6c7be8321d8b08633649560bf9b5bf9f643cb0565723bd8", 215918, 1),
            Entry("Convert.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "49882daf50855136e33a27a9a63c6223a7725c35b27b6742479b196f559fe2c8", 170162816, 3),
            Entry("Convert.mlpackage/Manifest.json", "1707edd823688b7b33afbd6f760b554a13137323ffe073e9bccf0c7f37c3f07b", 617, 1),
            Entry("Wave.mlpackage/Data/com.apple.CoreML/model.mlmodel", "aac9e0c35d6493dfd1630c03e1eca9e364e20d5f6d2843ad31329553bfe3087d", 65586, 1),
            Entry("Wave.mlpackage/Data/com.apple.CoreML/weights/weight.bin", "2190f8188df9404e84f35bde891c3ef127f804d863087a8e09df1acf1c361073", 210520192, 4),
            Entry("Wave.mlpackage/Manifest.json", "34100d291d1f91780eb9d71db55d1c502122bbe5bde3f1eac599f62bfcf72810", 617, 1),
        ],
    ]
    static let numbers = Array(1...groups.count)
    static func marker(_ part: Int) -> String { "XVC1-\(part).txt" }
    static func models(_ part: Int) -> [String] {
        groups[part-1].compactMap {
            $0.path.hasSuffix(".mlpackage/Manifest.json") ? String($0.path.dropLast(".mlpackage/Manifest.json".count)) : nil
        }
    }
    static let items = Set(groups.flatMap { $0 }.flatMap { $0.keys } + numbers.map(marker))

    static func unpack(_ archive: ModelArchive, part: Int, stage: URL, progress: (String) -> Void) throws {
        guard numbers.contains(part), archive.contains(marker(part)) else { throw Issue("X-VC archive") }
        try extract(archive, files:groups[part-1], label:"X-VC · \(part)/5", stage:stage, progress:progress)
    }

    static func extract(_ archive: ModelArchive, files:[Entry], label:String, stage:URL, progress:(String)->Void) throws {
        let bytes = files.reduce(0) { $0+$1.bytes }
        var count = 0
        var last = -1
        for item in files {
            let url = stage.appendingPathComponent(item.path)
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            guard FileManager.default.createFile(atPath:url.path,contents:nil) else { throw Issue("X-VC · storage") }
            let sink = try FileHandle(forWritingTo:url)
            defer { try? sink.close() }
            var hash = ModelDigest()
            var size = 0
            for key in item.keys {
                try Task.checkCancellation()
                try archive.stream(key) { data in
                    try Task.checkCancellation()
                    size += data.count
                    guard size <= item.bytes else { throw Issue("X-VC · size · "+key) }
                    data.withUnsafeBytes { hash.update($0) }
                    try sink.write(contentsOf:data)
                    count += data.count
                    let pct = count*100/bytes
                    if last != pct {
                        last = pct
                        progress(label+" · SHA-256 · \(pct)%")
                    }
                }
            }
            let actual = hash.finalize().map { String(format:"%02x",$0) }.joined()
            guard size == item.bytes, actual == item.hash else {
                throw Issue("X-VC · SHA-256 · "+item.path)
            }
        }
    }
}
