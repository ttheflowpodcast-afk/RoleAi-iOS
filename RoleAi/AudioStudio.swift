import Foundation
import AVFoundation
import Combine

enum LabAction: Sendable {
    case review, measure, remove(LabModule), preview(URL,Int), train(Int), fitVoice(URL)
}

@MainActor
final class AudioStudio: ObservableObject {
    struct ShareFile: Identifiable {
        let url: URL
        var id: URL { url }
    }
    @Published var shareFile: ShareFile?
    @Published var takes = [URL]()
    @Published var references = [URL]()
    @Published var active: URL?
    @Published var recording = false
    @Published var busy = false
    @Published var seconds = 0
    @Published var levels = Array(repeating: 0.0, count: 59)
    @Published var error: String?
    @Published var paused = false
    @Published var position = 0.0
    @Published var status = ""
    @Published var version5 = Inference.master
    @Published var version4 = Inference.studio
    @Published var installing = false
    @Published var premium = Inference.premium
    @Published var extended = Inference.extended
    @Published var upgrades = XVCUpgrade.installed
    @Published var hybridReady = XVCUpgrade.ready
    @Published var diagnostic = ""
    @Published var xvcParts = XVCInstall.parts
    @Published var hasXVC = XVCInstall.ready
    @Published var classicInstalled = XVCInstall.classic
    @Published var usingXVC = XVCInstall.active
    @Published var installed = XVCInstall.classic || XVCInstall.ready

    func switchEngine(_ xvc: Bool) {
        guard !busy, !recording, xvc ? hasXVC : classicInstalled else { return }
        UserDefaults.standard.set(!xvc,forKey:"PreferClassic")
        usingXVC = xvc
        clearPreview()
        status = ""
        Task { await inference.reset() }
    }
    @Published var selection = Set<URL>() {
        didSet {
            if oldValue != selection { review = nil; weightReviewed = false; previewData = nil }
        }
    }
    @Published private var voiceFits = (try? XVCFit.read(XVCUpgrade.recipes)) ?? []
    var selectedFit: XVCFit? {
        let key = MatchProfile.key(Array(selection))
        return voiceFits.first { $0.samples == key }
    }

    private func updateFits(_ rows:[XVCFit]) throws {
        try XVCFit.save(rows,to:XVCUpgrade.recipes)
        voiceFits = rows
        previewData = nil
    }

    func removeFit() {
        guard !busy, let fit = selectedFit else { return }
        do {
            try updateFits(voiceFits.filter { $0.samples != fit.samples })
            status = ""
        } catch { self.error = error.localizedDescription }
    }

    @Published private var matchStore: MatchStore?
    @Published var useTraining = true {
        didSet { if oldValue != useTraining { previewData = nil } }
    }
    var fitted: MatchProfile? {
        let key = MatchProfile.key(Array(selection))
        return matchStore?.profiles.first { $0.samples == key }
    }
    private var network: MatchNetwork? {
        guard useTraining else { return nil }
        return fitted?.network ?? .initial
    }
    func forget(_ keys: [String]) {
        do {
            if voiceFits.contains(where:{ $0.samples == keys.sorted() }) {
                try updateFits(voiceFits.filter { $0.samples != keys.sorted() })
            }
            guard let entries = matchStore?.profiles else { return }
            try matchStore?.commit(entries.filter { $0.samples != keys.sorted() })
            previewData = nil
        } catch { self.error = error.localizedDescription }
    }
    @Published var review: VoiceReview?
    @Published var weightReviewed = false {
        didSet { if oldValue != weightReviewed { previewData = nil } }
    }
    @Published private(set) var previewData: Data? {
        didSet {
            if previewData == nil { previewSource = nil }
            if previewData == nil && playingPreview {
                player?.stop()
                playingPreview = false
            }
        }
    }
    @Published private(set) var playingPreview = false
    @Published private(set) var previewSource: URL?
    @Published var hasSpeaker = LabModule.speaker.installed
    @Published var hasFlow = LabModule.flow.installed
    @Published var flowReport = ""
    private var costs: [URL:[Float]] { weightReviewed ? review?.costs ?? [:] : [:] }
    @Published var portraits = Portrait.load()
    @Published var needsCharacter = false
    @Published private var chosenKey: String?
    var selectedProfile: String? {
        guard !selection.isEmpty else { return nil }
        let keys = Set(selection.map(\.lastPathComponent))
        if let chosenKey, Set(profiles[chosenKey] ?? []) == keys { return chosenKey }
        return profiles.keys.sorted().first { Set(profiles[$0] ?? []) == keys }
    }
    func portrait(_ name: String) -> Portrait { portraits[name] ?? .preset(name) }

