// The reference uses a time-axis projection per feature, not a single global norm.
var guidance = ACEGuidance()
var condition = [Float](repeating:0,count:128)
var empty = condition
condition[0] = 3
condition[64] = 4
condition[1] = 1
empty[0] = -1
empty[64] = 7
empty[65] = -1
let guided = try guidance.combine(condition,empty,scale:4)
precondition(abs(guided[0]-9) < 0.00001 && abs(guided[64]+0.5) < 0.00001)
precondition(abs(guided[65]-3) < 0.00001)
let next = try guidance.combine(condition,condition,scale:2)
precondition(abs(next[0]-1) < 0.00001 && abs(next[64]-5.5) < 0.00001)
precondition(abs(next[65]+0.75) < 0.00001)
var fresh = ACEGuidance()
let direct = try fresh.combine(condition,empty,scale:1)
precondition(direct == condition)
let parallel = try fresh.combine(condition,condition.map { -2*$0 },scale:12)
precondition(parallel == condition)
precondition((try? fresh.combine([1],[1],scale:2)) == nil)
print("SFT time-axis APG, independent feature limits, momentum and unguided pass verified")

for total in [100,101,150,175,200,225,301] {
    var output = ACEStereoAssembly()
    for start in stride(from:0,to:total,by:100) {
        let origin = max(0,start-25)
        let frames = min(start+125,total)-origin
        let size = frames*1920
        let value = Float(1+start/100)
        let input = [Float](repeating:value,count:size)+[Float](repeating:-value,count:size)
        try output.append(input,origin:origin,frames:frames,start:start,total:total)
    }
    try output.protectPeaks()
    let multiplier = Float(0.89125094)/Float(1+(total-1)/100)
    let left = output.channels[0], right = output.channels[1]
    precondition(left.count == total*1920 && right.count == left.count)
    precondition(left.first == multiplier && abs(left[left.count-1]-0.89125094) < 1e-6)
    for i in 1..<left.count {
        precondition(right[i] == -left[i])
        precondition(left[i] >= left[i-1] && left[i]-left[i-1] < 0.001)
    }
}
let unity = try ACEStereoAssembly.gain([[0.7],[-0.1]])
let headroom = try ACEStereoAssembly.gain([[0.7],[-2.0]])
precondition(unity == 1 && abs(2*headroom-0.89125094) < 1e-6)
precondition((try? ACEStereoAssembly.gain([[0],[0]])) == nil)
precondition((try? ACEStereoAssembly.gain([[1],[Float.nan]])) == nil)
print("Complementary stereo overlap, tail lengths, peak protection and invalid PCM rejection passed")

// The two context windows must agree on absolute sample offsets. Mark both
// sides of the join and the final sample so an off-by-one cannot pass.
var aligned = ACEStereoAssembly()
let frames = 150
let hop = ACEStereoAssembly.hop
var timeline = [Float](repeating:0,count:frames*hop)
for i in [0,100*hop-1,100*hop,101*hop+19,102*hop,frames*hop-1] {
    timeline[i] = Float((i%7)+1)/10
}
for (origin,start) in [(0,0),(75,100)] {
    let end = min(frames,start+125)
    let part = Array(timeline[(origin*hop)..<(end*hop)])
    try aligned.append(part + part.map { -$0 },origin:origin,frames:end-origin,start:start,total:frames)
}
try aligned.protectPeaks()
precondition(aligned.channels[0] == timeline && aligned.channels[1] == timeline.map { -$0 })
print("Stereo impulse timing and exact unity gain through VAE overlap passed")
