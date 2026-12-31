import SwiftUI
import UniformTypeIdentifiers

private struct WorkflowJSON:FileDocument {
    static let readableContentTypes:[UTType] = [.json]
    var data:Data
    init(_ data:Data) { self.data = data }
    init(configuration:ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw ComfyAudioImport.invalid }
        data = contents
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:data)
    }
}

struct ComfyWorkspace:View {
    @Bindable var p:MusicProject
    @State private var importing = false
    @State private var models = false
    @State private var exporting = false
    @State private var output:WorkflowJSON?
    @State private var document:ComfyDocument?
    @State private var query = ""
    @State private var editor = false
    @State private var editingID:String?
    @State private var text = ""
    @State private var warning:String?
    private var ar:Bool { p.language.arabic }
    private var draft:URL { p.graphFolder.appendingPathComponent("ComfyUI.json") }

    var body:some View {
        List {
            if let project = p.dubbing {
                Section(p.t("Dubbing")) {
                    ForEach(DubWorkflow.allCases) { preset in
                        Button(p.t(preset.rawValue)) { p.preset(preset) }
                            .disabled(!preset.available(project, installed:Set(DubPack.allCases.filter(\.installed))))
                    }
                }
            }
            Section {
                Button(p.t("Translate and dub"), systemImage:"translate") { open(StudioTemplate.dubbing.graph()) }
                Button(p.t("Speech to narration"), systemImage:"waveform") { open(StudioTemplate.narrator.graph()) }
                Button(p.t("Export subtitles"), systemImage:"captions.bubble") {
                    var graph = StudioTemplate.dubbing.graph()
                    graph.name = "Export subtitles"
                    graph.nodes.removeAll { $0.kind == .preview }
                    graph.links.removeAll { edge in !graph.nodes.contains { $0.id == edge.to } }
                    if let i = graph.nodes.firstIndex(where: { $0.kind == .dub }) {
                        graph.nodes[i].kind = .captions
                        graph.nodes[i].values = StepKind.captions.defaults
                    }
                    graph.layout()
                    open(graph)
                }
                Button(p.t("AI models"), systemImage:"cpu") { models = true }
                    .sheet(isPresented:$models) { DubModelsView(language:p.language,source:p.dubbing?.source ?? "en-US",target:p.dubbing?.target ?? "ar-SA") }
            } header: { Text("ComfyUI AI · Resona") }
            footer: {
                Text(ar ? "تعمل عقد التفريغ والترجمة والدبلجة محليًا داخل Resona. افتح عقدة الإخراج بعد التشغيل لمراجعة النص أو مشاركته." :
                    "Resona speech nodes run locally. Open the output node after execution to review or share subtitles. These custom nodes require Resona.")
            }
            Section {
                Button { p.advanced = true;p.panel = nil } label: {
                    HStack(spacing:14) {
                        Image(systemName:"point.3.connected.trianglepath.dotted").font(.title)
                        VStack(alignment:.leading,spacing:4) {
                            Text(p.t(p.graph.name)).font(.headline).foregroundStyle(.primary)
                            Text("\(p.graph.nodes.count) " + p.t("Nodes") + " · \(p.graph.links.count) " + p.t("Connections"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName:"arrow.up.forward")
                    }.padding(.vertical,6)
                }
                Button(ar ? "لوحة جديدة" : "New canvas",systemImage:"plus") {
                    var blank = WorkflowGraph()
                    blank.name = "ComfyUI"
                    open(blank)
                }
                Button(ar ? "قالب مزج مسارين" : "Two-track template",systemImage:"waveform") {
                    var graph = StudioTemplate.mixing.graph()
                    graph.name = "ComfyUI · Audio"
                    if let i = graph.nodes.firstIndex(where:{ $0.kind == .mix }) {
                        graph.nodes[i].kind = .audioMerge
                        graph.nodes[i].values = StepKind.audioMerge.defaults
                    }
                    if let i = graph.nodes.firstIndex(where:{ $0.kind == .limiter }) {
                        graph.nodes[i].kind = .gain
                        graph.nodes[i].values = StepKind.gain.defaults
                    }
                    graph.layout()
                    open(graph)
                }
                Button(p.t("Templates"),systemImage:"square.grid.2x2") { p.advanced = true;p.panel = .templates }
                Button(p.t("Workflows"),systemImage:"folder") { p.save();p.refresh();p.advanced = true;p.panel = .files }
            }
            Section {
                Button(ar ? "استيراد مخطط أو API JSON" : "Import workflow or API JSON",systemImage:"square.and.arrow.down") { importing = true }
                Button(ar ? "تصدير مخطط ComfyUI المرئي" : "Export ComfyUI workflow",systemImage:"point.3.connected.trianglepath.dotted") {
                    do { export(try ComfyAudioImport.visualExport(p.graph)) }
                    catch { p.error = error.localizedDescription }
                }
                Button(ar ? "تصدير اللوحة بصيغة API" : "Export canvas as API JSON",systemImage:"square.and.arrow.up") {
                    do { export(try ComfyAudioImport.export(p.graph)) }
                    catch { p.error = error.localizedDescription }
                }
            } footer: {
                Text(ar ? "يعمل الصوت المتوافق محليًا بتردد 48 kHz. اختر الملفات من جديد بعد الاستيراد. تُستبدل أسماء التسجيلات بأسماء عامة عند تصدير اللوحة." :
                    "Compatible audio runs locally at 48 kHz. Relink inputs after import. Canvas export uses placeholder audio filenames.")
            }
            if let document { source(document) }
            else {
                Section {
                    Button(ar ? "إنشاء مستند API" : "Create API document",systemImage:"doc.badge.plus") {
                        text = Self.example
                        editingID = nil
                        editor = true
                    }
                }
            }
        }.studioScrollFade()
        .navigationTitle(p.dubbing == nil ? p.t("ComfyUI Studio") : "ComfyUI AI")
        .searchable(text:$query,prompt:ar ? "بحث في عقد الملف" : "Find document nodes")
        .onAppear {
            if let data = p.comfyDocument ?? (try? Data(contentsOf:draft)) { load(data) }
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json,.data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size <= 4_000_000 else { throw ComfyAudioImport.invalid }
                load(try Data(contentsOf:url))
            } catch { p.error = error.localizedDescription }
        }
        .fileExporter(isPresented:$exporting,document:output,contentType:.json,defaultFilename:"ComfyUI") { result in
            if case .failure(let error) = result { p.error = error.localizedDescription }
        }
        .sheet(isPresented:$editor) { jsonEditor }
    }

    @ViewBuilder private func source(_ doc:ComfyDocument) -> some View {
        Section {
            NavigationLink {
                ComfyMap(document:doc,arabic:ar,edit:edit) { id,position in
                    do {
                        guard var changed = try JSONSerialization.jsonObject(with:doc.editing(id)) as? [String:Any] else { throw ComfyAudioImport.invalid }
                        changed["pos"] = [Double(position.x),Double(position.y)]
                        load(try doc.editing(id,change:changed))
                    } catch { p.error = error.localizedDescription }
                }
            } label: {
                Label(ar ? "خريطة جميع العقد" : "All-node map",systemImage:"map")
            }
            Button(ar ? "فتح نسخة صوتية في اللوحة" : "Open audio copy in canvas",systemImage:"rectangle.connected.to.line.below") {
                do { open(try ComfyAudioImport.read(doc.data)) }
                catch { p.error = error.localizedDescription }
            }
            Button(ar ? "تحرير المستند كاملًا" : "Edit full document",systemImage:"curlybraces") { edit(nil) }
            Button(ar ? "حفظ مسودة محلية" : "Save local draft",systemImage:"internaldrive") {
                do {
                    if (try? Data(contentsOf:draft)) != doc.data { try doc.data.write(to:draft,options:.atomic) }
                    Touch.tap()
                } catch { p.error = error.localizedDescription }
            }
            Button(ar ? "تصدير المستند" : "Export document",systemImage:"square.and.arrow.up") { export(doc.data) }
        } header: {
            Text(doc.visual ? "ComfyUI · Workflow" : "ComfyUI · API")
        } footer: {
            Text(ar ? "يمكن تحرير عقد النماذج والإضافات الخارجية وحفظها دون تشغيلها. راجع النصوص والمسارات قبل مشاركة الملف الأصلي." :
                "External model and extension nodes can be edited and saved without running them. Check prompts and paths before sharing the source.")
        }
        Section(p.t("Nodes")) {
            ForEach(doc.items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.contains(query) }) { item in
                Button { edit(item.id) } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                        HStack {
                            Text("#"+item.id)
                            if !item.inputs.isEmpty { Text("← "+item.inputs.joined(separator:", ")).lineLimit(1) }
                            Spacer()
                            if ComfyAudioImport.mapping[item.name] == nil { Text(ar ? "تحرير فقط" : "Edit only") }
                        }.font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight:44)
                }
                if item.name == "TextEncodeAceStepAudio1.5" {
                    Button(ar ? "نسخ الوصف والكلمات والإعدادات إلى مشروع SFT جديد" : "Copy prompt, lyrics and settings to a new SFT project") {
                        do { open(try doc.song(item.id)) } catch { p.error = error.localizedDescription }
                    }
                }
            }
        }
    }

    private var jsonEditor:some View {
        NavigationStack {
            TextEditor(text:$text)
                .font(.system(.footnote,design:.monospaced))
                .environment(\.layoutDirection,.leftToRight)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .padding(.horizontal,12)
                .navigationTitle(editingID.map { "#"+$0 } ?? "JSON")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button(p.t("Cancel")) { editor = false } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button(p.t("Save")) {
                            do {
                                var data = Data(text.utf8)
                                guard data.count <= 4_000_000 else { throw ComfyAudioImport.invalid }
                                if let editingID,let document {
                                    guard let change = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw ComfyAudioImport.invalid }
                                    data = try document.editing(editingID,change:change)
                                }
                                let updated = try ComfyDocument(data)
                                document = updated
                                p.comfyDocument = data
                                editor = false
                            } catch { warning = error.localizedDescription }
                        }
                    }
                }
                .alert("JSON",isPresented:Binding(get:{warning != nil},set:{ if !$0 { warning = nil } })) {
                    Button(p.t("Done")) { warning = nil }
                } message: { Text(warning ?? "") }
        }
    }

    private func open(_ graph:WorkflowGraph) {
        p.advanced = true
        p.open(graph,fit:true)
    }
    private func export(_ data:Data) { output = WorkflowJSON(data); exporting = true }
    private func load(_ data:Data) {
        do {
            let updated = try ComfyDocument(data)
            document = updated
            p.comfyDocument = data
        } catch { p.error = error.localizedDescription;p.comfyDocument = nil }
    }
    private func edit(_ id:String?) {
        do {
            guard let document else { return }
            text = String(decoding:try document.editing(id),as:UTF8.self)
            editingID = id
            editor = true
        } catch { p.error = error.localizedDescription }
    }
    private static let example = """
    {
      "1": {"class_type":"LoadAudio","inputs":{"audio":"input.wav"}},
      "2": {"class_type":"PreviewAudio","inputs":{"audio":["1",0]}}
    }
    """
}
