import Foundation
import Network
import CryptoKit

// All mutable state and I/O callbacks are confined to this private serial
// queue. The model worker can await enqueue without blocking a render thread.
final class ConnectSender: @unchecked Sendable {
    private let endpoint: NWEndpoint
    private let requiresWiFi: Bool
    private let tcpTimeout: TimeInterval
    private let recordTimeout: TimeInterval
    private let approvalTimeout: TimeInterval
    private let queue = DispatchQueue(label: "org.roleai.connect.transmit", qos: .userInitiated)
    private var connection: NWConnection?
    private var opening: CheckedContinuation<Void, Error>?
    private var finishing: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var handshaking = false
    private var stage:ConnectStage = .connecting
    private var timerEpoch:UInt64 = 0
    private var stageNotice:(@Sendable (ConnectStage)->Void)?
    private var sentAnyFrame = false
    private var finalWriteSucceeded = false
    private var pendingKeys: ConnectCrypto.Keys?
    private var pairingNotice: (@Sendable (String)->Void)?
    private var localApproved = false
    private var proofSent = false
    private var peerApproved = false
    private var resampler = ConnectUpsampler()
    private var sourceRate: Int?
    private var nextPacketTime: UInt64?
    private var sessionKey: SymmetricKey?
    private var framer = ConnectPCM()
    private var packets = [Data]()
    private var sequence: UInt64 = 0
    private var inFlight: UInt64?
    private var paced = false
    private var closing = false
    private var peerEOF = false
    private static let packetLimit = 200 // 4 seconds, same bound as local monitor

    init(_ destination: ConnectDestination) {
        endpoint = .hostPort(host:NWEndpoint.Host(destination.host),port:NWEndpoint.Port(rawValue:ConnectDestination.port)!)
        requiresWiFi = true
        tcpTimeout = 20; recordTimeout = 20; approvalTimeout = 60
    }

    // Test entry point uses real Network.framework loopback; production always requires private Wi-Fi.
    init(testEndpoint:NWEndpoint,tcpTimeout:TimeInterval = 3,recordTimeout:TimeInterval = 3,approvalTimeout:TimeInterval = 3) {
        endpoint = testEndpoint
        requiresWiFi = false
        self.tcpTimeout = tcpTimeout;self.recordTimeout = recordTimeout;self.approvalTimeout = approvalTimeout
    }

    private func advance(_ next:ConnectStage, timeout:TimeInterval? = nil) {
        stage = next
        stageNotice?(next)
        if let timeout {
            timerEpoch &+= 1
            let token = timerEpoch
            queue.asyncAfter(deadline:.now()+timeout) { [weak self] in
                guard let self,self.opening != nil,self.timerEpoch == token else { return }
                self.fail("انتهت مهلة هذه الخطوة · Stage timed out")
            }
        }
    }
    private func fail(_ reason:String) { shutdown(ConnectFailure(stage:stage,reason:reason)) }
    private func networkFailure(_ error:NWError) {
        let reason:String
        switch error {
        case .posix(let code):reason = "TCP error \(code.rawValue)"
        case .dns(let code):reason = "DNS error \(code)"
        case .tls(let code):reason = "TLS error \(code)"
        @unknown default:reason = "Network error"
        }
        fail(reason)
    }

