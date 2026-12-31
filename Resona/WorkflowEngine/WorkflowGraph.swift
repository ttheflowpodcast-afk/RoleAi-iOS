import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum WireType: String, Codable, Sendable {
    case transcript, string, integer, float, boolean, audio, asset, segment, waveform, latent, conditioning, embedding, lyrics, model, voice, seed, scheduler, metadata
    var symbol: String {
        switch self {
        case .transcript: "captions.bubble"
        case .model: "cpu"
        case .audio,.asset,.segment: "waveform"
        case .string,.lyrics: "text.alignleft"
        case .latent: "square.stack.3d.up"
        case .conditioning,.embedding: "circle.hexagongrid"
        case .voice: "person.wave.2"
        default: "number"
        }
    }
}

struct NodePort: Sendable {
    let name:String
    let type:WireType
    let optional:Bool
    init(_ name:String,_ type:WireType,_ optional:Bool = false) {
        self.name = name
        self.type = type
        self.optional = optional
    }
}

enum StepKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case prompt, lyrics, details, seed, audio, voice, model, schedule, encode, sample, decode, vaeEncode, conversion
    case bpm, duration, key, language, scalar, toggle
    case pitch, stretch, equalizer, spectrum, gain, trim, delay, reverb, lowPass, compressor, limiter, normalize, width, mix, join, crossfade, reroute, choose
    case audioMerge, silence, leftChannel, rightChannel, stereo
    case projectLines, verifySpeech, punctuation, proofread, reviewOutput, dubMovie
    case transcribe, translate, dub, captions
    case preview, wav, aac, alac, library
    var id:Self { self }
    var category:String {
        switch self {
        case .silence,.prompt,.lyrics,.details,.seed,.audio,.bpm,.duration,.key,.language,.scalar,.toggle: "Inputs"
        case .projectLines,.verifySpeech,.punctuation,.proofread,.transcribe,.translate,.dub: "Dubbing"
        case .reviewOutput,.dubMovie,.captions: "Outputs"
        case .voice,.conversion: "Voice"
        case .model: "Models"
        case .encode,.vaeEncode: "Conditioning"
        case .sample,.schedule,.decode: "Music"
        case .spectrum,.preview,.wav,.aac,.alac,.library: "Outputs"
        case .choose,.reroute: "Utilities"
        default: "Audio effects"
        }
    }
    var title:String {
        switch self {
        case .projectLines:"Project dialogue"
        case .verifySpeech:"Verify difficult speech"
        case .punctuation:"Restore punctuation"
        case .proofread:"Proofread both texts"
        case .reviewOutput:"Review in project"
        case .dubMovie:"Export dubbed video"
        case .transcribe:"Transcribe speech"
        case .translate:"Translate subtitles"
        case .dub:"Render dialogue"
        case .captions:"Export subtitles"
        case .audioMerge:"Audio merge"
        case .silence:"Silence"
        case .leftChannel:"Left channel"
        case .rightChannel:"Right channel"
        case .stereo:"Join channels"
        case .bpm:"BPM"
        case .scalar:"Gain (dB)"
        case .toggle:"Switch"
        case .prompt:"Text prompt"
        case .lyrics:"Lyrics"
        case .details:"Music settings"
        case .seed:"Seed"
        case .audio:"Audio input"
        case .voice:"Personal voice"
        case .model:"ACE-Step 1.5 SFT"
        case .schedule:"Flow scheduler"
        case .encode:"Conditioning"
        case .sample:"ACE-Step sampler"
        case .decode:"VAE decode"
        case .vaeEncode:"VAE encode"
        case .conversion:"Voice conversion"
        case .pitch:"Pitch shift"
        case .stretch:"Time stretch"
        case .spectrum:"Spectrum"
        case .lowPass:"Low-pass filter"
        case .width:"Stereo width"
        case .join:"Merge"
        case .mix:"Mixer"
        case .choose:"Audio selector"
        case .wav,.aac,.alac:"Export "+rawValue.uppercased()
        case .library:"Save to library"
        default:rawValue.capitalized
        }
    }
    var inputs:[NodePort] {
        let source = NodePort("Audio",.audio)
        let model = NodePort("Model",.model)
        switch self {
        case .silence,.prompt,.seed,.audio,.voice,.model,.schedule,.bpm,.duration,.key,.language,.scalar,.toggle:return []
        case .lyrics:return [NodePort("Language",.string,true)]
        case .details:return [NodePort("BPM",.integer,true),NodePort("Duration",.integer,true),NodePort("Key",.string,true)]
        case .gain:return [source,NodePort("Gain (dB)",.float,true)]
        case .choose:return [source,NodePort("B",.audio),NodePort("Switch",.boolean,true)]
        case .encode:return [model,NodePort("Prompt",.string),NodePort("Lyrics",.lyrics),NodePort("Music settings",.metadata),NodePort("Reference",.audio,true),NodePort("Voice",.voice,true)]
        case .sample:return [model,NodePort("Conditioning",.conditioning),NodePort("Seed",.seed),NodePort("Schedule",.scheduler),NodePort("Source",.latent,true)]
        case .decode:return [model,NodePort("Latent",.latent)]
        case .vaeEncode:return [model,source]
        case .projectLines:return []
        case .verifySpeech,.punctuation,.proofread,.reviewOutput,.dubMovie,.translate,.captions,.dub:return [NodePort("Transcript",.transcript)]
        case .conversion:return [source,NodePort("Voice",.voice)]
        case .stereo,.audioMerge,.mix,.join,.crossfade:return [source,NodePort("B",.audio)]
        default:return [source]
        }
    }
    var output: WireType {
        switch self {
        case .projectLines,.verifySpeech,.proofread,.punctuation,.reviewOutput,.transcribe,.translate,.captions:.transcript
        case .dubMovie:.asset
        case .bpm,.duration:.integer
        case .toggle:.boolean
        case .scalar:.float
        case .prompt,.key,.language:.string
        case .lyrics:.lyrics
        case .details:.metadata
        case .seed:.seed
        case .model:.model
        case .schedule:.scheduler
        case .encode:.conditioning
        case .sample,.vaeEncode:.latent
        case .voice:.voice
        default:.audio
        }
    }
    var symbol:String {
        switch self {
        case .projectLines:"film.stack"
        case .verifySpeech:"waveform.badge.magnifyingglass"
        case .proofread:"text.magnifyingglass"
        case .punctuation:"textformat"
        case .reviewOutput:"checkmark.bubble"
        case .dubMovie:"film"
        case .transcribe:"waveform"
        case .translate:"translate"
        case .dub:"person.wave.2"
        case .sample:"music.note"
        case .preview:"play.circle"
        case .details:"slider.horizontal.3"
        case .schedule:"clock"
        case .library,.wav,.aac,.alac:"square.and.arrow.down"
        default:output.symbol
        }
    }
    var bypassable: Bool { inputs.first?.type == output && category != "Outputs" }
    var defaults:[String:String] {
        switch self {
        case .dubMovie:["Video mix":"Voice only"]
        case .transcribe:["Recognition":"Auto","Speech language":"en-US"]
        case .translate:["Target language":"ar-SA","Translator":"Apple Translation"]
        case .captions:["Format":"srt"]
        case .silence:["Seconds":"1"]
        case .audioMerge:["Operation":"mean"]
        case .bpm:["BPM":"108"]
        case .duration:["Duration":"20"]
        case .key:["Key":"C major"]
        case .language:["Language":"en"]
        case .toggle:["Input":"A"]
        case .scalar:["Gain (dB)":"0"]
        case .model:["Compute":"CPU + ANE"]
        case .prompt:["Description":""]
        case .lyrics:["Lyrics":"","Language":"en"]
        case .details:["Genre":"","Mood":"","Instruments":"","Key":"","BPM":"108","Duration":"20"]
        case .seed:["Seed":"42"]
        case .schedule:["Steps":"32","Shift":"3","Guidance":"4"]
        case .sample:["Start":"0","End":"0","Strength":"1"]
        case .audio:["Recording":""]
        case .voice:["Profile":""]
        case .pitch:["Semitones":"0"]
        case .stretch:["Rate":"1"]
        case .equalizer:["Bass":"0","Mid":"0","Treble":"0"]
        case .gain:["Gain (dB)":"0"]
        case .width:["Width":"1"]
        case .mix,.delay,.reverb:["Mix":"0.3"]
        case .lowPass:["Hz":"6000"]
        case .compressor,.limiter,.normalize:["Threshold (dB)":self == .compressor ? "-12" : "-1"]
        case .trim:["Start":"0","End":"0"]
        case .crossfade:["Seconds":"1"]
        case .choose:["Input":"A"]
        default:[:]
        }
    }
    static let ranges:[String:ClosedRange<Double>] = [
        "Semitones":(-12)...12,"Rate":0.5...2,"Bass":(-18)...18,"Mid":(-18)...18,"Treble":(-18)...18,
        "Duration":6...60,"Steps":8...100,"Seed":0...2147483647,"BPM":30...240,"Guidance":1...12,
        "Shift":1...6,"Threshold (dB)":(-36)...0,"Gain (dB)":(-48)...18,"Width":0...2,
        "Hz":60...20000,"Mix":0...1,"Start":0...300,"End":0...300,"Seconds":0...20,"Strength":0.05...1
    ]
    var parameter:String? {
        switch self {
        case .bpm:"BPM"
        case .duration:"Duration"
        case .key:"Key"
        case .language:"Language"
        case .toggle:"Input"
        case .scalar:"Gain (dB)"
        case .prompt:"Description"
        default:nil
        }
    }
    static let compute = ["CPU + ANE","All","CPU + GPU","CPU"]
}

