// Append to VoiceBank and dependencies on the portable harness.
var bank = VoiceBank()
let frames: [ReferencePath.Frame?] = (0..<64).map { row in
    ReferencePath.Frame(clip:row/32,position:row%16,penalty:0,phase:row/16%2)
}
let ref = (0..<(64*1024)).map { Float(sin(Double($0)*0.0063)) }
bank.append(ref,first:0,metadata:frames[...])
try bank.prepare()
for n in [40,64,100,200] {
    let x = (0..<(n*1024)).map { Float(cos(Double($0)*0.003)) }
    for k in [1,2,4,8] {
        let original = try bank.match(x,k:k,network:.initial)
        let y = try bank.match(x,k:k,network:.initial,temporal:true,active:Array(0..<n),shift:k == 1 ? 0 : 0.7)
        precondition(y.count == x.count && y.allSatisfy(\.isFinite))
        if k == 1 { precondition(y == original) }
        else { precondition(y != original) }
    }
    do {
        _ = try bank.match(x,k:2,network:.initial,temporal:true,active:[n],shift:0.7)
        preconditionFailure("Invalid frame index accepted")
    } catch is Issue {}
}
print("Temporal retrieval, cross-clip boundaries, K = 1/2/4/8, invalid rows and all window lengths passed")
