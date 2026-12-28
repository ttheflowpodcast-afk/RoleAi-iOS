import AVFoundation
import Foundation

struct StudioPCM {
    var channels:[[Float]] = [[],[]]
    var count:Int { channels[0].count }
    static func read(_ url:URL,referenceWindow:Bool = false) throws -> Self {
        let file = try AVAudioFile(forReading:url)
        let format = file.processingFormat
        let frames = referenceWindow ? min(file.length,Int64(30*format.sampleRate)) : file.length
        let plan = try AudioReadPlan(frames:frames,rate:format.sampleRate,reference:false)
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2),
              let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8192),
              let output = AVAudioPCMBuffer(pcmFormat:stereo,frameCapacity:8192),
              let converter = AVAudioConverter(from:format,to:stereo) else { throw Issue("PCM") }
        let source = ConverterSource(input,file:file,plan:plan)
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        if format.channelCount == 1 { converter.channelMap = [0,0] }
        var audio = Self()
        var empty = 0
        while true {
            try Task.checkCancellation()
            output.frameLength = 0
            var error:NSError?
            let status = converter.convert(to:output,error:&error) { source.supply($0,$1) }
            if let failure = source.failure { throw failure }
            if let error { throw error }
            guard status != .error,let ptr = output.floatChannelData,audio.count <= 301*48000 else { throw Issue("PCM") }
            for c in 0...1 {
                audio.channels[c].append(contentsOf:UnsafeBufferPointer(start:ptr[c],count:Int(output.frameLength)))
            }
            empty = output.frameLength > 0 ? 0 : empty+1
            if status == .endOfStream || empty == 3 { break }
        }
        try source.verify(audio.count/3)
        guard audio.count > 0,audio.channels.allSatisfy({ $0.allSatisfy(\.isFinite) }) else { throw Issue("PCM") }
        return audio
    }

    func save(_ url:URL,kind:StepKind = .wav) throws {
        var settings:[String:Any] = [AVSampleRateKey:48000,AVNumberOfChannelsKey:2]
        switch kind {
        case .aac: settings[AVFormatIDKey] = kAudioFormatMPEG4AAC; settings[AVEncoderBitRateKey] = 256000
        case .alac: settings[AVFormatIDKey] = kAudioFormatAppleLossless; settings[AVEncoderBitDepthHintKey] = 24
        default:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 24
            settings[AVLinearPCMIsFloatKey] = false
            settings[AVLinearPCMIsBigEndianKey] = false
        }
        let file = try AVAudioFile(forWriting:url,settings:settings)
        guard count > 0,count <= 301*48000,channels[1].count == count,
              let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192),
              let ptr = block.floatChannelData else { throw Issue("PCM · 5 min") }
        for start in stride(from:0,to:count,by:8192) {
            try Task.checkCancellation()
            let n = min(8192,count-start)
            block.frameLength = AVAudioFrameCount(n)
            for c in 0...1 {
                for j in 0..<n {
                    let v = channels[c][start+j]
                    guard v.isFinite else { throw Issue("PCM") }
                    ptr[c][j] = min(1,max(-1,v))
                }
            }
            try file.write(from:block)
        }
    }

    func peaks() -> [Float] {
        let stride = max(1,count/100)
        return Swift.stride(from:0,to:count,by:stride).map { start in
            channels[0][start..<min(start+stride,count)].reduce(Float(0)) { max($0,abs($1)) }
        }
    }

    mutating func apply(_ node:WorkflowNode,second:StudioPCM?) throws {
        if node.kind == .leftChannel || node.kind == .rightChannel {
            let side = channels[node.kind == .leftChannel ? 0 : 1]
            channels = [side,side]
            return
        }
        if node.kind == .stereo || node.kind == .audioMerge {
            guard let second else { throw Issue("B") }
            channels = try AudioRouting.combine(channels,second.channels,node:node)
            return
        }
        let mix = Float(node.number("Mix"))
        let threshold = pow(Float(10),Float(node.number("Threshold (dB)"))/20)
        var gain = pow(Float(10),Float(node.number("Gain (dB)"))/20)
        if node.kind == .normalize {
            let peak = channels.reduce(Float(0)) { p,x in max(p,x.reduce(Float(0)) { max($0,abs($1)) }) }
            gain = threshold/max(peak,0.000001)
        }
        if node.kind == .width {
            let width = Float(node.number("Width"))
            for i in 0..<count {
                let mid = (channels[0][i]+channels[1][i])*0.5
                let side = (channels[0][i]-channels[1][i])*0.5*width
                channels[0][i] = mid+side
                channels[1][i] = mid-side
            }
            return
        }
        for c in 0...1 {
            try Task.checkCancellation()
            var x = channels[c]
            switch node.kind {
            case .trim:
                let start = Int(node.number("Start")*48000)
                let end = node.number("End") > 0 ? min(x.count,Int(node.number("End")*48000)) : x.count
                guard start < end else { throw Issue("Trim range · نطاق القص") }
                x = Array(x[start..<end])
            case .mix,.join,.crossfade:
                guard let y = second?.channels[c] else { throw Issue("B") }
                if node.kind == .mix {
                    x += Array(repeating:0,count:max(0,y.count-x.count))
                    for i in x.indices { x[i] = x[i]*(1-mix)+(i<y.count ? y[i]*mix : 0) }
                } else {
                    let n = min(x.count,y.count,Int(node.number("Seconds")*48000))
                    for i in 0..<n {
                        let t = Float(i)/Float(n)
                        let index = x.count-n+i
                        x[index] = x[index]*(1-t)+y[i]*t
                    }
                    x.append(contentsOf:y.dropFirst(n))
                }
            case .gain,.normalize: for i in x.indices { x[i] *= gain }
            case .limiter: for i in x.indices { x[i] = min(threshold,max(-threshold,x[i])) }
            case .compressor:
                var envelope:Float = 0
                for i in x.indices {
                    let level = abs(x[i])
                    envelope += (level-envelope)*(level>envelope ? 0.01 : 0.0003)
                    if envelope > threshold { x[i] *= pow(threshold/envelope,0.75) }
                }
            case .delay,.reverb:
                let taps = node.kind == .delay ? [14400] : [1423+c*83,1777+c*97,1987+c*113,2137+c*131]
                var wet = [Float](repeating:0,count:x.count)
                for tap in taps where x.count > tap {
                    var ring = [Float](repeating:0,count:tap)
                    for i in x.indices {
                        let echo = ring[i%tap]
                        ring[i%tap] = x[i]+echo*(taps.count == 1 ? 0.35 : 0.72)
                        wet[i] += echo/Float(taps.count)
                    }
                }
                for i in x.indices { x[i] = (1-mix)*x[i]+mix*wet[i] }
            case .equalizer: Self.equalize(&x,node)
            case .lowPass:
                let alpha = Float(1-exp(-2*Double.pi*node.number("Hz")/48000))
                var last:Float = 0
                for i in x.indices { last += alpha*(x[i]-last); x[i] = last }
            default:throw Issue(node.kind.title)
            }
            channels[c] = x
        }
    }
}