struct WorkflowNode: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var kind:StepKind
    var values:[String:String]
    var position = CGPoint.zero
    var collapsed = false
    var bypass = false
    var group:UUID?
    var note = ""
    init(_ kind:StepKind) { self.kind = kind; values = kind.defaults }
    func text(_ key:String) -> String { values[key] ?? kind.defaults[key] ?? "" }
    func number(_ key:String) -> Double { Double(text(key)) ?? 0 }
    var height:CGFloat { collapsed ? 64 : max(118,64+CGFloat(kind.inputs.count)*48) }
    static let width:CGFloat = 224
    func port(_ input:Int?) -> CGPoint {
        CGPoint(x:position.x+(input == nil ? Self.width : 0), y:position.y+(collapsed ? 32 : 66+CGFloat(input ?? 0)*48))
    }
}

struct NodeConnection: Codable, Hashable, Sendable {
    let from:UUID
    let to:UUID
    let slot:Int
}

struct StudioCamera: Codable, Equatable, Sendable {
    var center = CGPoint.zero
    var zoom:CGFloat = 1
    func screen(_ p:CGPoint,_ size:CGSize) -> CGPoint {
        CGPoint(x:(p.x-center.x)*zoom+size.width/2,y:(p.y-center.y)*zoom+size.height/2)
    }
    func world(_ p:CGPoint,_ size:CGSize) -> CGPoint {
        CGPoint(x:(p.x-size.width/2)/zoom+center.x,y:(p.y-size.height/2)/zoom+center.y)
    }
}

