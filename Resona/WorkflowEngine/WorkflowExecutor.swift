import Foundation

enum WorkflowValue:Sendable {
    case setting(WorkflowNode)
    case audio(URL)
    case transcript(DubProject, URL?)
    case voice([URL])
    case condition(SongCondition)
    case latent(SongLatent)

    var url:URL? { if case .audio(let url) = self { return url }; return nil }
    var transcript: DubProject? { if case .transcript(let value, _) = self { return value }; return nil }
    var subtitles: URL? { if case .transcript(_, let file) = self { return file }; return nil }
    var voice:[URL]? { if case .voice(let refs) = self { return refs }; return nil }
    func setting() throws -> WorkflowNode {
        guard case .setting(let node) = self else { throw Issue("Input") }
        return node
    }
    var cost:Int {
        switch self {
        case .transcript(let value, _):max(1024, value.cues.count * 2048)
        case .latent(let data):data.samples.count*4
        case .condition(let data):data.states.count*4
        default:1024
        }
    }
}

struct WorkflowAssets: Sendable {
    let takes:[URL]
    let profiles:[String:[URL]]
    let inference:Inference
    let engine:String
    var dubbing: DubProject?
    var protectedAudio = Set<URL>()
}

struct RunEvent:Sendable {
    let id:UUID
    let state:String
    var detail = ""
    var url:URL?
    var peaks:[Float] = []
    var transcript: DubProject?
    var subtitles: URL?
}

