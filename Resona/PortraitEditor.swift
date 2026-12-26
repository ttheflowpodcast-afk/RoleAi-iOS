import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PortraitDraft: Identifiable {
    let id = UUID()
    let name: String?
    let portrait: Portrait
}

struct PortraitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ObservedObject var audio: AudioStudio
    let draft: PortraitDraft
    let english: Bool
    @State private var title: String
    @State private var choice: Portrait
    @State private var picture: Data?
    @State private var draftImage: UIImage?
    @State private var reaction = 0
    @State private var picking = false
    @State private var loading = false
    @State private var failure: String?
    @FocusState private var focused: Bool

    init(audio: AudioStudio, draft: PortraitDraft, english: Bool) {
        self.audio = audio
        self.draft = draft
        self.english = english
        _title = State(initialValue:draft.name ?? "")
        _choice = State(initialValue:draft.portrait)
    }

    private func tr(_ ar: String,_ en: String) -> String { english ? en : ar }
    private var name: String { title.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var color: Color { picture == nil && choice.photo == nil ? choice.tint : .indigo }
    private var conflict: Bool { draft.name != name && audio.profiles[name] != nil }

    var body: some View {
        NavigationStack {
            VStack(spacing:12) {
                preview
                HStack(spacing:8) {
                    Button {
                        if let first = audio.selection.sorted(by:{ $0.path < $1.path }).first { audio.play(first) }
                    } label: {
                        let playing = audio.active.map { audio.selection.contains($0) } == true && !audio.paused
                        Image(systemName:playing ? "pause.fill" : "waveform").frame(width:26,height:30)
                    }.buttonStyle(.glass).accessibilityLabel(tr("سماع العينة أو إيقافها","Preview or pause sample"))
                    TextField(tr("اسم الشخصية","Voice name"),text:$title)
                        .focused($focused).font(.headline).multilineTextAlignment(.center)
                        .submitLabel(.done).onSubmit { focused = false }
                        .frame(maxWidth:210,minHeight:46).background(.thinMaterial,in:Capsule())
                }.padding(.horizontal)
                if conflict { Text(tr("الاسم مستخدم","Name already in use")).font(.footnote).foregroundStyle(.red) }
                if let failure { Text(failure).font(.footnote).foregroundStyle(.red) }
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Dot").font(.headline)
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:3),spacing:12) {
                            ForEach(16..<Portrait.count,id:\.self) { i in tile(Portrait(style:i)) }
                        }
                        Text(tr("أيقونات الصوت","Voice icons")).font(.headline)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:84),spacing:12)],spacing:12) {
                            ForEach(Portrait.characterCount..<16,id:\.self) { i in
                                tile(Portrait(style:i))
                            }
                        }
                        Text(tr("الشخصيات","Characters")).font(.headline).padding(.top,8)
                        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:3),spacing:12) {
                            ForEach(0..<Portrait.characterCount,id:\.self) { i in
                                tile(Portrait(style:i))
                            }
                            if draft.portrait.photo != nil { tile(draft.portrait) }
                            Button { focused = false; picking = true } label: {
                                VStack(spacing:6) {
                                    if loading { ProgressView() }
                                    else { Image(systemName:"photo.badge.plus").font(.title2) }
                                    Text(tr("صورة","Photo")).font(.caption)
                                }.frame(maxWidth:.infinity,minHeight:88)
                                 .background(.thinMaterial,in:RoundedRectangle(cornerRadius:22))
                            }.buttonStyle(CapturePress()).disabled(loading)
                        }
                        Text(tr("يمكنك اختيار صورة من تطبيق الملفات. تُحفظ نسخة مصغرة على الجهاز.",
                                "Pick a photo from Files. A thumbnail stays on this device."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }.padding(.horizontal,20).padding(.bottom,22)
                }.scrollDismissesKeyboard(.interactively)
            }
            .background {
                RadialGradient(colors:[color.opacity(0.18),.clear],center:.top,startRadius:0,endRadius:350)
                    .ignoresSafeArea()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button { dismiss() } label: { Image(systemName:"xmark") }
                        .accessibilityLabel(tr("إلغاء","Cancel"))
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button { save() } label: { Image(systemName:"checkmark") }
                        .buttonStyle(.glassProminent).tint(color).foregroundStyle(.black)
                        .disabled(loading || conflict || name.isEmpty || audio.selection.isEmpty)
                        .accessibilityLabel(tr("حفظ الشخصية","Save character"))
                }
            }
        }
        .onDisappear { if let active = audio.active, audio.selection.contains(active) { audio.stop() } }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.image]) { result in
            Task { @MainActor in
                switch result {
                case .success(let url): importPhoto(url)
                case .failure(let error): failure = error.localizedDescription
                }
            }
        }
    }

    private var preview: some View {
        let level = audio.active == nil || audio.paused ? 0 : (audio.levels.last ?? 0)
        return Button {
            reaction += 1
        } label: {
            VoiceDot(portrait:choice,animated:true,level:level,draft:draftImage,reaction:reaction)
                .frame(width:focused ? 84 : 164,height:focused ? 84 : 164)
        }.buttonStyle(CapturePress())
            .accessibilityLabel(tr("تحريك الشخصية","Animate character"))
            .disabled(picture != nil || choice.photo != nil || reduce)
            .sensoryFeedback(.impact(weight:.light),trigger:reaction)
            .id(picture == nil ? choice.style : -1)
            .shadow(color:color.opacity(0.22),radius:14,y:9)
            .transition(reduce ? .identity : .scale(scale:0.77).combined(with:.opacity))
            .animation(reduce ? nil : .smooth(duration:0.22),value:focused)
    }

    private func tile(_ portrait: Portrait) -> some View {
        let selected = picture == nil && choice == portrait
        return Button {
            focused = false
            withAnimation(reduce ? nil : .spring(duration:0.32,bounce:0.17)) {
                choice = portrait
                picture = nil
                draftImage = nil
                failure = nil
            }
        } label: {
            VoiceDot(portrait:portrait)
                .padding(10).frame(maxWidth:.infinity).aspectRatio(1,contentMode:.fit)
                .background(.thinMaterial,in:RoundedRectangle(cornerRadius:22))
                .overlay(RoundedRectangle(cornerRadius:22).stroke(selected ? color : .clear,lineWidth:2.5))
                .overlay(alignment:.bottomTrailing) {
                    if selected {
                        Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                            .foregroundStyle(.black,color).font(.title3).padding(6)
                    }
                }
        }.buttonStyle(CapturePress()).disabled(loading)
            .accessibilityLabel(portrait.title(english)).accessibilityAddTraits(selected ? .isSelected : [])
            .sensoryFeedback(.selection,trigger:selected) { _,current in current }
    }

    private func importPhoto(_ url: URL) {
        loading = true
        failure = nil
        Task {
            defer { loading = false }
            let data = await Task.detached(priority:.userInitiated) { () -> Data? in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                      size > 0, size <= 24*1024*1024,
                      let image = UIImage(contentsOfFile:url.path),
                      let small = image.preparingThumbnail(of:CGSize(width:480,height:480)) else { return nil }
                return small.jpegData(compressionQuality:0.88)
            }.value
            guard let data, let image = UIImage(data:data) else {
                failure = tr("اختر صورة صالحة حتى ٢٤ ميغابايت","Choose a valid image up to 24 MB")
                return
            }
            withAnimation(reduce ? nil : .smooth(duration:0.22)) {
                draftImage = image
                picture = data
            }
        }
    }

    private func save() {
        guard !name.isEmpty, !conflict, !audio.selection.isEmpty else { return }
        var portrait = choice
        do {
            if let picture { portrait.photo = try Portrait.store(picture) }
            if let previous = draft.name, previous != name {
                audio.profiles[previous] = nil
                audio.portraits[previous] = nil
            }
            audio.profiles[name] = audio.selection.map(\.lastPathComponent).sorted()
            audio.portraits[name] = portrait
            audio.persist()
            audio.choose(name)
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
