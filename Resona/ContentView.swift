import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import Combine
import UIKit

struct ContentView: View {
    @StateObject private var audio = AudioStudio()
    @Environment(\.scenePhase) private var phase
    @AppStorage("Appearance") private var appearance = "system"
    @AppStorage("CalibratedCompute") private var calibrated = false
    @Environment(\.colorScheme) private var scheme
    @AppStorage("ResonaLanguage") private var language = Language.system
    private var english: Bool { !language.arabic }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("FocusLive") private var focusLive = false
    @AppStorage("LongStudio") private var longStudio = false
    @AppStorage("PCM16") private var pcm16 = false
    @AppStorage("CompareRenders") private var compareRenders = false
    @AppStorage("WideLive") private var wideLive = true
    @AppStorage("Silero") private var speechGate = true
    @AppStorage("InspectPlan") private var inspectPlan = false
    @AppStorage("HybridEnabled") private var hybrid = false
    @AppStorage("H1Compute") private var xvcRequest = "CPU + ANE"
    @AppStorage("H1Clean") private var fitClean = false
    @AppStorage("H1Strength") private var fitStrength = 0.55
    @AppStorage("H1Speaker") private var rankXVC = false
    private var precision: String { hybrid && audio.hybridReady ? "Hybrid" : "FP32" }
    @AppStorage("Compute") private var mode = "All"
    @AppStorage("Neighbors") private var k = 4
    @AppStorage("MonitorRoute") private var route: MonitorRoute = .accessory
    @AppStorage("MonitorVolume") private var volume = 0.55
    @State private var testLive = true
    @State private var liveMode = false
    @State private var confirmSpeaker = false
    @StateObject private var xvcPicker = XVCCopySession()
    @State private var picker: ImportKind?
    @State private var pendingPicker: ImportKind?
    @State private var settings = false
    @State private var modelSheet = false
    @State private var deleting: URL?
    @State private var editing: URL?
    @State private var portraitDraft: PortraitDraft?
    @State private var removingVoice: String?
    @AppStorage("FollowExpression") private var followExpression = true
    @AppStorage("AlignVoice") private var alignVoice = false
    @AppStorage("TemporalMatching") private var temporal = true
    @State private var naming = false
    @State private var name = ""
    @State private var trimURL: URL?
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var shorten = true
    @State private var normalize = false
    @State private var page = 3
    private let pulse = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private func tr(_ ar: String, _ en: String) -> String { english ? language.text(en) : ar }
    private var blocked: Bool { audio.recording || audio.busy || xvcPicker.waiting }
    private var target: String {
        if audio.selection.isEmpty { return tr("اختر مرجعًا","Choose a reference") }
        let keys = Set(audio.selection.map { $0.lastPathComponent })
        if let title = audio.selectedProfile { return title }
        if keys.count == 1, let key = keys.first, let title = audio.names[key] { return title }
        return tr("عينات محددة","Selected samples") + " · " + String(keys.count)
    }

    private var dark: Bool { scheme == .dark }
    private var accent: Color { Color(uiColor:.label) }
    private var statusColor: Color { dark ? .mint : Color(red:0.02,green:0.39,blue:0.32) }
    private func currentLayout(_ live: Bool) -> ConversionLayout {
        .select(v4:audio.version4,v3:audio.premium,v2:audio.extended,live:live,wide:wideLive,focus:focusLive,master:audio.version5 && longStudio)
    }

    private func computeKey(_ live: Bool) -> String {
        "BestCompute." + currentLayout(live).rawValue
    }
    private func requested(_ live: Bool) -> String {
        if audio.usingXVC {
            return xvcRequest
        }
        if calibrated, let best = UserDefaults.standard.string(forKey:computeKey(live)) { return best }
        return mode
    }

    @State private var drawer = false
    @StateObject private var motion = DrawerMotion()
    @State private var draft = ""
    @State private var source:URL?
    @State private var reviewTake: URL?
    @State private var sourceSheet: MediaDestination?
    @State private var pendingSource: (MediaDestination,AudioSourceChoice)?
    @State private var returnToConversion = false
    @StateObject private var narrator = SpeechPreview()
    @AppStorage("Haptics") private var haptics = true
    @State private var showSignOut = false
    @EnvironmentObject private var account: GoogleAccount
    @AppStorage("ResonaEntry103") private var welcomed = false
    @FocusState private var composing: Bool
    private func say(_ key:String) -> String { language.text(key) }

    private func reveal(_ open:Bool, velocity:CGFloat = 0) {
        composing = false
        if open != drawer { Touch.tap(open ? 0.82 : 0.48) }
        drawer = open
        motion.settle(open,velocity:velocity,reduced:reduceMotion)
    }
    @State private var musicStudio = false
    @State private var dubStudio = false
    private func go(_ destination:Int) {
        guard !blocked else { return }
        narrator.stop()
        if audio.active != nil { audio.stop() }
        if destination == 0 { liveMode = false }
        reviewTake = nil
        returnToConversion = false
        if drawer { reveal(false) } else { Touch.tap() }
        composing = false
        if destination == 11 { dubStudio = true; return }
        if destination == 10 { musicStudio = true; return }
        page = destination
    }
    private func configure() {
        narrator.stop()
        if drawer { reveal(false) }
        settings = true
    }
    private func readDraft() {
        guard !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        composing = false
        audio.stop()
        Touch.tap()
        do { try narrator.say(draft,language:language) }
        catch { audio.error = error.localizedDescription }
    }
    @State private var dragAxis: Bool?
    @GestureState private var panning = false
    private func drawerGesture(width: CGFloat, height: CGFloat) -> some Gesture {
        let travel: CGFloat = max(1,min(244,width*0.63))
        let direction: CGFloat = english ? 1 : -1
        return DragGesture(minimumDistance:9)
            .updating($panning) { _,active,_ in active = true }
            .onChanged { value in
                let dx: CGFloat = direction*value.translation.width
                if dragAxis == nil {
                    let edge = english ? value.startLocation.x : width-value.startLocation.x
                    let horizontal = abs(dx) > abs(value.translation.height)*1.28
                    let canOpen = value.startLocation.y < height-60 && (page == 3 || edge < 28) && dx > 0
                    dragAxis = !blocked && horizontal && (drawer || motion.progress > 0 || canOpen)
                }
                guard dragAxis == true else { return }
                if composing { composing = false }
                motion.drag(dx/travel)
            }
            .onEnded { value in
                dragAxis = nil
                guard motion.tracking else { return }
                let velocity: CGFloat = direction*value.velocity.width/travel
                let open = motion.progress + velocity*0.15 > 0.48
                reveal(open,velocity:velocity)
            }
    }

    private var drawerBackdrop: some View {
        let shade: Color = scheme == .dark ? .black : .white
        let edge = Color(white:scheme == .dark ? 0.095 : 0.96)
        return LinearGradient(colors:[edge.opacity(0.97),shade.opacity(0.75),shade.opacity(0.3)],
                              startPoint:.leading,endPoint:.trailing)
            .opacity(Double(motion.progress)).ignoresSafeArea().contentShape(Rectangle())
            .onTapGesture { reveal(false) }
    }

