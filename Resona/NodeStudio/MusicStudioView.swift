import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
final class StudioOrientation:NSObject,UIApplicationDelegate {
    static var editing = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        StudioActivity.register()
        DubDownloads.shared.restore()
        return true
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if identifier == DubDownloads.identifier {
            DubDownloads.shared.reconnect(completionHandler)
            return
        }
        guard identifier == ModelTransfers.identifier else { completionHandler(); return }
        ModelTransfers.shared.reconnect(completionHandler)
    }

    func application(_ application:UIApplication,supportedInterfaceOrientationsFor window:UIWindow?) -> UIInterfaceOrientationMask {
        Self.editing ? .allButUpsideDown : .portrait
    }
    static func music(_ enabled:Bool) {
        editing = enabled
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            let root = scene.keyWindow?.rootViewController
            root?.setNeedsUpdateOfSupportedInterfaceOrientations()
            root?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if !enabled { scene.requestGeometryUpdate(.iOS(interfaceOrientations:.portrait)) }
        }
    }
}

struct MusicStudioView:View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @Namespace private var space
    @State private var project:MusicProject
    @State private var confirmDownload = false
    @State private var removeModel = false

    private let onDialogue: ((DubProject) -> Void)?
    @State private var applying: DubProject?
    @State private var packs = false

    init(audio:AudioStudio,language:Language,dubbing:DubProject? = nil,onDialogue: ((DubProject) -> Void)? = nil) {
        self.onDialogue = onDialogue
        let initial = MusicProject(audio:audio,language:language,dubbing:dubbing)
        _project = State(initialValue:initial)
    }

    var body:some View {
        @Bindable var p = project
        ZStack {
            if p.advanced {
                NodeCanvasView(p:p,space:space)
                    .transition(reduced ? .opacity : .opacity.combined(with:.scale(scale:0.98)))
            } else {
                SimpleMusicView(p:p,space:space)
                    .transition(reduced ? .opacity : .opacity.combined(with:.scale(scale:0.98)))
            }
        }
        .safeAreaInset(edge:.top,spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:8) {
                    Button { dismiss() } label: { Image(systemName:"xmark").frame(width:44,height:44) }
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(p.t("Close"))
                        .disabled(p.busy || p.recording || p.importingAudio)
                    if let dubbing = p.dubbing {
                        VStack(spacing:2) {
                            Text("ComfyUI AI").font(.headline)
                            Text(p.projectTitle(dubbing)).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity)
                        Button { packs = true } label: { Image(systemName:"cpu").frame(width:44,height:44) }
                            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(p.t("AI models"))
                    } else { modeSelector }
                    workflowMenu
                }.padding(.horizontal,12).padding(.vertical,6)
                StudioMemoryMeter(arabic:p.language.arabic,active:p.busy || p.installing)
            }.studioBar(.top,grouped:true)
        }
        .safeAreaInset(edge:.bottom,spacing:0) {
            VStack(spacing:0) {
                if p.recording {
                    Button(role:.destructive) { p.audio.stop() } label: { Label(p.t("Stop"),systemImage:"stop.circle.fill") }
                        .frame(minHeight:44)
                }
                if p.busy {
                    Button { p.panel = .jobs } label: {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(p.detail).lineLimit(p.dubbing == nil ? 1 : 2).multilineTextAlignment(.leading).truncationMode(.middle)
                            Spacer()
                            if let date = p.started { Text(date,style:.timer).monospacedDigit().fixedSize() }
                            if !p.jobs.isEmpty { Text("+\(p.jobs.count)") }
                        }.font(.footnote).padding(.horizontal).frame(minHeight:44)
                    }.tint(.primary)
                }
                if p.dubbing != nil && !p.busy { dialogueActions }
                if let url = p.preview {
                    StudioPlayer(audio:p.audio,url:url,wave:p.wave,language:p.language,spectrum:p.spectrum)
                }
                controls.padding(.horizontal,12).padding(.vertical,6)
            }.studioBar(.bottom,grouped:true)
        }
        .scrollEdgeEffectStyle(.soft,for:.vertical)
        .background(Color(uiColor:.systemGroupedBackground))
        .onAppear { StudioOrientation.music(true);p.audio.releaseCache() }
        .onReceive(p.audio.$recording) { p.recording = $0 }
        .onReceive(p.audio.$busy) { p.importingAudio = $0 }
        .onReceive(p.audio.$takes) { p.acceptTake($0) }
        .onChange(of:phase) { _,value in if value != .active { p.save() } }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification)) { _ in
            p.memoryWarning()
        }
        .onDisappear {
            StudioOrientation.music(false)
            if p.dubbing == nil { DubWhisper.releaseMemory() }
            p.save()
            if p.busy { p.cancel("Studio closed") }
            if p.audio.active != nil { p.audio.stop() }
            Task { await p.worker.clear() }
        }
        .sheet(isPresented:$packs) {
            DubModelsView(language:p.language,source:p.dubbing?.source ?? "en-US",target:p.dubbing?.target ?? "ar-SA")
        }
        .confirmationDialog(p.language.arabic ? "اعتماد الجمل في مشروع الدبلجة؟" : "Apply these lines to the dubbing project?",
            isPresented:Binding(get:{ applying != nil },set:{ if !$0 { applying = nil } }),
            titleVisibility:.visible,presenting:applying) { value in
            Button(p.t("Review in project")) {
                onDialogue?(value)
                dismiss()
            }
        } message: { value in
            Text("\(value.cues.count) · \(value.source) → \(value.target) " + (p.language.arabic ?
                "ستبقى اقتراحات الكلمات للمراجعة. تغيير اللغة يعيد صوت النظام إلى الوضع التلقائي." :
                "Word suggestions stay pending. Changing language resets system voice choices."))
        }
        .sheet(item:$p.panel) { panel in
            StudioPanel(p:p,panel:panel)
                .presentationDetents([.medium,.large])
                .presentationDragIndicator(.visible)
        }
        .fileImporter(isPresented:$p.importing,allowedContentTypes:[.data]) { result in
            do { p.load(try result.get()) } catch { p.error = error.localizedDescription }
        }
        .confirmationDialog(p.t("Remove ACE-Step"),isPresented:$removeModel) {
            Button(p.t("Remove ACE-Step"),role:.destructive) {
                do {
                    try ACEPackage.access.acquire()
                    defer { ACEPackage.access.release() }
                    try FileManager.default.removeItem(at:ACEPackage.root)
                    p.ready = false
                    Task { await p.worker.resetModels() }
                } catch { p.error = error.localizedDescription }
            }
        }
        .confirmationDialog(p.t("Download ACE-Step?"),isPresented:$confirmDownload,titleVisibility:.visible) {
            Button(p.t("Download")+" · 7.47 GB") { p.install() }
        } message: { Text(p.t("Model details")) }
        .alert(p.studioTitle,isPresented:Binding(get:{p.error != nil && p.panel == nil},set:{ if !$0 { p.error = nil } })) {
            Button(p.t("Done")) { p.error = nil }
        } message: { Text(p.error ?? "") }
    }

    private var dialogueActions: some View {
        let p = project
        let valid = p.graph.nodes.filter { node in
            guard let result = p.transcripts[node.id], result.id == p.dubbing?.id, !result.cues.isEmpty else { return false }
            return ["Completed", "Cached", "Bypassed"].contains(p.states[node.id] ?? "")
        }
        let outputs = valid.filter { $0.kind.category == "Outputs" }
        let partial = outputs.isEmpty && p.states.values.contains("Failed")
        let final = partial ? Array(valid.suffix(1)) : outputs
        return ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:10) {
                Button(p.t("Templates"),systemImage:"square.grid.2x2") { p.panel = .templates }
                ForEach(final) { node in
                    if let file = p.subtitleFiles[node.id] {
                        ShareLink(item:file) {
                            Label(file.pathExtension.uppercased(),systemImage:"square.and.arrow.up")
                        }
                    }
                    if let result = p.transcripts[node.id] {
                        let action = partial ? (p.language.arabic ? "مراجعة النتيجة الجزئية" : "Review partial result") : p.t("Review in project")
                        Button(action+" · "+String(result.cues.count),systemImage:"checkmark.bubble") {
                            applying = result
                        }
                        Button(p.t("Transcript"),systemImage:"captions.bubble") { p.panel = .inspect(node.id) }
                    }
                }
            }.buttonStyle(.glass).controlSize(.regular).padding(.horizontal,12).frame(minHeight:48)
        }
    }

    private var modeSelector:some View {
        let p = project
        let rtl = p.language.arabic
        return GeometryReader { proxy in
            let track = LensTrack(count:2,stride:min(116,max(44,proxy.size.width/2)))
            LiquidSwitcher(track:track,current:p.advanced ? 1 : 0,rtl:rtl,
                           title:{ p.t($0 == 0 ? "Simple" : "Node Studio") },
                           select:{ slot in
                let advanced = slot == 1
                guard advanced != p.advanced else { return }
                Touch.tap(0.48)
                withAnimation(reduced ? nil : .snappy(duration:0.28)) {
                    p.pending = nil
                    p.cursor = nil
                    p.advanced = advanced
                }
            }) { slot,_ in
                let title = p.t(slot == 0 ? "Simple" : "Nodes")
                let symbol = slot == 0 ? "music.note" : "point.3.connected.trianglepath.dotted"
                return ViewThatFits(in:.horizontal) {
                    Label(title,systemImage:symbol).fixedSize()
                    Text(title).fixedSize()
                    Image(systemName:symbol).imageScale(.medium)
                }
                .font(.subheadline.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal,6)
                .environment(\.layoutDirection,rtl ? .rightToLeft : .leftToRight)
            }
            .frame(maxWidth:.infinity)
        }
        .frame(height:48)
    }

    private var workflowMenu:some View {
        let p = project
        return Menu {
            Button(p.t("ComfyUI Studio"),systemImage:"point.3.connected.trianglepath.dotted") { p.panel = .comfy }.disabled(p.busy)
            Button(p.t("Render cache"),systemImage:"internaldrive") { p.panel = .cache }.disabled(p.busy)
            Button(p.t("Templates"),systemImage:"square.grid.2x2") { p.panel = .templates }.disabled(p.busy)
            Button(p.t("Workflows"),systemImage:"folder") { p.save();p.refresh();p.panel = .files }.disabled(p.busy)
            Button(p.t("Import workflow"),systemImage:"square.and.arrow.down") { p.importing = true }.disabled(p.busy)
            Button(p.t("Execution log"),systemImage:"list.bullet.rectangle") { p.panel = .jobs }
            if p.ready && p.dubbing == nil {
                Button(p.t("Remove ACE-Step"),systemImage:"trash",role:.destructive) { removeModel = true }
                    .disabled(p.busy)
            }
            Button(p.t("Nodes"),systemImage:"point.3.connected.trianglepath.dotted") { p.panel = .list }
            if p.advanced {
                Section {
                    Button(p.t("Layout"),systemImage:"rectangle.3.group") { p.snapshot();p.graph.layout();p.focus() }
                    Button(p.t("Grid"),systemImage:p.graph.grid ? "checkmark":"grid") { p.graph.grid.toggle();p.scheduleSave() }
                    Button(p.t("Minimap"),systemImage:p.graph.map ? "checkmark":"map") { p.graph.map.toggle();p.scheduleSave() }
                    Button(p.t("Select multiple"),systemImage:p.multi ? "checkmark":"checkmark.circle") { p.multi.toggle() }
                    Button(p.t("Paste"),systemImage:"doc.on.clipboard") { p.paste() }.disabled(p.clipboard == nil)
                    Button(p.t("Bookmark"),systemImage:"bookmark") { p.snapshot();p.graph.bookmarks.append(p.graph.camera) }
                        .disabled(p.graph.bookmarks.count>=128)
                    ForEach(p.graph.bookmarks.indices,id:\.self) { i in
                        Button(p.t("Region")+" \(i+1)") { p.graph.camera = p.graph.bookmarks[i];p.scheduleSave() }
                    }
                }
            }
            if !p.ready && p.dubbing == nil {
                Button(p.t("Download")+" ACE-Step",systemImage:"arrow.down.circle") { confirmDownload = true }.disabled(p.busy)
            }
        } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
            .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(p.t("Workflows"))
    }

    private var controls:some View {
        let p = project
        let needs = !p.ready && p.graph.nodes.contains { $0.kind == .model }
        return GlassEffectContainer(spacing:8) {
            HStack(spacing:8) {
                if p.advanced {
                    HStack(spacing:0) {
                        control("plus","Add node") { p.panel = .library }
                        control("arrow.uturn.backward","Undo") { p.undo() }.disabled(p.history.isEmpty)
                        control("arrow.uturn.forward","Redo") { p.undo(true) }.disabled(p.future.isEmpty)
                        control("viewfinder","Fit") { withAnimation(reduced ? nil : .snappy(duration:0.28)) { p.focus(p.selected) } }
                    }.glassEffect()
                } else {
                    Button { p.panel = .templates } label: {
                        Image(systemName:"square.grid.2x2").frame(width:44,height:44)
                    }.buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(p.t("Templates"))
                }
                if p.busy {
                    Button(role:.destructive) { p.cancel() } label: {
                        Image(systemName:"stop.fill").frame(width:44,height:44)
                    }.disabled(p.stopping)
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel(p.t("Stop"))
                }
                Button {
                    if needs { confirmDownload = true } else { Touch.tap();p.enqueue() }
                } label: {
                    let title = needs ? p.t("Download")+" ACE-Step" : p.t(p.busy ? "Queue" : p.advanced ? "Run" : "Generate")
                    ViewThatFits(in:.horizontal) {
                        Label(title,systemImage:needs ? "arrow.down.circle" : "play.fill").fixedSize()
                        Image(systemName:needs ? "arrow.down.circle" : "play.fill").accessibilityLabel(title)
                    }.frame(minWidth:36,maxWidth:.infinity,minHeight:44)
                }.buttonStyle(.glassProminent).tint(.teal).disabled(p.stopping || p.installing || p.recording || p.importingAudio)
                    .glassEffectID("run",in:space)
            }
        }
    }
    private func control(_ icon:String,_ title:String,_ action:@escaping ()->Void) -> some View {
        Button(action:action) { Image(systemName:icon).frame(width:44,height:44) }
            .buttonStyle(.plain).accessibilityLabel(project.t(title))
    }
}