    func open(onStage:@escaping @Sendable (ConnectStage)->Void = { _ in }, onCode: @escaping @Sendable (String)->Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    guard self.connection == nil, self.failure == nil else {
                        continuation.resume(throwing: self.failure ?? Issue("الجلسة قيد التشغيل · Session already started"))
                        return
                    }
                    self.opening = continuation
                    self.pairingNotice = onCode
                    self.stageNotice = onStage
                    self.advance(.connecting,timeout:self.tcpTimeout)
                    let tcp = NWProtocolTCP.Options()
                    tcp.noDelay = true
                    let parameters = NWParameters(tls: nil, tcp: tcp)
                    if self.requiresWiFi { parameters.requiredInterfaceType = .wifi }
                    let link = NWConnection(to:self.endpoint,using:parameters)
                    self.connection = link
                    link.stateUpdateHandler = { [weak self] state in self?.handle(state) }
                    link.start(queue: self.queue)
                }
            }
        } onCancel: { self.stop() }
    }

    private func handle(_ state: NWConnection.State) {
        guard failure == nil else { return }
        switch state {
        case .ready:
            guard !handshaking, let link = connection else { return }
            handshaking = true
            do {
                let exchange = try ConnectCrypto.Exchange()
                advance(.receiverCommit,timeout:recordTimeout)
                receiveExact(link,count:32) { [weak self] receiverCommit in
                    guard let self else { return }
                    self.advance(.senderCommit,timeout:self.recordTimeout)
                    self.sendHandshake(link,content:exchange.commitment) { [weak self] in
                        guard let self else { return }
                        self.advance(.receiverReveal,timeout:self.recordTimeout)
                        self.receiveExact(link,count:81) { [weak self] receiverReveal in
                            guard let self else { return }
                            do {
                                let keys = try ConnectCrypto.derive(exchange,receiverCommit:receiverCommit,receiverReveal:receiverReveal)
                                self.advance(.senderReveal,timeout:self.recordTimeout)
                                self.sendHandshake(link,content:exchange.reveal) { [weak self] in
                                    guard let self else { return }
                                    self.pendingKeys = keys
                                    self.advance(.compare,timeout:self.approvalTimeout)
                                    self.pairingNotice?(keys.code)
                                    self.pairingNotice = nil
                                    self.receiveExact(link,count:32) { [weak self] proof in
                                        guard let self else { return }
                                        guard ConnectCrypto.verify(proof,label:"receiver-confirm",key:keys.master) else {
                                            self.fail("فشل توثيق التأكيد · Receiver confirmation failed")
                                            return
                                        }
                                        self.peerApproved = true
                                        self.completePairingIfReady(link)
                                    }
                                }
                            } catch { self.fail("فشل فحص المفتاح أو الالتزام · Invalid receiver key or commitment") }
                        }
                    }
                }
            } catch { fail("تعذّر إنشاء الاقتران · Could not initialise pairing") }
        case .waiting:
            // Keep the original TCP deadline; waiting may occur more than once.
            if !handshaking { advance(.tcpWaiting) }
        case .failed(let error): networkFailure(error)
        case .cancelled: fail("أُغلق الاتصال · Connection closed")
        default: break
        }
    }

    // Accumulate short TCP chunks. Every record has a fixed maximum size;
    // a FIN before pairing completes is a failure even if it includes data.
    private func receiveExact(_ link:NWConnection,count:Int,accumulated:Data = Data(),completion:@escaping @Sendable (Data)->Void) {
        let remaining = count-accumulated.count
        guard remaining>0 else { completion(accumulated);return }
        link.receive(minimumIncompleteLength:1,maximumLength:remaining) { [weak self] bytes,_,done,error in
            guard let self,self.failure == nil else { return }
            if let error { self.networkFailure(error); return }
            guard !done else {
                self.fail("أغلق المستقبل الاتصال أثناء الاقتران · Receiver closed during pairing");return
            }
            let chunk = bytes ?? Data()
            guard chunk.count<=remaining else {
                self.fail("رسالة اقتران غير صالحة · Invalid pairing record");return
            }
            let total = accumulated+chunk
            if total.count == count { completion(total) }
            else { self.receiveExact(link,count:count,accumulated:total,completion:completion) }
        }
    }
    private func sendHandshake(_ link:NWConnection,content:Data,completion:@escaping @Sendable ()->Void) {
        link.send(content:content,completion:.contentProcessed { [weak self] error in
            guard let self,self.failure == nil else { return }
            if let error { self.networkFailure(error); return }
            completion()
        })
    }

    // Called only by an explicit local UI confirmation after comparing both screens.
    func confirmPairing() {
        queue.async {
            guard self.failure == nil,!self.localApproved,
                  let keys = self.pendingKeys,let link = self.connection,self.opening != nil else { return }
            self.localApproved = true
            self.advance(.waitingPeer) // retain the existing 60-second comparison deadline
            let proof = ConnectCrypto.authenticate("sender-confirm",key:keys.master)
            self.sendHandshake(link,content:proof) { [weak self] in
                guard let self else { return }
                self.proofSent = true
                self.completePairingIfReady(link)
            }
        }
    }
    private func completePairingIfReady(_ link:NWConnection) {
        guard localApproved,proofSent,peerApproved,let keys = pendingKeys,let continuation = opening else { return }
        sessionKey = keys.audio
        pendingKeys = nil
        opening = nil
        timerEpoch &+= 1
        advance(.authenticated)
        continuation.resume()
        observeReceiver(link)
    }

    private func observeReceiver(_ link: NWConnection) {
        // This protocol has no ACK data. Watch EOF to catch an invalid code,
        // a stopped receiver, or a dropped connection promptly.
        link.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] bytes, _, completed, error in
            guard let self, self.failure == nil else { return }
            if let error {
                self.networkFailure(error)
            } else if bytes?.isEmpty == false {
                self.fail("رسالة غير متوقعة من المستقبل · Unexpected receiver data")
            } else if completed {
                // Only a peer close after we intentionally began half-close is
                // normal. A close during any other stage remains a failure.
                if self.closing,self.finishing != nil {
                    self.peerEOF = true
                    if self.finalWriteSucceeded { self.completeFinish() }
                } else {
                    self.fail(self.sentAnyFrame ?
                        "قطع المستقبل البث · Receiver closed mid-stream" :
                        "تم الاقتران لكن أغلق المستقبل قبل أول إطار · Receiver closed before first audio frame")
                }
            } else {
                self.observeReceiver(link)
            }
        }
    }

    func submit(_ samples: [Float], sourceRate: Int = ConnectPCM.sampleRate) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.failure == nil, self.sessionKey != nil, self.finishing == nil, !self.closing else {
                    continuation.resume(throwing: self.failure ?? Issue("لا يوجد اتصال نشط · No active LAN connection"))
                    return
                }
                guard sourceRate == 16000 || sourceRate == ConnectPCM.sampleRate,
                      self.sourceRate == nil || self.sourceRate == sourceRate else {
                    continuation.resume(throwing:Issue("Invalid or changed source sample rate")); return
                }
                self.sourceRate = sourceRate
                guard samples.count <= Self.packetLimit * (sourceRate / 50) else {
                    let error = ConnectFailure(stage:self.stage,reason:"تجاوزت دفعة الصوت الحد · PCM block exceeded the limit")
                    self.shutdown(error)
                    continuation.resume(throwing: error)
                    return
                }
                let transport = sourceRate == 16000 ? self.resampler.append(samples) : samples
                let newPackets = self.framer.append(transport)
                guard self.packets.count + newPackets.count + (self.inFlight == nil ? 0 : 1) <= Self.packetLimit else {
                    let error = ConnectFailure(stage:self.stage,reason:"تأخر اتصال Wi-Fi · LAN backlog")
                    self.shutdown(error)
                    continuation.resume(throwing: error)
                    return
                }
                self.packets.append(contentsOf: newPackets)
                continuation.resume()
                self.pump()
            }
        }
    }

    private func pump() {
        guard failure == nil, !closing, !paced, inFlight == nil,
              let link = connection, let key = sessionKey else { return }
        guard !packets.isEmpty else {
            nextPacketTime = nil
            if finishing != nil { endOutput(link) }
            return
        }
        guard sequence < UInt64.max else {
            fail("انتهى عمر الجلسة · Session sequence exhausted")
            return
        }
        do {
            let packet = try ConnectCrypto.seal(packets.removeFirst(), sequence: sequence, key: key)
            let index = sequence
            sequence += 1
            inFlight = index
            // Anchor pacing to monotonic deadlines. Small scheduler delays are
            // corrected without accumulating drift or bursting a late backlog.
            let now = DispatchTime.now().uptimeNanoseconds
            let previous = nextPacketTime ?? now
            let anchor = previous+10_000_000 < now ? now : previous
            let deadline = anchor+20_000_000
            nextPacketTime = deadline
            let next = DispatchTime(uptimeNanoseconds:deadline)
            link.send(content: packet, completion: .contentProcessed { [weak self] error in
                guard let self, self.failure == nil, self.inFlight == index else { return }
                self.inFlight = nil
                if let error { self.networkFailure(error); return }
                if !self.sentAnyFrame {
                    self.sentAnyFrame = true
                    self.advance(.sending)
                }
                self.paced = true
                self.queue.asyncAfter(deadline: next) { [weak self] in
                    guard let self else { return }
                    self.paced = false
                    self.pump()
                }
            })
            queue.asyncAfter(deadline: .now() + .seconds(5)) { [weak self] in
                guard let self, self.inFlight == index else { return }
                self.fail("توقّف إرسال الصوت · Audio send timed out")
            }
        } catch { fail("تعذّر تشفير إطار · Could not encrypt audio frame") }
    }

    func finish() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    guard self.failure == nil, self.sessionKey != nil, self.finishing == nil, !self.closing else {
                        continuation.resume(throwing: self.failure ?? Issue("لا يوجد اتصال نشط · No active LAN connection"))
                        return
                    }
                    self.finishing = continuation
                    self.advance(.draining)
                    if self.sourceRate == 16000 {
                        let tailPackets = self.framer.append(self.resampler.finish())
                        guard self.packets.count + tailPackets.count + (self.inFlight == nil ? 0 : 1) <= Self.packetLimit else {
                            self.fail("مخزن الإرسال ممتلئ · Send buffer full"); return
                        }
                        self.packets.append(contentsOf:tailPackets)
                    }
                    if let tail = self.framer.finish() {
                        guard self.packets.count + (self.inFlight == nil ? 0 : 1) < Self.packetLimit else {
                            self.fail("مخزن الإرسال ممتلئ · Send buffer full"); return
                        }
                        self.packets.append(tail)
                    }
                    self.pump()
                    self.queue.asyncAfter(deadline: .now() + .seconds(12)) { [weak self] in
                        guard let self, self.finishing != nil else { return }
                        self.fail("تعذّر إنهاء إرسال الصوت · Audio drain timed out")
                    }
                }
            }
        } onCancel: { self.stop() }
    }

    private func endOutput(_ link: NWConnection) {
        closing = true
        advance(.draining)
        link.send(content: nil, contentContext: .finalMessage, isComplete: true,
                  completion: .contentProcessed { [weak self] error in
            guard let self, self.failure == nil else { return }
            if let error { self.networkFailure(error) }
            else {
                self.finalWriteSucceeded = true
                if self.peerEOF { self.completeFinish();return }
                // Android may drain its playout buffer before closing. Local
                // transmission success never claims remote playback success.
                self.queue.asyncAfter(deadline: .now() + .milliseconds(1500)) { [weak self] in
                    guard let self, self.failure == nil else { return }
                    self.completeFinish()
                }
            }
        })
    }

    private func completeFinish() {
        let continuation = finishing
        finishing = nil
        advance(.complete)
        continuation?.resume()
        shutdown(CancellationError())
    }

    func stop() { queue.async { self.shutdown(CancellationError()) } }

    private func shutdown(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        if stage != .complete {
            advance(error is CancellationError ? .stopped : .failed)
        }
        stageNotice = nil
        timerEpoch &+= 1
        sessionKey = nil
        pendingKeys = nil
        pairingNotice = nil
        nextPacketTime = nil
        resampler = ConnectUpsampler()
        packets.removeAll()
        framer = ConnectPCM()
        inFlight = nil
        let open = opening
        opening = nil
        open?.resume(throwing: error)
        let finish = finishing
        finishing = nil
        finish?.resume(throwing: error)
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }
}
