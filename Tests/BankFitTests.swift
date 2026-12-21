func testAdaptedBank() throws {
    var sample = VoiceBank()
    let count = 300
    let frames: [ReferencePath.Frame?] = (0..<count).map { r in
        ReferencePath.Frame(clip:r/150,position:r%150,penalty:0)
    }
    let pcm = (0..<(count*1024)).map { Float(sin(Double($0)*0.004356)) }
    sample.append(pcm,first:0,metadata:frames[...])
    try sample.prepare()
    var percent = 0
    let (train,validation) = try sample.examples(k:2,contextual:true) { n in
        precondition(n >= percent)
        percent = n
    }
    precondition(percent == 100 && train.count == 238 && validation.count == 62)
    precondition((train+validation).allSatisfy { $0.gram.count == 4 && $0.neighbors.count == 20 })
    let first = try MatchNetwork.initial.fit(train:train,validation:validation,epochs:2) { _ in }
    let adjusted = try TemporalFit.tune(first,train:train,validation:validation,k:2) { _ in }
    precondition(adjusted.valid)
    let before = TemporalFit.error(first,validation,k:2)
    let after = TemporalFit.error(adjusted,validation,k:2)
    precondition(after.isFinite && after <= before)
    let result = try sample.match(Array(pcm.prefix(40*1024)),k:2,network:adjusted,temporal:true)
    precondition(result.count == 40*1024 && result.allSatisfy(\.isFinite))
    print("Bank, split, feature extraction, local adaptation and rendering verified",before,after)
}
try testAdaptedBank()
