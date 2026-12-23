import Foundation
import Network
import CryptoKit

// All mutable state and I/O callbacks are confined to this private serial
// queue. The model worker can await enqueue without blocking a render thread.
final class ConnectSender: @unchecked Sendable {
    private let destination: ConnectDestination
    private let queue = DispatchQueue(label: "org.roleai.connect.transmit", qos: .userInitiated)
    private var connection: NWConnection?
    private var opening: CheckedContinuation<Void, Error>?
    private var finishing: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var handshaking = false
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

    init(_ destination: ConnectDestination) { self.destination = destination }

    func open(onCode: @escaping @Sendable (String)->Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    guard self.connection == nil, self.failure == nil else {
                        continuation.resume(throwing: self.failure ?? Issue("الجلسة قيد التشغيل · Session already started"))
                        return
                    }
                    self.opening = continuation
                    self.pairingNotice = onCode
                    let tcp = NWProtocolTCP.Options()
                    tcp.noDelay = true
                    let parameters = NWParameters(tls: nil, tcp: tcp)
                    parameters.requiredInterfaceType = .wifi
                    let address = NWEndpoint.Host(self.destination.host)
                    let port = NWEndpoint.Port(rawValue: ConnectDestination.port)!
                    let link = NWConnection(host: address, port: port, using: parameters)
                    self.connection = link
                    link.stateUpdateHandler = { [weak self] state in self?.handle(state) }
                    link.start(queue: self.queue)
                    self.queue.asyncAfter(deadline: .now() + .seconds(60)) { [weak self] in
                        guard let self, self.opening != nil else { return }
                        self.shutdown(Issue("تعذّر اتصال Wi-Fi. تحقق من العنوان والإذن والمستقبل · LAN connection or pairing verification timed out"))
                    }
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
                receiveExact(link,count:32) { [weak self] receiverCommit in
                    guard let self else { return }
                    self.sendHandshake(link,content:exchange.commitment) { [weak self] in
                        guard let self else { return }
                        self.receiveExact(link,count:81) { [weak self] receiverReveal in
                            guard let self else { return }
                            do {
                                let keys = try ConnectCrypto.derive(exchange,receiverCommit:receiverCommit,receiverReveal:receiverReveal)
                                self.sendHandshake(link,content:exchange.reveal) { [weak self] in
                                    guard let self else { return }
                                    self.pendingKeys = keys
                                    self.pairingNotice?(keys.code)
                                    self.pairingNotice = nil
                                    self.receiveExact(link,count:32) { [weak self] proof in
                                        guard let self else { return }
                                        guard ConnectCrypto.verify(proof,label:"receiver-confirm",key:keys.master) else {
                                            self.shutdown(Issue("فشل توثيق التأكيد · Receiver confirmation failed"))
                                            return
                                        }
                                        self.peerApproved = true
                                        self.completePairingIfReady(link)
                                    }
                                }
                            } catch { self.shutdown(error) }
                        }
                    }
                }
            } catch { shutdown(error) }
        case .failed(let error): shutdown(error)
        case .cancelled: shutdown(Issue("أُغلق الاتصال · Connection closed"))
        default: break
        }
    }

    // The queue serializes these fixed-size records; partial EOF is never valid.
    private func receiveExact(_ link:NWConnection,count:Int,completion:@escaping @Sendable (Data)->Void) {
        link.receive(minimumIncompleteLength:count,maximumLength:count) { [weak self] bytes,_,done,error in
            guard let self,self.failure == nil else { return }
            if let error { self.shutdown(error); return }
            guard !done,let bytes,bytes.count == count else {
                self.shutdown(Issue("رسالة اقتران غير صالحة · Invalid pairing record"))
                return
            }
            completion(bytes)
        }
    }
    private func sendHandshake(_ link:NWConnection,content:Data,completion:@escaping @Sendable ()->Void) {
        link.send(content:content,completion:.contentProcessed { [weak self] error in
            guard let self,self.failure == nil else { return }
            if let error { self.shutdown(error); return }
            completion()
        })
    }

    // Called only by an explicit local UI confirmation after comparing both screens.
    func confirmPairing() {
        queue.async {
            guard self.failure == nil,!self.localApproved,
                  let keys = self.pendingKeys,let link = self.connection,self.opening != nil else { return }
            self.localApproved = true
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
        continuation.resume()
        observeReceiver(link)
    }

    private func observeReceiver(_ link: NWConnection) {
        // This protocol has no ACK data. Watch EOF to catch an invalid code,
        // a stopped receiver, or a dropped connection promptly.
        link.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] bytes, _, completed, error in
            guard let self, self.failure == nil else { return }
            if let error {
                self.shutdown(error)
            } else if completed, bytes?.isEmpty != false, self.finishing != nil, self.packets.isEmpty {
                // A peer may EOF immediately after consuming the last packet.
                // Wait for any in-flight send to succeed; EOF is not playback ACK.
                self.peerEOF = true
                if self.inFlight == nil { self.completeFinish() }
            } else if completed || bytes?.isEmpty == false {
                self.shutdown(Issue("أغلق المستقبل الاتصال. تحقق من رمز الاقتران · Receiver disconnected"))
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
                    let error = Issue("تجاوزت دفعة الصوت الحد · PCM block exceeded the limit")
                    self.shutdown(error)
                    continuation.resume(throwing: error)
                    return
                }
                let transport = sourceRate == 16000 ? self.resampler.append(samples) : samples
                let newPackets = self.framer.append(transport)
                guard self.packets.count + newPackets.count + (self.inFlight == nil ? 0 : 1) <= Self.packetLimit else {
                    let error = Issue("تأخر اتصال Wi-Fi. أُوقف البث دون إرسال الصوت الخام · LAN backlog; stream stopped")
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
            shutdown(Issue("انتهى عمر الجلسة · Session sequence exhausted"))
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
                if let error { self.shutdown(error); return }
                if self.peerEOF, self.finishing != nil, self.packets.isEmpty {
                    self.completeFinish()
                    return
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
                self.shutdown(Issue("توقّف إرسال الصوت · Audio send timed out"))
            }
        } catch { shutdown(error) }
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
                    if self.sourceRate == 16000 {
                        let tailPackets = self.framer.append(self.resampler.finish())
                        guard self.packets.count + tailPackets.count + (self.inFlight == nil ? 0 : 1) <= Self.packetLimit else {
                            self.shutdown(Issue("مخزن الإرسال ممتلئ · Send buffer full")); return
                        }
                        self.packets.append(contentsOf:tailPackets)
                    }
                    if let tail = self.framer.finish() {
                        guard self.packets.count + (self.inFlight == nil ? 0 : 1) < Self.packetLimit else {
                            self.shutdown(Issue("مخزن الإرسال ممتلئ · Send buffer full")); return
                        }
                        self.packets.append(tail)
                    }
                    self.pump()
                    self.queue.asyncAfter(deadline: .now() + .seconds(12)) { [weak self] in
                        guard let self, self.finishing != nil else { return }
                        self.shutdown(Issue("تعذّر إنهاء إرسال الصوت · Audio drain timed out"))
                    }
                }
            }
        } onCancel: { self.stop() }
    }

    private func endOutput(_ link: NWConnection) {
        closing = true
        link.send(content: nil, contentContext: .finalMessage, isComplete: true,
                  completion: .contentProcessed { [weak self] error in
            guard let self, self.failure == nil else { return }
            if let error { self.shutdown(error) }
            else {
                // Let TCP close gracefully; remote EOF is optional.
                self.queue.asyncAfter(deadline: .now() + .milliseconds(350)) { [weak self] in
                    guard let self, self.failure == nil else { return }
                    self.completeFinish()
                }
            }
        })
    }

    private func completeFinish() {
        let continuation = finishing
        finishing = nil
        continuation?.resume()
        shutdown(CancellationError())
    }

    func stop() { queue.async { self.shutdown(CancellationError()) } }

    private func shutdown(_ error: Error) {
        guard failure == nil else { return }
        failure = error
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
