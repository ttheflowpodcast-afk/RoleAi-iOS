import Foundation

enum StudioTemplate:String,CaseIterable,Identifiable {
    case instrumental = "Text to instrumental"
    case song = "Lyrics to song"
    case arabic = "Arabic song"
    case darija = "Moroccan Darija"
    case extend = "Extend music"
    case remix = "Remix recording"
    case style = "Change style"
    case repaint = "Repaint region"
    case personal = "Song with voice reference"
    case mastering = "Audio mastering"
    case arrangement = "Reference arrangement"
    case mixing = "Vocal and instrumental mix"
    case narrator = "Speech to narration"
    case dubbing = "Translate and dub"
    case conversion = "Voice conversion"
    var id:Self { self }
    var needsACE:Bool { ![.mastering,.mixing,.conversion,.narrator,.dubbing].contains(self) }
    var summary:String {
        switch self {
        case .narrator:"Audio → Transcribe → Speech"
        case .dubbing:"Audio → Transcribe → Translate → Speech"
        case .mastering:"Compressor → Normalize → Limiter"
        case .mixing:"Audio A + B → Mixer → Limiter"
        case .conversion:"Voice profile + recording → X-VC / Classic"
        case .extend,.repaint,.remix:"VAE → ACE-Step SFT → VAE"
        case .arrangement,.style,.personal:"Reference → ACE-Step SFT"
        default:"Prompt + lyrics → ACE-Step SFT"
        }
    }
    func graph() -> WorkflowGraph {
        var g = WorkflowGraph()
        g.name = rawValue
        func add(_ kind:StepKind,_ parents:[UUID?] = [],_ parameters:[String:String] = [:]) -> UUID {
            var node = WorkflowNode(kind)
            node.values.merge(parameters) { _,new in new }
            g.nodes.append(node)
            for (slot,source) in parents.enumerated() {
                if let source { g.links.append(NodeConnection(from:source,to:node.id,slot:slot)) }
            }
            return node.id
        }
        let result:UUID
        switch self {
        case .narrator: result = add(.dub,[add(.transcribe,[add(.audio)])])
        case .dubbing: result = add(.dub,[add(.translate,[add(.transcribe,[add(.audio)])])])
        case .mastering: result = add(.limiter,[add(.normalize,[add(.compressor,[add(.audio)])])])
        case .mixing: result = add(.limiter,[add(.mix,[add(.audio),add(.audio)])])
        case .conversion: result = add(.conversion,[add(.audio),add(.voice)])
        default:
            let isArabic = self == .arabic || self == .darija
            let caption = self == .darija ? "Moroccan Darija vocals, acoustic guembri and hand percussion" :
                isArabic ? "Arabic ballad, oud and strings" : "Warm piano, soft percussion, intimate acoustic arrangement"
            let model = add(.model)
            let prompt = add(.prompt,[],["Description":caption])
            let lyrics = add(.lyrics,[],["Language":isArabic ? "ar" : "en","Lyrics":self == .instrumental ? "[Instrumental]" : ""])
            let details = add(.details)
            let edit = [Self.extend,.remix,.repaint].contains(self)
            let source = edit || [.style,.arrangement].contains(self) ? add(.audio) : nil
            let voice = self == .personal ? add(.voice) : nil
            let encoded = add(.encode,[model,prompt,lyrics,details,edit ? nil : source,voice],["Edit":edit ? "1" : "0"])
            let latent = edit ? add(.vaeEncode,[model,source]) : nil
            let settings = self == .repaint ? ["Start":"3","End":"7"] :
                self == .extend ? ["Start":"10","End":"20"] : self == .remix ? ["Strength":"0.65"] : [:]
            let generated = add(.sample,[model,encoded,add(.seed),add(.schedule),latent],settings)
            result = add(.decode,[model,generated])
        }
        _ = add(.preview,[result])
        g.layout()
        return g
    }
}
