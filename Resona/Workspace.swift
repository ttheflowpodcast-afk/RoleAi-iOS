import SwiftUI
import Combine
import AVFoundation

extension AudioStudio {
    func displayName(_ url:URL,language:Language) -> String {
        if let name = names[url.lastPathComponent] { return name }
        let stem = url.deletingPathExtension().lastPathComponent
        guard stem.hasPrefix("Take-") || stem.hasPrefix("Ref-") else { return stem }
        let label = language.text(stem.hasPrefix("Take-") ? "Recording" : "Sample")
        if let date = info[url]?.created {
            let format = Date.FormatStyle(date:.abbreviated,time:.standard,locale:Locale(identifier:language.rawValue))
            return label + " · " + date.formatted(format)
        }
        return label + " · " + String(stem.suffix(6))
    }
}

struct ToolItem: Identifiable {
    let id: Int
    let title: String
    let symbol: String
    static let all = [
        Self(id:3,title:"Home",symbol:"house"),
        Self(id:5,title:"Voice conversion",symbol:"arrow.left.arrow.right"),
        Self(id:0,title:"Studio",symbol:"waveform"),
        Self(id:1,title:"Voices",symbol:"person.2"),
        Self(id:2,title:"Recordings",symbol:"mic"),
        Self(id:6,title:"Text to speech",symbol:"text.bubble"),
        Self(id:7,title:"Images",symbol:"photo")
    ]
}

struct SidePanel: View {
    let language: Language
    let page: Int
    @ObservedObject var audio: AudioStudio
    let progress: CGFloat
    let go: (Int) -> Void
    let select: (URL) -> Void
    let settings: () -> Void
    let rename: (URL) -> Void
    let remove: (URL) -> Void
    @State private var searching = false
    @State private var filter = ""
    @FocusState private var focus: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo:.title2) private var headline: CGFloat = 24
    @ScaledMetric(relativeTo:.body) private var row: CGFloat = 18

    private func link(_ id:Int, _ label:String, _ mark:String) -> some View {
        Button { go(id) } label: {
            HStack(spacing:18) {
                StudioMark(name:mark,size:min(38,headline*1.1))
                Text(label).font(.system(size:headline,weight:.medium))
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth:.infinity,minHeight:61,alignment:.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CapturePress())
        .accessibilityAddTraits(page == id ? .isSelected : [])
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                if searching {
                    TextField(language.text("Search"),text:$filter)
                        .padding(14).background(.thinMaterial,in:Capsule()).focused($focus)
                        .padding(.vertical,9)
                    ForEach(ToolItem.all) { item in
                        let name = language.text(item.title)
                        if filter.isEmpty || name.localizedCaseInsensitiveContains(filter) {
                            Button { go(item.id) } label: {
                                Label(name,systemImage:item.symbol).font(.headline)
                                    .frame(maxWidth:.infinity,minHeight:50,alignment:.leading)
                            }.buttonStyle(CapturePress())
                        }
                    }
                } else {
                    link(3,language.text("Home"),"house")
                    link(1,audio.selectedProfile ?? language.text("Voices"),"voice")
                    link(4,language.text("More"),"grid")
                }
                if !audio.takes.isEmpty {
                    Text(language.text("Recent projects"))
                        .font(.system(size:row,weight:.medium))
                        .padding(.top,36).padding(.bottom,13)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(audio.takes,id:\.self) { clip in
                        let name = audio.displayName(clip,language:language)
                        if filter.isEmpty || name.localizedCaseInsensitiveContains(filter) {
                            Button { select(clip) } label: {
                                Text(name).font(.system(size:row)).lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(CapturePress())
                            .contextMenu {
                                Button { rename(clip) } label: { Label(language.text("Rename"),systemImage:"pencil") }
                                ShareLink(item:clip)
                                Button(role:.destructive) { remove(clip) } label: {
                                    Label(language.text("Delete"),systemImage:"trash")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal,17).padding(.top,20).padding(.bottom,104)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .mask(LinearGradient(stops:[.init(color:.black,location:0),.init(color:.black,location:0.88),
                                    .init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
        // Offset in physical coordinates. Restore the locale for the actual content.
        .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
        .offset(x:reduced ? 0 : (language.arabic ? 1 : -1)*(1-progress)*244)
        .environment(\.layoutDirection,.leftToRight)
        .opacity(min(1,max(0,(progress-0.22)*1.8)))
        .overlay(alignment:.bottom) { actions.opacity(progress*progress) }
    }

    private var actions: some View {
        HStack(spacing:8) {
            Button { go(0) } label: {
                Label(language.text("New"),systemImage:"square.and.pencil")
                    .font(.system(size:min(row+1,23),weight:.semibold))
                    .lineLimit(1).minimumScaleFactor(0.74)
                    .padding(.horizontal,18).frame(minHeight:48)
                    .foregroundStyle(scheme == .dark ? Color.black : .white)
                    .background(scheme == .dark ? Color.white : .black,in:Capsule())
            }
            Spacer(minLength:0)
            HStack(spacing:4) {
                Button {
                    searching.toggle()
                    filter = ""
                    focus = searching
                    Touch.tap()
                } label: {
                    Group {
                        if searching { Image(systemName:"xmark").font(.title3) }
                        else { StudioMark(name:"search") }
                    }.frame(width:48,height:48).contentShape(Circle())
                }.accessibilityLabel(language.text(searching ? "Cancel" : "Search"))
                Button(action:settings) {
                    StudioMark(name:"gear",size:26).frame(width:48,height:48).contentShape(Circle())
                }.accessibilityLabel(language.text("Settings"))
            }.padding(.horizontal,4).glassEffect(.regular,in:Capsule())
        }
        .buttonStyle(CapturePress()).frame(maxWidth:.infinity)
    }
}

struct StudioDock: View {
    let page:Int
    let language:Language
    let go:(Int)->Void
    @AppStorage("StudioShortcut") private var shortcut = 5
    @Namespace private var dock
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var middle: ToolItem {
        ToolItem.all.first { $0.id == shortcut && $0.id != 3 } ?? ToolItem.all[1]
    }

    var body: some View {
        HStack(spacing:8) {
            ForEach([3,middle.id,4],id:\.self) { id in
                let selected = page == id || (id == 4 && ![3,middle.id,4].contains(page))
                Button { go(id) } label: {
                    ZStack {
                        if selected {
                            Capsule().fill(.primary.opacity(0.13)).matchedGeometryEffect(id:"active",in:dock)
                        }
                        if id == 3 || id == 4 || id == 5 {
                            StudioMark(name:id == 3 ? "house" : id == 4 ? "grid" : "waveform",
                                       size:23,filled:selected && id != 5)
                        } else {
                            Image(systemName:middle.symbol).font(.system(size:21,weight:.medium))
                        }
                    }.foregroundStyle(selected ? .primary : .secondary)
                        .frame(width:66,height:44).contentShape(Capsule())
                }.buttonStyle(CapturePress())
                    .accessibilityLabel(language.text(id == 3 ? "Home" : id == 4 ? "Tools" : middle.title))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.animation(reduced ? nil : .spring(duration:0.32,bounce:0.13),value:page)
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
