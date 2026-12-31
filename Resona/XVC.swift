import Foundation
import CoreML
#if canImport(os)
import os
#endif

// Confined to Inference. Each call owns its buffers until prediction returns.
final class XVC {
    let mode: String
    private(set) var precision: XVCPrecision
    var hybrid: Bool { precision.hybrid }
    private var probing = false
    private var errors = [String:Float]()
    private(set) var lastReport = ""
    private static func key(_ mode:String) -> String { "XVC.H1.precision.2." + mode }
    private var noise: XVCAddon?
    private var strength: Float = 0
    private var loadSeconds = 0.0
    private var reusablePCM: MLMultiArray?
    private var cacheValidUntil = 0.0
    private var cachedReferences = [String]()
    private var liveModels: [String:LocalModelStore.Network] = [:]
    private var reference: MLMultiArray?
    private var retainModels = false
    private var liveWindow = false
    private(set) var validated = false
    private(set) var lastFit: XVCFit?
    private(set) var session: UUID?
    private let shape: [String:[Int]] = [
        "Reference":[1,33088],"Head":[1,120,1280],"Codes":[1,1280,30],"Wave":[1,1,38400]
    ]

    init(mode: String, hybrid: Bool = XVCUpgrade.enabled, fresh: Bool = false) {
        self.mode = mode == "CPU" ? "CPU" : "CPU + ANE"
        let saved = fresh ? [] : UserDefaults.standard.stringArray(forKey:Self.key(self.mode)) ?? []
        precision = XVCPrecision(hybrid:hybrid,excluding:saved)
    }

    private func dimensions(_ name: String) -> [Int] {
        if name.hasPrefix("Layer") { return [1,120,1280] }
        return shape[name] ?? [1,1024,120]
    }

