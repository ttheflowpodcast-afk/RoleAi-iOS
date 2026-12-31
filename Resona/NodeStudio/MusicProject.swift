import SwiftUI
import Observation

enum MusicPanel:Identifiable,Equatable {
    case inspect(UUID), library, files, jobs, templates, list, comfy, cache
    var id:String { String(describing:self) }
}
struct MusicPort:Equatable {
    let id:UUID
    var slot:Int?
}

@Observable @MainActor
final class MusicProject {
    var graph = StudioTemplate.instrumental.graph()
    var advanced = false
    var panel:MusicPanel?
    var selected = Set<UUID>()
    var multi = false
    var pending:MusicPort?
    var cursor:CGPoint?
    var size = CGSize(width:380,height:600)
    var history = [WorkflowGraph]()
    var future = [WorkflowGraph]()
    var clipboard:WorkflowGraph?
    var transcripts = [UUID:DubProject]()
    var subtitleFiles = [UUID:URL]()
    var results = [UUID:URL]()
    var states = [UUID:String]()
    var wave = [Float]()
    var preview:URL?
    var spectrum = false
    var recording = false
    var importingAudio = false
    var captureTarget:UUID?
    var previousTakes = Set<URL>()
    var error:String?
    var detail = ""
    var log = [String]()
    var started:Date?
    var jobs = [(WorkflowGraph,UUID?)]()
    var current:Task<Void,Never>?
    private var stopReason: String?
    var installing = false
    var ready = ACEPackage.installed
    var favorites = UserDefaults.standard.stringArray(forKey:"NodeFavorites") ?? []
    var recent = UserDefaults.standard.stringArray(forKey:"NodeRecent") ?? []
    var saved = [WorkflowGraph]()
    var importing = false
    var comfyDocument:Data?
    var fitOnOpen = true
    let dubbing: DubProject?
    var graphFolder: URL { dubbing?.folder.appendingPathComponent("Nodes", isDirectory:true) ?? Self.folder }
    var studioTitle: String { dubbing == nil ? t("Music Studio") : "ComfyUI AI" }

    func preset(_ preset: DubWorkflow) {
        guard let dubbing else { return }
        advanced = true
        open(preset.graph(dubbing,installed:Set(DubPack.allCases.filter(\.installed))),fit:true)
    }

    let audio:AudioStudio
    let language:Language
    @ObservationIgnored private var activity: StudioActivity?
    @ObservationIgnored let worker = WorkflowExecutor()
    @ObservationIgnored var autosave:Task<Void,Never>?
    @ObservationIgnored private var editStart:WorkflowGraph?
    @ObservationIgnored private var lastField = ""
    @ObservationIgnored private var lastChange = Date.distantPast
    var busy:Bool { current != nil }
    var stopping:Bool { busy && stopReason != nil }

    func projectTitle(_ project: DubProject) -> String {
        let stem = (project.title as NSString).deletingPathExtension
        if stem.isEmpty || UUID(uuidString: stem) != nil {
            return t(project.movie == nil ? "Subtitle project" : "Video project")
        }
        return project.title
    }

    init(audio:AudioStudio,language:Language,dubbing:DubProject? = nil) {
        self.dubbing = dubbing
        self.audio = audio
        self.language = language
        do {
            if let dubbing {
                advanced = true
                let installed = Set(DubPack.allCases.filter(\.installed))
                let launch: DubWorkflow = installed.isDisjoint(with: [.marks,.proof,.qwen]) ? .project : .check
                graph = launch.graph(dubbing, installed:installed)
            }
            var folder = graphFolder
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try folder.setResourceValues(flags)
            refresh()
            if let last = saved.first {
                graph = last
                fitOnOpen = dubbing != nil && graph.fitLegacyDialogue()
            }
        } catch { self.error = error.localizedDescription }
    }

