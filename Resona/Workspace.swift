import SwiftUI
import Combine
import AVFoundation

struct ToolItem: Identifiable {
    let id: Int
    let title: String
    let symbol: String
    static let all = [
        Self(id:3,title:"Home",symbol:"house"),
        Self(id:5,title:"Voice conversion",symbol:"arrow.left.arrow.right"),
        Self(id:0,title:"Studio",symbol:"waveform"),
        Self(id:1,title:"Voices",symbol:"person.2"),
        Self(id:2,title:"Recordings",symbol:"waveform.and.mic"),
        Self(id:6,title:"Text to speech",symbol:"text.bubble"),
        Self(id:7,title:"Images",symbol:"photo.on.rectangle.angled")
    ]
}

struct SidePanel: View {
    let language: Language
    let page: Int
    let audio: AudioStudio
    let go: (Int) -> Void
    let select: (URL) -> Void
    let settings: () -> Void
    @State private var searching = false
    @State private var filter = ""
    @FocusState private var focus: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing:10) {
            if searching {
                TextField(language.text("Search"),text:$filter)
                    .padding(14).background(.thinMaterial,in:Capsule()).focused($focus)
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:4) {
                    ForEach(ToolItem.all) { item in
                        let name = language.text(item.title)
                        if filter.isEmpty || name.localizedCaseInsensitiveContains(filter) {
                            Button { go(item.id) } label: {
                                Label(name,systemImage:item.symbol)
                                    .font(.title3.weight(.semibold))
                                    .frame(maxWidth:.infinity,alignment:.leading)
                                    .padding(.vertical,14).padding(.horizontal,14)
                                    .background(.primary.opacity(page == item.id ? 0.105 : 0),in:RoundedRectangle(cornerRadius:20))
                            }.buttonStyle(CapturePress())
                        }
                    }
                    if !audio.takes.isEmpty {
                        Text(language.text("Recent projects")).font(.subheadline).foregroundStyle(.secondary)
                            .padding(.top,26).padding(.horizontal,14)
                        ForEach(audio.takes.prefix(searching ? audio.takes.count : 6),id:\.self) { clip in
                            let title = audio.names[clip.lastPathComponent] ?? clip.deletingPathExtension().lastPathComponent
                            if filter.isEmpty || title.localizedCaseInsensitiveContains(filter) {
                                Button { select(clip) } label: {
                                    Text(title).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                        .padding(.horizontal,14).frame(minHeight:44)
                                }.buttonStyle(CapturePress())
                            }
                        }
                    }
                }
            }.scrollIndicators(.hidden)
            HStack {
                Button { go(0) } label: {
                    Label(language.text("New"),systemImage:"square.and.pencil")
                        .font(.headline).padding(.horizontal,16).frame(minHeight:50)
                }.foregroundStyle(scheme == .dark ? .black : .white)
                 .background(scheme == .dark ? Color.white : .black,in:Capsule())
                Spacer()
                HStack {
                    Button {
                        searching.toggle()
                        filter = ""
                        focus = searching
                        Touch.tap()
                    } label: { Image(systemName:"magnifyingglass").frame(width:43,height:46) }
                        .accessibilityLabel(language.text("Search"))
                    Button(action:settings) { Image(systemName:"gearshape").frame(width:43,height:46) }
                        .accessibilityLabel(language.text("Settings"))
                }.font(.title3).padding(.horizontal,6).glassEffect(.regular,in:Capsule())
            }.buttonStyle(CapturePress())
        }.padding(.horizontal,14).padding(.top,14).padding(.bottom,6)
    }
}

struct StudioDock: View {
    let page:Int
    let language:Language
    let go:(Int)->Void
    @Namespace private var dock
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        HStack(spacing:8) {
            ForEach([3,5,4],id:\.self) { id in
                let selected = page == id || (id == 5 && page == 0) || (id == 4 && ![0,3,4,5].contains(page))
                Button { go(id) } label: {
                    Image(systemName:id == 3 ? "house" : id == 5 ? "waveform" : "square.grid.2x2")
                        .font(.system(size:21,weight:.medium))
                        .foregroundStyle(selected ? .primary : .secondary)
                        .frame(width:72,height:48)
                        .background {
                            if selected {
                                Capsule().fill(.primary.opacity(0.13)).matchedGeometryEffect(id:"active",in:dock)
                            }
                        }
                }.buttonStyle(CapturePress())
                    .accessibilityLabel(language.text(id == 3 ? "Home" : id == 5 ? "Voice conversion" : "Tools"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.animation(reduced ? nil : .spring(duration:0.35,bounce:0.19),value:page)
    }
}

@MainActor
final class SpeechPreview: ObservableObject {
    private let synth = AVSpeechSynthesizer()
    private var cleanup: Task<Void,Never>?
    func say(_ text:String, language:Language) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback,mode:.spokenAudio)
        try session.setActive(true)
        let phrase = AVSpeechUtterance(string:text)
        phrase.voice = AVSpeechSynthesisVoice(language:language.rawValue)
        synth.speak(phrase)
        cleanup = Task { [weak self] in
            do {
                repeat { try await Task.sleep(for:.milliseconds(250)) }
                while self?.synth.isSpeaking == true
                self?.stop()
            } catch {}
        }
    }
    func stop() {
        if cleanup != nil {
            cleanup?.cancel()
            cleanup = nil
            if synth.isSpeaking { synth.stopSpeaking(at:.immediate) }
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        }
    }
}