struct WorkflowGraph: Codable, Equatable, Identifiable, Sendable {
    var version = 1
    var id = UUID()
    var name = "Music"
    var nodes = [WorkflowNode]()
    var links = [NodeConnection]()
    var camera = StudioCamera()
    var bookmarks = [StudioCamera]()
    var grid = true
    var map = false
    func node(_ id:UUID) -> WorkflowNode? { nodes.first { $0.id == id } }
    func upstream(_ id:UUID,_ slot:Int) -> UUID? { links.first { $0.to == id && $0.slot == slot }?.from }
    // Commit the new input and edge together. Never replace an existing
    // custom branch or a personal voice when a file picker returns late.
    mutating func attachMusic(_ recording:String, to encoder:UUID) throws {
        guard node(encoder)?.kind == .encode, upstream(encoder,4) == nil,
              upstream(encoder,5) == nil, !recording.isEmpty, nodes.count < 512,
              let target = node(encoder) else { throw Issue("Reference unavailable · تعذّرت إضافة المرجع") }
        var source = WorkflowNode(.audio)
        source.values["Recording"] = recording
        source.position = CGPoint(x:target.position.x-300,y:target.position.y)
        while nodes.contains(where:{ abs($0.position.x-source.position.x) < WorkflowNode.width &&
            $0.position.y < source.position.y+source.height && source.position.y < $0.position.y+$0.height }) {
            source.position.y += source.height + 24
        }
        var copy = self
        copy.nodes.append(source)
        try copy.connect(source.id,encoder,4)
        self = copy
    }

    /// Commit a node and both sides of an optional splice as one undoable edit.
    mutating func insert(_ node: WorkflowNode, at anchor: UUID?, slot: Int?) throws {
        var draft = self
        draft.nodes.append(node)
        let invalid = Issue("Incompatible ports · منافذ غير متوافقة")
        if let anchor {
            guard let endpoint = self.node(anchor) else { throw invalid }
            if let slot {
                if let prior = upstream(anchor, slot) {
                    guard let source = self.node(prior),
                          let input = node.kind.inputs.firstIndex(where: { $0.type == source.kind.output }) else { throw invalid }
                    try draft.connect(prior, node.id, input)
                }
                try draft.connect(node.id, anchor, slot)
            } else {
                guard let input = node.kind.inputs.firstIndex(where: { $0.type == endpoint.kind.output }) else { throw invalid }
                try draft.connect(anchor, node.id, input)
            }
        } else {
            _ = try draft.ordered()
        }
        self = draft
    }

