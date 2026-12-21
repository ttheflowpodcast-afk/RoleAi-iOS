import Foundation

// The graph contracts are fixed at export. All models share a sample
// rate of 16 kHz, 320-sample frame spacing and 1024-channel features.
enum ConversionLayout: String {
    case original = "V1"
    case studio = "Studio"
    case live = "Live"
    case pro = "Pro"
    case fast = "Fast"
    case wide = "Wide"
    case focus = "Focus"
    case balanced = "Live 32"

    static func select(v4: Bool, v3: Bool, v2: Bool, live: Bool, wide: Bool, focus: Bool = false, master: Bool = false) -> ConversionLayout {
        if live && v4 && focus { return .focus }
        if !live && master { return .pro }
        if v4 { return live ? (wide ? .wide : .balanced) : .studio }
        if live && v2 { return .live }
        if v3 { return live ? .fast : .pro }
        if v2 { return .studio }
        return .original
    }

    var compact: Bool { self == .live || self == .fast || self == .wide || self == .balanced }
    var premium: Bool { self == .pro || self == .fast || self == .wide || self == .balanced }

    var encoder: String {
        switch self {
        case .original: return "Encoder"
        case .studio, .focus: return "EncoderStudio"
        case .live, .balanced: return "EncoderLive"
        case .wide: return "EncoderWide"
        case .fast: return "EncoderFast"
        case .pro: return "EncoderPro"
        }
    }

    var decoder: String {
        switch self {
        case .fast: return "DecoderFast"
        case .pro: return "DecoderPro"
        case .live, .balanced: return "DecoderLive"
        case .wide: return "DecoderWide"
        default: return "Decoder"
        }
    }
    var encoderFrames: Int { self == .pro ? 400 : (self == .studio || self == .focus) ? 200 : decoderFrames }
    var decoderFrames: Int { self == .wide ? 64 : compact ? 40 : self == .pro ? 200 : 100 }
    var length: Int { encoderFrames*320 + 80 }
    var first: Int { self == .focus ? 100 : (encoderFrames-decoderFrames)/2 }
    var outputMargin: Int { self == .pro ? 8000 : self == .wide ? 5120 : compact ? 3200 : SpeechDSP.margin }
    var margin: Int { outputMargin + first*320 }
    var step: Int { self == .pro ? 44800 : self == .wide ? 10240 : compact ? 6400 : SpeechDSP.step }
    var maxHop: Int { self == .wide ? 12800 : compact ? 8000 : 22400 }

    func context(_ x: [Float], at start: Int) -> [Float] {
        let left = max(0,start-margin)
        let pad = max(0,margin-start)
        var pcm = [Float](repeating: 0,count: pad)
        pcm.reserveCapacity(length)
        pcm.append(contentsOf: x[left..<min(x.count,left+length-pad)])
        pcm.append(contentsOf: repeatElement(0,count: length-pcm.count))
        return pcm
    }

    func query(_ all: [Float]) -> [Float] {
        if first == 0 { return all }
        return Array(all[(first*1024)..<((first+decoderFrames)*1024)])
    }

    func hop(for seconds: Double) -> Int {
        min(maxHop,max(self == .wide ? 2560 : compact ? 1920 : 3840,Int(ceil(seconds*1.35*50))*320))
    }
}

// Increase the budget rapidly if predictions run late. Reduce it only
// after two stable seconds so an isolated stall need not set the entire run.
struct HopController {
    let layout: ConversionLayout
    private(set) var frames: Int
    private var stableSamples = 0
    private var peakNeeded = 0
    private var lastGaps = 0
    private var overruns = 0

    init(_ layout: ConversionLayout, initial: Int) {
        self.layout = layout
        frames = initial
    }

    mutating func recover() {
        frames = min(layout.maxHop,frames+3200)
        stableSamples = 0
        peakNeeded = 0
    }

    mutating func update(seconds: Double, gaps: Int) -> Bool {
        let needed = layout.hop(for: seconds)
        let starved = gaps > lastGaps
        lastGaps = gaps
        if needed > frames || starved {
            frames = min(layout.maxHop,max(needed,frames + (starved ? 640 : 0)))
            stableSamples = 0
            peakNeeded = 0
        } else {
            stableSamples += frames
            peakNeeded = max(peakNeeded,needed)
            if stableSamples >= 32000 {
                frames = max(peakNeeded,frames-640)
                stableSamples = 0
                peakNeeded = 0
            }
        }
        overruns = seconds > Double(layout.maxHop)/16000 ? overruns+1 : 0
        return overruns < 3
    }
}