    @Published var profiles = UserDefaults.standard.dictionary(forKey: "profiles") as? [String:[String]] ?? [:]
    @Published var names = UserDefaults.standard.dictionary(forKey: "names") as? [String:String] ?? [:]
    @Published var info = [URL: ClipInfo]()
    private let inference = Inference()
    private let importer = AudioImport()
    @Published private(set) var cancellable = false
    private var job: Task<Void,Never>?
    private var scan: Task<Void,Never>?
    @Published private(set) var live = false
    @Published private(set) var preparingLive = false
    @Published private(set) var liveOutput = ""
    @Published private(set) var liveStats = ""
    @Published private(set) var liveCompute = ""
    @Published private(set) var draining = false
    @Published private(set) var liveBlockMS = 0
    private var liveTask: Task<Void,Never>?
    private var liveID: UUID?
    private var stream: LiveAudio?
    private var connectTestSender: ConnectSender?
    @Published private(set) var pairingCode: String?
    @Published private(set) var pairingApproved = false
    @Published private(set) var connectStatus = ""
    @Published private(set) var connectDiagnostic = ""
    private var connectStage: ConnectStage?
    private var connectTrace = [String]()
    private var connectActive = false

    private func beginConnectReport(_ stage:ConnectStage) {
        connectActive = true
        connectTrace = []
        connectStage = nil
        noteConnect(stage)
    }

    private func noteConnect(_ stage:ConnectStage,reason:String? = nil) {
        // Preserve only fixed stage, coarse state and whitelisted reason.
        if connectStage == stage && reason == nil { return }
        connectStage = stage
        connectStatus = stage.title+(reason.map { " · "+$0 } ?? "")
        connectTrace.append(stage.rawValue+(reason.map { ": "+$0 } ?? ""))
        if connectTrace.count>18 { connectTrace.removeFirst(connectTrace.count-18) }
        connectDiagnostic = "RoleAi Connect iOS 0.16.1\n"+connectTrace.joined(separator:" → ")
    }
    private func connectError(_ error:Error) {
        guard connectActive else { return }
        if let network = error as? ConnectFailure {
            noteConnect(.failed,reason:network.stage.rawValue+": "+network.reason)
        } else if !(error is CancellationError) {
            // The actual alert is local. Export only category, never source filenames/paths.
            noteConnect(.failed,reason:(connectStage?.rawValue ?? "local")+": local model/microphone/audio error")
        }
    }
    func foregroundEnded() {
        if connectActive {
            noteConnect(.stopped,reason:"خرج التطبيق من الواجهة · iPhone app backgrounded")
        }
        stop()
        cancel()
        releaseCache()
    }
    func handleInterruption(_ type:UInt?) {
        guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
        // Pairing and test tone do not use the microphone. Ignore unrelated
        // audio-session notifications unless an actual audio operation is active.
        guard live || recording || active != nil || playingPreview else { return }
        if connectActive {
            noteConnect(.failed,reason:"قاطع iOS تسجيل الميكروفون · iOS interrupted microphone capture")
        }
        stop()
        error = "قاطع نظام iOS عملية الصوت. أعد البدء يدويًا. · iOS interrupted audio. Restart manually."
    }