    func t(_ key:String) -> String {
        language.arabic ? MusicCopy.ar[key] ?? language.text(key) : MusicCopy.en[key] ?? language.text(key)
    }
    static var folder:URL { URL.applicationSupportDirectory.appendingPathComponent("MusicWorkflows") }
    func file(_ g:WorkflowGraph) -> URL { graphFolder.appendingPathComponent(g.id.uuidString+".resonaworkflow") }
    func save() {
        autosave?.cancel()
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(graph)
            if (try? Data(contentsOf:file(graph))) == data { return }
            _ = try WorkflowGraph.read(data)
            try data.write(to:file(graph),options:.atomic)
        } catch { self.error = error.localizedDescription }
    }
    func attachMusic(_ url:URL, to encoder:UUID) {
        do {
            var next = graph
            try next.attachMusic(url.lastPathComponent,to:encoder)
            snapshot()
            graph = next
            fitOnOpen = true
            Touch.tap()
        } catch { self.error = error.localizedDescription }
    }

    func importMusic(_ source:URL, to target:UUID) {
        guard !busy,!audio.recording,!audio.busy else { return }
        let project = graph.id
        captureTarget = nil
        audio.add([source],reference:false) { [weak self] url in
            guard let self, self.graph.id == project else { return }
            if self.graph.node(target)?.kind == .encode { self.attachMusic(url,to:target) }
            else { self.bind(target,"Recording").wrappedValue = url.lastPathComponent }
        }
    }

    func capture(_ node:UUID) {
        if audio.recording { audio.stop();return }
        previousTakes = Set(audio.takes)
        captureTarget = node
        Task { await audio.record(reference:false) }
    }
    func acceptTake(_ takes:[URL]) {
        guard let id = captureTarget,let take = takes.first(where:{ !previousTakes.contains($0) }) else { return }
        bind(id,"Recording").wrappedValue = take.lastPathComponent
        captureTarget = nil
    }
    func scheduleSave() {
        autosave?.cancel()
        autosave = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(1250))
            if !Task.isCancelled,let self,(try? self.graph.ordered()) != nil { self.save() }
        }
    }
    func refresh() {
        let urls = (try? FileManager.default.contentsOfDirectory(at:graphFolder,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
        func date(_ url:URL) -> Date { (try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        saved = urls.filter { $0.pathExtension == "resonaworkflow" }.sorted { date($0)>date($1) }
            .compactMap { try? WorkflowGraph.read(Data(contentsOf:$0)) }
    }
    func open(_ new:WorkflowGraph,fit:Bool = false) {
        guard !busy else { return }
        save()
        graph = new
        history = []; future = []; selected = []; pending = nil
        transcripts = [:]; subtitleFiles = [:]
        results = [:]; states = [:]; preview = nil; wave = []
        panel = nil
        fitOnOpen = fit
        if advanced && fit { focus() }
        save()
    }
    func load(_ url:URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let bytes = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,bytes <= 4_000_000 else { throw Issue(t("Invalid workflow")) }
            let data = try Data(contentsOf:url)
            let isComfy = url.pathExtension.lowercased() == "json" && (try? JSONDecoder().decode(WorkflowGraph.self,from:data)) == nil
            if isComfy {
                comfyDocument = data
                advanced = true
                panel = .comfy
                return
            }
            var new = try WorkflowGraph.read(data)
            new.id = UUID()
            // Imported workflows never bind local recordings or profiles without selection.
            for i in new.nodes.indices {
                switch new.nodes[i].kind {
                case .voice:new.nodes[i].values["Profile"] = ""
                case .audio:new.nodes[i].values["Recording"] = ""
                default:break
                }
            }
            open(new,fit:isComfy)
        } catch { self.error = t("Invalid workflow")+" · "+error.localizedDescription }
    }

    func snapshot(_ field:String = "") {
        if field.isEmpty || field != lastField || Date().timeIntervalSince(lastChange)>0.8 {
            history.append(graph)
            if history.count > 48 { history.removeFirst() }
        }
        lastField = field; lastChange = Date()
        future.removeAll()
        scheduleSave()
    }
    func undo(_ redo:Bool = false) {
        if redo, let g = future.popLast() { history.append(graph); graph = g }
        else if !redo,let g = history.popLast() { future.append(graph); graph = g }
        lastField = ""; selected = []; pending = nil
        scheduleSave()
    }

    func bind(_ id:UUID,_ key:String) -> Binding<String> {
        Binding(get:{ self.graph.node(id)?.text(key) ?? "" },set:{ text in
            guard let i = self.graph.nodes.firstIndex(where:{ $0.id == id }) else { return }
            self.snapshot(id.uuidString+key)
            self.graph.nodes[i].values[key] = text
        })
    }
    func update(_ id:UUID,_ change:(inout WorkflowNode)->Void) {
        guard let i = graph.nodes.firstIndex(where:{ $0.id == id }) else { return }
        snapshot()
        change(&graph.nodes[i])
    }
    func focus(_ selection:Set<UUID> = []) {
        let rect = graph.bounds(selection)
        guard !rect.isNull else { return }
        let width = rect.width + (selection.isEmpty && graph.dialogueChain ? 70 : 0)
        graph.camera = StudioCamera(center:CGPoint(x:rect.midX,y:rect.midY),zoom:max(0.025,min(1.3,(size.width-42)/width,(size.height-55)/rect.height)))
        fitOnOpen = false
        scheduleSave()
    }
    func select(_ node:WorkflowNode) {
        let group = Set(graph.nodes.filter { $0.id == node.id || (node.group != nil && $0.group == node.group) }.map(\.id))
        if multi { selected.formSymmetricDifference(group) } else { selected = group }
    }
    func beginMove(_ node:WorkflowNode) {
        if !selected.contains(node.id) { select(node) }
        editStart = graph
    }
    func drag(_ delta:CGSize) {
        guard let editStart else { return }
        for i in graph.nodes.indices where selected.contains(graph.nodes[i].id) {
            let p = editStart.nodes[i].position
            graph.nodes[i].position = CGPoint(x:p.x+delta.width,y:p.y+delta.height)
        }
    }
    func endMove(_ cancelled:Bool) {
        if let old = editStart {
            if cancelled { graph = old }
            else if old != graph { let changed = graph; graph = old; snapshot(); graph = changed }
        }
        editStart = nil
    }
    func copy() {
        var g = WorkflowGraph()
        g.nodes = graph.nodes.filter { selected.contains($0.id) }
        g.links = graph.links.filter { selected.contains($0.from) && selected.contains($0.to) }
        clipboard = g
    }
    func paste() {
        guard let g = clipboard,!g.nodes.isEmpty,graph.nodes.count+g.nodes.count <= 512 else { return }
        snapshot()
        var ids = [UUID:UUID]()
        let box = g.bounds()
        for var n in g.nodes {
            let new = UUID()
            ids[n.id] = new; n.id = new; n.group = nil
            n.position.x += graph.camera.center.x-box.midX+30
            n.position.y += graph.camera.center.y-box.midY+30
            graph.nodes.append(n)
        }
        for edge in g.links {
            if let a = ids[edge.from], let b = ids[edge.to] { graph.links.append(NodeConnection(from:a,to:b,slot:edge.slot)) }
        }
        selected = Set(ids.values)
    }
    func remove() {
        snapshot()
        graph.nodes.removeAll { selected.contains($0.id) }
        graph.links.removeAll { selected.contains($0.from) || selected.contains($0.to) }
        selected = []; pending = nil
    }
    func group(_ group:UUID?) {
        snapshot()
        for i in graph.nodes.indices where selected.contains(graph.nodes[i].id) { graph.nodes[i].group = group }
    }
    func compatible(_ kind:StepKind) -> Bool {
        if dubbing == nil && [.projectLines,.verifySpeech,.reviewOutput,.dubMovie].contains(kind) { return false }
        guard let pending,let n = graph.node(pending.id) else { return true }
        if let slot = pending.slot {
            guard n.kind.inputs.indices.contains(slot),kind.output == n.kind.inputs[slot].type else { return false }
            if let previous = graph.upstream(n.id,slot),let source = graph.node(previous) {
                return kind.inputs.contains { $0.type == source.kind.output }
            }
            return true
        }
        return kind.inputs.contains { $0.type == n.kind.output }
    }
    func add(_ kind:StepKind) {
        guard graph.nodes.count < 512 else { error = "512"; return }
        snapshot()
        var n = WorkflowNode(kind)
        n.position = CGPoint(x:graph.camera.center.x-112,y:graph.camera.center.y-n.height/2)
        while graph.nodes.contains(where:{ hypot($0.position.x-n.position.x,$0.position.y-n.position.y)<45 }) {
            n.position.y += 70
        }
        graph.nodes.append(n)
        if let pending,let source = graph.node(pending.id) {
            if let slot = pending.slot {
                if let previous = graph.upstream(source.id,slot),let old = graph.node(previous),
                   let index = kind.inputs.firstIndex(where:{$0.type == old.kind.output}) {
                    try? graph.connect(previous,n.id,index)
                }
                port(MusicPort(id:n.id))
            } else if let i = kind.inputs.firstIndex(where:{$0.type == source.kind.output}) {
                port(MusicPort(id:n.id,slot:i))
            }
        }
        recent = Array(([kind.rawValue]+recent.filter { $0 != kind.rawValue }).prefix(6))
        UserDefaults.standard.set(recent,forKey:"NodeRecent")
        selected = [n.id]; panel = nil; self.pending = nil
        Touch.tap()
    }
    func port(_ end:MusicPort) {
        guard let start = pending else { pending = end; Touch.tap(); return }
        pending = nil; cursor = nil
        if start == end { return }
        let a = start.slot == nil ? start : end
        let b = start.slot == nil ? end : start
        guard a.slot == nil,let slot = b.slot else { error = t("Choose an input and output");return }
        do {
            var g = graph
            try g.connect(a.id,b.id,slot)
            snapshot()
            graph = g
            Touch.tap(0.75)
        } catch { self.error = error.localizedDescription; Touch.tap(0.85) }
    }

    func install() {
        guard !busy else { return }
        stopReason = nil; installing = true; started = Date(); detail = "ACE-Step"
        let transfer = StudioActivity(.music,title:"ACE-Step") { [weak self] in self?.cancel("System stopped background processing") }
        current = Task {
            var success = false
            defer {
                transfer.finish(success && !Task.isCancelled)
                current = nil; installing = false; started = nil; detail = ""; ready = ACEPackage.installed
            }
            do {
                try await ACEPackage.install(progress:{ [weak self] stage,amount,count in
                    guard let self else { return }
                    let label = stage == "Downloading" ? "\(amount * 100 / count)%" : "\(amount)/\(count)"
                    let text = self.t(stage)+" · "+label
                    self.detail = text
                    transfer.update(text,completed:amount,of:count)
                }) { [weak self] message in
                    Task { @MainActor in if self?.installing == true { self?.detail = message } }
                }
                success = true
                Touch.tap(0.8)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    func enqueue(_ target:UUID? = nil) {
        guard !stopping,!installing,!audio.recording,!audio.busy else { return }
        jobs.append((graph,target))
        next()
    }
    func memoryWarning() {
        if busy && !installing { log.append(t("Memory warning · releasing cache")) }
        Task { await worker.trimCache() }
    }

    func cancel(_ reason:String = "Stopped by user") {
        guard let current, !current.isCancelled else { return }
        stopReason = t(reason)
        detail = t("Stopping")
        jobs = []
        current.cancel()
        if installing { log.append(t(reason)) }
    }
    private func next() {
        guard !busy,!jobs.isEmpty else { return }
        let (request,target) = jobs.removeFirst()
        var snapshot = audio.workflowAssets()
        snapshot.dubbing = dubbing
        let assets = snapshot
        started = Date(); detail = ""; states = [:]; stopReason = nil
        if activity == nil {
            activity = StudioActivity(.music,title:studioTitle) { [weak self] in self?.cancel("System stopped background processing") }
        }
        current = Task {
            var success = false
            defer {
                if jobs.isEmpty {
                    activity?.finish(success && !Task.isCancelled)
                    activity = nil
                }
                started = nil; current = nil; detail = ""
                if dubbing == nil || request.nodes.contains(where: { $0.kind == .library }) { audio.reloadMusic() }
                next()
            }
            do {
                let stream = AsyncStream<RunEvent>.makeStream()
                let events = Task {
                    for await event in stream.stream { receive(event,graph:request,target:target) }
                }
                do {
                    try await worker.execute(request,target:target,assets:assets) { stream.continuation.yield($0) }
                } catch {
                    stream.continuation.finish()
                    await events.value
                    throw error
                }
                stream.continuation.finish()
                await events.value
                try Task.checkCancellation()
                success = true
                Touch.tap(0.8)
            } catch {
                if dubbing != nil || Task.isCancelled { jobs.removeAll() }
                for (id,value) in states where ["Processing","Loading model","Waiting"].contains(value) { states[id] = "Cancelled" }
                if Task.isCancelled || error is CancellationError {
                    let reason = stopReason ?? t("Processing interrupted. Please retry.")
                    log.append(reason)
                    if stopReason == nil { self.error = reason }
                } else {
                    self.error = error.localizedDescription
                    Touch.tap(0.9)
                }
            }
        }
    }

    private func receive(_ event:RunEvent,graph request:WorkflowGraph,target:UUID?) {
        guard !stopping else { return }
        if event.state == "Waiting" {
            transcripts[event.id] = nil
            subtitleFiles[event.id] = nil
        }
        if let transcript = event.transcript { transcripts[event.id] = transcript }
        if let file = event.subtitles { subtitleFiles[event.id] = file }
        if states[event.id] != event.state { states[event.id] = event.state }
        guard let node = request.node(event.id) else { return }
        let info = event.detail.isEmpty ? t(event.state) : DubUpdate.display(event.detail,arabic:language.arabic)
        detail = t(node.kind.title)+" · "+info
        if event.detail.contains(" tokens") { return }
        // Layer updates are transient. Keep the system activity and history
        // in completed solver steps, without flooding either with substeps.
        if node.kind == .sample && event.detail.hasPrefix("DiT · ") && event.detail.hasSuffix("/24") { return }
        if event.state != "Waiting" {
            let finished = states.values.filter { ["Completed","Cached","Bypassed"].contains($0) }.count
            let step = node.kind == .sample ? StudioProgress(event.detail) : nil
            let measure = step?.label ?? "\(finished)/\(states.count)"
            let scale = step?.total ?? 1
            activity?.update(t(node.kind.title)+" · "+measure,
                             completed:finished * scale + (step?.completed ?? 0),of:states.count * scale)
        }
        log.append(detail)
        if log.count > 250 { log.removeFirst() }
        if let url = event.url {
            results[event.id] = url
            if target == event.id || node.kind.category == "Outputs" {
                if url != preview { wave = [] }
                preview = url
                spectrum = node.kind == .spectrum
                if !event.peaks.isEmpty { wave = event.peaks }
            }
        }
    }
}
