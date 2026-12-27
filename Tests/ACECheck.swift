import Foundation

// Opt-in Apple Silicon check. Use an original instrumental prompt and discard all output.
@main
struct ACECheck {
    static func main() async throws {
        try await ACEPackage.install { print($0) }
        try render()
    }

    static func render() throws {
        let ace = ACEStep()
        let mode = "CPU + ANE"
        var lyrics = WorkflowNode(.lyrics)
        lyrics.values["Lyrics"] = "[Instrumental]"
        var details = WorkflowNode(.details)
        details.values["Duration"] = "6"
        let condition = try ace.condition("Gentle instrumental with soft piano and brushed percussion",
                                          lyrics,details,nil,mode:mode,edit:false) { print($0) }
        var schedule = WorkflowNode(.schedule)
        schedule.values["Steps"] = "8"
        let latent = try ace.sample(condition,seed:729,schedule:schedule,node:WorkflowNode(.sample),
                                    source:nil,mode:mode) { print("Step",$0,$1) }
        let pcm = try ace.decode(latent,mode:mode)
        guard pcm.count == 288000, pcm.peaks().max() ?? 0 > 0.0001 else { throw Issue("Silent or truncated result") }
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
        defer { try? FileManager.default.removeItem(at:url) }
        try pcm.save(url)
        let decoded = try StudioPCM.read(url)
        guard decoded.count == pcm.count else { throw Issue("WAV round trip failed") }
        print("ACE-Step SFT decoded",decoded.count,"stereo frames at 48 kHz")
        let reference = try ace.encodeAudio(decoded,mode:mode,seconds:6)
        guard reference.frames == 150 else { throw Issue("VAE encoder length") }
        print("VAE re-encode passed")
    }
}
