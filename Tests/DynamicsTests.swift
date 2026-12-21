func testDynamics() throws {
    let source = (0..<16000).map { i in Float(i < 8000 ? 0.08 : 0.32) }
    var output = [Float](repeating:0.2,count:source.count)
    try SpeechExpression.follow(&output,source:source)
    precondition(output[12000] > 2*output[4000])
    precondition(output.allSatisfy { $0.isFinite && abs($0) <= 0.94001 })
    let power = output.reduce(Float(0)) { $0+$1*$1 } / 16000
    precondition(abs(power-0.04) < 0.0001)
    for n in [0,1,1599,1600,1601,9000] {
        let silence = [Float](repeating:0,count:n)
        var wave = [Float](repeating:0.05,count:n)
        try SpeechExpression.follow(&wave,source:silence)
        precondition(wave.allSatisfy { $0 == 0.05 })
        var muted = silence
        try SpeechExpression.follow(&muted,source:wave)
        precondition(muted == silence)
    }
    for style in 0..<10 {
        let pose = DotPose(time:100,age:0.30,style:style,level:1)
        precondition(pose.rightEye < 0.01 && pose.joy > 0.9 && pose.voice == 1)
        for t in 0...300 {
            let idle = DotPose(time:800000000+Double(t)/30,age:1,style:style,level:.nan)
            precondition(idle.voice == 0 && idle.joy == 0 && idle.glint == 0)
            precondition((0...1).contains(idle.eye) && (0...1).contains(idle.rightEye))
            precondition(idle.lift.isFinite && idle.stretch > 0 && idle.gaze.isFinite)
        }
    }
    print("Dynamics, silence, energy conservation, expression safety and ten motion styles passed")
}
try testDynamics()