    mutating func connect(_ from:UUID,_ to:UUID,_ slot:Int) throws {
        guard upstream(to,slot) != from else { throw Issue("Already connected · متصل بالفعل") }
        let previous = links
        links.removeAll { $0.to == to && $0.slot == slot }
        links.append(NodeConnection(from:from,to:to,slot:slot))
        do { _ = try ordered() } catch { links = previous; throw error }
    }

    // Validate every edge, then optionally select just the dependency closure of the requested outputs.
    func ordered(outputs:[UUID]? = nil) throws -> [WorkflowNode] {
        let cameras = [camera] + bookmarks
        let validCameras = cameras.allSatisfy { (item: StudioCamera) -> Bool in
            let zoomRange: ClosedRange<CGFloat> = 0.025...4
            let centerLimit: CGFloat = 1e8
            return zoomRange.contains(item.zoom) && abs(item.center.x) < centerLimit && abs(item.center.y) < centerLimit
        }
        guard version == 1, nodes.count <= 512, Set(nodes.map(\.id)).count == nodes.count,
              links.count <= 3072, bookmarks.count <= 128, validCameras else {
            throw Issue("Invalid workflow · مخطط غير صالح")
        }
        let index = Dictionary(uniqueKeysWithValues:nodes.map { ($0.id,$0) })
        var parents = [UUID:[Int:UUID]]()
        for edge in links {
            guard let a = index[edge.from],let b = index[edge.to],b.kind.inputs.indices.contains(edge.slot),
                  a.kind.output == b.kind.inputs[edge.slot].type,parents[b.id]?[edge.slot] == nil else {
                throw Issue("Incompatible ports · منافذ غير متوافقة")
            }
            parents[b.id,default:[:]][edge.slot] = a.id
        }
        var visiting = Set<UUID>(), done = Set<UUID>()
        var result = [WorkflowNode]()
        func visit(_ id:UUID,required:Bool) throws {
            if done.contains(id) { return }
            guard visiting.insert(id).inserted,let node = index[id] else { throw Issue("Cycle or missing node · حلقة أو عقدة مفقودة") }
            guard abs(node.position.x)<1e8,abs(node.position.y)<1e8, !node.bypass || node.kind.bypassable else { throw Issue(node.kind.title) }
            // Validate the handful of parameters declared by this kind. Building
            // every defaults dictionary once per global range dominated layout.
            for (key, fallback) in node.kind.defaults {
                guard let range = StepKind.ranges[key] else { continue }
                guard let value = Double(node.values[key] ?? fallback), value.isFinite, range.contains(value) else {
                    throw Issue("Invalid value · قيمة غير صالحة · " + key)
                }
            }
            if node.kind == .choose || node.kind == .toggle {
                guard ["A", "B"].contains(node.text("Input")) else { throw Issue("Select A or B · اختر A أو B") }
            }
            if node.kind == .transcribe {
                guard DubRecognition(rawValue: node.text("Recognition")) != nil,
                      DubRecognition.locales.contains(node.text("Speech language")) else { throw Issue("Speech settings · إعدادات التفريغ") }
            }
            if node.kind == .translate && (!DubRecognition.locales.contains(node.text("Target language")) ||
                !["Apple Translation","Apple Intelligence"].contains(node.text("Translator"))) { throw Issue("Translation language · لغة الترجمة") }
            if node.kind == .dubMovie && !["Voice only","Duck original","Two audio tracks","Burn subtitles","Background stem"].contains(node.text("Video mix")) {
                throw Issue("Video mix · مزج الفيديو")
            }
            if node.kind == .captions && !["srt","vtt","ass"].contains(node.text("Format")) { throw Issue("Subtitle format · صيغة الترجمة") }
            if node.kind == .audioMerge && !["add","subtract","multiply","mean"].contains(node.text("Operation")) { throw Issue("Operation") }
            if node.kind == .silence && node.number("Seconds") <= 0 { throw Issue("Seconds") }
            if node.kind == .model && !StepKind.compute.contains(node.text("Compute")) { throw Issue("Compute") }
            for (i,port) in node.kind.inputs.enumerated() {
                if required && node.bypass && i != 0 { continue }
                if let src = parents[id]?[i] { try visit(src,required:required) }
                else if required && !port.optional { throw Issue("Connect · صِل "+node.kind.title+" ← "+port.name) }
            }
            result.append(node)
            done.insert(id)
            visiting.remove(id)
        }
        if let outputs {
            guard !outputs.isEmpty else { throw Issue("Add an output · أضف مخرجًا") }
            for id in outputs { try visit(id,required:true) }
        } else {
            for node in nodes { try visit(node.id,required:false) }
        }
        return result
    }

