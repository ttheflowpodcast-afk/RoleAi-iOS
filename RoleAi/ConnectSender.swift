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

    func open() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                queue.async {
                    guard self.connection == nil, self.failure == nil else {
                        continuation.resume(throwing: self.failure ?? Issue("الجلسة قيد التشغيل · Session already started"))
                        return
                    }
                    self.opening = continuation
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
                    self.queue.asyncAfter(deadline: .now() + .seconds(10)) { [weak self] in
                        guard let self, self.opening != nil else { return }
                        self.shutdown(Issue("تعذّر اتصال Wi-Fi. تحقق من العنوان والإذن والمستقبل · LAN connection timed out"))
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
            link.receive(minimumIncompleteLength: 16, maximumLength: 16) { [weak self] bytes, _, completed, error in
                guard let self, self.failure == nil else { return }
                do {
                    if let error { throw error }
                    guard let bytes, bytes.count == 16, !completed else {
                        throw Issue("لم يرسل المستقبل جلسة صالحة · Invalid receiver challenge")
                    }
                    let salt = try ConnectCrypto.freshSalt()
                    let key = try ConnectCrypto.sessionKey(secret: self.destination.secret, challenge: bytes, senderSalt: salt)
                    // Both devices contribute fresh random bytes. Authenticate the
                    // intended receiver before accepting any model output.
                    link.send(content: salt, completion: .contentProcessed { [weak self] error in
                        guard let self, self.failure == nil else { return }
                        if let error { self.shutdown(error); return }
                        self.receiveProof(link, key: key)
                    })
                } catch { self.shutdown(error) }
            }
        case .failed(let error): shutdown(error)
        case .cancelled: shutdown(Issue("أُغلق الاتصال · Connection closed"))
        default: break
        }
    }

    private func receiveProof(_ link: NWConnection, key: SymmetricKey) {
        link.receive(minimumIncompleteLength: 32, maximumLength: 32) { [weak self] bytes, _, completed, error in
            guard let self, self.failure == nil else { return }
            do {
                if let error { throw error }
                guard !completed, let bytes, ConnectCrypto.verifyReceiver(bytes, key: key) else {
                    throw Issue("فشل توثيق المستقبل. تحقق من رمز الاقتران · Receiver authentication failed; check pairing key")
                }
                self.sessionKey = key
                let continuation = self.opening
                self.opening = nil
                continuation?.resume()
                self.observeReceiver(link)
            } catch { self.shutdown(error) }
        }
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
                self.shutdown(Issue("أغلق المستقبل الاتصال. تحقق من رمز الاقتران · Receiver disconnected; check pairing key"))
            } else {
                self.observeReceiver(link)
            }
        }
    }

    func submit(_ samples: [Float]) async throws {
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.failure == nil, self.sessionKey != nil, self.finishing == nil, !self.closing else {
                    continuation.resume(throwing: self.failure ?? Issue("لا يوجد اتصال نشط · No active LAN connection"))
                    return
                }
                guard samples.count <= Self.packetLimit * ConnectPCM.frameSamples else {
                    let error = Issue("تجاوزت دفعة الصوت الحد · PCM block exceeded the limit")
                    self.shutdown(error)
                    continuation.resume(throwing: error)
                    return
                }
                let newPackets = self.framer.append(samples)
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
            let next = DispatchTime.now() + .milliseconds(20)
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