    private func drawerLayout(width: CGFloat, height: CGFloat) -> some View {
        let amount: CGFloat = motion.progress
        let blur: CGFloat = reduceMotion ? 0 : 11*amount
        let opacity: Double = 1 - 0.64*Double(amount)
        return ZStack {
            Color(uiColor:.systemBackground).ignoresSafeArea()
            workspace.blur(radius:blur).opacity(opacity)
                .allowsHitTesting(amount == 0 && !drawer)
                .accessibilityHidden(drawer)
            if amount > 0 || drawer {
                drawerBackdrop
                SidePanel(language:language,page:page,audio:audio,progress:amount,go:go,select:{ url in
                    source = url
                    go(5)
                },settings:configure,rename:beginRename,remove:{ deleting = $0 })
                .frame(width:min(430,width*0.825))
                .allowsHitTesting(drawer && amount > 0.92)
                .accessibilityAction(.escape) { reveal(false) }
                .accessibilityAddTraits(.isModal)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(drawerGesture(width:width,height:height))
    }

    private var tabContent: some View {
        GeometryReader { geometry in
            drawerLayout(width:geometry.size.width,height:geometry.size.height)
        }
        .onChange(of:panning) { _,active in
            if !active {
                dragAxis = nil
                if motion.tracking { motion.settle(drawer,velocity:0,reduced:reduceMotion) }
            }
        }
        .onDisappear { motion.invalidate() }
        .onChange(of:liveMode) { _,active in
            reviewTake = nil
            if active { returnToConversion = false }
            Touch.tap(0.48)
        }
        .onChange(of:audio.live) { _,live in Touch.tap(live ? 0.84 : 0.45) }
        .onChange(of:audio.references) { old,new in
            if haptics && new.count > old.count {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
        .onChange(of:audio.selection) { _,_ in Touch.tap(0.3) }
        .onChange(of:language) { _,_ in Touch.tap(0.45) }
        .onChange(of:audio.error) { _,message in
            if haptics && message != nil { UINotificationFeedbackGenerator().notificationOccurred(.error) }
        }
        .onChange(of:audio.takes) { old,new in
            if new.count>old.count {
                source = new.first
                if haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                if page == 3 { page = 5 }
            }
        }
    }

    private var workspace: some View {
        VStack(spacing:0) {
            ZStack {
                Group {
                    switch page {
                    case 0: studio
                    case 1: library(true)
                    case 2: library(false)
                    case 3: home
                    case 5: conversion
                    case 6: speech
                    case 7: imageSpace
                    default: tools
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .id(page)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration:0.18),value:page)
            .safeAreaInset(edge:.top,spacing:0) {
                HStack {
                    Button { reveal(true) } label: {
                        StudioMark(name:"menu",size:24).frame(width:44,height:44).glassEffect(.regular.interactive(),in:Circle())
                    }.accessibilityLabel(say("Tools"))
                    Spacer()
                    HStack(spacing:5) {
                        ResonaMark(size:23)
                        Text(verbatim:"Resona").font(.headline).tracking(-0.3)
                    }.environment(\.layoutDirection,.leftToRight)
                    Spacer()
                    Button { go(1) } label: {
                        StudioMark(name:"waveform",size:24).frame(width:44,height:44).glassEffect(.regular.interactive(),in:Circle())
                    }.accessibilityLabel(say("Voices"))
                }.buttonStyle(CapturePress()).padding(.horizontal,17).padding(.vertical,6).disabled(blocked)
                    .studioBar(.top)
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                if !composing && !blocked {
                    StudioDock(page:page,language:language,go:go).padding(.vertical,2)
                        .studioBar(.bottom)
                }
            }
            .scrollEdgeEffectStyle(.soft,for:.vertical)
        }
    }

    private var home: some View {
        VStack(spacing:12) {
            Spacer()
            Text(say("What will you create today?")).font(.title2.weight(.medium)).multilineTextAlignment(.center)
            Text(say("Your voice, new possibilities.")).font(.title3).foregroundStyle(.secondary)
            Spacer()
            if audio.busy { progress }
            if audio.recording { LevelRibbon(levels:audio.levels,live:false).frame(height:42) }
            HStack(spacing:10) {
                Menu {
                    Button { openSource(.conversion) } label: { Label(say("Import audio"),systemImage:"folder") }
                    Button { page = 1; openSource(.reference) } label: { Label(say("Reference voice"),systemImage:"person.wave.2") }
                    Button {
                        if let name = audio.selectedProfile { editPortrait(name) } else { go(1) }
                    } label: { Label(say("Voices"),systemImage:"person.crop.circle") }
                    Button(say("Images")) { go(7) }
                } label: { StudioMark(name:"plus",size:23).frame(width:44,height:46).contentShape(Rectangle()) }
                    .accessibilityLabel(say("Import")).disabled(blocked)
                if audio.recording {
                    Text(clock).monospacedDigit()
                    Spacer()
                } else {
                    TextField(say("Text to speech"),text:$draft).focused($composing)
                        .submitLabel(.go).onSubmit(readDraft).disabled(blocked)
                }
                Button {
                    if draft.isEmpty || audio.recording {
                        narrator.stop()
                        Task { await audio.record(reference:false) }
                    } else { go(6) }
                } label: {
                    Group {
                        if draft.isEmpty && !audio.recording { StudioMark(name:"mic",size:23) }
                        else { Image(systemName:audio.recording ? "stop.fill" : "arrow.forward.circle.fill").font(.title2) }
                    }.frame(width:44,height:46).contentShape(Rectangle())
                }.disabled(audio.busy).accessibilityLabel(say(audio.recording ? "Stop" : draft.isEmpty ? "Record" : "Text to speech"))
            }.padding(5).glassEffect(.regular,in:Capsule()).padding(.vertical,6)
        }.padding(.horizontal,16).contentShape(Rectangle())
          .toolbar { ToolbarItemGroup(placement:.keyboard) { Spacer(); Button(say("Done")) { composing = false } } }
    }

    private var speech: some View {
        VStack(alignment:.leading,spacing:20) {
            Text(say("Text to speech")).font(.largeTitle.weight(.semibold))
            TextEditor(text:$draft).scrollContentBackground(.hidden).padding(14)
                .background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:22))
            HStack {
                Button(say("Play"),action:readDraft).buttonStyle(.glassProminent).disabled(draft.isEmpty)
                Button(say("Stop")) { narrator.stop() }.buttonStyle(.glass)
                Spacer()
                languageMenu
            }
        }.padding(20).onDisappear { narrator.stop() }
    }

    private var languageMenu:some View {
        Picker(say("Language"),selection:$language) {
            ForEach(Language.allCases,id:\.self) { lang in Text(lang.name).tag(lang) }
        }
    }

    private func tool(_ title:String,_ symbol:String, action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:14) {
                ToolArtwork(id:symbol == "cpu" ? 8 : 1,size:28)
                Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName:"chevron.forward").font(.footnote).foregroundStyle(.secondary)
            }.padding(15).contentShape(Rectangle())
        }.buttonStyle(CapturePress())
    }
    private var tools: some View {
        ToolGallery(language:language,go:go,settings:configure,models:{ modelSheet = true })
    }

    private func openSource(_ destination: MediaDestination) {
        guard !blocked else { return }
        composing = false
        narrator.stop()
        if audio.active != nil { audio.stop() }
        Touch.tap(0.52)
        pendingSource = nil
        sourceSheet = destination
    }

    private func finishSourceChoice() {
        guard let (destination,choice) = pendingSource else { return }
        pendingSource = nil
        let reference = destination == .reference
        switch choice {
        case .browse:
            if destination == .conversion { page = 5 }
            picker = reference ? .reference : .recording
        case .record:
            if !reference {
                go(0)
                returnToConversion = destination == .conversion
            } else { page = 1 }
            Task { await audio.record(reference:reference) }
        case .take(let url):
            if reference { audio.add([url],reference:true) }
            else { source = url; go(5) }
        }
    }

    private func audioInput(_ destination:MediaDestination) -> some View {
        AudioSourceSheet(audio:audio,language:language,destination:destination) { choice in
            Touch.tap()
            pendingSource = (destination,choice)
            sourceSheet = nil
        }
    }

    private var imageSpace: some View {
        DotStudio(language:language) { go(1) }
    }

