import Foundation

// Native Core ML check. Use an original instrumental prompt and discard all output.
@main
struct ACECheck {
    static func main() async throws {
        let bits:[UInt16] = [0,1,0x3c00,0xc000,0x7bff]
        let wide = bits.withUnsafeBytes { ACETensors.expandHalf($0,count:bits.count) }
        guard wide == [0,Float(1)/16777216,1,-2,65504] else { throw Issue("FP16 conversion") }
        try await ACEPackage.install { print($0) }
        try render()
    }

    static func render() throws {
        let tokenizer = try ACETokenizer(ACEPackage.root.appendingPathComponent("text_encoder/tokenizer.json"))
        let darija = try tokenizer.encode("غنّي ليا بالدارجة المغربية",limit:64)
        guard darija == [134483,73771,14558,56794,124075,124476,125573,125168,53479,81778,125600,151643] else {
            throw Issue("Darija tokenizer mismatch")
        }
        let ace = ACEStep()
        #if arch(arm64)
        let mode = "CPU + ANE"
        #else
        let mode = "CPU"
        #endif
        var lyrics = WorkflowNode(.lyrics)
        lyrics.values["Lyrics"] = "[Instrumental]"
        var details = WorkflowNode(.details)
        details.values["Duration"] = "6"
        let condition = try ace.condition("Gentle instrumental with soft piano and brushed percussion",
                                          lyrics,details,nil,mode:mode,edit:false) { print($0) }
        var events = [String]()
        let repeated = try ace.condition("Gentle instrumental with soft piano and brushed percussion",
                                         lyrics,details,nil,mode:mode,edit:false) { events.append($0) }
        guard repeated.states == condition.states,
              events.contains(where:{ $0.hasPrefix("Qwen3 · Cached") }),
              events.contains(where:{ $0.hasPrefix("Lyrics · Cached") }) else { throw Issue("Encoding reuse") }
        print("Repeated conditioning matched exactly")
        var schedule = WorkflowNode(.schedule)
        schedule.values["Steps"] = "8"
        guard ACEStep.streamsDiT(mode) else { throw Issue("Expected streamed sampler") }
        print("Starting streamed DiT")
        var layers = 0
        let latent = try ace.sample(condition,seed:729,schedule:schedule,node:WorkflowNode(.sample),
                                    source:nil,mode:mode,layerProgress:{ step,total,layer in
            precondition(total == 8 && step == layers/24+1 && layer == layers%24+1)
            layers += 1
        }) { print("Step",$0,$1) }
        guard layers == 192,latent.frames == 150 else { throw Issue("Incomplete DiT solve") }
        print("Decoding VAE")
        let pcm = try ace.decode(latent,mode:mode)
        guard pcm.count == 288000, pcm.peaks().max() ?? 0 > 0.0001 else { throw Issue("Silent or truncated result") }
        for channel in pcm.channels {
            let peak = channel.reduce(Float(0)) { max($0,abs($1)) }
            guard channel.count == 288000, channel.allSatisfy(\.isFinite),
                  peak > 0.0001, peak < 0.892 else { throw Issue("Invalid stereo output") }
            print("Channel peak",peak)
        }
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
        defer { try? FileManager.default.removeItem(at:url) }
        try pcm.save(url)
        let decoded = try StudioPCM.read(url)
        guard decoded.count == pcm.count else { throw Issue("WAV round trip failed") }
        for c in 0...1 {
            let error = zip(pcm.channels[c],decoded.channels[c]).reduce(Float(0)) {
                max($0,abs($1.0-$1.1))
            }
            guard error < 0.00001 else { throw Issue("24-bit WAV sample mismatch") }
            print("WAV maximum sample error",error)
        }
        print("ACE-Step SFT decoded",decoded.count,"stereo frames at 48 kHz")
        let reference = try ace.encodeAudio(decoded,mode:mode,seconds:6)
        guard reference.frames == 150 else { throw Issue("VAE encoder length") }
        print("VAE re-encode passed")
        ace.unload()
        let guided = try ace.condition("Gentle instrumental with soft piano and brushed percussion",
                                       lyrics,details,url,mode:mode,edit:false) { print($0) }
        let timbre = (try tokenizer.encode("# Languages\nen\n\n# Lyric\n[Instrumental]",limit:767).count+1)*2048
        guard guided.states.count == condition.states.count,
              !guided.states[timbre..<(timbre+2048)].elementsEqual(condition.states[timbre..<(timbre+2048)])
        else { throw Issue("Reference audio did not change timbre conditioning") }
        print("Generated reference reached the SFT timbre encoder")
    }
}
