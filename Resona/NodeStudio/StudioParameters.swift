import SwiftUI
import UniformTypeIdentifiers

struct SimpleMusicView:View {
    @Bindable var p:MusicProject
    let space:Namespace.ID
    private var simple:[WorkflowNode] { p.graph.nodes.filter { !$0.kind.defaults.isEmpty } }

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text(p.t(p.graph.name)).font(.largeTitle.weight(.semibold))
                    .fixedSize(horizontal:false,vertical:true)
                ForEach(simple.filter { [.prompt,.lyrics,.details,.audio,.voice,.transcribe,.translate,.captions].contains($0.kind) }) { node in
                    section(node)
                }
                if let encoder = p.graph.nodes.first(where:{$0.kind == .encode}),
                    p.graph.upstream(encoder.id,4) == nil && p.graph.upstream(encoder.id,5) == nil {
                    MusicReferencePicker(p:p,audio:p.audio,encoder:encoder.id)
                    Button(p.t("Personal voice"),systemImage:"person.wave.2") { reference(.voice,encoder.id,5) }
                        .frame(minHeight:44)
                }
                DisclosureGroup(p.t("Advanced settings")) {
                    ForEach(simple.filter { ![.prompt,.lyrics,.details,.audio,.voice,.transcribe,.translate,.captions].contains($0.kind) }) { node in
                        section(node)
                    }
                    Button(p.t("All workflow nodes")+" · \(p.graph.nodes.count)") { p.panel = .list }
                        .frame(minHeight:44)
                }.font(.headline)
                if p.graph.nodes.contains(where:{ $0.kind == .model }) {
                    Text(p.ready ? "ACE-Step 1.5 SFT · Core ML" : p.t("Model details"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(20)
        }.studioScrollFade().scrollDismissesKeyboard(.interactively).tint(.teal)
    }

    private func reference(_ kind:StepKind,_ id:UUID,_ slot:Int) {
        p.pending = MusicPort(id:id,slot:slot)
        p.add(kind)
        p.graph.layout()
        p.fitOnOpen = true
        if let node = p.selected.first { p.panel = .inspect(node) }
    }
    private func section(_ node:WorkflowNode) -> some View {
        let links = p.graph.links.filter { $0.from == node.id && $0.slot == 4 && p.graph.node($0.to)?.kind == .encode }
        let reference = node.kind == .audio && !links.isEmpty
        return VStack(alignment:.leading,spacing:10) {
            Label(p.t(reference ? "Music reference" : node.kind.title),systemImage:reference ? "music.note" : node.kind.symbol)
                .font(.headline).foregroundStyle(.primary)
            StudioParameters(p:p,node:node,audio:p.audio)
            if reference {
                Text(p.t("Reference hint")).font(.footnote).foregroundStyle(.secondary)
                if let link = links.first,links.count == 1 {
                    Button(p.t("Disconnect"),systemImage:"link.badge.minus") {
                        p.snapshot()
                        p.graph.links.removeAll { $0 == link }
                        if !p.graph.links.contains(where:{ $0.from == node.id }) {
                            p.graph.nodes.removeAll { $0.id == node.id }
                        }
                        Touch.tap()
                    }.frame(minHeight:44).disabled(p.busy || p.importingAudio)
                }
            }
        }
        .padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
        .matchedGeometryEffect(id:node.id,in:space,properties:.frame)
    }
}

private struct MusicReferencePicker: View {
    let p:MusicProject
    @ObservedObject var audio:AudioStudio
    let encoder:UUID
    @State private var importing = false

    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Label(p.t("Music reference"),systemImage:"music.note").font(.headline)
            Text(p.t("Reference hint")).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button(p.t("Browse files"),systemImage:"folder") { importing = true }
                Spacer()
                if !audio.takes.isEmpty {
                    Menu {
                        ForEach(audio.takes,id:\.self) { url in
                            Button(audio.displayName(url,language:p.language)) { p.attachMusic(url,to:encoder) }
                        }
                    } label: { Label(p.t("Recordings"),systemImage:"waveform") }
                }
            }.frame(minHeight:44)
            .disabled(p.busy || audio.busy || audio.recording)
            .fileImporter(isPresented:$importing,allowedContentTypes:[.audio]) { result in
                do { p.importMusic(try result.get(),to:encoder) }
                catch { p.error = error.localizedDescription }
            }
        }.padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:20))
    }
}

