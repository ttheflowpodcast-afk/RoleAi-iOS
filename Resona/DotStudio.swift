import SwiftUI
import UIKit

struct DotStudio: View {
    let language: Language
    let openVoices: () -> Void
    @State private var tint = 0
    @State private var reaction = 0
    @State private var export: URL?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    private func t(_ key:String) -> String { language.text(key) }

    var body: some View {
        ScrollView {
            VStack(spacing:20) {
                Text(t("Images")).font(.largeTitle.bold()).frame(maxWidth:.infinity,alignment:.leading)
                Button { reaction += 1; Touch.tap(0.67) } label: {
                    VoiceDot(portrait:Portrait(style:16+tint),animated:true,reaction:reaction)
                        .frame(width:206,height:206)
                        .shadow(color:Portrait(style:16+tint).tint.opacity(0.21),radius:22,y:13)
                }.buttonStyle(CapturePress()).accessibilityLabel("Dot")
                LazyVGrid(columns:[GridItem(.adaptive(minimum:44),spacing:6)],spacing:8) {
                    ForEach(0..<6,id:\.self) { i in
                        Button {
                            Touch.tap(0.4)
                            withAnimation(reduce ? nil : .smooth(duration:0.2)) {
                                tint = i
                                reaction += 1
                            }
                        } label: {
                            Moss(variant:i).padding(4).frame(width:44,height:44)
                                .overlay(Circle().stroke(.primary.opacity(tint == i ? 1 : 0),lineWidth:1.5))
                        }.buttonStyle(CapturePress()).accessibilityLabel("Dot \(i+1)")
                            .accessibilityAddTraits(i == tint ? .isSelected : [])
                    }
                }
                if let export {
                    ShareLink(item:export) { Label(t("Share Dot"),systemImage:"square.and.arrow.up") }
                        .buttonStyle(.glass)
                } else if failed { Text(t("Export failed")).foregroundStyle(.red) }
                Divider()
                VStack(alignment:.leading,spacing:8) {
                    Label(t("Local image generation"),systemImage:"cpu").font(.headline)
                    Text(t("Image model not included. Customize a Dot or use a photo in Voices."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(t("Voices"),action:openVoices).buttonStyle(.glass)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(24)
        }.task(id:tint) {
            export = nil
            failed = false
            do {
                try await Task.sleep(for:.milliseconds(160))
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("Resona-Dot-\(tint+1).png")
                if !FileManager.default.fileExists(atPath:file.path) {
                    let render = ImageRenderer(content:Moss(variant:tint).frame(width:1024,height:1024))
                    guard let data = render.uiImage?.pngData() else { failed = true; return }
                    try await Task.detached(priority:.utility) { try data.write(to:file,options:.atomic) }.value
                }
                if !Task.isCancelled { export = file }
            } catch is CancellationError {} catch { failed = true }
        }.studioScrollFade()
    }
}
