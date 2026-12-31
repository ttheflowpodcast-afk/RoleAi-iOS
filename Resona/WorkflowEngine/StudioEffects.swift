import AVFoundation
import Foundation

extension StudioPCM {
    // Offline Audio Units keep time/pitch processing off the capture and playback graphs.
    func processTimePitch(_ node:WorkflowNode) throws -> StudioPCM {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let effect = AVAudioUnitTimePitch()
        let rate = node.kind == .stretch ? Float(node.number("Rate")) : 1
        let pitch = node.kind == .pitch ? Float(node.number("Semitones")*100) : 0
        guard (0.5...2).contains(rate), (-1200...1200).contains(pitch) else { throw Issue("Time / pitch") }
        let expected = Int(Double(count)/Double(rate))
        guard expected > 0,expected <= 300*48000,
              let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2),
              let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)),
              let data = input.floatChannelData else { throw Issue("Time stretch · 5 min") }
        input.frameLength = input.frameCapacity
        for c in 0...1 {
            channels[c].withUnsafeBufferPointer { data[c].update(from:$0.baseAddress!,count:count) }
        }
        effect.rate = rate
        effect.pitch = pitch
        engine.attach(player)
        engine.attach(effect)
        engine.connect(player,to:effect,format:format)
        engine.connect(effect,to:engine.mainMixerNode,format:format)
        try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:4096)
        defer { player.stop();engine.stop();engine.disableManualRenderingMode() }
        player.scheduleBuffer(input,completionHandler:nil)
        try engine.start()
        player.play()
        guard let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096),
              let samples = buffer.floatChannelData else { throw Issue("Audio Unit") }
        var output = StudioPCM()
        var skip = Int(effect.auAudioUnit.latency*48000)
        var retries = 0
        while output.count < expected {
            try Task.checkCancellation()
            let frames = AVAudioFrameCount(min(4096,expected-output.count+skip))
            let state = try engine.renderOffline(frames,to:buffer)
            if state == .cannotDoInCurrentContext && retries < 8 { retries += 1;continue }
            guard state == .success,buffer.frameLength > 0 else { throw Issue("Audio Unit · render") }
            retries = 0
            let n = Int(buffer.frameLength)
            let offset = min(n,skip)
            skip -= offset
            for c in 0...1 {
                output.channels[c].append(contentsOf:UnsafeBufferPointer(start:samples[c]+offset,count:n-offset))
            }
        }
        return output
    }

    // Three complementary bands. Controls are dB offsets, zero across all bands is unity.
    static func equalize(_ x:inout [Float],_ node:WorkflowNode) {
        let low = pow(Float(10),Float(node.number("Bass"))/20)
        let mid = pow(Float(10),Float(node.number("Mid"))/20)
        let high = pow(Float(10),Float(node.number("Treble"))/20)
        let a = Float(1-exp(-2*Double.pi*200/48000))
        let b = Float(1-exp(-2*Double.pi*4000/48000))
        var bass:Float = 0
        var body:Float = 0
        for i in x.indices {
            bass += a*(x[i]-bass)
            body += b*(x[i]-body)
            x[i] = low*bass+mid*(body-bass)+high*(x[i]-body)
        }
    }
}
extension StudioPCM {
    // Log-frequency Goertzel bins averaged across eight Hann-windowed excerpts.
    func spectrum() -> [Float] {
        let n = min(4096,count)
        guard n > 1 else { return [] }
        let window = (0..<n).map { 0.5-0.5*cos(2*Double.pi*Double($0)/Double(n-1)) }
        var energy = [Double](repeating:0,count:72)
        for frame in 0..<8 {
            let offset = (count-n)*frame/7
            for bin in energy.indices {
                let frequency = 40*pow(400,Double(bin)/71)
                let factor = 2*cos(2*Double.pi*frequency/48000)
                var a = 0.0,b = 0.0
                for i in 0..<n {
                    let value = Double(channels[0][i+offset]+channels[1][i+offset])*0.5
                    let next = value*window[i]+factor*a-b
                    b = a
                    a = next
                }
                energy[bin] += max(0,a*a+b*b-factor*a*b)
            }
        }
        let peak = max(1e-12,energy.max() ?? 0)
        return energy.map { Float(max(0,1+log10(max(1e-12,$0/peak))/7)) }
    }
}
