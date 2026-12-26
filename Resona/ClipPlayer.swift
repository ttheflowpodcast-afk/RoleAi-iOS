import SwiftUI
import AVFoundation
import Accelerate

// Playback may cover more than the inference window. Read an overview in
// bounded blocks instead of drawing a partial analysis across the whole file.
private struct PlaybackOverview: Sendable {
    var duration: Double
    var bars: [CGFloat]

    static func load(_ url:URL) async throws -> PlaybackOverview {
        let duration = try await AVURLAsset(url:url).load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw Issue("Audio duration unavailable") }
        let fallback = PlaybackOverview(duration:duration,bars:[])
        guard let file = try? AVAudioFile(forReading:url), file.length > 0,
              let block = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192)
        else { return fallback }
        let total = Int(file.length)
        var points = [CGFloat]()
        for index in 0..<108 {
            var remaining = ClipTimeline.bucket(index,count:108,total:total).count
            var peak: Float = 0
            while remaining > 0 {
                try Task.checkCancellation()
                let amount = AVAudioFrameCount(min(remaining,8192))
                do { try file.read(into:block,frameCount:amount) } catch { return fallback }
                guard block.frameLength > 0, let data = block.floatChannelData else { return fallback }
                for channel in 0..<Int(block.format.channelCount) {
                    var local: Float = 0
                    vDSP_maxmgv(data[channel],1,&local,vDSP_Length(block.frameLength))
                    peak = max(peak,local)
                }
                remaining -= Int(block.frameLength)
            }
            points.append(CGFloat(sqrt(min(1,peak))))
        }
        return PlaybackOverview(duration:duration,bars:points)
    }
}

struct ClipPlayer: View {
    @ObservedObject var audio: AudioStudio
    let url: URL
    let language: Language
    @State private var extra: PlaybackOverview?
    @GestureState private var scrub: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    private var current: Bool { audio.active == url && !audio.recording }
    private var running: Bool { current && !audio.paused }
    private var position: Double { scrub ?? (current ? audio.position : 0) }
    private var duration: Double { audio.info[url]?.duration ?? extra?.duration ?? 0 }
    private var color: Color { scheme == .dark ? .cyan : .blue }
    private var partial: Bool {
        guard let info = audio.info[url] else { return true }
        return info.duration > info.analyzedDuration + 0.25
    }
    private var bars: [CGFloat] { partial ? (extra?.bars ?? []) : (audio.info[url]?.bars ?? []) }

    private func seek(_ value: Double) {
        Touch.tap(0.35)
        audio.cue(url,at:value)
    }

    private func scrubGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance:10)
            .updating($scrub) { value, state, _ in
                let delta = value.translation
                guard ClipTimeline.isScrub(dx:delta.width,dy:delta.height) else { return }
                state = ClipTimeline.fraction(value.location.x,width:width)
            }
            .onEnded { value in
                let delta = value.translation
                guard ClipTimeline.isScrub(dx:delta.width,dy:delta.height) else { return }
                seek(ClipTimeline.fraction(value.location.x,width:width))
            }
    }

    private var wave: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment:.leading) {
                if bars.isEmpty {
                    Capsule().fill(.secondary.opacity(0.26)).frame(height:4)
                    Capsule().fill(color).frame(width:width*position,height:4)
                } else {
                    ClipWave(bars:bars,played:position,active:current || scrub != nil,accent:color)
                }
                if current || scrub != nil {
                    Capsule().fill(.primary).frame(width:scrub == nil ? 2 : 4,height:44)
                        .offset(x:max(0,(width-3)*position))
                }
            }
            .frame(width:width,height:48)
            .contentShape(Rectangle())
            .simultaneousGesture(scrubGesture(width:width))
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                seek(ClipTimeline.fraction(tap.location.x,width:width))
            })
        }
        .frame(height:48)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(language.text("Playback position"))
        .accessibilityValue(ClipTimeline.time(position*duration))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            seek(position + (direction == .increment ? 5 : -5)/duration)
        }
    }

    var body: some View {
        HStack(alignment:.top,spacing:9) {
            Button {
                Touch.tap()
                audio.play(url)
            } label: {
                Image(systemName:running ? "pause.fill" : "play.fill")
                    .font(.system(size:19,weight:.semibold))
                    .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                    .frame(width:48,height:48)
                    .foregroundStyle(scheme == .dark ? Color.black : .white)
                    .background(scheme == .dark ? Color.white : .black,in:Circle())
            }.buttonStyle(CapturePress()).accessibilityLabel(language.text(running ? "Pause" : "Play"))
            VStack(spacing:3) {
                wave
                HStack {
                    Text(ClipTimeline.time(position*duration))
                    Spacer()
                    Text(duration > 0 ? ClipTimeline.time(duration) : "–:––")
                }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            // Keep the time axis at the same width when a tap cues an idle player.
            Button { Touch.tap(); audio.stop() } label: {
                Image(systemName:"stop.fill").font(.system(size:16,weight:.medium))
                    .frame(width:44,height:48).contentShape(Rectangle())
            }.buttonStyle(CapturePress()).accessibilityLabel(language.text("Stop"))
                .disabled(!current).opacity(current ? 1 : 0.22)
        }
        // Audio time always increases to the right, including in an Arabic interface.
        .environment(\.layoutDirection,.leftToRight)
        .task(id:partial ? url : nil) {
            extra = nil
            guard partial else { return }
            let item = url
            let load = Task.detached(priority:.utility) { try await PlaybackOverview.load(item) }
            await withTaskCancellationHandler {
                let result = try? await load.value
                if !Task.isCancelled { extra = result }
            } onCancel: { load.cancel() }
        }
    }
}
