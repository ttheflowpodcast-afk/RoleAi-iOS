import SwiftUI

struct CaptureControl: View {
    @ObservedObject var audio: AudioStudio
    let language: Language
    let live: Bool
    let label: String
    let review: URL?
    let action: () -> Void
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var surface

    private var active: Bool { audio.recording || audio.live || audio.preparingLive }

    private var saved: URL? {
        if !active, !live, let review, audio.takes.contains(review) { return review }
        return nil
    }

    private func reviewContent(_ url:URL) -> some View {
        VStack(spacing:10) {
            HStack {
                Label(language.text("Recording saved"),systemImage:"checkmark.circle.fill")
                    .font(.headline).symbolRenderingMode(.multicolor)
                Spacer()
                ShareLink(item:url) { Image(systemName:"square.and.arrow.up").frame(width:44,height:44) }
                Button(action:dismiss) {
                    Image(systemName:"xmark").frame(width:44,height:44)
                }.accessibilityLabel(language.text("Done"))
            }
            ClipPlayer(audio:audio,url:url,language:language)
        }
        .padding(.horizontal,18).padding(.bottom,16)
    }

    var body: some View {
        VStack(spacing:14) {
            ZStack {
                if let url = saved {
                    reviewContent(url)
                        .background {
                            RoundedRectangle(cornerRadius:32,style:.continuous)
                                .fill(Color(uiColor:.secondarySystemBackground))
                                .glassEffect(.regular,in:RoundedRectangle(cornerRadius:32))
                                .matchedGeometryEffect(id:"prism",in:surface)
                        }
                        .transition(.opacity)
                } else {
                    Button(action:action) {
                        Prism(active:active,live:live,levels:audio.levels)
                            .matchedGeometryEffect(id:"prism",in:surface)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(CapturePress())
                    .accessibilityLabel(label)
                    .accessibilityValue(active ? String(format:"%.0f dB",60*(audio.levels.last ?? 0)-60) : "")
                    .disabled(audio.busy && !active)
                    .transition(.opacity)
                }
            }
            .frame(maxWidth:.infinity,minHeight:144)
            .animation(reduced ? nil : .spring(duration:0.39,bounce:0.12),value:saved)
            if saved != nil {
                Button(action:action) {
                    Label(language.text("Record now"),systemImage:"mic.fill")
                        .font(.headline).padding(.horizontal,9).frame(minHeight:34)
                }.buttonStyle(.glass)
            } else {
                Button(action:action) {
                    Label(label,systemImage:active ? "stop.fill" : live ? "waveform" : "mic.fill")
                        .font(.headline.weight(.medium)).frame(minHeight:48).contentShape(Rectangle())
                }.buttonStyle(CapturePress()).disabled(audio.busy && !active)
            }
        }
    }
}