    private var selectedTake:URL? {
        if let source, audio.takes.contains(source) { return source }
        return audio.takes.first
    }
    @ViewBuilder private var sourcePanel: some View {
        if let url = selectedTake {
            VStack(alignment:.leading,spacing:14) {
                Button { openSource(.conversion) } label: {
                    HStack(spacing:12) {
                        ToolArtwork(id:5,size:32)
                        VStack(alignment:.leading,spacing:4) {
                            Text(audio.displayName(url,language:language))
                                .font(.headline).lineLimit(2).truncationMode(.middle)
                                .multilineTextAlignment(.leading)
                            Text(url.pathExtension.uppercased()).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName:"chevron.up.chevron.down").foregroundStyle(.secondary)
                    }.frame(minHeight:48).contentShape(Rectangle())
                }.buttonStyle(CapturePress())
                ClipPlayer(audio:audio,url:url,language:language).id(url)
                Divider()
                Button { openSource(.conversion) } label: {
                    Label(say("Choose audio"),systemImage:"arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(CapturePress())
            }.padding(.horizontal,17).padding(.top,17).padding(.bottom,6)
                .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:26))
        } else {
            Button { openSource(.conversion) } label: {
                VStack(spacing:9) {
                    ToolArtwork(id:2,size:40)
                    Text(say("Import audio")).font(.headline)
                    Text(say("Select audio or video")).font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,minHeight:152)
                    .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:26))
            }.buttonStyle(CapturePress())
        }
    }

    private var conversion: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(say("Voice conversion")).font(.largeTitle.weight(.semibold))
                Text(say("Source audio")).font(.subheadline).foregroundStyle(.secondary)
                sourcePanel.disabled(blocked)
                Text(say("Reference voice")).font(.subheadline).foregroundStyle(.secondary)
                VStack(spacing:0) {
                    tool(audio.selection.isEmpty ? say("Choose a reference") : target,"waveform") { go(1) }
                    Divider().padding(.leading,62)
                    tool(say("Models and processing"),"cpu") { Touch.tap(); modelSheet = true }
                }.background(.primary.opacity(0.085),in:RoundedRectangle(cornerRadius:22)).disabled(blocked)
                Text(say("Use only voices you have permission to use.")).font(.footnote).foregroundStyle(.secondary)
                progress
                Button {
                    if !audio.installed { modelSheet = true }
                    else if let take = selectedTake {
                        Touch.tap(0.78)
                        page = 2
                        audio.run(mode:requested(false),take:take,k:k)
                    }
                } label: {
                    Text(say(audio.installed ? "Convert" : "Install models")).font(.headline)
                        .frame(maxWidth:.infinity,minHeight:52)
                        .foregroundStyle(dark ? Color.black : Color.white)
                        .background(dark ? Color.white : Color.black,in:Capsule())
                }.buttonStyle(CapturePress()).disabled(blocked || (audio.installed && (audio.selection.isEmpty || selectedTake == nil)))
            }.padding(20)
        }.studioScrollFade()
    }

    private var previewObservers: some View {
        tabContent
        .onChange(of:followExpression) { _,_ in audio.clearPreview() }
        .onChange(of:alignVoice) { _,_ in audio.clearPreview() }
        .onChange(of:temporal) { _,_ in audio.clearPreview() }
        .onChange(of:audio.needsCharacter) { _,needs in
            if needs {
                audio.needsCharacter = false
                if !audio.selection.isEmpty && portraitDraft == nil { editPortrait(nil) }
            }
        }
        .onChange(of:k) { _,_ in audio.clearPreview() }
        .onChange(of:longStudio) { _,_ in audio.clearPreview() }
        .onChange(of:compareRenders) { _,_ in audio.clearPreview() }
        .onChange(of:speechGate) { _,_ in audio.clearPreview() }
    }

    private var audioObservers: some View {
        previewObservers
        .onReceive(pulse) { _ in audio.tick() }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.didReceiveMemoryWarningNotification).receive(on:DispatchQueue.main)) { _ in
            LocalModelStore.releaseIdle()
            DubNeural.releaseMemory()
            audio.memoryPressure()
        }
        .onChange(of: phase) { _, state in
            // A scene transition alone is not a memory warning. Preserve warm
            // handles through suspension, but never keep them under pressure.
            guard state == .background, LocalModelStore.shouldTrim else { return }
            LocalModelStore.releaseIdle()
            DubNeural.releaseMemory()
            if !audio.busy && !audio.recording && !streaming &&
                audio.active == nil && !audio.playingPreview && !musicStudio {
                audio.releaseCache()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { _ in audio.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { n in
            let code = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            audio.checkRoute(code)
        }
    }

    private var settingsPresentations: some View {
        audioObservers
        .confirmationDialog(tr("اخفض مستوى صوت الهاتف لتجنّب الصدى. السماعات أفضل للبث.", "Lower phone volume to prevent feedback. Headphones are recommended."), isPresented: $confirmSpeaker, titleVisibility: .visible) {
            Button(tr("بدء البث عبر المكبّر","Start on speaker")) { beginLive() }
        }
        .fullScreenCover(isPresented:$dubStudio, onDismiss: { DubNeural.releaseIfNeeded() }) {
            DubStudio(audio:audio,language:language)
                .environment(\.layoutDirection,english ? .leftToRight : .rightToLeft)
        }
        .fullScreenCover(isPresented:$musicStudio) {
            MusicStudioView(audio:audio,language:language)
                .environment(\.layoutDirection,english ? .leftToRight : .rightToLeft)
        }
        .sheet(item:$portraitDraft) { draft in
            PortraitEditor(audio:audio,draft:draft,english:english)
                .environment(\.layoutDirection,english ? .leftToRight : .rightToLeft)
        }
        .sheet(isPresented:$modelSheet,onDismiss:{
            picker = pendingPicker
            pendingPicker = nil
        }) {
            NavigationStack {
                modelPreferences.toolbar { Button(say("Done")) { modelSheet = false } }
            }
        }
        .sheet(isPresented: $settings, onDismiss: {
            picker = pendingPicker
            pendingPicker = nil
        }) { preferences }
    }

    private var trimPresentation: some View {
        settingsPresentations
        .sheet(isPresented: Binding(get: { trimURL != nil }, set: { if !$0 { trimURL = nil } })) {
            if let url = trimURL, let info = audio.info[url] {
                NavigationStack {
                    Form {
                        Text(String(format: "%.2f – %.2f s", start, end))
                        Slider(value: $start, in: 0...info.analyzedDuration).accessibilityLabel(tr("البداية","Start"))
                        Slider(value: $end, in: 0...info.analyzedDuration).accessibilityLabel(tr("النهاية","End"))
                        Toggle(tr("اختصار السكون الطويل","Shorten long silences"), isOn: $shorten)
                        Toggle(tr("ضبط مستوى الذروة","Peak normalization"), isOn: $normalize)
                        Button(tr("حفظ نسخة وتحديدها","Save and select copy")) {
                            trimURL = nil
                            audio.trim(url,start: start,end: end,shorten: shorten,normalize: normalize)
                        }.disabled(end-start < 0.5)
                    }.studioScrollFade().navigationTitle(tr("قص العينة","Trim sample"))
                }.presentationDetents([.medium,.large])
            }
        }
    }

    private var sharePresentation: some View {
        trimPresentation
        .sheet(item: $audio.shareFile) { file in
            VStack(spacing: 22) {
                Image(systemName: "waveform.circle.fill").font(.largeTitle).foregroundStyle(accent)
                ShareLink(item: file.url) {
                    Label(tr("مشاركة ملف M4A","Share M4A file"), systemImage: "square.and.arrow.up")
                }.buttonStyle(.glassProminent)
                Text(tr("اختر واتساب أو أحد التطبيقات المتاحة في قائمة المشاركة.","Choose WhatsApp or another available app from the share sheet."))
                    .multilineTextAlignment(.center).font(.footnote).foregroundStyle(.secondary)
                Button(tr("تم","Done")) { audio.shareFile = nil }
            }
            .padding()
            .presentationDetents([.medium,.large])
            .onDisappear { try? FileManager.default.removeItem(at: file.url) }
        }
    }

    private var audioSourcePresentation: some View {
        sharePresentation.sheet(item:$sourceSheet,onDismiss:finishSourceChoice) { destination in
            audioInput(destination)
        }
    }

    private var importPresentation: some View {
        audioSourcePresentation
        .sheet(item: $picker, onDismiss: { xvcPicker.dismissed() }) { kind in
            ImportPicker(kind: kind, xvc: xvcPicker, close: { picker = nil }) { urls in
                picker = nil
                guard let first = urls.first else {
                    if kind == .xvc {
                        audio.error = tr("لم يرسل تطبيق «الملفات» أي ملف. احفظ جزءًا واحدًا على الـ iPhone وتأكد من توفر مساحة للنسخ ثم أعد اختياره.",
                                         "Files returned no ZIP. Save one part to On My iPhone, check free space and select it again.")
                    }
                    return
                }
                switch kind {
                case .xvc:
                    audio.run(mode:"CPU",xvcURLs:urls)
                case .archive, .folder:
                    audio.run(mode: mode, install: first, isFolder: kind == .folder)
                case .reference, .recording:
                    audio.add(urls, reference: kind == .reference)
                }
            }.ignoresSafeArea()
        }
    }

    private var confirmationPresentations: some View {
        importPresentation
        .alert(tr("تعذّر إكمال العملية","Operation failed"), isPresented: Binding(get: { audio.error != nil }, set: { if !$0 { audio.error = nil } })) {
            Button("OK") { audio.error = nil }
        } message: { Text(audio.error ?? "") }
        .alert(tr("الاسم","Name"), isPresented: $naming) {
            TextField(tr("الاسم","Name"), text: $name)
            Button(tr("حفظ","Save")) { saveName() }
            Button(tr("إلغاء","Cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("حذف الملف؟","Delete file?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { url in
            Button(say("Delete"), role:.destructive) {
                Touch.tap(0.82)
                audio.delete(url)
                if source == url { source = nil }
                if reviewTake == url { reviewTake = nil }
            }
        } message: { url in Text(audio.displayName(url,language:language)) }
    }

    var body: some View {
        confirmationPresentations
        #if targetEnvironment(simulator)
        .task {
            if CommandLine.arguments.contains("-RecordPreview") {
                do {
                    try await Task.sleep(for:.seconds(2))
                    reveal(true)
                    try await Task.sleep(for:.seconds(2))
                    go(5)
                    try await Task.sleep(for:.seconds(2))
                    go(4)
                    try await Task.sleep(for:.seconds(2))
                    reveal(true)
                    try await Task.sleep(for:.seconds(1))
                    configure()
                    try await Task.sleep(for:.seconds(2))
                    settings = false
                    go(3)
                } catch {}
            }
        }
        #endif
        .environment(\.layoutDirection, english ? .leftToRight : .rightToLeft)
        .tint(accent)
        .environment(\.locale,Locale(identifier:language.rawValue))
    }

    private func beginRename(_ url:URL) {
        editing = url
        name = audio.displayName(url,language:language)
        naming = true
    }

    private func saveName() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let editing { audio.rename(editing,title) }
    }

    private func editPortrait(_ key: String?) {
        if let key { audio.choose(key) }
        let fallback = Portrait(style:16 + audio.profiles.count % 6)
        portraitDraft = PortraitDraft(name:key,portrait:key.map { audio.portrait($0) } ?? fallback)
    }

    private var outputPreferences: some View {
        Form {
                Section(tr("مخرج البث المباشر","Live output")) {
                    Picker(tr("التوجيه","Routing"), selection: $route) {
                        ForEach(MonitorRoute.allCases,id: \.self) { option in
                            Text(routeLabel(option)).tag(option)
                        }
                    }.pickerStyle(.inline)
                    if route == .accessory || route == .headset {
                        HStack {
                            Text(tr("اختيار سماعة متصلة","Select a connected device"))
                            Spacer()
                            OutputPicker().frame(width: 48,height: 44)
                        }
                    }
                    HStack {
                        Image(systemName: "speaker.fill")
                        Slider(value: $volume,in: 0.05...1)
                            .accessibilityLabel(tr("مستوى البث","Monitor level"))
                        Image(systemName: "speaker.wave.3.fill")
                    }
                    Text(routeHint).foregroundStyle(.secondary).font(.footnote)
                }.disabled(blocked)
        }.studioScrollFade().navigationTitle(say("Live output")).navigationBarTitleDisplayMode(.inline)
    }

    private var modelPreferences: some View {
        Form {
                XVCSettings(audio:audio,english:english,install:{
                    pendingPicker = .xvc
                    modelSheet = false; settings = false
                    page = 0
                },dismiss:{ modelSheet = false; settings = false; page = 0 })
                if !audio.usingXVC {
                if audio.version4 {
                    Section(tr("جودة الصوت","Voice quality")) {
                        liveQuality
                        Toggle(tr("مطابقة سياق النطق","Phonetic context"),isOn:$temporal)
                            .disabled(k == 1 || !audio.useTraining)
                        Text(tr("تستخدم شبكة إضافية لتحليل الأصوات المجاورة. تحتاج تشغيل شبكة المطابقة وK أكبر من 1.",
                                "Uses a second network to compare neighboring sounds. Requires the matcher and K above 1.")).font(.footnote)
                        if temporal {
                            Toggle(tr("تعزيز الهوية","Voice alignment"),isOn:$alignVoice)
                                .disabled(k == 1 || !audio.useTraining)
                            Text(tr("يعدّل البحث في إطارات الكلام. جرّب K = 2 وقارن النطق قبل التصدير.",
                                    "Adjusts retrieval on active frames. Try K = 2 and compare pronunciation before export."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if audio.version5 {
                            Toggle(tr("سياق استوديو أطول","Long studio context"),isOn:$longStudio)
                            Text(tr("٨ ثوانٍ للتحليل بدل ٤. يحتاج ذاكرة أكبر وقد يختلف التشابه.","Analyzes 8 seconds instead of 4. Uses more memory. Similarity varies.")).font(.footnote)
                        }
                        Toggle(tr("تتبّع شدة الكلام في التسجيلات","Follow speech dynamics in recordings"),isOn:$followExpression)
                        if audio.hasSpeaker {
                            Toggle(tr("مقارنة تلقائية للتسجيلات","Compare offline renders"),isOn:$compareRenders)
                                .disabled(k == 1)
                            Text(tr("يجرّب WeSpeaker حتى ثلاثة إعدادات على أول ٦ ثوانٍ. يستغرق وقتًا إضافيًا.","WeSpeaker compares up to three settings on the first 6 seconds. This takes extra time.")).font(.footnote)
                        }
                        Toggle("Silero VAD",isOn:$speechGate)
                        Text(tr("يخفّض تأثير الخلفية عند تحليل المرجع. لا يقطع صوت الميكروفون.","Reduces the influence of background sounds in references. The microphone stays ungated."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }.disabled(blocked)
                }
                Section {
                    DisclosureGroup(tr("المعالجة والمعايرة","Compute and calibration")) { calibration }
                }
                Section(audio.version5 ? "Core ML · V5 · FP32" : audio.version4 ? "Core ML · V4 · FP32" : audio.premium ? "Core ML · V3" : audio.extended ? "Core ML · V2 · FP32" : (audio.installed ? "Core ML · V1 · FP32" : "Core ML")) {
                    Picker(tr("طلب الحوسبة","Requested compute"), selection: $mode) {
                        ForEach(["All","CPU","CPU + ANE"], id: \.self) { Text($0) }
                    }
                    Stepper("kNN · K = \(k)", value: $k, in: 1...8)
                    Text(tr("اختيار ANE لا يضمن استخدامه. الفحص السريع يختبر المسار المحدد على CPU بنموذج واحد في كل مرة.","ANE is a request. Quick check tests the selected pipeline on CPU one model at a time.")).font(.footnote)
                    if audio.installed {
                        Button(tr("فحص سريع","Quick check") + " · " + currentLayout(testLive).rawValue) {
                            modelSheet = false; settings = false; page = 0; audio.run(mode:mode,testLive:testLive)
                        }
                        Button(tr("إزالة الإصدار الحالي","Remove current version"), role: .destructive) { modelSheet = false; settings = false; audio.run(mode: mode, remove: true) }
                    }
                    if audio.version4 {
                        Text("WavLM · HiFi-GAN · Silero").font(.footnote)
                    }
                    if !audio.version5 {
                        Button {
                            pendingPicker = .archive
                            modelSheet = false; settings = false
                            page = 0
                        } label: {
                            Label(audio.installed ? tr("ترقية إلى V5 من ZIP","Upgrade to V5 from ZIP") : tr("استيراد النماذج من ZIP","Import models from ZIP"), systemImage: "doc.zipper")
                        }
                        Text(tr("اختر ملف نماذج GitHub مباشرة دون فك الضغط. احتفظ به على iPhone حتى ينتهي التثبيت.","Choose the downloaded GitHub model ZIP directly. Keep it on this iPhone until installation finishes.")).font(.footnote)
                        Button(tr("أو اختيار مجلد Models","Or choose Models folder")) {
                            pendingPicker = .folder
                            modelSheet = false; settings = false
                            page = 0
                        }
                    }
                }.disabled(blocked)
                } else if audio.classicInstalled {
                    Section("Classic") {
                        Button(tr("إزالة إصدار Classic الحالي","Remove current Classic version"),role:.destructive) {
                            modelSheet = false; settings = false
                            audio.run(mode:mode,remove:true)
                        }
                    }.disabled(blocked)
                } else {
                    Section("Classic") {
                        Button(tr("استيراد Classic من ZIP","Import Classic ZIP")) {
                            pendingPicker = .archive
                            modelSheet = false; settings = false
                            page = 0
                        }
                    }.disabled(blocked)
                }
                LabPreferences(audio:audio,english:english,installExtras:{
                    pendingPicker = .xvc
                    modelSheet = false; settings = false
                    page = 0
                },removeExtra:{ index in
                    modelSheet = false; settings = false
                    page = 0
                    audio.run(mode:xvcRequest,removeUpgrade:index)
                },install:{
                    pendingPicker = .archive
                    modelSheet = false; settings = false
                    page = 0
                },perform:{ action in
                    modelSheet = false; settings = false
                    page = 0
                    audio.lab(action,mode:requested(false))
                }).disabled(blocked)
        }.studioScrollFade().navigationTitle(say("Models and processing")).navigationBarTitleDisplayMode(.inline)
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                BrandHeader()
                Section {
                    NavigationLink {
                        Personalization(appearance:$appearance)
                    } label: {
                        Label(say("Customize Resona"),systemImage:"slider.horizontal.3")
                    }
                    NavigationLink { modelPreferences } label: {
                        Label(say("Models and processing"),systemImage:"cpu")
                    }
                    NavigationLink { ResonaStorageView(arabic: language.arabic) } label: {
                        Label(tr("مساحة التخزين", "Storage"), systemImage: "internaldrive")
                    }
                }
                Section(say("Audio")) {
                    NavigationLink { outputPreferences } label: {
                        Label(say("Live output"),systemImage:"headphones")
                    }
                    NavigationLink {
                        CallAudioView(audio:audio,english:english)
                    } label: {
                        Label(say("Call audio"),systemImage:"phone")
                    }.disabled(blocked)
                    NavigationLink { exportPreferences } label: {
                        Label(say("Export and sharing"),systemImage:"square.and.arrow.up")
                    }
                }
                Section(say("Account")) { accountControls }
            }.studioScrollFade()
            .navigationTitle(say("Settings")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button(say("Done")) { settings = false }
                }
            }
        }
        .environment(\.layoutDirection,language.arabic ? .rightToLeft : .leftToRight)
        .environment(\.locale,Locale(identifier:language.rawValue))
    }

    @ViewBuilder private var accountControls: some View {
        if let identity = account.identity {
            HStack(spacing:14) {
                GoogleBadgeView()
                VStack(alignment:.leading,spacing:4) {
                    Text(identity.name ?? "Google").font(.headline)
                    Text(identity.email).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).environment(\.layoutDirection,.leftToRight)
                }
            }
            Button(role:.destructive) { showSignOut = true } label: {
                Label(say("Sign out"),systemImage:"rectangle.portrait.and.arrow.right")
                    .foregroundStyle(.red)
            }
            .confirmationDialog(say("Sign out?"),isPresented:$showSignOut,titleVisibility:.visible) {
                Button(say("Sign out"),role:.destructive) {
                    account.signOut()
                    if account.identity == nil {
                        narrator.stop()
                        audio.stop()
                        settings = false
                        welcomed = false
                    }
                }
            } message: { Text(say("Recordings and voices remain accessible locally on this device.")) }
            .alert(say("Sign-out failed"),isPresented:$account.failed) {
                Button(say("Done"),role:.cancel) {}
            }
        } else {
            GoogleEntry(language:language)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
        }
    }

    private var exportPreferences: some View {
        Form {
            Section(tr("جودة التصدير","Export quality")) {
                Picker("WAV",selection:$pcm16) {
                    Text("24-bit").tag(false)
                    Text("16-bit").tag(true)
                }.pickerStyle(.segmented).environment(\.layoutDirection,.leftToRight)
                Text(tr("التسجيل بمعدل الجهاز. التحويل محلي إلى 16 kHz. لا تُرفع ملفاتك.","Capture uses the device rate. Offline output is 16 kHz. No uploads."))
            }
            Section(tr("مشاركة الملفات","Sharing recordings")) {
                Text(tr("من قائمة التسجيل اختر مشاركة M4A. البث مسموع على المخرج المختار فقط ولا يستبدل ميكروفون المكالمات.","Choose Share M4A from a recording’s menu. Live plays on your selected output only and cannot replace a call microphone."))
            }
        }.studioScrollFade().navigationTitle(say("Export and sharing"))
    }

    @ViewBuilder private var progress: some View {
        if !audio.status.isEmpty {
            if let completed = audio.importCount, audio.importTotal > 0 {
                ProgressView(value:Double(completed),total:Double(audio.importTotal))
                    .accessibilityLabel(say("Importing audio"))
            }
            Text(audio.status).font(.caption.monospacedDigit()).foregroundStyle(statusColor)
                .lineLimit(audio.importCount == nil ? nil : 2).truncationMode(.middle)
            if audio.cancellable {
                Button(tr("إلغاء العملية","Cancel operation")) { audio.cancel() }.buttonStyle(.glass)
            }
        }
    }
    private var backdrop: some View { Color(uiColor:.systemBackground) }

    private var liveQuality: some View {
        Picker(tr("جودة البث","Live quality"),selection:Binding<Int>(
            get:{ focusLive ? 2 : wideLive ? 1 : 0 },
            set:{ focusLive = $0 == 2; wideLive = $0 != 0 }
        )) {
            Text(tr("متوازن","Balanced")).tag(0)
            Text(tr("واسع","Wide")).tag(1)
            Text(tr("تركيز","Focus")).tag(2)
        }
    }

    private var calibration: some View {
        Group {
            Toggle(tr("إظهار خطة Core ML بعد القياس","Inspect Core ML plan after testing"),isOn:$inspectPlan)
            Toggle(tr("استخدام أسرع نتيجة محفوظة","Use fastest saved result"),isOn:$calibrated)
            Picker(tr("المسار","Pipeline"),selection:$testLive) {
                Text(tr("التسجيلات","Studio")).tag(false)
                Text(tr("المباشر","Live")).tag(true)
            }.pickerStyle(.segmented)
            Button {
                settings = false
                page = 0
                audio.benchmark(live:testLive)
            } label: {
                Label(tr("مقارنة خيارات المعالجة","Compare compute options"),systemImage:"cpu")
            }
            Text(tr("الاختبار يجمع وسيط ٣ تشغيلات لكل نموذج على حدة. عند غياب نتيجة محفوظة يُستخدم الطلب اليدوي.","Sum of separate three-run medians. The manual request applies when no result is saved."))
                .font(.footnote).foregroundStyle(.secondary)
            if let report = UserDefaults.standard.string(forKey:computeKey(testLive)+".report") {
                Text(report).font(.caption.monospacedDigit()).environment(\.layoutDirection,.leftToRight)
                Text(tr("خطة ANE للخيار الأسرع تعرض عدد العمليات المفضلة ثم المدعومة ثم الإجمالي المعروف. لا تقيس الاستهلاك الفعلي.","ANE plan for the fastest request shows preferred, supported and known operations in order. Actual utilization is unknown."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.disabled(blocked || !audio.installed)
    }

    private var clock: String { String(format: "%02d:%02d", audio.seconds / 60, audio.seconds % 60) }

    private var streaming: Bool { audio.live || audio.preparingLive }

    private func routeLabel(_ value: MonitorRoute) -> String {
        switch value {
        case .wired: return tr("خرج سلكي لجهاز ثانٍ","Wired output to another device")
        case .accessory: return tr("سماعات أو AirPods","Headphones or AirPods")
        case .headset: return tr("سماعة وميكروفون Bluetooth","Bluetooth headset + mic")
        case .speaker: return tr("مكبّر iPhone","iPhone speaker")
        }
    }

    private var routeHint: String {
        switch route {
        case .wired: return tr("وصّل مخرج الهاتف بمدخل Line In لواجهة صوت متصلة بجهاز المكالمة الثاني. يُستخدم ميكروفون هذا الهاتف فقط. ابدأ بمستوى منخفض.","Connect this phone’s output to the line input of an interface on a second calling device. Uses this phone’s built-in mic. Start at low volume.")
        case .speaker: return tr("يُفعّل تقليل الصدى ويُحدّ مستوى البث لحماية السمع. ابدأ بصوت منخفض.","Echo control and a monitor cap are enabled. Start with low volume.")
        case .headset: return tr("يستخدم وضع المكالمات HFP. قد ينخفض نطاق الترددات.","Uses the HFP call profile, which can reduce bandwidth.")
        case .accessory: return tr("يُفضّل ميكروفون الهاتف. اختر المخرج في iOS قبل البدء. قد يضيف Bluetooth تأخيرًا.","Prefers the phone mic. Pick the output in iOS before starting. Bluetooth can add delay.")
        }
    }

    private func beginLive() {
        audio.startLive(mode: requested(true),k: k,route: route,volume: Float(volume))
    }

    private func primaryAction() {
        if streaming { audio.endMonitoring(); return }
        if audio.recording {
            let saved = audio.active
            audio.stop()
            if let saved, audio.takes.contains(saved) {
                source = saved
                if returnToConversion { page = 5 }
                else { reviewTake = saved }
            }
            returnToConversion = false
            return
        }
        reviewTake = nil
        Touch.tap(0.83)
        if !liveMode {
            Task { await audio.record(reference: false) }
        } else if !audio.installed { settings = true }
        else if audio.selection.isEmpty { page = 1 }
        else if route == .speaker { confirmSpeaker = true }
        else { beginLive() }
    }

    private var actionName: String {
        if audio.preparingLive { return tr("إلغاء التجهيز","Cancel setup") }
        if audio.draining { return tr("إيقاف فوري","Stop immediately") }
        if audio.live && audio.usingXVC { return tr("إنهاء الكلام","Finish speaking") }
        if audio.live { return tr("إيقاف البث","Stop live") }
        if audio.recording { return tr("إيقاف وحفظ","Stop and save") }
        if !liveMode { return tr("تسجيل","Record") }
        if !audio.installed { return tr("تثبيت النماذج","Install models") }
        if audio.selection.isEmpty { return tr("اختيار الصوت","Choose a voice") }
        return tr("بدء التحويل المباشر","Start live conversion")
    }

    private var xvcLiveInfo: some View {
        let compute = audio.live ? audio.liveCompute : requested(true)
        let caption = audio.draining ? tr("تشغيل آخر الكلمات…","Playing the remaining speech…") :
            audio.preparingLive ? tr("تجهيز المحرّك وقياس الأداء…","Preparing and timing the engine…") :
            audio.live ? (audio.liveStats.isEmpty ? tr("تجميع أول دفعة…","Buffering the first block…") :
                tr("طول الدفعة","Block duration")+" · \(audio.liveBlockMS) ms") :
            tr("جودة عالية مع تأخير متكيّف","High quality with adaptive delay")
        return VStack(spacing:6) {
            Label(caption,systemImage:audio.draining ? "speaker.wave.2" : "waveform")
                .font(.subheadline.weight(.medium)).foregroundStyle(statusColor)
            Text("X-VC · "+precision+" · "+compute).font(.caption.monospacedDigit())
                .environment(\.layoutDirection,.leftToRight).foregroundStyle(.secondary)
            if audio.preparingLive { ProgressView().controlSize(.small) }
        }.multilineTextAlignment(.center)
    }

    private var studio: some View {
        ScrollView {
            VStack(spacing:audio.selectedProfile == nil ? 18 : 11) {
                HStack {
                    Text(say("Studio")).font(.largeTitle.weight(.semibold))
                    Spacer()
                    Button(action:configure) { Image(systemName:"slider.horizontal.3").frame(width:34,height:33) }
                        .buttonStyle(.glass).disabled(blocked).accessibilityLabel(say("Settings"))
                }
                if xvcPicker.waiting {
                    ProgressView(tr("بانتظار نسخة ZIP من «الملفات»…","Waiting for the ZIP copy from Files…"))
                    Text(tr("قد يستغرق نسخ الأجزاء الكبيرة بعض الوقت. إذا لم يصل الملف، ألغِ الانتظار واختر جزءًا واحدًا من «على الـ iPhone الخاص بي».",
                            "Large copies can take time. If no file arrives, cancel and select one ZIP from On My iPhone."))
                        .font(.footnote).multilineTextAlignment(.center)
                    Button(tr("إلغاء الانتظار","Cancel waiting")) { xvcPicker.cancelWait() }
                        .buttonStyle(.glass)
                } else if audio.installing || (audio.busy && !streaming && audio.cancellable) {
                    OperationPanel(message:audio.status,installing:audio.installing,english:english,
                                   cancellable:audio.cancellable,cancel:audio.cancel)
                } else {
                    studioSession
                }
            }.padding(22)
        }.studioScrollFade().background(backdrop)
    }

    private var voiceSelector: some View {
        HStack(spacing:10) {
            Menu {
                ForEach(audio.profiles.keys.sorted(),id:\.self) { key in
                    Button(key) { audio.choose(key) }
                }
                Button { page = 1 } label: {
                    Label(tr("مكتبة الأصوات","Voice library"),systemImage:"person.2")
                }
            } label: {
                HStack {
                    if let key = audio.selectedProfile {
                        VoiceDot(portrait:audio.portrait(key)).frame(width:32,height:32)
                    } else { Image(systemName:"person.wave.2.fill") }
                    Text(target).lineLimit(1)
                    Image(systemName:"chevron.down").font(.caption)
                }
            }.buttonStyle(.glass)
            if liveMode && audio.version4 && !audio.usingXVC {
                Menu {
                    liveQuality
                } label: {
                    Label(focusLive ? tr("تركيز","Focus") : wideLive ? tr("واسع","Wide") : tr("متوازن","Balanced"),systemImage:"waveform")
                }.buttonStyle(.glass)
            }
        }.disabled(blocked)
    }

    @ViewBuilder private var studioSession: some View {
        Picker(tr("وضع الاستوديو","Studio mode"),selection: $liveMode) {
            Text(tr("تسجيل","Record")).tag(false)
            Text(tr("مباشر","Live")).tag(true)
        }.pickerStyle(.segmented).disabled(blocked)
        voiceSelector
        if let key = audio.selectedProfile, page == 0 {
            Button { editPortrait(key) } label: {
                VoiceDot(portrait:audio.portrait(key),animated:true,level:audio.paused ? 0 : audio.levels.last ?? 0)
                    .frame(width:92,height:92).id(key)
            }.buttonStyle(CapturePress()).disabled(blocked)
                .accessibilityLabel(tr("تعديل شخصية ","Edit character ")+key)
                .transition(reduceMotion ? .identity : .scale(scale:0.86).combined(with:.opacity))
        }
        Text(clock).font(.system(size: 56, weight: .light, design: .rounded))
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .easeOut(duration:0.18),value:audio.seconds)
            .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            .environment(\.layoutDirection,.leftToRight)
        CaptureControl(audio:audio,language:language,live:liveMode,label:actionName,
                       review:reviewTake,action:primaryAction,dismiss:{
            Touch.tap()
            audio.stop()
            reviewTake = nil
        })
        if audio.usingXVC {
            if liveMode {
                xvcLiveInfo
            } else {
                Text("X-VC · "+precision+" · "+requested(false)).font(.footnote).foregroundStyle(statusColor)
            }
        } else if audio.fitted != nil && audio.useTraining && k > 1 {
            Label(tr("مطابقة مخصّصة","Personalized matching"),systemImage:"checkmark.seal")
                .font(.footnote.weight(.medium)).foregroundStyle(statusColor)
        }
        progress
        if liveMode {
            if audio.live {
                Label(audio.liveOutput,systemImage: "speaker.wave.2.fill").foregroundStyle(statusColor)
                if !audio.liveStats.isEmpty {
                    DisclosureGroup(tr("أداء البث","Live performance")) {
                        if audio.usingXVC {
                            Text(tr("المعالجة · طول الدفعة · الانقطاعات · الصوت في الانتظار","Processing · block · underruns · queued audio"))
                            Text(tr("مدة الانتظار تخص مخازن التطبيق ولا تشمل تأخير السماعات.","Queue duration excludes hardware and Bluetooth latency."))
                                .foregroundStyle(.secondary)
                        } else { Text(tr("معالجة الدفعة · مدتها · انقطاعات الخرج","Processing · block duration · underruns")) }
                        Text(audio.liveStats).monospacedDigit().environment(\.layoutDirection,.leftToRight)
                    }.font(.footnote)
                }
            } else if !audio.preparingLive {
                Button { settings = true } label: {
                    Label(routeLabel(route),systemImage: route == .speaker ? "speaker.wave.2.fill" : "headphones")
                }.buttonStyle(.glass).disabled(blocked)
                Text(tr("مراقبة داخل التطبيق مع تأخير المعالجة. لا يُحفظ البث.","In-app monitoring with processing delay. Live audio is not saved."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        } else if let last = audio.takes.first, !audio.recording, reviewTake == nil {
            Button { audio.play(last) } label: {
                let playing = audio.active == last && !audio.paused
                Label(playing ? tr("إيقاف مؤقت","Pause") : tr("آخر تسجيل","Latest take"),systemImage: playing ? "pause.fill" : "play.fill")
            }.buttonStyle(.glass).disabled(audio.busy)
        }
    }

    @ViewBuilder private var fitControls: some View {
        if rankXVC && audio.upgrades.contains(4) {
            if !audio.takes.isEmpty {
                Menu {
                    ForEach(audio.takes,id: \.self) { url in
                        Button(audio.displayName(url,language:language)) {
                            audio.lab(.fitVoice(url))
                        }
                    }
                } label: {
                    Label(tr("ضبط الهوية من تسجيل","Fit voice from a take"),systemImage:"waveform.badge.magnifyingglass")
                }.buttonStyle(.glassProminent)
            }
            Text(tr("اختر تسجيلًا لصوتك الطبيعي مدته ٥ ثوانٍ أو أكثر. يقارن ECAPA نتائج التحويل على مقطعين ويحفظ الضبط عند تحسّن كليهما. يُستخدم في التسجيلات والبث.",
                    "Use 5+ seconds of your natural voice. ECAPA checks two converted passages and saves a fit for recordings and Live only when both improve."))
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            Text(tr("لتجربة ضبط الهوية فعّل ECAPA في الإضافات المحلية.","Enable ECAPA in Local add-ons to fit this voice."))
                .font(.footnote).foregroundStyle(.secondary)
        }
        if let fit = audio.selectedFit {
            let clean = fitClean && audio.upgrades.contains(3)
            let enabled = rankXVC && audio.upgrades.contains(4) && fit.vad == (audio.version4 && speechGate)
                && fit.strength == (clean ? Float(fitStrength) : Float(0))
            HStack {
                Label(enabled ? tr("ضبط محفوظ","Fit saved") : tr("تغيّرت الإعدادات · الضبط معلّق","Fit paused · Settings changed"),
                      systemImage:enabled ? "checkmark.seal" : "pause.circle")
                    .font(.footnote)
                Spacer()
                Button(tr("إزالة الضبط","Clear fit"),role:.destructive) { audio.removeFit() }
                    .font(.footnote)
            }
        }
    }

    private var previewControls: some View {
        VStack(alignment:.leading,spacing:10) {
            Menu {
                ForEach(audio.takes,id: \.self) { url in
                    Button(audio.displayName(url,language:language)) {
                        audio.lab(.preview(url,k),mode:requested(false))
                    }
                }
            } label: {
                Label(tr("معاينة من تسجيل · أول ٦ ثوانٍ","Preview a take · first 6 s"),systemImage:"waveform")
            }.buttonStyle(.glass)
            if audio.previewData != nil {
                HStack {
                    Button { audio.listenToSource() } label: {
                        let original = audio.active == audio.previewSource
                        Label(tr("الأصل","Original"),systemImage:original ? "stop.fill" : "play.fill")
                    }.buttonStyle(.glass)
                    Button { audio.listenToPreview() } label: {
                        Label(tr("التحويل","Converted"),systemImage:audio.playingPreview ? "stop.fill" : "play.fill")
                    }.buttonStyle(.glassProminent)
                }
            }
        }
    }

    private var characterLibrary: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(tr("الشخصيات","Characters")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(alignment:.top,spacing:14) {
                    ForEach(audio.profiles.keys.sorted(),id:\.self) { key in
                        characterButton(key)
                    }
                }.padding(.vertical,4).padding(.horizontal,2)
            }.scrollIndicators(.hidden)
        }.confirmationDialog(tr("حذف الشخصية والصورة مع الاحتفاظ بالعينات؟","Delete character and photo, keeping samples?"),
            isPresented:Binding(get:{ removingVoice != nil },set:{ if !$0 { removingVoice = nil } }),
            titleVisibility:.visible,presenting:removingVoice) { key in
                Button(tr("حذف","Delete"),role:.destructive) {
                    if let old = audio.profiles[key], !audio.profiles.contains(where:{ $0.key != key && Set($0.value) == Set(old) }) {
                        audio.forget(old)
                    }
                    audio.profiles[key] = nil
                    audio.persist()
                }
            }
    }

    private func characterButton(_ key: String) -> some View {
        let selected = audio.selectedProfile == key
        let portrait = audio.portrait(key)
        return VStack(spacing:3) {
            Button {
                withAnimation(reduceMotion ? nil : .smooth(duration:0.23)) { audio.choose(key) }
            } label: {
                VStack(spacing:6) {
                    VoiceDot(portrait:portrait,animated:selected && page == 1 && portraitDraft == nil,
                             level:selected && !audio.paused ? audio.levels.last ?? 0 : 0)
                        .frame(width:78,height:78).padding(7)
                        .background(.thinMaterial,in:RoundedRectangle(cornerRadius:24))
                        .overlay(RoundedRectangle(cornerRadius:24).stroke(selected ? portrait.tint : .clear,lineWidth:2))
                        .overlay(alignment:.topTrailing) {
                            if selected { Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.black,portrait.tint).padding(4) }
                        }
                    Text(key).font(.subheadline.weight(.medium)).lineLimit(1)
                }.frame(width:100)
            }.buttonStyle(CapturePress()).accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu {
                Button { editPortrait(key) } label: { Label(say("Rename"),systemImage:"pencil") }
                Button(role:.destructive) { removingVoice = key } label: { Label(say("Delete"),systemImage:"trash") }
            }
            Menu {
                Button { editPortrait(key) } label: {
                    Label(tr("تعديل الشخصية والاسم","Edit character and name"),systemImage:"pencil")
                }
                Button(tr("تحديث من التحديد","Replace with selection")) {
                    audio.profiles[key] = audio.selection.map { $0.lastPathComponent }
                    audio.persist()
                    audio.choose(key)
                }.disabled(audio.selection.isEmpty)
                Button(tr("حذف الشخصية","Delete character"),role:.destructive) { removingVoice = key }
            } label: {
                HStack {
                    Text(String(audio.profiles[key]?.count ?? 0)).monospacedDigit()
                    Image(systemName:"ellipsis")
                }.font(.subheadline).foregroundStyle(.secondary).frame(minWidth:60,minHeight:44)
            }.accessibilityLabel(tr("خيارات ","Options for ")+key)
        }
    }

    private var profiles: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !audio.profiles.isEmpty { characterLibrary }
            if !audio.selection.isEmpty {
                Divider()
                HStack {
                    Text(target).font(.headline).lineLimit(1)
                    Spacer()
                    Text(String(format:"%.1f s",audio.selection.reduce(0.0) { $0 + (audio.info[$1]?.duration ?? 0) }))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                if audio.usingXVC {
                    fitControls
                    Text(tr("يختار X-VC مقطعًا متصلًا بطول 5.12 ثانية من عينات شخص واحد، ويستخرج خصائصه محليًا عند التحويل.",
                            "X-VC selects one continuous 5.12 s excerpt from a single speaker’s samples and extracts its features locally on conversion."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if audio.installed {
                    DisclosureGroup(tr("التدريب والمطابقة","Training and matching")) {
                        MatchPanel(audio:audio,english:english,mode:requested(false),k:k).padding(.top,8)
                    }
                }
                if audio.hasSpeaker {
                    DisclosureGroup(tr("جودة العينات","Sample quality")) {
                        ReviewPanel(audio:audio,english:english).padding(.top,8)
                    }
                }
                if audio.installed && !audio.takes.isEmpty {
                    previewControls
                }
                HStack {
                    Button(tr("حفظ كصوت جديد","Save new profile")) {
                        editPortrait(nil)
                    }
                    Button(tr("إلغاء التحديد","Clear")) { audio.selection.removeAll() }
                }.buttonStyle(.glass)
            }
        }.disabled(blocked)
    }

    private func library(_ reference: Bool) -> some View {
        let files = reference ? audio.references : audio.takes
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                Text(say(reference ? "Voices" : "Recordings")).font(.largeTitle.weight(.semibold))
                HStack {
                    if reference {
                        Button { Task { await audio.record(reference: true) } } label: {
                            Label(audio.recording ? clock : tr("تسجيل عينة","Record"), systemImage: audio.recording ? "stop.fill" : "mic.fill")
                        }.buttonStyle(.glassProminent).disabled(audio.busy)
                    }
                    Button { openSource(reference ? .reference : .recording) } label: {
                        Label(say("Import"),systemImage:"folder.badge.plus")
                    }.buttonStyle(.glass).disabled(blocked)
                }
                if streaming {
                    Button(actionName) { audio.endMonitoring() }.buttonStyle(.glass)
                }
                if reference {
                    Text(tr("اختر عينات لشخص واحد بإذنه. ٥ ثوانٍ على الأقل للعينة و٥ دقائق للمجموعة.", "One authorized speaker. At least 5 seconds per sample, up to 5 minutes total."))
                        .font(.footnote).foregroundStyle(.secondary)
                    progress
                    profiles
                }
                else {
                    Button { if audio.installed { page = 1 } else { settings = true } } label: {
                        Label(audio.installed ? target : tr("تثبيت النماذج","Install models"), systemImage: "waveform.badge.plus")
                    }.disabled(audio.busy)
                    progress

                }
                if files.isEmpty {
                    ContentUnavailableView {
                        Label(reference ? tr("أضف صوتك الأول","Add your first voice") : tr("مكتبتك فارغة","Your library is empty"),
                              systemImage:reference ? "person.wave.2" : "waveform")
                    } description: {
                        Text(reference ? tr("اختر تسجيلًا واضحًا لشخص واحد.","Choose a clear recording of one speaker.") :
                                tr("سجّل في الاستوديو أو استورد ملفًا صوتيًا.","Record in Studio or import audio."))
                    }
                } else if reference {
                    Text(tr("عينات الصوت","Samples")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                }
                ForEach(files, id: \.self) { url in
                    clip(url, reference).disabled(blocked)
                }
            }.padding(20)
        }.studioScrollFade().background(backdrop)
    }

    private func clip(_ url: URL, _ reference: Bool) -> some View {
        let title = audio.displayName(url,language:language)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if reference {
                    Button {
                        if !audio.selection.insert(url).inserted { audio.selection.remove(url) }
                    } label: {
                        Image(systemName: audio.selection.contains(url) ? "checkmark.circle.fill" : "circle").font(.title2)
                    }.frame(minWidth:44,minHeight:44).accessibilityLabel(tr("تحديد","Select"))
                }
                Text(title).font(.headline).lineLimit(2).truncationMode(.middle)
                    .multilineTextAlignment(.leading)
                Spacer()
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up").frame(width:44,height:44) }
                Menu {
                    if !reference {
                        Button { audio.prepareShare(url) } label: {
                            Label(tr("مشاركة M4A · واتساب وغيره","Share M4A · WhatsApp and more"), systemImage: "square.and.arrow.up")
                        }
                    }
                    if reference, let info = audio.info[url] {
                        Button(tr("قص العينة","Trim sample")) { start = 0; end = info.analyzedDuration; trimURL = url }
                    }
                    Button(tr("إعادة التسمية","Rename")) { editing = url; name = title; naming = true }
                    Button(tr("حذف","Delete"), role: .destructive) { deleting = url }
                } label: { Image(systemName: "ellipsis.circle").frame(width:44,height:44) }
            }
            ClipPlayer(audio:audio,url:url,language:language)
            HStack(spacing:10) {
                Text(url.pathExtension.uppercased()).fontWeight(.semibold)
                    .padding(.horizontal,7).padding(.vertical,3)
                    .background(.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
                if let date = audio.info[url]?.created {
                    Text(date,style:.date)
                    Text(date,style:.time)
                }
            }.font(.caption).foregroundStyle(.secondary)
            if reference, let info = audio.info[url] {
                HStack(spacing:6) {
                    Text(String(format:"%.1f s > −40 dBFS",info.activeSeconds))
                        .environment(\.layoutDirection,.leftToRight)
                    if info.clipping {
                        Label(tr("احتمال قص","Possible clipping"),systemImage:"exclamationmark.triangle")
                    }
                }.font(.caption).foregroundStyle(info.clipping ? Color.orange : Color.secondary)
            }
            if !reference && audio.installed && !audio.selection.isEmpty {
                Button { audio.run(mode: requested(false), take: url, k: k) } label: {
                    Label(tr("تحويل إلى","Convert to") + " · " + target, systemImage: "waveform")
                }.buttonStyle(.glass)
            }
        }
        .padding(.horizontal,16).padding(.bottom,16).padding(.top,8)
        .background(Color(uiColor:.secondarySystemBackground),in:RoundedRectangle(cornerRadius:24))
        .contextMenu {
            Button { beginRename(url) } label: { Label(say("Rename"),systemImage:"pencil") }
            ShareLink(item:url)
            Button(role:.destructive) { deleting = url } label: { Label(say("Delete"),systemImage:"trash") }
        }
        .overlay {
            if reference && audio.selection.contains(url) {
                RoundedRectangle(cornerRadius:24).strokeBorder(statusColor.opacity(0.65),lineWidth:1.5)
                    .allowsHitTesting(false)
            }
        }
    }
}