    struct ExecutionPlan: Sendable {
        let nodes: [WorkflowNode]
        let incoming: [UUID: [NodeConnection]]
        let uses: [UUID: Int]
    }

    /// Validate the entire document, including inactive branches. Only the
    /// selected audio path supplies inputs, signatures and lifetime counts.
    func executionPlan(outputs: [UUID]) throws -> ExecutionPlan {
        let topology = try ordered()
        let index = Dictionary(uniqueKeysWithValues: topology.map { ($0.id, $0) })
        guard !outputs.isEmpty else { throw Issue("Add an output · أضف مخرجًا") }
        guard outputs.allSatisfy({ index[$0] != nil }) else { throw Issue("Missing node · عقدة مفقودة") }
        let all = Dictionary(grouping: links, by: \.to)
        var needed = Set(outputs)
        var incoming = [UUID: [NodeConnection]]()
        var uses = [UUID: Int]()
        for node in topology.reversed() where needed.contains(node.id) {
            let edges = all[node.id] ?? []
            var selection: Int?
            if node.bypass {
                selection = 0
            } else if node.kind == .choose {
                let control = edges.first { $0.slot == 2 }.flatMap { index[$0.from] }
                selection = (control ?? node).text("Input") == "B" ? 1 : 0
            }
            for (slot, port) in node.kind.inputs.enumerated() {
                if let selection, slot != selection && (node.bypass || slot != 2) { continue }
                guard let edge = edges.first(where: { $0.slot == slot }) else {
                    if port.optional { continue }
                    throw Issue("Connect · صِل " + node.kind.title + " ← " + port.name)
                }
                incoming[node.id, default: []].append(edge)
                needed.insert(edge.from)
                uses[edge.from, default: 0] += 1
            }
        }
        return ExecutionPlan(nodes: topology.filter { needed.contains($0.id) }, incoming: incoming, uses: uses)
    }

    // A short one-input dialogue chain is easier to read down a phone screen.
    // Branching layouts, manual edits and imported positions keep their geometry.
    var dialogueChain: Bool {
        guard nodes.first?.kind == .projectLines, (2...8).contains(nodes.count),
              links.count == nodes.count - 1 else { return false }
        return zip(nodes, nodes.dropFirst()).allSatisfy { a, b in
            links.contains(NodeConnection(from: a.id, to: b.id, slot: 0))
        }
    }

    mutating func fitLegacyDialogue() -> Bool {
        guard dialogueChain, camera.zoom < 0.46, bookmarks.isEmpty,
              nodes.indices.allSatisfy({ nodes[$0].position == CGPoint(x: CGFloat($0)*310, y: 0) }),
              camera.center == CGPoint(x: bounds().midX, y: bounds().midY) else { return false }
        layout()
        return true
    }

    mutating func layout() {
        guard let order = try? ordered() else { return }
        if dialogueChain {
            var y: CGFloat = 0
            for i in nodes.indices {
                nodes[i].position = CGPoint(x: 0, y: y)
                y += nodes[i].height + 44
            }
            return
        }
        let positions = Dictionary(uniqueKeysWithValues: nodes.indices.map { (nodes[$0].id, $0) })
        let outgoing = Dictionary(grouping: links, by: \.from)
        var columns = [UUID:Int](), rows = [Int:CGFloat]()
        for n in order {
            let col = columns[n.id] ?? 0
            for edge in outgoing[n.id] ?? [] {
                columns[edge.to] = max(columns[edge.to] ?? 0, col + 1)
            }
            guard let i = positions[n.id] else { continue }
            nodes[i].position = CGPoint(x:CGFloat(col)*310,y:rows[col,default:0])
            rows[col,default:0] += n.height+38
        }
    }

    func bounds(_ ids:Set<UUID> = []) -> CGRect {
        nodes.filter { ids.isEmpty || ids.contains($0.id) }.reduce(CGRect.null) {
            $0.union(CGRect(origin:$1.position,size:CGSize(width:WorkflowNode.width,height:$1.height)))
        }
    }

    static func read(_ data:Data) throws -> Self {
        guard data.count <= 4_000_000 else { throw Issue("Workflow too large · الملف كبير جدًا") }
        let graph = try JSONDecoder().decode(Self.self,from:data)
        _ = try graph.ordered()
        return graph
    }
}
