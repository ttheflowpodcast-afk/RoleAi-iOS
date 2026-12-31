import Foundation
import CoreML

actor Inference {
    static let originalRoot = URL.applicationSupportDirectory.appendingPathComponent("RoleModels1")
    static let extendedRoot = URL.applicationSupportDirectory.appendingPathComponent("RoleModels2")
    static let premiumRoot = URL.applicationSupportDirectory.appendingPathComponent("RoleModels3")
    static var premium: Bool { FileManager.default.fileExists(atPath: premiumRoot.path) }
    static var extended: Bool { FileManager.default.fileExists(atPath: extendedRoot.path) }
    static let studioRoot = URL.applicationSupportDirectory.appendingPathComponent("RoleModels4")
    static let masterRoot = URL.applicationSupportDirectory.appendingPathComponent("RoleModels5")
    static var master: Bool { FileManager.default.fileExists(atPath:masterRoot.path) }
    static var studio: Bool { master || FileManager.default.fileExists(atPath:studioRoot.path) }
    static var root: URL { master ? masterRoot : studio ? studioRoot : premium ? premiumRoot : extended ? extendedRoot : originalRoot }
    private var xvc: XVC?
    private var layout: ConversionLayout = .original
    private let fm = FileManager.default
    private var encoder: LocalModelStore.Network?
    private var decoder: LocalModelStore.Network?
    private var mode = ""
    private var bank = VoiceBank()
    private var matcher: MatchNetwork?
    private var useContext = false
    private var alignVoice = false
    private var audition = [Int:[Float]]()
    private var sources = [URL]()
    private var previousCosts = [URL:[Float]]()
    private var usedDetector = false
    private var loadedRoot: URL?

    func reset() {
        xvc = nil
        previousCosts = [:]
        matcher = nil
        audition.removeAll()
        loadedRoot = nil
        encoder = nil
        decoder = nil
        sources = []
        bank = VoiceBank()
    }

    func removeXVCUpgrade(_ index: Int) throws {
        reset()
        try XVCUpgrade.remove(index)
    }

    func installXVC(_ urls: [URL], remove: Bool, progress: @Sendable (String) -> Void) throws -> String {
        reset()
        if remove {
            try fm.removeItem(at:XVCInstall.root)
            for key in ["H1Clean","H1Speaker","HybridEnabled"] { UserDefaults.standard.removeObject(forKey:key) }
            UserDefaults.standard.removeObject(forKey:"PreferClassic")
            return ""
        }
        let english = UserDefaults.standard.bool(forKey:"English")
        let previous = XVCInstall.parts
        // The picker delivers local copies only. Release each ZIP as soon
        // as it is consumed, including pending copies on failure or cancel.
        var pending = Array(Set(urls)).sorted { $0.lastPathComponent < $1.lastPathComponent }
        defer { XVCImportCopy.discard(pending) }
        let total = pending.count
        while let url = pending.first {
            try check()
            let index = total - pending.count + 1
            let label = "X-VC · \(index)/\(total) · " + url.lastPathComponent
            progress(label)
            do {
                try XVCInstall.install(url,progress:progress)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let hint = english ? "Try one original ZIP saved in On My iPhone." :
                    "جرّب ملف ZIP أصليًا واحدًا من «على الـ iPhone الخاص بي»."
                throw Issue(label + "\n" + error.localizedDescription + "\n" + hint)
            }
            XVCImportCopy.discard([pending.removeFirst()])
        }
        guard XVCInstall.complete else {
            let count = XVCInstall.parts.count
            let message = previous.count == count
                ? (english ? "Already installed" : "الأجزاء المحددة مثبّتة مسبقًا")
                : (english ? "Installed" : "تم التثبيت")
            return "X-VC · \(count)/5 · " + message
        }
        let defaults = UserDefaults.standard
        if !XVCInstall.ready {
            let test = XVC(mode:"CPU",hybrid:false)
            let report = try test.validate(progress)
            try check()
            try Data(report.utf8).write(to:XVCInstall.root.appendingPathComponent("checked"),options:.atomic)
            defaults.set(false,forKey:"PreferClassic")
            xvc = test
        }
        if XVCUpgrade.complete && !XVCUpgrade.ready {
            let candidate = XVC(mode:"CPU + ANE",hybrid:true,fresh:true)
            progress("Hybrid · QA · CPU + ANE")
            let report = try candidate.validate(progress)
            try check()
            if !candidate.hybrid {
                xvc = candidate
                return english ? "FP32 verified · Hybrid outside tolerance" : "اجتاز FP32 الفحص · تعذّر اعتماد Hybrid"
            }
            try Data(report.utf8).write(to:XVCUpgrade.check,options:.atomic)
            defaults.set("CPU + ANE",forKey:"H1Compute")
            defaults.set(true,forKey:"HybridEnabled")
            xvc = candidate
            return candidate.precision.title + " ✓ · CPU + ANE"
        }
        let count = XVCUpgrade.installed.filter { $0 < 3 }.count
        return "X-VC ✓ · Hybrid \(count)/3"
    }

    func xvcReport() -> String { xvc?.lastReport ?? "" }

    func finishXVCStream(id: UUID) {
        guard xvc?.session == id else { return }
        xvc?.keepWarm(id:id)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds:45_000_000_000)
            await self?.expireLive(id)
        }
    }

    private func expireLive(_ id: UUID) {
        if xvc?.session == id { xvc?.releaseLive() }
    }

    func convertLiveXVC(_ block: [Float], id: UUID) throws -> [Float] {
        guard let xvc else { throw Issue("X-VC · session") }
        return try xvc.processLive(block,id:id)
    }

    func remove() throws {
        reset()
        try fm.removeItem(at: Self.root)
    }

    func install(_ folder: URL, isFolder: Bool, progress: @Sendable (String) -> Void) throws -> String {
        reset()
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let parent = Self.originalRoot.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let stage = ModelSafety.stage
        if fm.fileExists(atPath:stage.path) { try fm.removeItem(at:stage) }
        let capacity = try parent.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        let small = !isFolder && ((try? folder.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? Int.max) < 100_000_000
        if let free = capacity.volumeAvailableCapacity, free < (small ? 400_000_000 : 2_600_000_000) {
            throw Issue(small ? "حرّر 400 MB للتثبيت" : "حرّر 2.6 GB للتثبيت")
        }
        defer { try? fm.removeItem(at: stage) }
        progress(isFolder ? "Models …" : "ZIP …")
        try ModelInstall.unpack(folder, into: stage, isFolder: isFolder, progress: progress)
        let v2 = fm.fileExists(atPath: stage.appendingPathComponent("EncoderLiveIn.f32").path)
        let v3 = fm.fileExists(atPath: stage.appendingPathComponent("EncoderProIn.f32").path)
        let v4 = fm.fileExists(atPath:stage.appendingPathComponent("SpeechGateIn.f32").path)
        let v5 = v4 && v3
        let addon = LabModule.allCases.first { fm.fileExists(atPath:stage.appendingPathComponent($0.rawValue+"In.f32").path) }
        let destination = addon?.root ?? (v5 ? Self.masterRoot : v4 ? Self.studioRoot : v3 ? Self.premiumRoot : v2 ? Self.extendedRoot : Self.originalRoot)
        guard !fm.fileExists(atPath: destination.path) else { throw Issue("هذه النسخة مثبتة بالفعل · Already installed") }
        // Free the old execution graph and bank before compiling the upgrade.
        reset()
        let models: [String]
        if let addon {
            models = [addon.rawValue]
        } else if v4 {
            models = (v5 ? ["DecoderPro","EncoderPro"] : []) + ["SpeechGate","DecoderLive","EncoderLive","DecoderWide","EncoderWide","Decoder","EncoderStudio"]
        } else {
            models = v3 ? ["EncoderPro","DecoderPro","EncoderFast","DecoderFast"] : v2 ? ["EncoderStudio","Decoder","EncoderLive","DecoderLive"] : ["Encoder","Decoder"]
        }
        if v3 && !v5 { try fm.removeItem(at: stage.appendingPathComponent("Decoder.mlpackage")) }
        if v2 || v3 { try fm.removeItem(at: stage.appendingPathComponent("Encoder.mlpackage")) }
        for (i,name) in models.enumerated() {
            try check()
            let step = "Core ML · \(i+1)/\(models.count) · " + name
            progress(step)
            try ModelSafety.run(step) {
                try autoreleasepool {
                    let package = stage.appendingPathComponent(name+".mlpackage")
                    try LocalModelStore.compile(package, to: stage.appendingPathComponent(name+".mlmodelc"), fresh: true)
                    try fm.removeItem(at:package)
                }
            }
        }
        var target = stage
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
        try Task.checkCancellation()
        // Installation is structural only. Run the device's golden vector
        // check separately, before first use of each execution pair.
        try fm.moveItem(at:stage,to:destination)
        if let addon { return addon.rawValue + " · FP32" }
        return v5 ? "V5 · FP32" : v4 ? "V4 · FP32" : v3 ? "V3" : v2 ? "V2" : "V1"
    }

    private func load(_ root: URL, _ request: String, _ graph: ConversionLayout,
                      progress: @Sendable (String) -> Void) throws {
        if layout == graph && mode == request && encoder != nil && decoder != nil && loadedRoot == root { return }
        reset()
        layout = graph
        do {
            for encode in [true,false] {
                try check()
                let name = encode ? graph.encoder : graph.decoder
                let step = request + " · " + name
                progress(step)
                try ModelSafety.run(step) {
                    try autoreleasepool {
                        let url = root.appendingPathComponent(name+".mlmodelc")
                        let model = try LocalModelStore.Network(contentsOf:url,configuration:ComputeReport.configuration(request))
                        if encode { encoder = model } else { decoder = model }
                        try check()
                        _ = try probe(root,graph:graph,mode:request,encode:encode,timed:false)
                    }
                }
            }
            loadedRoot = root
            mode = request
        } catch {
            reset()
            throw error
        }
    }

    private func predict(_ x: [Float], encode: Bool) throws -> [Float] {
        try autoreleasepool {
            guard let model = encode ? encoder : decoder, x.count == (encode ? layout.length : layout.decoderFrames*1024) else { throw Issue("Model input") }
            let shape: [NSNumber] = encode ? [1,NSNumber(value:layout.length)] : [1,NSNumber(value:layout.decoderFrames),1024]
            let array = try MLMultiArray(shape: shape, dataType: .float32)
            x.withUnsafeBytes { bytes in
                array.dataPointer.copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            }
            let key = encode ? "pcm" : "matched"
            let input = try MLDictionaryFeatureProvider(dictionary: [key: MLFeatureValue(multiArray: array)])
            let prediction = try model.prediction(from: input)
            let dimensions = encode ? [1,layout.encoderFrames,1024] : [1,1,layout.decoderFrames*320]
            guard let a = prediction.featureValue(for: encode ? "features" : "wave")?.multiArrayValue,
                  a.shape.map({ $0.intValue }) == dimensions, a.dataType == .float32 else { throw Issue("Model output") }
            let p = a.dataPointer.assumingMemoryBound(to: Float.self)
            let row = a.strides[1].intValue
            let step = a.strides[2].intValue
            var y = [Float]()
            y.reserveCapacity(a.count)
            for i in 0..<dimensions[1] {
                if step == 1 {
                    y.append(contentsOf: UnsafeBufferPointer(start: p + i * row, count: dimensions[2]))
                } else {
                    for j in 0..<dimensions[2] { y.append(p[i * row + j * step]) }
                }
            }
            guard y.allSatisfy({ $0.isFinite }) else { throw Issue("Non-finite output") }
            return y
        }
    }

    private func vector(_ root: URL, _ key: String) throws -> [Float] {
        let data = try Data(contentsOf: root.appendingPathComponent(key+".f32"))
        return data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
    }

    private func probe(_ root: URL, graph: ConversionLayout, mode: String, encode: Bool,
                       timed: Bool) throws -> (ms:Double, error:Float) {
        let name = encode ? graph.encoder : graph.decoder
        let input = name == "Encoder" ? "pcm" : name == "Decoder" ? "matched" : name+"In"
        let reference = name == "Encoder" ? "features" : name == "Decoder" ? "wave" : name+"Out"
        let x = try vector(root,input)
        let expected = try vector(root,reference)
        let start = ProcessInfo.processInfo.systemUptime
        let actual = try predict(x,encode:encode)
        var ms = (ProcessInfo.processInfo.systemUptime-start)*1000
        guard actual.count == expected.count else { throw Issue("Shape · " + name) }
        let diff = Signal.rms(zip(actual,expected).map { $0.0-$0.1 })
        let error = diff / max(1e-9,Signal.rms(expected))
        guard error < 0.1 else { throw Issue(String(format:"%@ · %@ · NRMSE %.5f",name,mode,error)) }
        if timed {
            var times = [Double]()
            for _ in 0..<3 {
                try check()
                let begin = ProcessInfo.processInfo.systemUptime
                _ = try predict(x,encode:encode)
                times.append((ProcessInfo.processInfo.systemUptime-begin)*1000)
            }
            ms = times.sorted()[1]
        }
        return (ms,error)
    }

    // No two models coexist during validation. Drain Core ML temporaries
    // before opening the next compiled package.
    private func measure(graph: ConversionLayout, mode: String, timed: Bool,
                         progress: @Sendable (String) -> Void) throws -> (String,Double) {
        reset()
        let root = Self.location(graph)
        layout = graph
        var lines = [mode]
        var total = 0.0
        for encode in [true,false] {
            try check()
            let name = encode ? graph.encoder : graph.decoder
            let stage = mode + " · " + name
            progress(stage)
            try ModelSafety.run(stage) {
                try autoreleasepool {
                    defer { reset() }
                    let url = root.appendingPathComponent(name+".mlmodelc")
                    let model = try LocalModelStore.Network(contentsOf:url,configuration:ComputeReport.configuration(mode),reuse:false)
                    if encode { encoder = model } else { decoder = model }
                    try check()
                    let result = try probe(root,graph:graph,mode:mode,encode:encode,timed:timed)
                    total += result.ms
                    lines.append(String(format:"%@ %.1f ms · NRMSE %.5f",name,result.ms,result.error))
                }
            }
        }
        try check()
        return (lines.joined(separator:"\n"),total)
    }

    func validate(live: Bool, progress: @Sendable (String) -> Void) async throws -> String {
        if XVCInstall.active {
            reset()
            let test = XVC(mode:XVCUpgrade.compute)
            var report = try test.validate(progress)
            if UserDefaults.standard.bool(forKey:"InspectXVC") {
                let requestedMode = test.mode
                for name in ["Reference","Head"] + (0..<8).map({ "Layer"+String($0) }) + ["Codes","Adapt","Acoustic","Fuse","Convert","Wave"] {
                    try check()
                    progress("X-VC · MLComputePlan · "+name)
                    let url = try XVCUpgrade.location(name,hybrid:test.precision.mixed(name))
                    let plan = try? await ModelSafety.inspect("X-VC · Plan · "+name) {
                        try await ComputeReport.plan(url,mode:requestedMode,detailed:true)
                    }
                    let variant = test.precision.mixed(name) ? "Mixed" : "FP32"
                    report += "\n"+name+" · "+variant+" · "+(plan ?? "—")
                }
            }
            try check()
            xvc = test
            return report
        }
        let graph = Self.activeLayout(live:live)
        return try measure(graph:graph,mode:"CPU",timed:false,progress:progress).0
    }

    func benchmark(live: Bool, progress: @Sendable (String) -> Void) async throws -> ComputeReport {
        let graph = Self.activeLayout(live:live)
        let root = Self.location(graph)
        var times = [(mode:String, ms:Double)]()
        var lines = [graph.rawValue]
        defer { reset() }
        for request in ["CPU","All","CPU + ANE"] {
            try check()
            do {
                let result = try measure(graph:graph,mode:request,timed:true,progress:progress)
                times.append((request,result.1))
                lines.append(request + String(format:"  %.1f ms",result.1))
            } catch is CancellationError { throw CancellationError() }
            catch { lines.append(request + " · " + error.localizedDescription) }
        }
        guard let best = times.min(by: { $0.ms < $1.ms }) else { throw Issue(lines.joined(separator:"\n")) }
        lines.append("✓ " + best.mode)
        if UserDefaults.standard.bool(forKey:"InspectPlan") {
            lines.append("ANE")
            for name in [graph.encoder,graph.decoder] {
                try check()
                progress("MLComputePlan · " + name)
                let url = root.appendingPathComponent(name + ".mlmodelc")
                let counts = try? await ModelSafety.inspect("MLComputePlan · " + name) {
                    try await ComputeReport.plan(url,mode:best.mode)
                }
                lines.append(name + " · " + (counts ?? "—"))
            }
        }
        try check()
        return ComputeReport(summary:lines.joined(separator:"\n"),fastest:best.mode)
    }

    private func check() throws {
        try Task.checkCancellation()
        if ProcessInfo.processInfo.thermalState == .critical { throw Issue("اترك الجهاز يبرد") }
    }

    static func activeLayout(live: Bool) -> ConversionLayout {
        let wide = UserDefaults.standard.object(forKey:"WideLive") as? Bool ?? true
        let focus = UserDefaults.standard.bool(forKey:"FocusLive")
        let long = UserDefaults.standard.object(forKey:"LongStudio") as? Bool ?? false
        return .select(v4:studio,v3:premium,v2:extended,live:live,wide:wide,focus:focus,master:master && long)
    }

    static func location(_ graph: ConversionLayout) -> URL {
        if graph == .live { return extendedRoot }
        return root
    }

    func prepareBank(refs: [URL], mode: String, live: Bool = false, liveID: UUID? = nil, network: MatchNetwork? = nil, emphasis: [URL:[Float]] = [:], progress: @Sendable (String) -> Void) throws {
        try check()
        if XVCInstall.active {
            let request = XVCUpgrade.compute
            let hybrid = XVCUpgrade.enabled
            if xvc?.mode != request || xvc?.hybrid != hybrid {
                reset()
                xvc = XVC(mode:request,hybrid:hybrid)
            }
            guard let graph = xvc else { throw Issue("X-VC") }
            do { try graph.prepare(refs,liveID:liveID,progress:progress) }
            catch { graph.releaseLive(); throw error }
            return
        }
        if xvc != nil { reset() }
        let graph = Self.activeLayout(live:live)
        let root = Self.location(graph)
        let detect = Self.studio && (UserDefaults.standard.object(forKey:"Silero") as? Bool ?? true)
        try load(root,mode,graph,progress:progress)
        guard !refs.isEmpty else { throw Issue("اختر مرجعًا") }
        matcher = network
        useContext = Self.studio && network != nil &&
            (UserDefaults.standard.object(forKey:"TemporalMatching") as? Bool ?? true)
        alignVoice = useContext && UserDefaults.standard.bool(forKey:"AlignVoice")
        if sources != refs || usedDetector != detect || previousCosts != emphasis {
            sources = []
            bank = VoiceBank()
            var duration = 0
            for (i, ref) in refs.enumerated() {
                let samples = try Signal.read(ref, reference: true)
                guard Signal.rms(samples) > 0.0001 else { throw Issue("Silent reference") }
                duration += samples.count
                guard duration <= 4820000 else { throw Issue("مجموع العينات يتجاوز خمس دقائق") }
                var speech = [Float]()
                if detect {
                    speech = try ModelSafety.run("Silero · CPU") {
                        try autoreleasepool {
                            let detector = try SpeechDetector(root:root)
                            return try detector.analyze(samples) { percent in
                                progress("Silero · \(i+1)/\(refs.count) · \(percent)%")
                            }
                        }
                    }
                }
                let phases = (layout.premium || Self.studio) && samples.count <= 240000 && refs.count <= 8 ? 2 : 1
                for phase in 0..<phases {
                    let input = phase == 0 ? samples : Array(samples.dropFirst(160))
                    let frames = try ReferencePath.analyze(input,clip:i,phase:phase,speech:speech,
                                                           emphasis: Set(emphasis.keys) == Set(refs) ? emphasis[ref] ?? [] : [])
                    let spans = ReferenceSpan.plan(input.count,layout:layout)
                    for (index,span) in spans.enumerated() {
                        try check()
                        let f = try predict(span.window(input,layout:layout),encode:true)
                        bank.append(f,first:span.first,metadata:frames[span.range])
                        let fraction = (Double(phase)+Double(index+1)/Double(spans.count))/Double(phases)
                        progress("WavLM · \(i+1)/\(refs.count) · \(Int(100*fraction))%")
                    }
                }
            }
            try bank.prepare()
            previousCosts = emphasis
            usedDetector = detect
            sources = refs
        }
    }

    func train(refs: [URL], mode: String, k: Int, emphasis: [URL:[Float]], previous: MatchNetwork?,
               progress: @Sendable (String) -> Void) throws -> MatchProfile? {
        try prepareBank(refs:refs,mode:mode,emphasis:emphasis,progress:progress)
        let contextual = Self.studio && (UserDefaults.standard.object(forKey:"TemporalMatching") as? Bool ?? true)
        let (examples,validation) = try bank.examples(k:k,contextual:contextual) { percent in
            try check()
            progress("WavLM · " + String(percent) + "%")
        }
        let base = previous ?? .initial
        var trained = try base.fit(train:examples,validation:validation,epochs:24) { epoch in
            try check()
            progress("Adam · " + String(epoch) + "/24")
        }
        let before: Float
        let after: Float
        if contextual {
            let reference = TemporalFit.error(.initial,validation,k:k)
            before = TemporalFit.error(base,validation,k:k)
            if TemporalFit.error(trained,validation,k:k) > before { trained = base }
            trained = try TemporalFit.tune(trained,train:examples,validation:validation,k:k) { epoch in
                try check()
                progress("Context · " + String(epoch) + "/32")
            }
            after = TemporalFit.error(trained,validation,k:k)
            guard after < reference else { return nil }
        } else {
            before = base.evaluate(validation)
            after = trained.evaluate(validation)
            guard after < MatchNetwork.initial.evaluate(validation) else { return nil }
        }
        try check()
        guard after.isFinite, after >= 0, after < before else { return nil }
        return MatchProfile(samples:MatchProfile.key(refs),network:trained,k:k,windows:examples.count,
                            baseline:before,adjusted:after,created:Date())
    }

    func convertFrame(_ pcm: [Float], k: Int, auditionIndex: Int? = nil) throws -> [Float] {
        try check()
        let query: [Float]
        if let auditionIndex, let saved = audition[auditionIndex] {
            query = saved
        } else {
            query = layout.query(try predict(pcm,encode:true))
            if let auditionIndex { audition[auditionIndex] = query }
        }
        let active = alignVoice && k > 1
            ? VoiceActivity.rows(pcm,first:layout.first,count:layout.decoderFrames) : []
        let features = try bank.match(query,k:k,network:matcher,temporal:useContext,
                                      active:active,shift:alignVoice && k > 1 ? 0.70 : 0)
        return try predict(features,encode:false)
    }

    func fitXVC(refs:[URL], source:URL, progress:@Sendable (String)->Void) throws -> XVCFit? {
        guard XVCInstall.active, !refs.isEmpty else { throw Issue("X-VC · reference") }
        reset()
        let graph = XVC(mode:XVCUpgrade.compute)
        try graph.prepare(refs,liveID:nil,fitting:source,progress:progress)
        try check()
        return graph.lastFit
    }

    func warmUp(k: Int, id: UUID, progress: @Sendable (String) -> Void) throws -> (ConversionLayout,Int,String) {
        if let xvc {
            let frames = try xvc.warm(id:id,progress:progress)
            return (.live,frames,xvc.mode)
        }
        // Exercise both models with the pinned speech test, not the microphone.
        let pcm = try vector(Self.location(layout),layout.encoder == "Encoder" ? "pcm" : layout.encoder+"In")
        _ = try convertFrame(pcm,k: k)
        let start = ProcessInfo.processInfo.systemUptime
        _ = try convertFrame(pcm,k: k)
        return (layout,layout.hop(for: ProcessInfo.processInfo.systemUptime-start),mode)
    }

    func preview(_ url: URL, refs: [URL], mode: String, k: Int, network: MatchNetwork?, emphasis: [URL:[Float]],
                 progress: @Sendable (String) -> Void) throws -> Data {
        let output = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString+".wav")
        defer { try? fm.removeItem(at:output) }
        _ = try render(url,refs:refs,output:output,mode:mode,k:k,preview:true,network:network,emphasis:emphasis,progress:progress)
        try check()
        return try Data(contentsOf:output)
    }

    func render(_ url: URL, refs: [URL], output: URL, mode: String, k: Int, preview: Bool = false, network: MatchNetwork? = nil, emphasis: [URL:[Float]] = [:],
                progress: @Sendable (String) -> Void) throws -> String {
        let trace = ModelStorageTrace.shared
        let before = trace.snapshot()
        var completed = false
        defer { trace.finishJob("Voice conversion", from: before, completed: completed) }
        let start = ProcessInfo.processInfo.systemUptime
        try prepareBank(refs: refs,mode: mode,network:network,emphasis:emphasis,progress: progress)
        let x = try Signal.read(url,preview:preview)
        guard Signal.rms(x) > 0.0001 else { throw Issue("Insufficient source signal") }
        var selected = k
        if xvc == nil && LabModule.speaker.installed && UserDefaults.standard.bool(forKey:"CompareRenders") && k > 1 {
            selected = try selectK(x,refs:refs,k:k,progress:progress)
        }
        let y: [Float]
        if let xvc { y = try xvc.render(x,progress:progress) }
        else { y = try synthesize(x,k:selected,progress:progress) }
        try check()
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? fm.removeItem(at: temp) }
        try Signal.save(y, to: temp, bits:preview || UserDefaults.standard.bool(forKey:"PCM16") ? 16 : 24)
        try fm.moveItem(at: temp, to: output)
        completed = true
        if xvc != nil {
            return String(format:"X-VC · %@ · RTF %.2f",mode,(ProcessInfo.processInfo.systemUptime-start)*16000/Double(x.count))
        }
        return String(format: "%@ · K %d · RTF %.2f", mode, selected, (ProcessInfo.processInfo.systemUptime-start)*16000/Double(x.count))
    }

    private func synthesize(_ x: [Float], k: Int, comparing: Bool = false, progress: (String) -> Void) throws -> [Float] {
        var y = [Float]()
        y.reserveCapacity(x.count)
        var previous = [Float]()
        let step = layout.step
        let margin = layout.outputMargin
        let overlap = layout == .pro ? 1920 : 1280
        // Keep encoder context on both sides. Only the center of each
        // generated window is used, with a delayed tail for the next join.
        for start in stride(from: 0,to: x.count,by: step) {
            try check()
            let pcm = layout.context(x,at: start)
            let wave = try convertFrame(pcm,k:k,auditionIndex:comparing ? start : nil)
            let count = min(step, x.count-start)
            var section = Array(wave[margin..<(margin+step)])
            SpeechDSP.join(previous,&section)
            y.append(contentsOf: section.prefix(count))
            previous = Array(wave[(margin+step)..<(margin+step+overlap)])
            progress("HiFi-GAN · \((start+count)*100/x.count)%")
        }
        var envelope = SpeechDSP.Envelope()
        envelope.apply(&y,source: x,start: 0)
        let peak = Signal.peak(y)
        guard peak > 0.00001 else { throw Issue("خرج صامت") }
        let gain = min(0.94 / peak, 0.09 / max(0.00001,Signal.rms(y)), 12)
        for i in y.indices {
            let edge = min(1,Float(min(i,y.count-1-i))/80)
            y[i] = SpeechDSP.limit(y[i]*gain)*edge
        }
        if Self.studio && (UserDefaults.standard.object(forKey:"FollowExpression") as? Bool ?? true) {
            try SpeechExpression.follow(&y,source:x)
        }
        return y
    }

    private func selectK(_ source: [Float], refs: [URL], k: Int,
                         progress: @Sendable (String) -> Void) throws -> Int {
        // Limit reuse to the exact excerpt. Never use a short, zero-padded
        // final window for the full export or share features between takes.
        audition.removeAll()
        defer { audition.removeAll() }
        let excerpt = Array(source.prefix(96000))
        let windows = RenderSelection.windows(excerpt)
        guard !windows.isEmpty, ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return k }
        return try ModelSafety.run("WeSpeaker · render selection") {
            let verifier = try LabPredictor(.speaker,mode:"CPU")
            _ = try verifier.verify()
            var sum = [Float](repeating:0,count:256)
            var used = 0
            for (i,url) in refs.enumerated() {
                try check()
                progress("WeSpeaker · \(i+1)/\(refs.count)")
                let pcm = try Signal.read(url,reference:true)
                let points = RenderSelection.windows(pcm)
                if points.isEmpty { continue }
                let embedding = try RenderSelection.center(pcm,positions:points,predict:verifier.call)
                for j in sum.indices { sum[j] += embedding[j] }
                used += 1
            }
            guard used > 0 else { return k }
            let target = try VoiceReview.normalized(sum)
            let contour = RenderSelection.contour(excerpt)
            var chosen = k
            var strongest = -Float.infinity
            var initialContour: Float = 0
            let candidates = [k] + [2,6].filter { $0 != k }
            for (i,candidate) in candidates.enumerated() {
                try check()
                if ProcessInfo.processInfo.thermalState == .serious { break }
                let y = try synthesize(excerpt,k:candidate,comparing:true) { phase in
                    progress("\(i+1)/\(candidates.count) · K \(candidate) · "+phase)
                }
                let agreement = RenderSelection.dot(contour,RenderSelection.contour(y))
                let signature = try RenderSelection.center(y,positions:windows,predict:verifier.call)
                let score = RenderSelection.dot(target,signature)
                if i == 0 { initialContour = agreement }
                if agreement >= initialContour-0.02 && score > strongest+0.01 {
                    chosen = candidate
                    strongest = score
                }
            }
            return chosen
        }
    }
}
