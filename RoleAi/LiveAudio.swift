import Foundation
import AVFoundation
import Synchronization

enum MonitorRoute: String, CaseIterable {
    case accessory, headset, speaker, wired
}

private final class CaptureGate: Sendable {
    let finish = Atomic<Bool>(false)
}

final class LiveAudio: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let input: StreamBuffer
    private let gate = CaptureGate()
    private let playbackState: MonitorPlayout
    private var profileKey = ""
    private let sender: ConnectSender?

    init(xvc: Bool, connect: ConnectDestination? = nil) {
        sender = connect.map { ConnectSender($0) }
        input = StreamBuffer(xvc ? 1_152_000 : 384000)
        playbackState = MonitorPlayout(reserve:xvc ? 1280 : 960)
    }

    func openConnection(onStage:@escaping @Sendable (ConnectStage)->Void, onCode:@escaping @Sendable (String)->Void) async throws {
        try await sender?.open(onStage:onStage,onCode:onCode)
    }
    var networkOnly: Bool { sender != nil }
    func confirmPairing() { sender?.confirmPairing() }

    func finishCapture() { gate.finish.store(true,ordering:.releasing) }
    var finishing: Bool { gate.finish.load(ordering:.acquiring) }
    private let power = Atomic<UInt32>(0)
    private let running = Atomic<Bool>(false)
    private var routeID = ""
    private var inputID = ""
    private var rate: Double = 0
    private var sourceFormat: AVAudioFormat?
    private var startedAt: TimeInterval = 0
    private var monitor: AVAudioSourceNode?
    private var sink: AVAudioSinkNode?

    var meter: Float { Float(bitPattern: power.load(ordering: .relaxed)) }
    var elapsed: Double { ProcessInfo.processInfo.systemUptime - startedAt }
    var underruns: Int { playbackState.gaps.load(ordering: .relaxed) }

    // Called on the main actor before the worker starts. The callbacks
    // capture only preallocated single-producer/single-consumer buffers.
    @MainActor func open(_ route: MonitorRoute, volume: Float) async throws -> String {
        let session = AVAudioSession.sharedInstance()
        let network = sender != nil
        let speaker = !network && route == .speaker
        let options: AVAudioSession.CategoryOptions = (speaker || network) ? [.defaultToSpeaker] :
            (route == .wired ? [] : route == .headset ? [.allowBluetoothHFP] : [.allowBluetoothA2DP])
        try session.setCategory(.playAndRecord, mode: speaker ? .voiceChat : .default, options: options)
        try? session.setPreferredIOBufferDuration(0.01)
        try session.setActive(true)
        if network {
            guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
                throw Issue("ميكروفون الهاتف غير متاح · Built-in mic unavailable")
            }
            try session.setPreferredInput(mic)
            // The preferred route can settle asynchronously after activation.
            // Do not start capture or pass any audio until the built-in mic is active.
            for _ in 0..<30 {
                try Task.checkCancellation()
                if session.currentRoute.inputs.first?.portType == .builtInMic { break }
                try await Task.sleep(nanoseconds:50_000_000)
            }
        } else if route == .headset {
            let candidates = (session.availableInputs ?? []).filter { $0.portType == .bluetoothHFP }
            let current = session.currentRoute.inputs.first { $0.portType == .bluetoothHFP }
            guard let mic = current ?? (candidates.count == 1 ? candidates.first : nil) else {
                throw Issue("اختر سماعة Bluetooth واحدة من مركز التحكم أو اختر مخرج النظام.")
            }
            try session.setPreferredInput(mic)
        } else if route == .wired {
            guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
                throw Issue("ميكروفون iPhone غير متاح مع هذا الملحق")
            }
            try session.setPreferredInput(mic)
        } else if (speaker || session.currentRoute.outputs.first?.portType == .bluetoothA2DP),
                  let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try session.setPreferredInput(mic)
        }
        try Task.checkCancellation()
        let micNode = engine.inputNode
        if speaker {
            try micNode.setVoiceProcessingEnabled(true)
            try session.overrideOutputAudioPort(.speaker)
        }
        guard let port = session.currentRoute.outputs.first else { throw Issue("لا يوجد مخرج صوتي") }
        if network {
            guard session.currentRoute.inputs.first?.portType == .builtInMic else {
                throw Issue("لم يُفعّل ميكروفون الهاتف · Built-in mic not active")
            }
        } else if speaker {
            guard port.portType == .builtInSpeaker else { throw Issue("تعذر تفعيل مكبر الهاتف") }
        } else {
            guard port.portType != .builtInSpeaker && port.portType != .builtInReceiver else {
                throw Issue("اختر سماعة متصلة من قائمة الإخراج أو فعّل مكبّر الهاتف من الإعدادات.")
            }
        }
        if !network && route == .headset && port.portType != .bluetoothHFP {
            throw Issue("لم ينتقل iOS إلى سماعة Bluetooth. اخترها من مركز التحكم.")
        }
        if !network && route == .wired {
            let wired: [AVAudioSession.Port] = [.lineOut,.headphones,.usbAudio]
            guard wired.contains(port.portType), session.currentRoute.outputs.count == 1,
                  session.currentRoute.inputs.first?.portType == .builtInMic else {
                throw Issue("يتطلب هذا الوضع مخرجًا سلكيًا مع ميكروفون الهاتف. تحقق من المحوّل.")
            }
        }
        routeID = port.uid
        inputID = session.currentRoute.inputs.first?.uid ?? ""
        let hardware = micNode.outputFormat(forBus: 0)
        guard hardware.sampleRate >= 8000, hardware.channelCount > 0,
              hardware.commonFormat == .pcmFormatFloat32,
              !hardware.isInterleaved || hardware.channelCount == 1,
              let mono = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate,channels: 1),
              let speech = AVAudioFormat(standardFormatWithSampleRate: 16000,channels: 1)
        else { throw Issue("تعذرت قراءة صيغة الميكروفون") }
        sourceFormat = mono
        rate = hardware.sampleRate
        let variant = XVCUpgrade.enabled ? "Hybrid" : "FP32"
        let noise = UserDefaults.standard.bool(forKey:"H1Clean") ? "clean" : "raw"
        profileKey = ["LiveH1",variant,network ? "LAN" : route.rawValue,port.portType.rawValue,String(Int(rate)),XVCUpgrade.compute,noise].joined(separator:".")
        let capture = AVAudioSinkNode { [input,gate] _, count, list in
            guard !gate.finish.load(ordering:.acquiring) else { return 0 }
            let first = list.pointee.mBuffers
            if let bytes = first.mData, Int(first.mDataByteSize) >= Int(count)*4 {
                input.push(bytes.assumingMemoryBound(to: Float.self),Int(count))
            }
            return 0
        }
        let playback = AVAudioSourceNode(format: speech) { [playbackState,network] _, _, count, list in
            let buffer = list.pointee.mBuffers
            guard let raw = buffer.mData, Int(buffer.mDataByteSize) >= Int(count)*4 else { return 0 }
            if network {
                // Network-only mode does not feed or wait on the silent iOS monitor.
                // Zero the output explicitly; no converted or original mic is played here.
                let pointer = raw.assumingMemoryBound(to:Float.self)
                for i in 0..<Int(count) { pointer[i]=0 }
            } else { playbackState.render(raw.assumingMemoryBound(to: Float.self),Int(count)) }
            return 0
        }
        sink = capture
        monitor = playback
        engine.attach(capture)
        engine.attach(playback)
        engine.connect(micNode,to: capture,format: hardware)
        engine.connect(playback,to: engine.mainMixerNode,format: speech)
        engine.mainMixerNode.outputVolume = network ? 0 : min(speaker ? 0.32 : 1, max(0,volume))
        engine.prepare()
        try Task.checkCancellation()
        try engine.start()
        guard (network || session.currentRoute.outputs.first?.uid == routeID),
              session.currentRoute.inputs.first?.uid == inputID,
              !network || session.currentRoute.inputs.first?.portType == .builtInMic
        else { throw Issue("تغيّر مسار الإدخال أو الخرج · Audio route changed") }
        startedAt = ProcessInfo.processInfo.systemUptime
        running.store(true,ordering: .releasing)
        return network ? "RoleAi Connect · Wi-Fi" : port.portName
    }

    var validRoute: Bool {
        let session = AVAudioSession.sharedInstance()
        return engine.isRunning && (networkOnly || session.currentRoute.outputs.first?.uid == routeID) &&
            (!networkOnly || session.currentRoute.inputs.first?.portType == .builtInMic) &&
            (session.currentRoute.inputs.first?.uid ?? "") == inputID &&
            abs(engine.inputNode.outputFormat(forBus: 0).sampleRate-rate) < 1
    }

    func close() {
        running.store(false,ordering: .releasing)
        sender?.stop()
        playbackState.muted.store(true,ordering: .releasing)
        engine.stop()
    }

    private func waitForOutput(roomFor count: Int) async throws {
        var previous = playbackState.queue.available
        var lastChange = ProcessInfo.processInfo.systemUptime
        while previous + count > MonitorPlayout.capacity {
            try Task.checkCancellation()
            guard running.load(ordering:.acquiring) else { throw CancellationError() }
            try await Task.sleep(nanoseconds:10_000_000)
            let queued = playbackState.queue.available
            let now = ProcessInfo.processInfo.systemUptime
            if queued < previous { lastChange = now }
            if now-lastChange > 3 { throw Issue("توقف مخرج الصوت · Audio output stalled") }
            previous = queued
        }
    }

    // Independent worker. Neither Core ML nor the converter executes on the
    // render threads. Adapt the hop to measured throughput, always on grid.
    func process(using model: Inference, k: Int, layout: ConversionLayout, initialHop: Int, xvc: Bool, id: UUID,
                 report: @Sendable (Double,Int,Int,Double) -> Void) async throws {
        guard let sourceFormat, let mono = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: sourceFormat,to: mono),
              let original = AVAudioPCMBuffer(pcmFormat: sourceFormat,frameCapacity: 8192),
              let converted = AVAudioPCMBuffer(pcmFormat: mono,frameCapacity: 2048)
        else { throw Issue("تعذر تجهيز محوّل معدل الصوت") }
        if rate != 16000 { converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue }
        let provider = ConverterSource(original)
        var window = LiveWindow(layout:layout)
        var controller = HopController(layout,initial:initialHop)
        var pending = [Float]()
        var lastData = ProcessInfo.processInfo.systemUptime
        let saved = xvc ? UserDefaults.standard.integer(forKey:profileKey) : 0
        var quality = XVCStream(initial:XVCStream.hops.contains(saved) ? saved : initialHop)
        var persisted = saved
        var drained = false
        var overloaded = false
        while running.load(ordering: .acquiring) {
            try Task.checkCancellation()
            let backlog = Double(input.available)/rate
            if xvc && !finishing && backlog > XVCStream.backlogLimit {
                finishCapture()
                overloaded = true
            }
            if input.takeOverflow() || (!xvc && backlog > 1.7) {
                if xvc { throw Issue("امتلأت ذاكرة الميكروفون · X-VC input overflow") }
                input.discard()
                pending.removeAll(keepingCapacity: true)
                converter.reset()
                window = LiveWindow(layout:layout)
                controller.recover()
            }
            let hop = xvc ? quality.hop : controller.frames
            let closing = xvc && finishing
            if closing && rate == 16000 && input.available == 0 { drained = true }
            if drained && pending.isEmpty { break }
            if !drained && pending.count < (xvc ? quality.required : hop) {
                if !closing && input.available < Int(rate*0.015) {
                    if ProcessInfo.processInfo.systemUptime-lastData > 4 { throw Issue("انقطع تدفق الميكروفون") }
                    try await Task.sleep(nanoseconds: 4_000_000)
                    continue
                }
                converted.frameLength = 0
                if rate == 16000 {
                    let copied = input.pull(converted.floatChannelData![0],Int(converted.frameCapacity))
                    converted.frameLength = AVAudioFrameCount(copied)
                } else {
                    var error: NSError?
                    let state = converter.convert(to: converted,error: &error) { [input] requested, status in
                        let packet = provider.buffer
                        let count = input.pull(packet.floatChannelData![0],Int(min(requested,packet.frameCapacity)))
                        packet.frameLength = AVAudioFrameCount(count)
                        status.pointee = count == 0 ? (closing ? .endOfStream : .noDataNow) : .haveData
                        return count == 0 ? nil : packet
                    }
                    if let error { throw error }
                    if closing && state == .endOfStream { drained = true }
                    else if state == .error || state == .endOfStream { throw Issue("توقف محوّل الصوت") }
                }
                let count = Int(converted.frameLength)
                if count > 0 {
                    lastData = ProcessInfo.processInfo.systemUptime
                    let slice = UnsafeBufferPointer(start: converted.floatChannelData![0],count: count)
                    var sum: Float = 0
                    for s in slice { sum += s*s }
                    power.store((sum/Float(count)).squareRoot().bitPattern,ordering: .relaxed)
                    pending.append(contentsOf: slice)
                } else if closing && input.available == 0 {
                    drained = true
                } else if ProcessInfo.processInfo.systemUptime-lastData > 4 {
                    throw Issue("تعذّر تحويل تدفق الميكروفون")
                }
                continue
            }
            let start = ProcessInfo.processInfo.systemUptime
            let result: [Float]
            if xvc {
                guard let frame = quality.take(&pending,finishing:drained) else { continue }
                let prediction = try await model.convertLiveXVC(frame.pcm,id:id)
                result = try quality.synthesize(prediction,source:frame.pcm,count:frame.count)
            } else {
                let block = Array(pending.prefix(hop))
                pending.removeFirst(hop)
                window.append(block)
                let prediction = try await model.convertFrame(window.history,k:k)
                result = window.synthesize(prediction,hop:hop)
            }
            try Task.checkCancellation()
            guard running.load(ordering: .acquiring) else { return }
            let time = ProcessInfo.processInfo.systemUptime-start
            // Never drop converted samples when clearing a backlog.
            guard !result.isEmpty else { throw Issue("خرج التحويل فارغ · Empty model output") }
            if let sender {
                // The Wi-Fi path owns its bounded send queue; local speaker
                // render timing/underruns must not terminate network-only output.
                try await sender.submit(result,sourceRate:16000)
            } else {
                if xvc { try await waitForOutput(roomFor:result.count) }
                let ok = result.withUnsafeBufferPointer { playbackState.queue.push($0.baseAddress!, $0.count) }
                guard ok else { throw Issue("تأخر مخرج الصوت. جرّب سماعات سلكية.") }
            }
            let buffered = Double(input.available)/rate + Double(pending.count+playbackState.queue.available)/16000
            report(time,result.count,underruns,buffered)
            if xvc {
                if !closing {
                    quality.observe(seconds:time,backlog:Double(input.available)/rate,gaps:underruns)
                    if let next = quality.nextStart, next != persisted {
                        UserDefaults.standard.set(next,forKey:profileKey)
                        persisted = next
                    }
                }
            } else if !controller.update(seconds:time,gaps:underruns) {
                throw Issue("المعالجة أبطأ من البث. جرّب All أو مرجعًا أقصر.")
            }
        }
        if xvc && finishing {
            if let sender { try await sender.finish() }
            else {
                try await waitForOutput(roomFor:MonitorPlayout.capacity)
                // Leave time for the hardware/A2DP tail after the last render.
                try await Task.sleep(nanoseconds:350_000_000)
            }
            if overloaded {
                throw Issue("المعالجة أبطأ من الكلام المستمر. أُوقف الالتقاط وشُغّل الصوت المتبقي. جرّب جُملاً أقصر. · Capture paused to finish queued speech.")
            }
        }
    }
}