actor WorkflowExecutor {
    private struct Entry {
        let signature:String
        let value:WorkflowValue
        var wave = [Float]()
    }
    private var memo = WorkflowMemo(root:URL.applicationSupportDirectory.appendingPathComponent("StudioRenders-v1"))
    func bytesUsed() throws -> Int {
        try memo.prepare()
        return memo.used
    }
    func purgeRenders() throws {
        guard !active else { throw Issue("Busy") }
        try memo.purge()
        ace.discardEncodings()
        cache.removeAll()
    }

    private func restore(_ node:WorkflowNode,key:String,mode:String) -> WorkflowValue? {
        guard !node.bypass else { return nil }
        switch node.kind {
        case .encode:
            guard let item = memo.tensor(key), (150...1500).contains(item.frames),
                  item.samples.count.isMultiple(of:2048), item.samples.count <= 1025*2048 else { return nil }
            return .condition(SongCondition(states:item.samples,frames:item.frames,mode:mode))
        case .sample,.vaeEncode:
            guard let item = memo.tensor(key), (1...1500).contains(item.frames),
                  item.samples.count == item.frames*64 else { return nil }
            return .latent(SongLatent(samples:item.samples))
        default:
            let ext = node.kind == .aac || node.kind == .alac ? "m4a" : "wav"
            return memo.audio(key,ext:ext).map(WorkflowValue.audio)
        }
    }

    private func persist(_ value:WorkflowValue, key:String, bypass:Bool) -> WorkflowValue {
        guard !bypass else { return value }
        switch value {
        case .condition(let c):try? memo.store(c.states,frames:c.frames,key:key)
        case .latent(let l):try? memo.store(l.samples,frames:l.frames,key:key)
        case .audio(let url):
            if url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
               let kept = try? memo.retainAudio(url,key:key) { return .audio(kept) }
        default:break
        }
        return value
    }

    private var cache = [UUID:Entry]()
    private let ace = ACEStep()
    private let directory = URL.temporaryDirectory.appendingPathComponent("ResonaMusic-"+UUID().uuidString)
    private var active = false
    private var clearAfterRun = false
    private var previousVoice = false
    func resetModels() { ace.unload(); ace.discardEncodings(); cache.removeAll() }
    // Serialized on the executor: never tear down a model in a prediction,
    // invalidate user previews or cancel a graph on a memory warning.
    func trimCache() {
        ace.discardEncodings()
        cache = cache.filter { $0.value.value.cost <= 1024 }
        if !active { ace.unload() }
    }

    func clear() {
        guard !active else { clearAfterRun = true; return }
        clearAfterRun = false
        ace.discardEncodings()
        ace.unload()
        cache.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    func execute(_ graph:WorkflowGraph,target:UUID?,assets:WorkflowAssets,
                 report:@Sendable @escaping (RunEvent)->Void) async throws {
        guard !active else { throw Issue("Busy") }
        active = true
        let start = ModelStorageTrace.shared.snapshot()
        var completed = false
        defer {
            active = false
            ace.unload()
            if clearAfterRun { clear() }
            ModelStorageTrace.shared.finishJob("Node Studio", from: start, completed: completed)
        }
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        memo.limit = StorageBudget.renderLimit(UserDefaults.standard.object(forKey:"StudioRenderLimitGiB") as? Int)
        try? memo.prepare()
        var hashes = [URL:String]()
        func fingerprint(_ file:URL) throws -> String {
            if let known = hashes[file] { return known }
            let hash = try WorkflowFingerprint.file(file)
            hashes[file] = hash
            return hash
        }
        let outputs = target.map { [$0] } ?? graph.nodes.filter { $0.kind.category == "Outputs" }.map(\.id)
        let execution = try graph.executionPlan(outputs: outputs)
        let plan = execution.nodes
        let usesACE = plan.contains { $0.kind == .model }
        if usesACE {
            try ACEPackage.access.acquire()
        }
        defer {
            if usesACE { ace.unload(); ACEPackage.access.release() }
        }
        var results = [UUID:Entry]()
        let incoming = execution.incoming
        var uses = execution.uses
        let graphIDs = Set(graph.nodes.map(\.id))
        cache = cache.filter { graphIDs.contains($0.key) }
        let keep = assets.protectedAudio.union(cache.values.compactMap { $0.value.url })
        try RenderScratch.reclaim(in: directory, protecting: keep)
        for n in plan { report(RunEvent(id:n.id,state:"Waiting")) }
        for node in plan {
            let id = node.id
            defer {
                for link in incoming[id] ?? [] {
                    uses[link.from,default:1] -= 1
                    if uses[link.from] == 0 { results.removeValue(forKey:link.from) }
                }
            }
            do {
                try ACEStep.check()
                var deps = [Int:Entry]()
                for link in incoming[id] ?? [] { deps[link.slot] = results[link.from] }
                let refs = assets.profiles[node.text("Profile")] ?? []
                var external = [String]()
                if node.kind == .audio {
                    guard let file = assets.takes.first(where:{ $0.lastPathComponent == node.text("Recording") }) else {
                        throw Issue("Choose a recording · اختر تسجيلًا")
                    }
                    external = [try fingerprint(file)]
                } else if node.kind == .voice {
                    external = try refs.map(fingerprint)
                    guard !external.isEmpty else { throw Issue("Select a voice · اختر ملفًا صوتيًا شخصيًا") }
                } else if node.kind == .projectLines {
                    guard let project = assets.dubbing else { throw Issue("Open Dubbing Studio · افتح استوديو الدبلجة") }
                    external = [try WorkflowFingerprint.dialogue(project)]
                    if project.video != nil {
                        external.append((try? WorkflowFingerprint.analysisStamp(project.analysis)) ?? "missing")
                        if project.denoise == true { external.append(String(DubAnalysis.canClean)) }
                        if project.groupSpeakers == true { external.append(String(DubAnalysis.canGroup)) }
                    }
                    if project.cues.isEmpty {
                        for pack in [DubPack.whisper, .omni, .qwen] where pack.installed {
                            external.append(pack.key)
                            external += pack.files.map(\.sha)
                        }
                    }
                } else if node.kind == .verifySpeech, let project = deps[0]?.value.transcript {
                    external = [try WorkflowFingerprint.dialogue(project), DubPack.qwen.key, String(DubPack.qwen.installed)]
                    external += DubPack.qwen.files.map(\.sha)
                    let cleaned = project.folder.appendingPathComponent("Clean.caf")
                    let audio = project.denoise == true && fm.fileExists(atPath: cleaned.path) ? cleaned : project.analysis
                    external.append((try? WorkflowFingerprint.analysisStamp(audio)) ?? "missing")
                } else if node.kind == .dubMovie {
                    external = [assets.engine]
                } else if node.kind == .transcribe {
                    let selected = DubRecognition(rawValue: node.text("Recognition")) ?? .automatic
                    let mode = try selected.resolve(whisper: DubPack.whisper.installed, omni: DubPack.omni.installed,
                                                    locale: node.text("Speech language"), qwen: DubPack.qwen.installed)
                    external = [mode.rawValue, DubPack.omni.key, DubPack.whisper.key]
                } else if node.kind == .conversion {
                    external = [assets.engine]
                } else if node.kind == .model && !ACEPackage.installed {
                    throw Issue("Download ACE-Step first · نزّل ACE-Step أولًا")
                }
                // Never restore pre-APG noise or hard-spliced audio. Leave the
                // installed model, cached conditioning and unrelated renders intact.
                if node.kind == .transcribe || node.kind == .projectLines {
                    external.append(DubLoadPolicy.configuration)
                }
                if node.kind == .sample { external.append("sft-apg-1") }
                if node.kind == .decode { external.append("vae-overlap-1") }
                let parents = Dictionary(uniqueKeysWithValues:deps.map { (String($0.key),$0.value.signature) })
                let signature = try WorkflowFingerprint(revision:ACEPackage.revision,kind:node.kind,values:node.values,
                                                        bypass:node.bypass,inputs:parents,external:external).key()
                if node.kind != .dubMovie, let hit = cache[id],hit.signature == signature,
                   hit.value.subtitles.map({ fm.fileExists(atPath:$0.path) }) ?? true,
                   hit.value.url.map({ fm.fileExists(atPath:$0.path) }) ?? true {
                    results[id] = hit
                    report(RunEvent(id:id,state:"Cached",url:hit.value.url,peaks:hit.wave,transcript:hit.value.transcript,subtitles:hit.value.subtitles))
                    continue
                }
                let value: WorkflowValue
                let mode = (try? deps[0]?.value.setting().text("Compute")) ?? ""
                let reusable = ![StepKind.audio,.voice,.preview,.spectrum,.library,.reroute,.choose,.conversion,.dub].contains(node.kind)
                    && [.audio,.latent,.conditioning].contains(node.kind.output)
                let project = node.kind == .projectLines ? assets.dubbing : deps[0]?.value.transcript
                let checkpoint: DialogueCheckpoint? = project.flatMap {
                    node.bypass || $0.id != assets.dubbing?.id || external.contains("missing") ? nil :
                        DialogueCheckpoint($0, kind: node.kind, signature: signature)
                }
                let hit: WorkflowValue?
                if var saved = project, let cues = checkpoint?.restore() {
                    saved.cues = cues
                    hit = .transcript(saved, nil)
                } else {
                    hit = reusable ? restore(node,key:signature,mode:mode) : nil
                }
                if let hit {
                    value = hit
                } else {
                    report(RunEvent(id:id,state:[StepKind.encode,.sample,.decode,.vaeEncode].contains(node.kind) ? "Loading model" : "Processing"))
                    let fresh = try await evaluate(node,deps.mapValues(\.value),assets:assets,refs:refs) { message in
                        report(RunEvent(id:id,state:message.hasPrefix("Loading · ") ? "Loading model" : "Processing",detail:message))
                    }
                    try Task.checkCancellation()
                    if let checkpoint, let output = fresh.transcript {
                        // Never commit a partial optional review as a successful pass.
                        let mode = DubRecognition(rawValue: output.recognition ?? "")
                        let unresolved = node.kind == .projectLines && output.cues.contains {
                            $0.uncertain == true && ((mode == .qwen && $0.qwenSuggestion == nil) ||
                                                   (mode == .review && $0.alternative == nil))
                        }
                        if !unresolved { checkpoint.save(output.cues) }
                    }
                    value = reusable ? persist(fresh,key:signature,bypass:node.bypass) : fresh
                }
                try Task.checkCancellation()
                var wave:[Float] = []
                if let url = value.url,node.kind == .preview || node.kind == .spectrum {
                    let pcm = try StudioPCM.read(url)
                    wave = node.kind == .spectrum ? pcm.spectrum() : pcm.peaks()
                }
                // A substitute recognizer may yield different text. A retry must reach
                // the requested model and cannot reuse its substitute's downstream nodes.
                let recovery = (node.kind == .projectLines || node.kind == .transcribe)
                    && value.transcript?.cues.first?.recoveryEngine != nil
                let entry = Entry(signature:recovery ? UUID().uuidString : signature,value:value,wave:wave)
                results[id] = entry
                cache[id] = entry
                report(RunEvent(id:id,state:node.bypass ? "Bypassed" : (hit == nil ? "Completed" : "Cached"),url:value.url,peaks:wave,transcript:value.transcript,subtitles:value.subtitles))
                if cache.values.reduce(0,{ $0+$1.value.cost }) > 64*1024*1024 {
                    cache = cache.filter { $0.value.value.cost <= 1024 || $0.key == id }
                }
                guard results.values.reduce(0,{ $0+$1.value.cost }) <= 128*1024*1024 else {
                    throw Issue("Run a smaller branch · شغّل فرعًا أصغر")
                }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    report(RunEvent(id:id,state:"Cancelled"))
                    throw CancellationError()
                }
                report(RunEvent(id:id,state:"Failed",detail:error.localizedDescription))
                throw error
            }
        }
        completed = true
    }

    private func evaluate(_ node:WorkflowNode,_ input:[Int:WorkflowValue],assets:WorkflowAssets,refs:[URL],
                          progress:@Sendable @escaping (String)->Void) async throws -> WorkflowValue {
        func setting(_ slot:Int) throws -> WorkflowNode {
            guard let value = input[slot] else { throw Issue("Input") }
            return try value.setting()
        }
        func audio(_ slot:Int) throws -> URL {
            guard let url = input[slot]?.url else { throw Issue("Audio") }
            return url
        }
        if node.bypass, let first = input[0] { return first }
        let kind = node.kind
        let ext = kind == .aac || kind == .alac ? "m4a" : "wav"
        let url = directory.appendingPathComponent(UUID().uuidString+"."+ext)
        var keep = false
        defer { if !keep && FileManager.default.fileExists(atPath:url.path) { try? FileManager.default.removeItem(at:url) } }
        // Cached renders and model selectors require no heavyweight allocation.
        if [.encode,.sample,.vaeEncode,.decode].contains(kind) { DubNeural.releaseMemory() }
        if [.encode,.sample,.vaeEncode,.decode,.transcribe].contains(kind),previousVoice {
            await assets.inference.reset()
            previousVoice = false
        }
        var resolved = node
        for (slot,value) in input {
            guard case .setting(let other) = value,let key = other.kind.parameter else { continue }
            let port = kind.inputs[slot].name
            let destination = port == "Switch" ? "Input" : port
            guard kind.defaults[destination] != nil else { continue }
            let text = other.text(key)
            if let range = StepKind.ranges[destination], !range.contains(Double(text) ?? .nan) {
                throw Issue("Invalid input · قيمة غير صالحة · "+destination)
            }
            resolved.values[destination] = text
        }
        switch kind {
        case .projectLines:
            guard var project = assets.dubbing else { throw Issue("Open Dubbing Studio · افتح استوديو الدبلجة") }
            if project.cues.isEmpty {
                guard project.video != nil && !project.peaks.isEmpty else { throw Issue("Import video or subtitles · استورد فيديو أو ترجمة") }
                ace.unload()
                ace.discardEncodings()
                if previousVoice { await assets.inference.reset(); previousVoice = false }
                let lines = try await DubSpeech().transcribe(project) { event in
                    progress(event.label)
                }
                project.cues = lines
            }
            return .transcript(project, nil)
        case .verifySpeech,.punctuation,.proofread,.reviewOutput,.dubMovie:
            guard let project = input[0]?.transcript else { throw Issue("Transcript · التفريغ") }
            if [.verifySpeech,.reviewOutput,.dubMovie].contains(kind) && project.id != assets.dubbing?.id {
                throw Issue("Connect Project dialogue · صِل عقدة حوار المشروع")
            }
            if kind == .reviewOutput { return .transcript(project, nil) }
            ace.unload()
            ace.discardEncodings()
            if previousVoice { await assets.inference.reset(); previousVoice = false }
            if kind == .dubMovie {
                let output = directory.appendingPathComponent(node.id.uuidString + ".mov")
                let movie = try await WorkflowSpeech.movie(project, mix: node.text("Video mix"), assets: assets, to: output, report: progress)
                return .transcript(project, movie)
            }
            let reviewed = try await DubReview.process(project, pass: kind, report: progress)
            return .transcript(reviewed, nil)
        case .transcribe:
            ace.unload()
            ace.discardEncodings()
            let speech = try await WorkflowSpeech.transcribe(audio(0), node: node, report: progress)
            return .transcript(speech, nil)
        case .translate, .captions, .dub:
            guard let transcript = input[0]?.transcript else { throw Issue("Connect transcript · صِل التفريغ") }
            if kind == .translate {
                let translated = try await DubRun<DubProject>.perform(report: { progress($0.label) }) { report in
                    try await WorkflowSpeech.translate(transcript, to: node.text("Target language"),
                        contextual: node.text("Translator") == "Apple Intelligence", report: { report(DubUpdate($0)) })
                }
                return .transcript(translated, nil)
            }
            if kind == .captions {
                guard let format = DubCaptionFormat.allCases.first(where: { $0.ext == node.text("Format") }) else { throw Issue("Format") }
                let output = directory.appendingPathComponent(node.id.uuidString + "." + format.ext)
                try DubCaptions.export(transcript.ordered, as: format).write(to: output, options: .atomic)
                return .transcript(transcript, output)
            }
            ace.unload()
            try await WorkflowSpeech.render(transcript, assets: assets, to: url, report: progress)
        case .model:
            guard ACEPackage.installed else { throw Issue("Download ACE-Step first · نزّل ACE-Step أولًا") }
            return .setting(node)
        case .prompt,.lyrics,.details,.schedule,.seed,.bpm,.duration,.key,.language,.scalar,.toggle:return .setting(resolved)
        case .voice:
            guard !refs.isEmpty else { throw Issue("Select a voice · اختر ملفًا صوتيًا شخصيًا") }
            return .voice(refs)
        case .silence:
            let zeros = [Float](repeating:0,count:Int(node.number("Seconds")*48000))
            try StudioPCM(channels:[zeros,zeros]).save(url)
        case .audio:
            guard let source = assets.takes.first(where:{ $0.lastPathComponent == node.text("Recording") }) else {
                throw Issue("Choose a recording · اختر تسجيلًا")
            }
            return .audio(source)
        case .encode:
            let reference = input[4]?.url ?? input[5]?.voice?.first
            guard input[4] == nil || input[5] == nil else { throw Issue("Choose one reference · اختر مرجعًا واحدًا") }
            return .condition(try ace.condition(setting(1).text("Description"),setting(2),setting(3),reference,
                                               mode:setting(0).text("Compute"),edit:node.text("Edit") == "1",report:progress))
        case .vaeEncode:
            defer { ace.unload() }
            let pcm = try StudioPCM.read(audio(1))
            return .latent(try ace.encodeAudio(pcm,mode:setting(0).text("Compute"),seconds:min(60,max(1,(pcm.count+47999)/48000))))
        case .sample:
            guard case .condition(let condition) = input[1] else { throw Issue("Conditioning") }
            var source:SongLatent?
            if case .latent(let value) = input[4] { source = value }
            defer { ace.unload() }
            let compute = try setting(0).text("Compute")
            progress(ACEStep.streamsDiT(compute) ? "DiT · CPU · FP32" : "DiT · "+compute)
            let data = try ace.sample(condition,seed:UInt64(setting(2).number("Seed")),schedule:setting(3),node:node,
                                      source:source,mode:compute,layerProgress:{ step,total,layer in
                if layer < 24 && layer.isMultiple(of:4) {
                    progress("DiT · \(step)/\(total) · \(layer)/24")
                }
            }) { progress("\($0) / \($1)") }
            return .latent(data)
        case .decode:
            guard case .latent(let latent) = input[1] else { throw Issue("Latent") }
            defer { ace.unload() }
            try ace.decode(latent,mode:setting(0).text("Compute")).save(url)
        case .conversion:
            guard let voice = input[1]?.voice,!assets.engine.isEmpty else { throw Issue("Install X-VC or Classic · ثبّت محرّك تحويل الصوت") }
            ace.unload()
            previousVoice = true
            _ = try await assets.inference.render(audio(0),refs:voice,output:url,mode:"CPU + ANE",k:4,progress:progress)
        case .pitch,.stretch:try StudioPCM.read(audio(0)).processTimePitch(node).save(url)
        case .spectrum,.preview,.reroute:return .audio(try audio(0))
        case .choose:return .audio(try audio(resolved.text("Input") == "B" ? 1 : 0))
        case .library:
            let folder = URL.documentsDirectory.appendingPathComponent("ResonaAudio")
            let target = folder.appendingPathComponent("Take-"+UUID().uuidString+".wav")
            try StudioPCM.read(audio(0)).save(url)
            try Task.checkCancellation()
            try FileManager.default.moveItem(at:url,to:target)
            return .audio(target)
        case .wav,.aac,.alac:try StudioPCM.read(audio(0)).save(url,kind:kind)
        default:
            var pcm = try StudioPCM.read(audio(0))
            let second = try input[1]?.url.map { try StudioPCM.read($0) }
            try pcm.apply(resolved,second:second)
            try pcm.save(url)
        }
        keep = true
        return .audio(url)
    }
}