struct StudioParameters:View {
    let p:MusicProject
    let node:WorkflowNode
    @ObservedObject var audio:AudioStudio
    @State private var importing = false
    @State private var models = false

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if node.kind == .projectLines, let project = p.dubbing {
                Text(p.projectTitle(project)).font(.headline)
                Text(project.source + " → " + project.target).font(.caption)
                if project.cues.isEmpty {
                    let engine = DubRecognition(rawValue: project.recognition ?? "") ?? .automatic
                    let selected = engine == .automatic ? (DubPack.whisper.installed ? DubRecognition.whisper : .apple) : engine
                    LabeledContent(p.t("Recognition"), value:selected.rawValue)
                    Text(p.language.arabic ? "لتغيير المحرّك افتح لغات المشروع." : "Change the recognizer in project languages.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(p.language.arabic ? "تُستخدم الجمل المحفوظة دون إعادة التفريغ." : "Saved lines are reused without transcribing again.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if [.projectLines,.proofread,.verifySpeech,.punctuation,.transcribe,.translate].contains(node.kind) {
                Button(p.t("AI models"),systemImage:"cpu") { models = true }
                    .frame(minHeight:44)
                    .sheet(isPresented:$models) {
                        DubModelsView(language:p.language,
                            source:p.dubbing?.source ?? p.graph.nodes.first(where:{ $0.kind == .transcribe })?.text("Speech language") ?? "en-US",
                            target:p.graph.nodes.first(where:{ $0.kind == .translate })?.text("Target language") ?? p.dubbing?.target ?? "ar-SA")
                    }
            }
            ForEach(node.kind.defaults.keys.sorted(),id:\.self) { key in
                let binding = p.bind(node.id,key)
                if let slot = node.kind.inputs.firstIndex(where:{ $0.name == key || ($0.name == "Switch" && key == "Input") }),
                   let id = p.graph.upstream(node.id,slot),let linked = p.graph.node(id),let parameter = linked.kind.parameter {
                    LabeledContent(p.t(key),value:linked.text(parameter))
                    Label(p.t(linked.kind.title),systemImage:"link").font(.caption).foregroundStyle(.secondary)
                } else if key == "Recognition" {
                    picker(key,DubRecognition.allCases.map(\.rawValue),binding)
                } else if key == "Speech language" || key == "Target language" {
                    DubLocalePicker(name:p.t(key),language:p.language,selection:binding)
                } else if key == "Translator" {
                    picker(key,["Apple Translation","Apple Intelligence"],binding)
                } else if key == "Video mix" {
                    picker(key,["Voice only","Duck original","Two audio tracks","Burn subtitles","Background stem"],binding)
                } else if key == "Format" {
                    picker(key,["srt","vtt","ass"],binding)
                } else if key == "Compute" { picker(key,StepKind.compute,binding) }
                else if key == "Operation" { picker(key,["add","subtract","multiply","mean"],binding) }
                else if key == "Input" { picker(key,["A","B"],binding) }
                else if key == "Profile" {
                    picker(key,[""]+audio.profiles.keys.sorted(),binding)
                    if audio.profiles.isEmpty { Text(p.t("Create a voice in Voices")).font(.footnote) }
                } else if key == "Recording" {
                    Picker(p.t(key),selection:binding) {
                        Text(p.t("Choose audio")).tag("")
                        ForEach(audio.takes,id:\.self) { url in
                            Text(audio.names[url.lastPathComponent] ?? url.lastPathComponent).tag(url.lastPathComponent)
                        }
                    }
                    if let url = audio.takes.first(where:{ $0.lastPathComponent == binding.wrappedValue }) {
                        let playing = audio.active == url && !audio.paused
                        Button(p.t(playing ? "Pause" : "Preview"),systemImage:playing ? "pause.fill" : "play.fill") {
                            audio.play(url)
                        }.frame(minHeight:44).disabled(audio.recording || audio.busy || p.busy)
                    }
                    HStack {
                        Button(p.t("Browse files"),systemImage:"folder") { importing = true }.disabled(audio.recording)
                        Spacer()
                        Button(p.t(audio.recording ? "Stop":"Record now"),systemImage:audio.recording ? "stop.fill":"mic") {
                            p.capture(node.id)
                        }
                    }.frame(minHeight:44).disabled(p.busy || audio.busy)
                    .fileImporter(isPresented:$importing,allowedContentTypes:[.audio]) { result in
                        do {
                            p.importMusic(try result.get(),to:node.id)
                        } catch { p.error = error.localizedDescription }
                    }

                } else if let range = StepKind.ranges[key] {
                    numeric(key,range,binding)
                } else {
                    TextField(p.t(key),text:binding,axis:.vertical)
                        .lineLimit(key == "Lyrics" || key == "Description" ? 3...12 : 1...3)
                        .accessibilityLabel(p.t(key)).frame(minHeight:44)
                    if key == "Language" { Text(p.t("Language hint")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }.font(.body).buttonStyle(.borderless)
    }

    private func picker(_ title:String,_ values:[String],_ binding:Binding<String>) -> some View {
        Picker(p.t(title),selection:binding) {
            ForEach(values,id:\.self) { value in Text(value.isEmpty ? p.t("Choose") : value).tag(value) }
        }.frame(minHeight:44)
    }
    private func numeric(_ key:String,_ range:ClosedRange<Double>,_ field:Binding<String>) -> some View {
        let whole = ["Seed","Steps","Duration","BPM","Hz"].contains(key)
        let amount = Binding<Double>(get:{ min(range.upperBound,max(range.lowerBound,Double(field.wrappedValue) ?? range.lowerBound)) },
                                      set:{ field.wrappedValue = String(format:whole ? "%.0f":"%.2f",$0) })
        return VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(p.t(key))
                Spacer()
                TextField(p.t(key),text:field).keyboardType(whole ? .numberPad:.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing).monospacedDigit().frame(width:key == "Seed" ? 135:78,height:44)
                if key == "Seed" {
                    Button { field.wrappedValue = String(Int.random(in:0...2147483647)) } label: {
                        Image(systemName:"dice").frame(width:44,height:44)
                    }.accessibilityLabel(p.t("Random seed"))
                }
            }
            if key != "Seed" {
                Slider(value:amount,in:range,step:whole ? 1:0.05).accessibilityLabel(p.t(key))
            }
        }
    }
}

struct StudioPanel:View {
    @Bindable var p:MusicProject
    let panel:MusicPanel
    @State private var query = ""
    @State private var confirm = false
    private var matches:[StepKind] {
        StepKind.allCases.filter { kind in
            p.compatible(kind) && (query.isEmpty || p.t(kind.title).localizedCaseInsensitiveContains(query) || kind.title.localizedCaseInsensitiveContains(query))
        }
    }
    var body:some View {
        NavigationStack {
            Group {
                switch panel {
                case .comfy: ComfyWorkspace(p:p)
                case .cache: RenderStorage(p:p)
                case .library:library
                case .inspect(let id): inspector(id)
                case .templates:templates
                case .files:files
                case .jobs:jobs
                case .list:nodeList
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button(p.t("Done")) { p.panel = nil } } }
            .alert(p.studioTitle,isPresented:Binding(get:{p.error != nil},set:{ if !$0 {p.error = nil} })) {
                Button(p.t("Done")) { p.error = nil }
            } message: { Text(p.error ?? "") }
        }.scrollEdgeEffectStyle(.soft,for:.vertical).tint(.teal)
    }

    private var nodeList:some View {
        List(p.graph.nodes.filter { query.isEmpty || p.t($0.kind.title).localizedCaseInsensitiveContains(query) }) { node in
            Button {
                p.selected = [node.id]
                p.focus(p.selected)
                p.panel = .inspect(node.id)
            } label: {
                VStack(alignment:.leading) {
                    Label(p.t(node.kind.title),systemImage:node.kind.symbol)
                    Text(node.note.isEmpty ? p.t(p.states[node.id] ?? "Idle"):node.note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }.studioScrollFade().searchable(text:$query).navigationTitle(p.t("Nodes"))
    }
    private var library:some View {
        List {
            if query.isEmpty {
                section("Favorites",p.favorites.compactMap(StepKind.init(rawValue:)).filter { p.compatible($0) })
                section("Recent",p.recent.compactMap(StepKind.init(rawValue:)).filter { p.compatible($0) })
            }
            ForEach(["Inputs","Models","Music","Dubbing","Voice","Conditioning","Audio effects","Utilities","Outputs"],id:\.self) { category in
                section(category,matches.filter { $0.category == category })
            }
        }.studioScrollFade().searchable(text:$query).navigationTitle(p.t("Add node"))
    }
    @ViewBuilder private func section(_ title:String,_ kinds:[StepKind]) -> some View {
        if !kinds.isEmpty {
            Section(p.t(title)) {
                ForEach(kinds) { kind in
                    let favorite = p.favorites.contains(kind.rawValue)
                    HStack {
                        Button {
                            withAnimation(.snappy(duration:0.24)) { p.add(kind) }
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Label(p.t(kind.title),systemImage:kind.symbol).foregroundStyle(.primary)
                                Text(description(kind)).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }
                        Button {
                            if favorite { p.favorites.removeAll { $0 == kind.rawValue } }
                            else { p.favorites.append(kind.rawValue) }
                            UserDefaults.standard.set(p.favorites,forKey:"NodeFavorites")
                        } label: { Image(systemName:favorite ? "star.fill":"star").frame(width:44,height:44) }
                            .accessibilityLabel(p.t("Favorites"))
                    }.buttonStyle(.borderless)
                }
            }
        }
    }
    private func description(_ kind:StepKind) -> String {
        if [.model,.encode,.sample,.vaeEncode,.decode].contains(kind) {
            return "ACE-Step · "+p.t(p.ready ? "Installed":"Download required")
        }
        let packs: [StepKind:DubPack] = [.verifySpeech:.qwen,.punctuation:.marks,.proofread:.proof]
        if let pack = packs[kind] { return pack.title + " · " + p.t(pack.installed ? "Installed":"Download required") }
        if kind == .conversion { return p.audio.installed ? (p.audio.usingXVC ? "X-VC":"Classic") : p.t("Download required")+" · X-VC" }
        return (kind.inputs.map { p.t($0.name) }+[p.t(kind.output.rawValue)]).joined(separator:" → ")
    }
    private var templates:some View {
        List {
            if let project = p.dubbing {
                Section(p.t("Dubbing")) {
                    ForEach(DubWorkflow.allCases) { preset in
                        Button { p.preset(preset) } label: {
                            Label(p.t(preset.rawValue),systemImage:preset == .movie ? "film" : "point.3.connected.trianglepath.dotted")
                                .frame(minHeight:44)
                        }.disabled(!preset.available(project, installed:Set(DubPack.allCases.filter(\.installed))))
                    }
                }
                Section(p.t("AI models")) {
                    ForEach([DubPack.qwen,.marks,.proof]) { pack in
                        LabeledContent(pack.title,value:p.t(pack.installed ? "Installed":"Download required"))
                    }
                }
            } else {
                ForEach(StudioTemplate.allCases) { entry in
                    Button { p.open(entry.graph(),fit:true) } label: {
                        VStack(alignment:.leading,spacing:5) {
                            Text(p.t(entry.rawValue)).font(.headline).foregroundStyle(.primary)
                            Text(entry.summary).font(.caption).foregroundStyle(.secondary)
                            if entry.needsACE && !p.ready { Text(p.t("Download required")+" · 7.47 GB").font(.caption) }
                        }
                    }
                }
            }
        }.studioScrollFade().navigationTitle(p.t("Templates"))
    }
    private var files:some View {
        List {
            Section {
                TextField(p.t("Name"),text:$p.graph.name).onChange(of:p.graph.name) { p.scheduleSave() }
                Button(p.t("Save")) { p.save();p.refresh() }
                Button(p.t("Duplicate")) { var copy = p.graph;copy.id = UUID();copy.name += " 2";p.open(copy) }
                ShareLink(item:p.file(p.graph)) { Label(p.t("Share workflow"),systemImage:"square.and.arrow.up") }
            }
            Section(p.t("History")) {
                ForEach(p.saved) { g in
                    Button { p.open(g) } label: { Text(p.t(g.name)) }
                }
            }
        }.studioScrollFade().navigationTitle(p.t("Workflows"))
    }
    private var jobs:some View {
        List {
            if p.busy {
                Text(p.detail)
                Button(p.t("Stop"),role:.destructive) { p.cancel() }.disabled(p.stopping)
            }
            ForEach(p.jobs.indices,id:\.self) { index in
                HStack {
                    Text(p.t(p.jobs[index].0.name))
                    Spacer()
                    Button(p.t("Cancel")) { if p.jobs.indices.contains(index) { p.jobs.remove(at:index) } }
                }
            }
            Section(p.t("Execution log")) {
                ForEach(Array(p.log.enumerated().reversed()),id:\.offset) { item in
                    Text(item.element).font(.caption.monospacedDigit())
                }
            }
        }.studioScrollFade().navigationTitle(p.t("Queue"))
    }
    @ViewBuilder private func inspector(_ id:UUID) -> some View {
        if let node = p.graph.node(id) {
            List {
                Section {
                    StudioParameters(p:p,node:node,audio:p.audio)
                    if node.kind.bypassable {
                        Toggle(p.t("Bypass"),isOn:Binding(get:{node.bypass},set:{ value in p.update(id){ $0.bypass = value } }))
                    }
                    TextField(p.t("Note"),text:Binding(get:{node.note},set:{ value in p.update(id){ $0.note = value } }))
                    Button(p.t("Reset")) { p.update(id) { $0.values = node.kind.defaults } }
                } footer: { Text(description(node.kind)) }
                Section(p.t("Connections")) {
                    ForEach(node.kind.inputs.indices,id:\.self) { slot in
                        let port = node.kind.inputs[slot]
                        Menu {
                            ForEach(p.graph.nodes.filter { $0.kind.output == port.type && $0.id != id }) { src in
                                Button(p.t(src.kind.title)+" · "+String(src.id.uuidString.prefix(4))) {
                                    p.pending = MusicPort(id:src.id)
                                    p.port(MusicPort(id:id,slot:slot))
                                }
                            }
                            Button(p.t("Insert node")) { p.pending = MusicPort(id:id,slot:slot);p.panel = .library }
                            Button(p.t("Disconnect"),role:.destructive) {
                                p.snapshot();p.graph.links.removeAll { $0.to == id && $0.slot == slot }
                            }
                        } label: {
                            let src = p.graph.upstream(id,slot).flatMap(p.graph.node)
                            LabeledContent(p.t(port.name),value:src.map { p.t($0.kind.title) } ?? p.t(port.optional ? "Optional":"Required"))
                        }
                    }
                    Button(p.t("Connect output")) { p.pending = MusicPort(id:id);p.panel = .library }
                }
                if let file = p.subtitleFiles[id] {
                    ShareLink(item:file) { Label(p.t(node.kind == .dubMovie ? "Export dubbed video":"Export subtitles"),systemImage:"square.and.arrow.up") }
                }
                if let transcript = p.transcripts[id] {
                    Section(p.t("Transcript")) {
                        if let engine = transcript.cues.first?.recoveryEngine {
                            Label(DubUpdate.display("Recovery · " + engine, arabic: p.language.arabic), systemImage: "arrow.triangle.2.circlepath")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(transcript.cues) { cue in
                            VStack(alignment:.leading,spacing:6) {
                                Text(DubCue.timestamp(cue.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(cue.source)
                                if !cue.translation.isEmpty { Text(cue.translation).foregroundStyle(.tint) }
                                if let alternative = cue.qwenSuggestion { Text("Qwen3-ASR · " + alternative).font(.footnote) }
                                if let proposed = cue.proofSource { Text("Qwen3.5 · " + proposed).font(.footnote) }
                                if let proposed = cue.proofTranslation { Text("Qwen3.5 · " + proposed).font(.footnote) }
                                if let alternate = cue.alternative {
                                    Text("OmniASR · " + alternate).font(.footnote).foregroundStyle(.secondary)
                                }
                            }.textSelection(.enabled)
                        }
                    }
                }
                if let url = p.results[id] { StudioPlayer(audio:p.audio,url:url,wave:[],language:p.language) }
                Button(p.t("Run branch"),systemImage:"play") { p.panel = nil;p.enqueue(id) }.disabled(p.installing)
                Button(p.t("Duplicate")) { p.selected = [id];p.copy();p.paste();p.panel = nil }
                Button(p.t("Delete"),role:.destructive) { confirm = true }
                    .confirmationDialog(p.t("Delete"),isPresented:$confirm) {
                        Button(p.t("Delete"),role:.destructive) { p.selected = [id];p.remove();p.panel = nil }
                    }
            }.studioScrollFade().navigationTitle(p.t(node.kind.title))
        }
    }
}
