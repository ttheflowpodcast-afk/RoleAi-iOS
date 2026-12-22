import Foundation

let pairingKey = "000102030405060708090A0B0C0D0E0F"
let destination = try ConnectDestination(host: " 192.168.2.5 ", key: pairingKey)
precondition(destination.host == "192.168.2.5")
precondition(destination.secret == Data((0..<16).map { UInt8($0) }))
for bad in ["example.com", "192.168.1.256", "1.1.1.1", "192.168.1", "127.0.0.1", "10..1.2"] {
    do { _ = try ConnectDestination(host:bad,key:pairingKey); preconditionFailure("Invalid host accepted") }
    catch { }
}
for bad in ["123", String(repeating:"z",count:32), String(repeating:"0",count:30)] {
    do { _ = try ConnectDestination(host:"192.168.0.2",key:bad); preconditionFailure("Invalid key accepted") }
    catch { }
}

var framing = ConnectPCM()
precondition(framing.append([1,-1,0,.nan,.infinity,0.5]).isEmpty)
let frame = framing.append(Array(repeating:0,count:314))
precondition(frame.count == 1 && frame[0].count == 640)
precondition(Array(frame[0].prefix(12)) == [255,127,0,128,0,0,0,0,0,0,0,64])
precondition(framing.finish() == nil)
precondition(framing.append([-0.5]).isEmpty)
let tail = framing.finish()!
precondition(tail.count == 640 && tail[0] == 0 && tail[1] == 192 && tail.dropFirst(2).allSatisfy { $0 == 0 })
precondition(framing.finish() == nil)
let tone = framing.append(ConnectPCM.testTone())
precondition(tone.count == 100 && tone.allSatisfy { $0.count == 640 })
precondition(framing.finish() == nil)
print("Connect PCM, frame continuity, clipping, and pairing validation passed.")
