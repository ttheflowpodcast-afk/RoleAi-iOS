import Foundation

let destination = try ConnectDestination(host:" 192.168.2.5 ")
precondition(destination.host=="192.168.2.5")
for bad in ["example.com","192.168.1.256","1.1.1.1","192.168.1","127.0.0.1","10..1.2"] {
    do { _ = try ConnectDestination(host:bad); preconditionFailure("Invalid host accepted") }
    catch { }
}
var framing = ConnectPCM()
precondition(framing.append([1,-1,0,.nan,.infinity,0.5]).isEmpty)
let frame = framing.append(Array(repeating:0,count:954))
precondition(frame.count == 1 && frame[0].count == 1920)
precondition(Array(frame[0].prefix(12)) == [255,127,0,128,0,0,0,0,0,0,0,64])
precondition(framing.finish() == nil)
precondition(framing.append([-0.5]).isEmpty)
let tail = framing.finish()!
precondition(tail.count == 1920 && tail[0] == 0 && tail[1] == 192 && tail.dropFirst(2).allSatisfy { $0 == 0 })
precondition(framing.finish() == nil)
let tone = framing.append(ConnectPCM.testTone())
precondition(tone.count == 100 && tone.allSatisfy { $0.count == 1920 })
precondition(framing.finish() == nil)

// Preserve exact time across arbitrary source chunking and complete the FIR tail.
let speech = (0..<1600).map { Float(sin(2*Double.pi*440*Double($0)/16000))*0.5 }
var single = ConnectUpsampler()
let full = single.append(speech)+single.finish()
precondition(full.count == speech.count*3)
precondition(single.finish().isEmpty)
var segmented = ConnectUpsampler()
var chunked = [Float]()
for start in stride(from:0,to:speech.count,by:73) {
    chunked += segmented.append(Array(speech[start..<min(start+73,speech.count)]))
}
chunked += segmented.finish()
precondition(chunked == full)
for n in 16..<(speech.count-16) {
    precondition(abs(full[n*3]-speech[n])<0.00001)
    for phase in 1...2 {
        let ideal = Float(sin(2*Double.pi*440*(Double(n)+Double(phase)/3)/16000))*0.5
        precondition(abs(full[n*3+phase]-ideal)<0.002)
    }
}
var short = ConnectUpsampler()
precondition(short.append([0.5,-0.5]).isEmpty)
let shortTail = short.finish()
precondition(shortTail.count == 6 && abs(shortTail[0]-0.5)<0.00001 && abs(shortTail[3]+0.5)<0.00001)
var resampledFraming = ConnectPCM()
precondition(resampledFraming.append(full).count==5 && resampledFraming.finish()==nil)
print("Connect HQ: 48 kHz/20 ms framing, PCM clipping, private hosts, band-limited interpolation, exact timing and chunk-independent FIR tail passed.")
