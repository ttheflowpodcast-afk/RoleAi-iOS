// From the repo root: cat RoleAi/AudioReadPlan.swift Tests/AudioReadPlanTests.swift | swift -
for sampleRate in [8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000] {
    for seconds in [5, 6, 15, 60, 299, 300, 301, 600, 3600] {
        let total = Int64(sampleRate * seconds)
        let target = Int64(sampleRate * min(seconds, 300))
        var plan = try AudioReadPlan(frames: total, rate: Double(sampleRate), reference: true)
        precondition(!plan.nearEnd)
        var count: Int64 = 0
        for size: UInt32 in [1, 511, 2048, 8192] {
            let n = plan.request(size)
            try plan.accept(n)
            count += Int64(n)
        }
        while count < target {
            let n = plan.request(8192)
            precondition(n > 0 && n <= 8192 && count + Int64(n) <= target)
            try plan.accept(n)
            count += Int64(n)
        }
        precondition(plan.request(8192) == 0 && count == target && plan.nearEnd)
        try plan.verify(outputCount: min(seconds,300)*16000)
    }
}
for duration in [0.0,0.5,4.99,5,5.01,300,7200] {
    let accepted = (try? AudioReadPlan.validateDuration(duration, reference: true)) != nil
    precondition(accepted == (duration >= 5))
}
var short = try AudioReadPlan(frames: 240000, rate: 48000, reference: true)
try short.accept(220000)
precondition(!short.nearEnd)
precondition((try? short.verify(outputCount: 73333)) == nil)
try short.accept(19500)
precondition(short.nearEnd)
try short.verify(outputCount: 79833)
precondition((try? short.accept(501)) == nil)
precondition((try? short.verify(outputCount: 100)) == nil)
print("Read limits, short reads, duration and EOF checks passed")
for rate in [16_000.0,44_100.0,48_000.0] {
    var preview = try AudioReadPlan(frames:Int64(rate*600),rate:rate,reference:false,preview:true)
    precondition(preview.limit == Int64(rate*6))
    while preview.request(8192) > 0 { try preview.accept(preview.request(8192)) }
    try preview.verify(outputCount:96000)
    let short = try AudioReadPlan(frames:Int64(rate),rate:rate,reference:false,preview:true)
    precondition(short.limit == Int64(rate))
}
print("Bounded preview at 16, 44.1 and 48 kHz passed")