    private func tensor(_ values: [Float]) throws -> MLMultiArray {
        let array: MLMultiArray
        if values.count == XVCSignal.length, let reusablePCM {
            array = reusablePCM
        } else {
            array = try MLMultiArray(shape:[1,1,NSNumber(value:values.count)],dataType:.float32)
            if values.count == XVCSignal.length { reusablePCM = array }
        }
        values.withUnsafeBytes { array.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
        return array
    }

    // Only the conditioning vector (during QA) and waveform cross back into
    // Swift. Keep the other 14 connections in their native Core ML layout.
    private func samples(_ array: MLMultiArray, allowInvalidProbe: Bool = false) throws -> [Float] {
        let p = array.dataPointer.assumingMemoryBound(to:Float.self)
        let step = array.strides.last!.intValue
        let result = step == 1 ? Array(UnsafeBufferPointer(start:p,count:array.count))
            : (0..<array.count).map { p[$0*step] }
        guard allowInvalidProbe || result.allSatisfy({ $0.isFinite }) else { throw Issue("X-VC · nonfinite") }
        return result
    }

    private func predict(_ name: String,_ inputs: [MLMultiArray]) throws -> MLMultiArray {
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.thermalState != .critical else { throw Issue("اترك الجهاز يبرد · Thermal limit") }
        return try autoreleasepool {
            #if canImport(os)
            if retainModels {
                let remaining = os_proc_available_memory()
                if remaining > 0 && remaining < 512*1024*1024 {
                    // Revert to loading stages individually before a memory warning.
                    retainModels = false
                    liveModels.removeAll()
                }
            }
            #endif
            let model: LocalModelStore.Network
            if let existing = liveModels[name] { model = existing }
            else {
                let begin = ProcessInfo.processInfo.systemUptime
                model = try LocalModelStore.Network(contentsOf:XVCUpgrade.location(name,hybrid:precision.mixed(name)), configuration:ComputeReport.configuration(mode), family:"X-VC", reuse:!probing, liveWindow:liveWindow)
                loadSeconds += ProcessInfo.processInfo.systemUptime-begin
                if retainModels && name != "Reference" { liveModels[name] = model }
            }
            var fields = [String:MLFeatureValue]()
            for (i,array) in inputs.enumerated() {
                let key = "arg"+String(i)
                guard let c = model.modelDescription.inputDescriptionsByName[key]?.multiArrayConstraint,
                      c.dataType == .float32, array.dataType == .float32, c.shape == array.shape else {
                    throw Issue("X-VC input · "+name)
                }
                fields[key] = MLFeatureValue(multiArray:array)
            }
            let provider = try MLDictionaryFeatureProvider(dictionary:fields)
            let prediction = try model.prediction(from:provider)
            guard let a = prediction.featureValue(for:"result")?.multiArrayValue, a.dataType == .float32,
                  a.shape.map({ $0.intValue }) == dimensions(name) else { throw Issue("X-VC output · "+name) }
            if probing, let target = XVCProbes.targets[name] {
                let p = a.dataPointer.assumingMemoryBound(to:Float.self)
                let rows = a.shape[1].intValue, columns = a.shape[2].intValue
                let rowStride = a.strides[1].intValue, columnStride = a.strides[2].intValue
                let values = target.indices.map { k -> Float in
                    let row = (k*137+17)%rows
                    return p[row*rowStride+(k%columns)*columnStride]
                }
                errors[name] = (try? XVCSignal.error(values,target)) ?? .infinity
            }
            return a
        }
    }

    private func features(_ x: [Float], progress: (String) -> Void) throws -> MLMultiArray {
        let source = try tensor(x)
        let concurrent = !probing && hybrid && mode == "CPU + ANE" && retainModels
        let branch = concurrent ? liveModels["Acoustic"].map { XVCAcousticJob(model:$0,samples:x) } : nil
        defer { branch?.join() }
        var a = try predict("Head",[source])
        for n in 0..<8 {
            progress("GLM-4 · \(n+1)/8")
            a = try predict("Layer"+String(n),[a])
        }
        let codes = try predict("Codes",[a])
        let semantic = try predict("Adapt",[codes])
        progress("X-VC · Acoustic")
        let acoustic = try branch?.value() ?? predict("Acoustic",[source])
        return try predict("Fuse",[semantic,acoustic])
    }

    private func wave(_ x: [Float],condition: MLMultiArray, progress: (String) -> Void) throws -> [Float] {
        let encoded = try features(x,progress:progress)
        return try decode(encoded,condition:condition,progress:progress)
    }

    private func decode(_ features: MLMultiArray,condition: MLMultiArray, progress: (String) -> Void) throws -> [Float] {
        progress("X-VC · Convert")
        let converted = try predict("Convert",[features,condition])
        progress("X-VC · Wave")
        return try samples(predict("Wave",[converted]),allowInvalidProbe:probing)
    }

    private func fixture(_ name: String) throws -> [Float] {
        let file = XVCInstall.path(1).appendingPathComponent("QA/"+name+".f32")
        return try Data(contentsOf:file).withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }

    func validate(_ progress: (String) -> Void) throws -> String {
        try ModelSafety.run("X-VC · "+mode+" · validation") {
            progress("X-VC · Reference")
            let condition = try predict("Reference",[tensor(fixture("reference"))])
            let refError = try XVCSignal.error(samples(condition),fixture("condition"))
            let fixturePCM = try fixture("source")
            let expected = try fixture("expected")
            let startedHybrid = hybrid
            let english = UserDefaults.standard.bool(forKey:"English")
            var history = [String]()
            guard refError <= 0.001 else { throw Issue("X-VC · Reference NRMSE " + String(refError)) }
            probing = true
            defer { probing = false }
            while true {
                try Task.checkCancellation()
                errors.removeAll(keepingCapacity:true)
                loadSeconds = 0
                let start = ProcessInfo.processInfo.systemUptime
                let prefix = history.isEmpty ? "" : (english ? "Checking " : "فحص ") + precision.title + " · "
                let y = try wave(fixturePCM,condition:condition) { progress(prefix+$0) }
                let elapsed = ProcessInfo.processInfo.systemUptime-start
                let error = (try? XVCSignal.error(y,expected)) ?? Float.infinity
                let details = (["Codes"]+XVCPrecision.synthesis).compactMap { name -> String? in
                    guard let value = errors[name] else { return nil }
                    return String(format:"%@ %.5f",name,value)
                }.joined(separator:" · ")
                let report = String(format:"X-VC · %@ · %@\nLoad %.0f ms · Pipeline %.0f ms\nNRMSE %.6f / %.6f",
                                    precision.title,mode,loadSeconds*1000,max(0,elapsed-loadSeconds)*1000,refError,error)
                try Task.checkCancellation()
                if XVCPrecision.acceptable(reference:refError,wave:error,hybrid:hybrid) {
                    if startedHybrid {
                        let defaults = UserDefaults.standard
                        if hybrid {
                            defaults.set(precision.protected.sorted(),forKey:Self.key(mode))
                        } else {
                            defaults.removeObject(forKey:Self.key(mode))
                            defaults.set(false,forKey:"HybridEnabled")
                        }
                    }
                    validated = true
                    lastReport = ([report + precision.detail,details] + history).joined(separator:"\n")
                    return lastReport
                }
                guard hybrid else { throw Issue(report+" · FP32 · Try CPU") }
                history.append(String(format:"× %@ · %.6f\n%@",precision.title,error,details))
                precision.recover(errors)
                for name in precision.protected { liveModels.removeValue(forKey:name) }
            }
        }
    }

    func prepare(_ refs: [URL], liveID: UUID?, fitting: URL? = nil, progress: (String) -> Void) throws {
        if ProcessInfo.processInfo.systemUptime >= cacheValidUntil { releaseLive() }
        session = liveID
        if !validated {
            // Reuse the models loaded by first-use validation for live playback.
            retainModels = liveID != nil
            _ = try validate(progress)
        }
        let defaults = UserDefaults.standard
        let available = XVCUpgrade.installed
        let useVAD = Inference.studio && (defaults.object(forKey:"Silero") as? Bool ?? true)
        let rank = available.contains(4) && defaults.bool(forKey:"H1Speaker")
        let clean = available.contains(3) && defaults.bool(forKey:"H1Clean")
        strength = clean ? Float(defaults.object(forKey:"H1Strength") as? Double ?? 0.55) : 0
        if !clean { noise = nil }
        if clean && noise == nil { noise = try XVCAddon(index:3,folder:XVCUpgrade.path(3)) }
        let keys = refs.map(\.lastPathComponent).sorted()
        let stored = rank ? try XVCFit.read(XVCUpgrade.recipes).first {
            $0.samples == keys && $0.strength == strength && $0.vad == useVAD
        } : nil
        let signatures = try refs.map { url -> String in
            let stats = try url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
            return url.path + "|" + String(stats.fileSize ?? -1) + "|" + String(stats.contentModificationDate?.timeIntervalSince1970 ?? 0)
        } + [String(rank), String(strength), String(useVAD), String(stored?.segment ?? -1), String(stored?.scale ?? 1)]
        if fitting == nil && reference != nil && signatures == cachedReferences { return }
        let expert = rank ? try XVCAddon(index:4,folder:XVCUpgrade.path(4)) : nil
        let detector = useVAD ? try SpeechDetector(root:Inference.root) : nil
        var clips = [[Float]](), segments = [Int](), scores = [Float](), vectors = [[Float]]()
        for (i,url) in refs.enumerated() {
            try Task.checkCancellation()
            progress("X-VC · \(i+1)/\(refs.count)")
            let sample = try Signal.read(url,reference:true)
            var penalties = [Float]()
            if let detector {
                let p = try detector.analyze(sample) { _ in }
                if !p.isEmpty {
                    penalties = (0..<(sample.count/320)).map { p[min(p.count-1,$0*320/512)] }
                }
            }
            let slices = rank ? max(1,min(4,sample.count/XVCSignal.reference)) : 1
            for j in 0..<slices {
                let start = j * sample.count / slices
                let end = (j+1) * sample.count / slices
                let segment = slices == 1 ? sample : Array(sample[start..<end])
                guard let candidate = try XVCSignal.choose(segment,penalties:Array(penalties.dropFirst(start/320))) else { continue }
                var audio = candidate.audio
                if let noise { audio = try noise.cleanReference(audio,strength:strength) }
                var score = candidate.score
                if let expert {
                    progress("ECAPA · \(i+1)/\(refs.count) · \(j+1)/\(slices)")
                    let head = try expert.embedding(Array(audio.prefix(48000)))
                    let tail = try expert.embedding(Array(audio.suffix(48000)))
                    let identity = XVCReferenceRank.summarize(head,tail)
                    score += 0.2*identity.consistency
                    vectors.append(identity.vector)
                }
                segments.append(i*4+j)
                clips.append(audio)
                scores.append(score)
            }
        }
        guard let index = XVCReferenceRank.best(scores:scores,vectors:vectors) else {
            throw Issue("أضف عينة واضحة مدتها 5 ثوانٍ أو أكثر · Add 5s of clear reference speech")
        }
        let saved = stored.flatMap { segments.firstIndex(of:$0.segment) }
        let chosen = saved ?? index
        let scale: Float = saved == nil ? 1 : (stored?.scale ?? 1)
        if let fitting {
            guard let expert else { throw Issue("فعّل ECAPA من الإضافات المحلية · Enable ECAPA") }
            let fittingPCM = try Signal.read(fitting)
            let segmentIDs = segments
            lastFit = try fit(input:fittingPCM,clips:clips,vectors:vectors,scores:scores,expert:expert,
                              baseline:chosen,scale:scale,progress:progress).map { result in
                XVCFit(samples:keys,segment:segmentIDs[result.index],scale:result.scale,strength:strength,vad:useVAD)
            }
            return
        }
        progress("ERes2Net · 5.12 s")
        let embedding = try predict("Reference",[tensor(XVCSignal.prepare(clips[chosen]))])
        reference = try condition(samples(embedding),scale:scale)
        cachedReferences = signatures
    }

    // Reference outputs one global ERes2Net vector followed by 128 x 257
    // frame-level Mel values. Never rescale the Mel prompt or waveform.
    private func condition(_ values:[Float],scale:Float) throws -> MLMultiArray {
        let adjusted = try XVCFit.adjust(values,scale:scale)
        let result = try MLMultiArray(shape:[1,33088],dataType:.float32)
        adjusted.withUnsafeBytes { result.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
        return result
    }

    // Calibrate on demand using a real take. Run the expensive encoder only
    // once per window. Retain neither user PCM nor embeddings on disk.
    private func fit(input:[Float], clips:[[Float]], vectors:[[Float]], scores:[Float], expert:XVCAddon,
                     baseline:Int, scale:Float, progress:(String)->Void) throws -> (index:Int,scale:Float)? {
        defer { releaseLive() }
        let source = try XVCSignal.prepare(Array(input.prefix(16*16000)))
        let offsets = XVCFit.windows(source)
        guard offsets.count == 2 else {
            throw Issue("اختر تسجيلًا فيه كلام واضح في كلا النصفين لمدة ٥ ثوانٍ على الأقل · Use 5+ seconds of clear speech")
        }
        let order = XVCFit.candidates(scores:scores,vectors:vectors,baseline:baseline)
        let consensus = vectors.filter { XVCFit.dot($0,vectors[baseline]) >= 0.35 }
        guard !consensus.isEmpty else { throw Issue("ECAPA · insufficient references") }
        var inputs = [(features:MLMultiArray,contour:[Float])]()
        for start in offsets {
            let pcm = Array(source[start..<(start+XVCSignal.length)])
            let clean = try noise?.clean(pcm,strength:strength) ?? pcm
            let encoded = try features(clean,progress:progress)
            inputs.append((encoded,XVCFit.contour(clean)))
        }
        var base = [XVCFit.Observation]()
        var best: (Int,Float)?
        var bestGain:Float = 0
        var count = 0
        var trials = [(index:Int, prompt:[Float], gains:[Float])]()
        for i in order {
            let prompt = try samples(predict("Reference",[tensor(XVCSignal.prepare(clips[i]))]))
            let global = Array(prompt.prefix(192))
            let norm = XVCFit.dot(global,global).squareRoot()
            let allowed = XVCFit.scales.filter { $0 == 1 || ($0 < 1 ? norm*1.15 > 14 : norm*$0 <= 14) }
            let gains = i == baseline ? [scale] + allowed.filter { $0 != scale } : allowed
            trials.append((i,prompt,gains))
        }
        let total = trials.reduce(0) { $0+$1.gains.count }
        retainModels = true
        for (i,prompt,gains) in trials {
            for gain in gains {
                try Task.checkCancellation()
                count += 1
                progress("X-VC · ECAPA · \(count)/\(total)")
                let candidate = try condition(prompt,scale:gain)
                var stats = [XVCFit.Observation]()
                for item in inputs {
                    let y = try decode(item.features,condition:candidate) { _ in }
                    let silence = [Float](repeating:0,count:4800)
                    let embedding = try expert.embedding(silence+y+silence)
                    let score = consensus.reduce(Float(0)) { $0 + XVCFit.dot($1,embedding) }/Float(consensus.count)
                    let rhythm = XVCFit.dot(item.contour,XVCFit.contour(y))
                    stats.append(.init(identity:score,contour:rhythm,level:Signal.rms(y)))
                }
                if base.isEmpty { base = stats; continue }
                if let improvement = XVCFit.gain(stats,over:base), improvement > bestGain {
                    bestGain = improvement
                    best = (i,gain)
                }
            }
        }
        return best
    }

    func render(_ x: [Float], progress: (String) -> Void) throws -> [Float] {
        guard let reference else { throw Issue("X-VC · reference") }
        // Keep the graph resident between windows of a single export.
        // predict() drops the cache on memory pressure.
        retainModels = x.count > XVCSignal.hop
        defer { releaseLive() }
        let source = try XVCSignal.prepare(x)
        var result = [Float]()
        var overlap = [Float]()
        result.reserveCapacity(x.count)
        for i in stride(from:0,to:x.count,by:XVCSignal.hop) {
            let raw = XVCSignal.context(source,at:i)
            let pcm = try noise?.clean(raw,strength:strength) ?? raw
            let y = try wave(pcm,condition:reference) { if i == 0 { progress($0) } }
            let center = try XVCSignal.center(y,offset:6400,count:XVCSignal.hop,tail:&overlap)
            result += center.prefix(min(center.count,x.count-i))
            progress("X-VC · \(result.count*100/x.count)%")
        }
        let peak = Signal.peak(result)
        guard peak > 0.00001 else { throw Issue("X-VC · خرج صامت") }
        let gain = min(0.94/peak,0.09/max(0.00001,Signal.rms(result)),12)
        for i in result.indices {
            result[i] *= gain*min(1,Float(min(i,result.count-1-i))/80)
        }
        return result
    }

    func releaseLive() {
        session = nil
        retainModels = false
        liveModels.removeAll()
    }

    func keepWarm(id: UUID) {
        guard session == id else { return }
        cacheValidUntil = ProcessInfo.processInfo.systemUptime + 45
    }

    func warm(id: UUID, progress: (String) -> Void) throws -> Int {
        guard let reference else { throw Issue("X-VC · reference") }
        do {
            return try ModelSafety.run("X-VC · Live · "+mode) {
                if liveModels.count < 15 {
                    retainModels = true
                    _ = try wave(fixture("source"),condition:reference,progress:progress)
                }
                try Task.checkCancellation()
                session = id
                return 10240
            }
        } catch { releaseLive(); throw error }
    }

    func processLive(_ input: [Float], id: UUID) throws -> [Float] {
        guard session == id, let reference else { throw CancellationError() }
        liveWindow = true
        defer { liveWindow = false }
        guard input.count == XVCSignal.length else { throw Issue("X-VC · live window") }
        let raw = try noise?.clean(input,strength:strength) ?? input
        return try wave(XVCSignal.prepare(raw),condition:reference) { _ in }
    }
}

// Only the cached FP32 Acoustic model is handed to this job. The owning
// Inference actor doesn't use that model again until join returns. No mutable
// MLMultiArray crosses from the semantic branch into this worker.
private final class XVCAcousticJob: @unchecked Sendable {
    private let model: LocalModelStore.Network
    private let done = DispatchGroup()
    private var result: Result<MLMultiArray, Error>?

    init(model: LocalModelStore.Network, samples: [Float]) {
        self.model = model
        done.enter()
        DispatchQueue.global(qos:.userInitiated).async { [self] in
            defer { done.leave() }
            result = Result {
                try autoreleasepool {
                    let x = try MLMultiArray(shape:[1,1,38400],dataType:.float32)
                    guard samples.count == x.count else { throw Issue("Acoustic · shape") }
                    samples.withUnsafeBytes { x.dataPointer.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
                    let provider = try MLDictionaryFeatureProvider(dictionary:["arg0":MLFeatureValue(multiArray:x)])
                    let output = try self.model.prediction(from:provider)
                    guard let tensor = output.featureValue(for:"result")?.multiArrayValue,
                          tensor.dataType == .float32, tensor.shape.map({$0.intValue}) == [1,1024,120]
                    else { throw Issue("Acoustic · output") }
                    return tensor
                }
            }
        }
    }

    func join() { done.wait() }

    func value() throws -> MLMultiArray {
        join()
        guard let result else { throw Issue("Acoustic · incomplete") }
        return try result.get()
    }
}