struct StudioPlayer:View {
    @ObservedObject var audio:AudioStudio
    let url:URL
    let wave:[Float]
    let language:Language
    var spectrum = false
    var body:some View {
        let playing = audio.active == url && !audio.paused
        HStack {
            Button { audio.play(url) } label: {
                Image(systemName:playing ? "pause.fill":"play.fill").frame(width:44,height:44)
            }.accessibilityLabel(language.text(playing ? "Pause":"Play"))
            if wave.isEmpty { Text(url.pathExtension.uppercased()).font(.caption); Spacer() }
            else {
                GeometryReader { proxy in
                Canvas { ctx,size in
                    let step = size.width/CGFloat(wave.count)
                    for (i,x) in wave.enumerated() {
                        let h = max(2,CGFloat(x)*size.height)
                        let rect = CGRect(x:CGFloat(i)*step,y:spectrum ? size.height-h:(size.height-h)/2,width:max(1,step*0.67),height:h)
                        let played = !spectrum && audio.active == url && Double(i)/Double(wave.count)<audio.position
                        ctx.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(played ? .teal:.secondary))
                    }
                }.contentShape(Rectangle())
                    .onTapGesture { point in
                        if !spectrum { audio.cue(url,at:point.x/max(1,proxy.size.width)) }
                    }
                }.frame(height:38).environment(\.layoutDirection,.leftToRight)
            }
            if !audio.takes.contains(url) {
                Button { audio.add([url],reference:false) } label: {
                    Image(systemName:"square.and.arrow.down").frame(width:44,height:44)
                }.accessibilityLabel(language.arabic ? "حفظ في المكتبة" : "Save to library")
            }
            ShareLink(item:url) { Image(systemName:"square.and.arrow.up").frame(width:44,height:44) }
        }.disabled(audio.recording || audio.busy).tint(.primary).padding(.horizontal,10).glassEffect().padding(.horizontal,12)
    }
}