    func confirmConnectPairing() {
        guard pairingCode != nil, !pairingApproved else { return }
        pairingApproved = true
        stream?.confirmPairing()
        connectTestSender?.confirmPairing()
    }
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private let session = AVAudioSession.sharedInstance()
    private let fm = FileManager.default
    private var folder: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("RoleAiAudio") }

    init() {
        if let previous = ModelSafety.recover() {
            let english = UserDefaults.standard.bool(forKey:"English")
            status = (english ? "Interrupted step · CPU selected" : "توقفت الخطوة السابقة · تم اختيار CPU") + "\n" + previous
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var location = folder
            var metadata = URLResourceValues()
            metadata.isExcludedFromBackup = true
            try location.setResourceValues(metadata)
            try reload()
            let url = URL.applicationSupportDirectory.appendingPathComponent("RoleMatching/weights-v1.json")
            matchStore = try MatchStore(url:url)
            if let rows = matchStore?.profiles {
                let available = Set(references.map { $0.lastPathComponent })
                let kept = rows.filter { Set($0.samples).isSubset(of:available) }
                if kept.count != rows.count { try matchStore?.commit(kept) }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func reload() throws {
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent > $1.lastPathComponent }
        references = files.filter { $0.lastPathComponent.hasPrefix("Ref-") }
        takes = files.filter { $0.lastPathComponent.hasPrefix("Take-") }
        selection.formIntersection(references)
        scan?.cancel()
        let pending = (references + takes).filter { info[$0] == nil }
        if !pending.isEmpty && !installing {
            scan = Task {
                for url in pending {
                    if Task.isCancelled { return }
                    let result = await Task.detached(priority: .utility) { try? ClipInfo(url) }.value
                    if !Task.isCancelled { info[url] = result }
                }
            }
        }
    }

    private func destination(_ ref: Bool, _ ext: String) -> URL {
        let stamp = Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let name = (ref ? "Ref-" : "Take-") + stamp + "-" + String(UUID().uuidString.prefix(6))
        return folder.appendingPathComponent(String(name)).appendingPathExtension(ext)
    }

    func startLive(mode: String, k: Int, route: MonitorRoute, volume: Float, connect: ConnectDestination? = nil) {
        guard !busy, !recording, installed, !selection.isEmpty else { return }
        stop()
        let id = UUID()
        liveID = id
        preparingLive = true
        scan?.cancel()
        busy = true
        status = "Core ML …"
        if connect != nil { beginConnectReport(.preparingModel) }
        let refs = selection.sorted { $0.path < $1.path }
        let isXVC = usingXVC
        liveTask = Task {
            defer { if isXVC { Task { await inference.finishXVCStream(id:id) } } }
            do {
                guard await AVAudioApplication.requestRecordPermission() else {
                    throw Issue("اسمح باستخدام الميكروفون من إعدادات iOS")
                }
                try Task.checkCancellation()
                try await inference.prepareBank(refs: refs,mode: mode,live: true,liveID:id,network:network,emphasis:costs) { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.liveID == id, self.preparingLive else { return }
                        self.status = text
                    }
                }
                try Task.checkCancellation()
                status = isXVC ? "X-VC · Live …" : "Core ML · WavLM + HiFi-GAN …"
                let (layout,hop,request) = try await inference.warmUp(k:k,id:id) { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.liveID == id, self.preparingLive else { return }
                        self.status = text
                    }
                }
                try Task.checkCancellation()
                liveCompute = request
                liveBlockMS = hop / 16
                let pipe = LiveAudio(xvc:isXVC, connect:connect)
                stream = pipe
                if connect != nil { status = "RoleAi Connect · Wi-Fi …" }
                try await pipe.openConnection(onStage:{ [weak self] stage in
                    Task { @MainActor in
                        guard let self,self.liveID == id else { return }
                        self.noteConnect(stage)
                    }
                }) { [weak self] code in
                    Task { @MainActor in
                        guard let self,self.liveID == id else { return }
                        self.pairingCode = code
                        self.pairingApproved = false
                        self.status = ""
                    }
                }
                pairingCode = nil
                pairingApproved = false
                try Task.checkCancellation()
                if connect != nil { noteConnect(.preparingMic) }
                liveOutput = try await pipe.open(route,volume:volume)
                try Task.checkCancellation()
                preparingLive = false
                live = true
                status = ""
                try await pipe.process(using: inference,k: k,layout: layout,initialHop: hop,xvc:isXVC,id:id) { [weak self] time, size, gaps, buffered in
                    Task { @MainActor in
                        guard let self, self.liveID == id else { return }
                        self.liveBlockMS = size / 16
                        self.liveStats = String(format:"%.0f ms · %d ms · %d",time*1000,size/16,gaps)
                        if isXVC { self.liveStats += String(format:" · %.2f s",buffered) }
                    }
                }
                if liveID == id {
                    if connectActive && connectStage?.terminal != true { noteConnect(.complete) }
                    stop()
                }
            } catch {
                guard liveID == id else { return }
                connectError(error)
                stop()
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    // The transport can be tested without downloading a voice model, recording
    // the microphone or needing any account. It sends a two-second sine tone.
    func startConnectTest(_ destination: ConnectDestination) {
        guard !busy, !recording else { return }
        stop()
        let id = UUID()
        liveID = id
        preparingLive = true
        busy = true
        status = "RoleAi Connect · Wi-Fi …"
        beginConnectReport(.connecting)
        let sender = ConnectSender(destination)
        connectTestSender = sender
        liveTask = Task {
            do {
                try await sender.open(onStage:{ [weak self] stage in
                    Task { @MainActor in
                        guard let self,self.liveID == id else { return }
                        self.noteConnect(stage)
                    }
                }) { [weak self] code in
                    Task { @MainActor in
                        guard let self,self.liveID == id else { return }
                        self.pairingCode = code
                        self.pairingApproved = false
                        self.status = ""
                    }
                }
                pairingCode = nil
                pairingApproved = false
                try Task.checkCancellation()
                status = "RoleAi Connect · 440 Hz …"
                try await sender.submit(ConnectPCM.testTone())
                try await sender.finish()
                guard liveID == id else { return }
                noteConnect(.complete,reason:"انتهت نغمة الاختبار ذات الثانيتين عمدًا · Two-second test intentionally ended")
                stop()
                status = "انتهت نغمة الاختبار ذات الثانيتين عمدًا. تحقق من سماعها على أندرويد؛ المستقبل جاهز لاقتران جديد. · Two-second test sent; session intentionally closed. Pair again to retry."
            } catch {
                guard liveID == id else { return }
                connectError(error)
                stop()
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }

    func checkRoute(_ code: UInt?) {
        if live {
            let network = stream?.networkOnly == true
            if stream?.validRoute != true || (!network && code == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue) {
                if connectActive { noteConnect(.failed,reason:"تغيّر مسار الميكروفون أو توقف محرك الصوت · Input route or engine changed") }
                stop()
                error = "توقف البث لتغيّر مسار الصوت. تحقق من الميكروفون ثم أعد التشغيل. · Audio route changed. Restart manually."
            }
        } else if !preparingLive && (code == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ||
                    code == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue) {
            stop()
        }
    }

    // Automatic interruptions and route changes still use immediate stop.
    func endMonitoring() {
        if usingXVC && live && !draining, let stream {
            draining = true
            stream.finishCapture()
        } else { stop() }
    }

    func stop() {
        if liveID != nil {
            if connectActive && connectStage?.terminal != true { noteConnect(.stopped) }
            connectActive = false
            liveID = nil
            liveTask?.cancel()
            liveTask = nil
            stream?.close()
            stream = nil
            connectTestSender?.stop()
            connectTestSender = nil
            pairingCode = nil
            pairingApproved = false
            live = false
            preparingLive = false
            liveOutput = ""
            liveStats = ""
            draining = false
            liveCompute = ""
            liveBlockMS = 0
            status = ""
            busy = false
            try? session.overrideOutputAudioPort(.none)
            try? session.setPreferredInput(nil)
        }
        recorder?.stop()
        player?.stop()
        recorder = nil
        player = nil
        comparingOriginal = false
        playingPreview = false
        recording = false
        active = nil
        position = 0
        paused = false
        seconds = 0
        levels = Array(repeating: 0, count: 59)
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        do { try reload() } catch { self.error = error.localizedDescription }
    }

    func record(reference: Bool) async {
        guard !busy else { return }
        if recording { stop(); return }
        stop()
        busy = true
        defer { busy = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "اسمح باستخدام الميكروفون من إعدادات الخصوصية في الآيفون."
            return
        }
        let url = destination(reference, "wav")
        do {
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: session.sampleRate,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.record() else { throw AudioFailure.start }
            recorder = r
            recording = true
            active = url
        } catch {
            try? fm.removeItem(at: url)
            stop()
            self.error = error.localizedDescription
        }
    }

    func tick() {
        if live, let pipe = stream {
            guard pipe.validRoute else { checkRoute(nil); return }
            if pipe.finishing {
                if !draining { draining = true }
                meter(-120,Double(seconds))
            } else { meter(20*log10(max(0.000001,pipe.meter)),pipe.elapsed) }
        } else if let r = recorder {
            guard r.isRecording else { stop(); return }
            r.updateMeters()
            meter(r.averagePower(forChannel: 0), r.currentTime)
        } else if let p = player {
            if paused { return }
            position = p.currentTime / max(0.001,p.duration)
            if comparingOriginal && p.currentTime >= 6 { stop(); return }
            guard p.isPlaying else { stop(); return }
            p.updateMeters()
            meter(p.averagePower(forChannel: 0), p.currentTime)
        }
    }

    private func meter(_ db: Float, _ time: Double) {
        seconds = Int(time)
        levels.removeFirst()
        levels.append(max(0, min(1, (Double(db) + 60) / 60)))
    }

    func clearPreview() { previewData = nil }

    private var comparingOriginal = false

    func listenToSource() {
        guard let src = previewSource, !busy && !recording else { return }
        if active == src { stop(); return }
        play(src)
        comparingOriginal = active == src
    }

    func listenToPreview() {
        guard !busy && !recording else { return }
        if playingPreview { stop(); return }
        guard let previewData else { return }
        stop()
        do {
            try session.setCategory(.playback)
            try session.setActive(true)
            let p = try AVAudioPlayer(data:previewData)
            p.isMeteringEnabled = true
            guard p.play() else { throw AudioFailure.start }
            player = p
            playingPreview = true
        } catch { stop(); self.error = error.localizedDescription }
    }

    func play(_ url: URL) {
        guard !busy else { return }
        if active == url, let player {
            if paused { paused = !player.play() }
            else { player.pause(); paused = true }
            return
        }
        stop()
        do {
            try session.setCategory(.playback)
            try session.setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.isMeteringEnabled = true
            guard p.play() else { throw AudioFailure.start }
            player = p
            active = url
        } catch { stop(); self.error = error.localizedDescription }
    }

    func add(_ urls: [URL], reference: Bool) {
        guard !busy && !recording && !urls.isEmpty else { return }
        stop()
        busy = true
        cancellable = true
        status = "استيراد الصوت …"
        job = Task {
            defer { job = nil; busy = false; cancellable = false }
            var failures = [String]()
            var saved = 0
            var converted = 0
            var longFiles = 0
            for (i, source) in urls.enumerated() {
                if Task.isCancelled { break }
                status = "استيراد · \(i+1)/\(urls.count) · " + source.lastPathComponent
                do {
                    let target = destination(reference, source.pathExtension)
                    let result = try await importer.store(source, at: target, reference: reference)
                    info[result.url] = result.info
                    rename(result.url,source.deletingPathExtension().lastPathComponent)
                    if result.converted { converted += 1 }
                    if result.info == nil || (reference && (result.info?.duration ?? 0) > 300) { longFiles += 1 }
                    saved += 1
                } catch is CancellationError { break }
                catch { failures.append(source.lastPathComponent + " · " + error.localizedDescription) }
            }
            do { try reload() } catch { failures.append(error.localizedDescription) }
            status = (Task.isCancelled ? "توقف الاستيراد · " : "تم استيراد ") + "\(saved)/\(urls.count)"
            if converted > 0 { status += " · أعيد ترميزها \(converted)" }
            if longFiles > 0 {
                status += reference ? "\nيُستخدم أول 5 دقائق من المرجع الطويل" : "\nملفات أطول من 5 دقائق للتشغيل فقط · \(longFiles)"
            }
            if !failures.isEmpty { error = failures.joined(separator: "\n") }
        }
    }

    func trim(_ source: URL, start: Double, end: Double, shorten: Bool, normalize: Bool) {
        guard !busy && !recording else { return }
        stop()
        busy = true
        let target = destination(true,"wav")
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Signal.edited(source,start: start,end: end,shorten: shorten,normalize: normalize,output: target)
                }.value
                try reload()
                selection.remove(source)
                selection.insert(target)
            } catch {
                try? fm.removeItem(at: target)
                self.error = error.localizedDescription
            }
        }
    }

    func delete(_ url: URL) {
        if active == url { stop() }
        do {
            if voiceFits.contains(where:{ $0.samples.contains(url.lastPathComponent) }) {
                try updateFits(voiceFits.filter { !$0.samples.contains(url.lastPathComponent) })
            }
            if references.contains(url), let rows = matchStore?.profiles {
                try matchStore?.commit(rows.filter { !$0.samples.contains(url.lastPathComponent) })
            }
            try fm.removeItem(at: url)
            CallClips.mark(url, converted: false)
            if playingPreview { stop() }
            previewData = nil
            info[url] = nil
            rename(url, "")
            profiles = profiles.mapValues { $0.filter { $0 != url.lastPathComponent } }.filter { !$0.value.isEmpty }
            persist()
            Task { await inference.reset() }
            try reload()
        }
        catch { self.error = error.localizedDescription }
    }
    func seek(_ fraction: Double) {
        if let player {
            player.currentTime = player.duration * fraction
            position = fraction
        }
    }

    func rename(_ url: URL, _ name: String) {
        names[url.lastPathComponent] = name.isEmpty ? nil : name
        UserDefaults.standard.set(names, forKey: "names")
    }

    func persist() {
        UserDefaults.standard.set(profiles,forKey:"profiles")
        Portrait.prune(&portraits,profiles:profiles)
    }

    func choose(_ name: String) {
        chosenKey = name
        let keys = profiles[name] ?? []
        selection = Set(references.filter { keys.contains($0.lastPathComponent) })
    }

    func prepareShare(_ url: URL) {
        guard !busy, !recording, takes.contains(url), shareFile == nil else { return }
        stop()
        busy = true
        cancellable = true
        status = "M4A …"
        job = Task {
            defer { busy = false; cancellable = false; job = nil; status = "" }
            do {
                let output = try await importer.exportForSharing(url)
                if Task.isCancelled {
                    try? fm.removeItem(at: output)
                    return
                }
                shareFile = ShareFile(url: output)
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func benchmark(live testLive: Bool) {
        guard installed, !busy, !recording else { return }
        stop()
        scan?.cancel()
        busy = true
        cancellable = true
        status = "Core ML …"
        job = Task {
            defer { busy = false; cancellable = false; job = nil }
            do {
                let report = try await inference.benchmark(live:testLive) { [weak self] message in
                    Task { @MainActor in
                        if self?.busy == true { self?.status = message }
                    }
                }
                try Task.checkCancellation()
                let key = "BestCompute." + Inference.activeLayout(live:testLive).rawValue
                UserDefaults.standard.set(report.fastest,forKey:key)
                UserDefaults.standard.set(report.summary,forKey:key+".report")
                status = report.summary
            } catch is CancellationError { status = "" }
            catch { self.error = error.localizedDescription; status = "" }
        }
    }

    func lab(_ action: LabAction, mode: String = "CPU") {
        guard !busy && !recording else { return }
        stop()
        scan?.cancel()
        busy = true
        let urls = selection.sorted { $0.path < $1.path }
        let english = UserDefaults.standard.bool(forKey:"English")
        status = "Core ML …"
        if case .remove = action { cancellable = false } else { cancellable = true }
        job = Task {
            defer {
                busy = false
                cancellable = false
                job = nil
                hasSpeaker = LabModule.speaker.installed
                hasFlow = LabModule.flow.installed
                try? reload()
            }
            do {
                switch action {
                case .fitVoice(let source):
                    let result = try await inference.fitXVC(refs:urls,source:source) { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.busy, self.cancellable else { return }
                            self.status = value
                        }
                    }
                    try Task.checkCancellation()
                    guard Set(urls) == selection else { throw CancellationError() }
                    if let result {
                        try updateFits(voiceFits.filter { $0.samples != result.samples } + [result])
                        status = english ? "Voice fit saved · Try a preview" : "حُفظ ضبط الصوت · جرّب المعاينة"
                    } else {
                        status = english ? "No consistent gain · Previous settings retained" : "لم يتحسن المقطعان معًا · بقي الضبط السابق"
                    }
                case .train(let k):
                    guard matchStore != nil else { throw Issue("Matching storage unavailable") }
                    let result = try await inference.train(refs:urls,mode:mode,k:k,emphasis:costs,previous:fitted?.network) { [weak self] value in
                        Task { @MainActor in
                            guard let self, self.busy, self.cancellable else { return }
                            self.status = value
                        }
                    }
                    try Task.checkCancellation()
                    guard Set(urls) == selection else { throw CancellationError() }
                    if let result {
                        try matchStore?.insert(result)
                        useTraining = true
                        previewData = nil
                        needsCharacter = selectedProfile == nil
                        status = english ? "Matching weights saved" : "حُفظت أوزان المطابقة"
                    } else {
                        status = english ? "No validation gain. Previous weights kept. Add clearer speech." : "لم يتحسّن الاختبار. احتفظنا بالأوزان السابقة. أضف كلامًا أوضح."
                    }
                case .review:
                    let report = try await inference.review(urls) { [weak self] message in
                        Task { @MainActor in
                            guard let self, self.busy, self.cancellable, self.review == nil else { return }
                            self.status = message
                        }
                    }
                    try Task.checkCancellation()
                    guard Set(urls) == selection else { throw CancellationError() }
                    review = report
                    weightReviewed = false
                    status = ""
                case .preview(let source,let k):
                    previewData = nil
                    let bytes = try await inference.preview(source,refs:urls,mode:mode,k:k,network:network,emphasis:costs) { [weak self] message in
                        Task { @MainActor in
                            guard let self, self.busy, self.cancellable else { return }
                            self.status = message
                        }
                    }
                    try Task.checkCancellation()
                    guard Set(urls) == selection else { throw CancellationError() }
                    previewSource = source
                    previewData = bytes
                    status = ""
                case .measure:
                    flowReport = ""
                    let result = try await inference.measureFlow(mode)
                    try Task.checkCancellation()
                    flowReport = result
                    status = result
                case .remove(let module):
                    try await inference.discard(module)
                    if module == .speaker { review = nil; weightReviewed = false; previewData = nil }
                    if module == .flow { flowReport = "" }
                    status = ""
                }
            } catch is CancellationError { status = english ? "Cancelled" : "أُلغيت العملية" }
            catch { self.error = error.localizedDescription; status = "" }
        }
    }

    func cancel() {
        if let job {
            job.cancel()
            if installing {
                status = UserDefaults.standard.bool(forKey:"English") ? "Stopping after this step…" : "سيتم الإيقاف بعد انتهاء الخطوة…"
                cancellable = false
            }
        }
    }

    func memoryPressure() {
        previewData = nil
        scan?.cancel()
        if live || preparingLive { stop(); scan?.cancel() }
        if busy && !recording { cancel() }
        Task { await inference.reset() }
    }

    func releaseCache() {
        previewData = nil
        scan?.cancel()
        Task { await inference.reset() }
    }

    func run(mode: String, install: URL? = nil, isFolder: Bool = false, remove: Bool = false, take: URL? = nil, k: Int = 4, testLive: Bool = false, xvcURLs: [URL]? = nil, eraseXVC: Bool = false, removeUpgrade: Int? = nil) {
        guard !busy && !recording else {
            if let urls = xvcURLs, !urls.isEmpty {
                Task.detached { XVCImportCopy.discard(urls) }
                error = "أوقف العملية الحالية ثم أعد اختيار الأجزاء · Stop the current operation and select the ZIPs again."
            }
            return
        }
        stop()
        busy = true
        scan?.cancel()
        if remove || install != nil || xvcURLs != nil || eraseXVC || removeUpgrade != nil { previewData = nil }
        installing = install != nil || xvcURLs != nil
        cancellable = !remove && !eraseXVC && removeUpgrade == nil
        if let urls = xvcURLs, !urls.isEmpty {
            let text = UserDefaults.standard.bool(forKey:"English") ? "Received ZIP files" : "تم استلام ملفات ZIP"
            status = "X-VC · " + text + " · " + String(urls.count)
        } else {
            status = "Core ML …"
        }
        let refs = selection.sorted { $0.path < $1.path }
        job = Task {
            defer {
                busy = false
                cancellable = false
                installing = false
                hasSpeaker = LabModule.speaker.installed
                hasFlow = LabModule.flow.installed
                version5 = Inference.master
                version4 = Inference.studio
                premium = Inference.premium
                extended = Inference.extended
                classicInstalled = XVCInstall.classic
                upgrades = XVCUpgrade.installed
                hybridReady = XVCUpgrade.ready
                xvcParts = XVCInstall.parts
                hasXVC = XVCInstall.ready
                usingXVC = XVCInstall.active
                installed = classicInstalled || hasXVC
                job = nil
                try? reload()
            }
            do {
                if let removeUpgrade {
                    try await inference.removeXVCUpgrade(removeUpgrade)
                    status = ""
                    diagnostic = ""
                } else if xvcURLs != nil || eraseXVC {
                    diagnostic = ""
                    status = try await inference.installXVC(xvcURLs ?? [],remove:eraseXVC) { [weak self] message in
                        Task { @MainActor in
                            guard let self, self.installing, self.cancellable else { return }
                            self.status = message
                        }
                    }
                    diagnostic = await inference.xvcReport()
                    if eraseXVC { voiceFits = [] }
                } else if let install {
                    let report = try await inference.install(install, isFolder: isFolder) { [weak self] message in
                        Task { @MainActor in
                            guard let self, self.installing, self.cancellable else { return }
                            self.status = message
                        }
                    }
                    let english = UserDefaults.standard.bool(forKey:"English")
                    status = (english ? "Installed ✓ · " : "تم التثبيت ✓ · ") + report
                } else if remove {
                    try await inference.remove()
                    status = ""
                } else if let take {
                    let output = destination(false, "wav")
                    status = try await inference.render(take, refs: refs, output: output, mode: mode, k: k, network:network, emphasis:costs) { [weak self] text in
                        Task { @MainActor in if self?.busy == true { self?.status = text } }
                    }
                    CallClips.mark(output, converted: true)
                    rename(output, "AI · " + (names[take.lastPathComponent] ?? take.deletingPathExtension().lastPathComponent))
                    try reload()
                } else {
                    let result = try await inference.validate(live:testLive) { [weak self] message in
                        Task { @MainActor in if self?.busy == true { self?.status = message } }
                    }
                    if usingXVC {
                        diagnostic = result
                        status = UserDefaults.standard.bool(forKey:"English") ? "Check complete · Details in Settings" : "اكتمل الفحص · التفاصيل في الإعدادات"
                    } else { status = result }
                }
            } catch is CancellationError { status = UserDefaults.standard.bool(forKey:"English") ? "Cancelled" : "أُلغيت العملية" }
            catch {
                self.error = error.localizedDescription
                status = ""
            }
        }
    }

}

private enum AudioFailure: LocalizedError {
    case start
    var errorDescription: String? { "تعذّر تشغيل الصوت أو تسجيله. تحقق من الملف ومن توفر الميكروفون." }
}
