import SwiftUI

struct ToolGallery: View {
    let language: Language
    let go: (Int) -> Void
    let settings: () -> Void
    let models: () -> Void
    @AppStorage("StudioShortcut") private var shortcut = 5
    @AppStorage("HiddenToolMask") private var hidden = 0
    @State private var query = ""
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ScaledMetric(relativeTo:.title3) private var tileHeight: CGFloat = 126

    private var results: [ToolItem] {
        let all = Array(ToolItem.all.dropFirst()) + [
            ToolItem(id:8,title:"Models and processing",symbol:"cpu"),
            ToolItem(id:9,title:"Settings",symbol:"gearshape")
        ]
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return all.filter { item in
            if text.isEmpty { return hidden & (1 << item.id) == 0 }
            return language.text(item.title).localizedCaseInsensitiveContains(text)
                || item.title.localizedCaseInsensitiveContains(text)
        }
    }

    private func open(_ id:Int) {
        focused = false
        switch id {
        case 8: Touch.tap(); models()
        case 9: Touch.tap(); settings()
        default: go(id)
        }
    }

    private func pin(_ id:Int) {
        Touch.tap(0.8)
        withAnimation(reduced ? nil : .snappy(duration:0.24)) {
            shortcut = shortcut == id ? 5 : id
        }
    }

    @ViewBuilder private func cell(_ item: ToolItem) -> some View {
        let title = language.text(item.title)
        let pinned = shortcut == item.id
        let button = Button { open(item.id) } label: {
            VStack(alignment:.leading,spacing:14) {
                Text(title).font(.title3.weight(.medium))
                    .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                HStack {
                    ToolArtwork(id:item.id)
                    Spacer()
                    if pinned && item.id != 5 {
                        Image(systemName:"pin.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal,19).padding(.vertical,17)
            .frame(maxWidth:.infinity,minHeight:tileHeight,alignment:.topLeading)
            .background(Color(uiColor:scheme == .dark ? .secondarySystemGroupedBackground : .secondarySystemBackground),in:RoundedRectangle(cornerRadius:26))
            .contentShape(RoundedRectangle(cornerRadius:26))
        }.buttonStyle(CapturePress())
        if item.id < 8 {
            button.contextMenu {
                Button { pin(item.id) } label: {
                    Label(language.text(pinned && item.id != 5 ? "Unpin" : "Pin to tab bar"),
                          systemImage:pinned && item.id != 5 ? "pin.slash" : "pin")
                }.disabled(item.id == 5 && pinned)
                if hidden & (1 << item.id) == 0 {
                    Button(role:.destructive) {
                        Touch.tap(0.76)
                        withAnimation(reduced ? nil : .snappy(duration:0.28)) {
                            hidden |= 1 << item.id
                            if pinned { shortcut = 5 }
                        }
                    } label: { Label(language.text("Remove from tools"),systemImage:"minus.circle") }
                }
            }
            .accessibilityAction(named:Text(language.text(pinned ? "Unpin" : "Pin to tab bar"))) {
                pin(item.id)
            }
        } else { button }
    }

    var body: some View {
        let column = GridItem(.flexible(),spacing:14,alignment:.top)
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(language.text("Tools")).font(.largeTitle.weight(.semibold))
                if results.isEmpty {
                    ContentUnavailableView.search(text:query)
                } else {
                    LazyVGrid(columns:type.isAccessibilitySize ? [column] : [column,column],spacing:14) {
                        ForEach(results) { item in cell(item) }
                    }
                    if hidden != 0 {
                        Button(language.text("Restore tools")) {
                            Touch.tap()
                            withAnimation(reduced ? nil : .snappy(duration:0.28)) { hidden = 0 }
                        }.frame(maxWidth:.infinity,minHeight:44)
                    }
                    Text(language.text("Pin hint")).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity).multilineTextAlignment(.center)
                }
            }.padding(.horizontal,20).padding(.vertical,12)
        }.scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge:.bottom) {
            HStack(spacing:10) {
                StudioMark(name:"search",size:22)
                TextField(language.text("Search"),text:$query).focused($focused)
                    .submitLabel(.search).onSubmit { focused = false }
                    .autocorrectionDisabled().multilineTextAlignment(.leading)
                if !query.isEmpty || focused {
                    Button { query = ""; focused = false } label: {
                        Image(systemName:"xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                            .frame(width:44,height:44)
                    }.accessibilityLabel(language.text("Clear"))
                }
            }.padding(.horizontal,16).frame(minHeight:50)
                .glassEffect(.regular,in:Capsule()).padding(.horizontal,20).padding(.bottom,6)
        }
    }
}

/// Layered, vector system artwork. Each color pair remains legible on both
/// system backgrounds, without a second tile behind the symbol.
struct ToolArtwork: View {
    let id: Int
    var size: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    private var art: (String,Color,Color) {
        switch id {
        case 0: ("mic.circle.fill",.white,.red)
        case 1: ("person.2.fill",.cyan,.blue)
        case 2: ("folder.fill",.cyan,.blue)
        case 5: ("waveform.circle.fill",.white,.indigo)
        case 6: ("text.bubble.fill",.white,.green)
        case 7: ("photo.on.rectangle.angled",.cyan,.blue)
        case 8: ("cpu.fill",.orange,.yellow)
        default: ("slider.horizontal.3",.purple,.pink)
        }
    }

    var body: some View {
        let (symbol,a,b) = art
        Image(systemName:symbol)
            .symbolRenderingMode(.palette)
            .foregroundStyle(a.gradient,b.gradient)
            .saturation(0.40)
            .font(.system(size:size,weight:.medium))
            .frame(width:size*1.22,height:size)
            .shadow(color:b.opacity(scheme == .dark ? 0.16 : 0.1),radius:4,y:2)
            .accessibilityHidden(true)
    }
}
