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
                link(3,language.text("Home"),"house")
                link(1,audio.selectedProfile ?? language.text("Voices"),"voice")
                link(4,language.text("More"),"grid")
                if !audio.takes.isEmpty {
                    Text(language.text("Recent projects"))
                        .font(.system(size:row,weight:.medium))
                        .padding(.top,36).padding(.bottom,13)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(audio.takes,id:\.self) { clip in
                        let name = audio.displayName(clip,language:language)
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
            .padding(.horizontal,17).padding(.top,20).padding(.bottom,104)
        }
        .scrollIndicators(.hidden)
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
            Button(action:settings) {
                StudioMark(name:"gear",size:26)
                    .frame(width:50,height:50).contentShape(Circle())
                    .glassEffect(.regular.interactive(),in:Circle())
            }.accessibilityLabel(language.text("Settings"))
        }
        .buttonStyle(CapturePress()).frame(maxWidth:.infinity)
    }
}

struct StudioDock: View {
    let page: Int
    let language: Language
    let go: (Int) -> Void
    @AppStorage("StudioShortcut") private var shortcut = 5
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @GestureState private var dragX: CGFloat? = nil

    private var middle: ToolItem {
        ToolItem.all.first { $0.id == shortcut && $0.id != 3 } ?? ToolItem.all[1]
    }
    private var ids: [Int] { [3,middle.id,4] }
    private var current: Int { DockPosition.slot(page:page,shortcut:middle.id) }
    private var restingX: CGFloat { DockPosition.center(slot:current,rtl:language.arabic) }
    private var focus: Int {
        DockPosition.nearest(dragX ?? restingX,rtl:language.arabic)
    }
    private var snap: Animation? {
        reduced ? nil : .spring(duration:0.32,bounce:0.12)
    }

    private func commit(_ slot: Int) {
        let destination = ids[slot]
        if destination != page { go(destination) }
    }

    private func position(_ value: DragGesture.Value) -> CGFloat {
        // Keep the grab offset when lifting the lens from its resting position.
        let start = DockPosition.nearest(value.startLocation.x,rtl:language.arabic)
        let x = start == current ? restingX + value.translation.width : value.location.x
        return DockPosition.clamp(x)
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance:5)
            .updating($dragX) { value,x,transaction in
                transaction.animation = nil
                x = position(value)
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height),
                      (-28...80).contains(value.location.y) else { return }
                commit(DockPosition.nearest(position(value),rtl:language.arabic))
            }
    }

    @ViewBuilder private var lens: some View {
        let lifted = dragX != nil && !reduced
        let x = reduced ? DockPosition.center(slot:focus,rtl:language.arabic) : dragX ?? restingX
        Group {
            if solid {
                Capsule().fill(Color(uiColor:.systemGray4))
            } else {
                Color.clear.glassEffect(.clear.tint(Color.primary.opacity(lifted ? 0.025 : 0.095)),in:Capsule())
            }
        }
        .frame(width:lifted ? 77 : 66,height:lifted ? 50 : 44)
        .animation(snap,value:lifted)
        .position(x:x,y:26)
        .animation(dragX == nil ? snap : nil,value:x)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func tab(_ slot: Int) -> some View {
        let id = ids[slot]
        let selected = slot == focus
        return Button { commit(slot) } label: {
            Group {
                if id == 3 || id == 4 || id == 5 {
                    StudioMark(name:id == 3 ? "house" : id == 4 ? "grid" : "waveform",
                               size:23,filled:selected && id != 5)
                } else {
                    Image(systemName:middle.symbol).font(.system(size:21,weight:.medium))
                }
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .scaleEffect(selected && !reduced ? 1.07 : 1)
            .animation(reduced ? nil : .easeOut(duration:0.14),value:selected)
            .frame(width:DockPosition.stride,height:52).contentShape(Rectangle())
        }
        .buttonStyle(CapturePress())
        .accessibilityLabel(language.text(id == 3 ? "Home" : id == 4 ? "Tools" : middle.title))
        .accessibilityAddTraits(slot == current ? .isSelected : [])
    }

    var body: some View {
        // Physical coordinates for the drag. Only the button order is mirrored.
        ZStack {
            if solid { lens }
            HStack(spacing:0) { ForEach(0..<3,id:\.self) { tab($0) } }
                .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
            if !solid { lens }
        }
        .frame(width:DockPosition.width,height:52)
        .contentShape(Rectangle())
        .highPriorityGesture(slide)
        .environment(\.layoutDirection,.leftToRight)
        .onChange(of:focus) { _,_ in if dragX != nil { Touch.tap(0.32) } }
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
