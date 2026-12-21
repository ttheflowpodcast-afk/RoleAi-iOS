// Concatenate ConversionLayout.swift, ReferenceSpan.swift, StreamBuffer.swift and SpeechDSP.swift before this file.
let queue = StreamBuffer(8)
var out = [Float](repeating:0,count:10)
precondition(queue.pull(&out, 4) == 0)
precondition(queue.push([1,2,3,4,5,6],6))
precondition(!queue.push([7,8,9],3) && queue.takeOverflow())
precondition(queue.pull(&out,5) == 5 && Array(out.prefix(5)) == [1,2,3,4,5])
precondition(queue.push([7,8,9,10,11,12,13],7))
precondition(queue.pull(&out,10) == 8 && Array(out.prefix(8)) == [6,7,8,9,10,11,12,13])
queue.discard()
precondition(queue.available == 0)
let old = (0..<640).map { Float(sin(Double($0)*2*Double.pi/100)) }
var new = old.map { -$0 }
SpeechDSP.join(old,&new)
precondition(new[0] == old[0] && abs(new[639]+old[639]) < 0.0001)
precondition(abs(new[320]) > 0.75)
var speech = LiveWindow()
let testFrame = (0..<32000).map { Float(sin(Double($0)*0.1)*0.05) }
for hop in [3840,4160,9600,22400,16000,6400] {
    speech.append(Array(testFrame.prefix(hop)))
    let y = speech.synthesize(testFrame,hop:hop)
    precondition(speech.history.count == 32080 && y.count == hop)
    precondition(y.allSatisfy { $0.isFinite && abs($0) <= 0.961 })
}
var silence = LiveWindow()
silence.append(Array(repeating:0,count:3840))
precondition(silence.synthesize(testFrame,hop:3840).allSatisfy { $0 == 0 })
for sample in [-12,-1,-0.3,0,0.4,1,12] as [Float] {
    let y = SpeechDSP.limit(sample)
    precondition(abs(y) <= 0.961 && (abs(sample) > 0.8 || sample == y))
}
print("Ring wrap, overflow, underflow, phase alignment, variable hop, silence and limiter passed")
let playback = MonitorPlayout()
var samples = [Float](repeating:1,count:1024)
playback.render(&samples, 512)
precondition(playback.gaps.load(ordering: .relaxed) == 0)
precondition(playback.queue.push([Float](repeating:1,count:256),256))
playback.render(&samples,1024)
precondition(samples[959] == 0 && samples[1023] > 0.9)
playback.render(&samples,1024)
precondition(samples[0] == 1 && samples[191] == 0 && samples[192] == 0)
precondition(playback.gaps.load(ordering: .relaxed) == 1)
for count in [8000,22400,22401,30000,48000,95001] {
    let original = (0..<count).map { Float($0) }
    var reconstructed = [Float]()
    for i in stride(from: 0,to: count,by: SpeechDSP.step) {
        let frame = SpeechDSP.context(original,at: i)
        precondition(frame.count == 32080)
        reconstructed += frame.dropFirst(SpeechDSP.margin).prefix(min(count-i,SpeechDSP.step))
    }
    precondition(original == reconstructed)
}
print("Playout reserve, fade, starvation accounting and frame timeline passed")

for layout in [ConversionLayout.original, .studio, .live, .fast, .pro, .wide, .balanced] {
    for count in [8000,32000,64080,80000,161357] {
        let input = (0..<count).map { Float($0) }
        var timeline = [Float]()
        for offset in stride(from: 0,to: count,by: layout.step) {
            let frame = layout.context(input,at: offset)
            precondition(frame.count == layout.length)
            let begin = layout.margin
            let end = begin + min(layout.step,count-offset)
            timeline += frame[begin..<end]
            precondition(layout.margin/320 + layout.step/320 <= layout.encoderFrames)
        }
        precondition(input == timeline)
    }
    let embeddings = (0..<(layout.encoderFrames*1024)).map { Float($0) }
    let query = layout.query(embeddings)
    precondition(query.count == layout.decoderFrames*1024)
    precondition(query.first == Float(layout.first*1024))
    if layout == .studio || layout == .pro { continue }
    var live = LiveWindow(layout:layout)
    for elapsed in [0.02,0.09,0.3,0.45,1.8,0.1] {
        let hop = layout.hop(for:elapsed)
        precondition(hop % 320 == 0 && hop <= layout.maxHop)
        live.append(Array(testFrame.prefix(hop)))
        let output = live.synthesize(Array(testFrame.prefix(layout.decoderFrames*320)),hop:hop)
        precondition(live.history.count == layout.length)
        precondition(output.count == hop && output.allSatisfy { $0.isFinite && abs($0) <= 0.961 })
    }
}
print("V1, Studio and Live timeline, feature alignment and adaptive hop passed")
var control = HopController(.live,initial:1920)
precondition(control.update(seconds:0.25,gaps:0))
let raised = control.frames
precondition(raised > 1920)
for _ in 0..<100 { precondition(control.update(seconds:0.01,gaps:0)) }
precondition(control.frames == 1920)
precondition(control.update(seconds:0.01,gaps:1))
precondition(control.frames > 1920)
control.recover()
precondition(control.frames <= 8000)
for i in 1...3 { precondition(control.update(seconds:0.6,gaps:i) == (i < 3)) }
print("Transient slowdown, stable recovery, starvation and sustained overload passed")
for graph in [ConversionLayout.original,.studio,.live,.pro,.fast,.wide,.balanced] {
    for total in [24,25,249,250,379,380,381,399,400,401,470,689,1499] {
        let ref = (0..<(total*320+79)).map { Float($0) }
        let spans = ReferenceSpan.plan(ref.count,layout:graph)
        var nextStart = 0
        for span in spans {
            precondition(span.range.lowerBound == nextStart)
            precondition(span.first >= 0 && span.first+span.range.count <= graph.encoderFrames)
            let input = span.window(ref,layout:graph)
            precondition(input.count == graph.length)
            for i in span.range {
                precondition(input[(span.first+i-nextStart)*320] == Float(i*320))
            }
            nextStart = span.range.upperBound
        }
        precondition(nextStart == total)
    }
}
print("All graph reference windows cover each frame once per phase")
for v3 in [true,false] {
    for v2 in [true,false] {
        precondition(ConversionLayout.select(v4:true,v3:v3,v2:v2,live:true,wide:true) == .wide)
        precondition(ConversionLayout.select(v4:true,v3:v3,v2:v2,live:true,wide:false) == .balanced)
        precondition(ConversionLayout.select(v4:true,v3:v3,v2:v2,live:false,wide:true) == .studio)
    }
}
print("V4 routes stay on FP32 with older releases installed")
let focus = ConversionLayout.select(v4:true,v3:true,v2:true,live:true,wide:true,focus:true)
precondition(focus == .focus && focus.encoder == "EncoderStudio" && focus.decoder == "Decoder")
precondition(ConversionLayout.select(v4:true,v3:false,v2:false,live:false,wide:true,master:true) == .pro)
let inputIDs = (0..<(200*1024)).map { Float($0) }
precondition(focus.query(inputIDs) == Array(inputIDs.suffix(100*1024)))
var focused = LiveWindow(layout:focus)
precondition(focused.sourceOffset == 32000 && focused.lookahead == 2560)
for hop in [3840,6400,12800,22400] {
    focused.append([Float](repeating:0.02,count:hop))
    let y = focused.synthesize(Array(testFrame.prefix(32000)),hop:hop)
    precondition(y.count == hop && y.allSatisfy { $0.isFinite })
}
print("V5 routing, Focus history, feature alignment and variable hops passed")
