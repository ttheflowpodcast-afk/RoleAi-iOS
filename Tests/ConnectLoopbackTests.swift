import Foundation
import Network
import CryptoKit

// Real loopback sockets exercise the production sender state machine with
// fragmented records and an independent peer. No real mic or network is used.
enum LoopCase:Sendable,Equatable { case senderFirst, receiverFirst, earlyEOF, badProof, timeout }
struct LoopResult:Sendable { let code:String;let audio:Data }

func sendRecord(_ conn:NWConnection,_ data:Data,fragment:Bool = false) async throws {
    let chunks = fragment ? stride(from:0,to:data.count,by:7).map { Data(data[$0..<min($0+7,data.count)]) } : [data]
    for chunk in chunks {
        try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in
            conn.send(content:chunk,completion:.contentProcessed { error in
                if let error { c.resume(throwing:error) } else { c.resume() }
            })
        }
        if fragment { try await Task.sleep(nanoseconds:2_000_000) }
    }
}
func endRecord(_ conn:NWConnection) async throws {
    try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in
        conn.send(content:nil,contentContext:.finalMessage,isComplete:true,completion:.contentProcessed { error in
            if let error { c.resume(throwing:error) } else { c.resume() }
        })
    }
}
func readRecord(_ conn:NWConnection,_ count:Int) async throws -> Data {
    var result = Data()
    while result.count < count {
        let remaining = count-result.count
        let chunk:Data = try await withCheckedThrowingContinuation { c in
            conn.receive(minimumIncompleteLength:1,maximumLength:remaining) { bytes,_,done,error in
                if let error { c.resume(throwing:error) }
                else if done && bytes?.isEmpty != false { c.resume(throwing:Issue("Loopback EOF")) }
                else { c.resume(returning:bytes ?? Data()) }
            }
        }
        result.append(chunk)
    }
    return result
}
func waitEOF(_ conn:NWConnection) async throws {
    try await withCheckedThrowingContinuation { (c:CheckedContinuation<Void,Error>) in
        conn.receive(minimumIncompleteLength:1,maximumLength:1) { bytes,_,done,error in
            if let error { c.resume(throwing:error) }
            else if done && bytes?.isEmpty != false { c.resume() }
            else { c.resume(throwing:Issue("Unexpected audio after expected frame")) }
        }
    }
}
func auth(_ m:SymmetricKey,_ label:String) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for:Data(("RoleAiConnect/v2/"+label).utf8),using:m))
}
func emulateReceiver(_ conn:NWConnection,mode:LoopCase) async throws -> LoopResult {
    defer { conn.cancel() }
    if mode == .earlyEOF {
        try await sendRecord(conn,Data(repeating:1,count:5))
        try await endRecord(conn)
        return LoopResult(code:"",audio:Data())
    }
    if mode == .timeout {
        try await Task.sleep(nanoseconds:600_000_000)
        return LoopResult(code:"",audio:Data())
    }
    let privateKey = P256.KeyAgreement.PrivateKey()
    let r = privateKey.publicKey.x963Representation+Data(repeating:0x45,count:16)
    let cr = Data(SHA256.hash(data:Data("RoleAiConnect/v2/receiver-commit".utf8)+r))
    try await sendRecord(conn,cr,fragment:true)
    let cs = try await readRecord(conn,32)
    try await sendRecord(conn,r,fragment:true)
    let s = try await readRecord(conn,81)
    precondition(Data(SHA256.hash(data:Data("RoleAiConnect/v2/sender-commit".utf8)+s))==cs)
    let peer = try P256.KeyAgreement.PublicKey(x963Representation:s.prefix(65))
    let shared = try privateKey.sharedSecretFromKeyAgreement(with:peer)
    let transcript = Data(SHA256.hash(data:Data("RoleAiConnect/v2/transcript".utf8)+cr+cs+r+s))
    let master = shared.hkdfDerivedSymmetricKey(using:SHA256.self,salt:transcript,
        sharedInfo:Data("RoleAiConnect/v2/session".utf8),outputByteCount:32)
    let code = String(format:"%04d",auth(master,"sas").prefix(4).reduce(UInt32(0)) { ($0<<8)|UInt32($1) } % 10000)
    let proof = auth(master,"receiver-confirm")
    if mode == .receiverFirst { try await sendRecord(conn,proof,fragment:true) }
    let senderProof = try await readRecord(conn,32)
    precondition(senderProof == auth(master,"sender-confirm"))
    if mode == .badProof {
        try await sendRecord(conn,Data(repeating:0,count:32),fragment:true)
        // Sender must close without an audio frame.
        try await waitEOF(conn)
        return LoopResult(code:code,audio:Data())
    }
    if mode == .senderFirst { try await sendRecord(conn,proof,fragment:true) }
    let sealed = try await readRecord(conn,1936)
    let key = SymmetricKey(data:auth(master,"audio"))
    let box = try AES.GCM.SealedBox(nonce:AES.GCM.Nonce(data:Data(repeating:0,count:12)),
        ciphertext:sealed.prefix(1920),tag:sealed.suffix(16))
    let pcm = try AES.GCM.open(box,using:key)
    try await waitEOF(conn)
    try await endRecord(conn)
    try await Task.sleep(nanoseconds:200_000_000)
    return LoopResult(code:code,audio:pcm)
}
func startLoop(_ mode:LoopCase) async throws -> (NWListener,NWEndpoint,Task<LoopResult,Error>) {
    let listener = try NWListener(using:.tcp,on:.any)
    let stream = AsyncStream<NWConnection>.makeStream()
    listener.newConnectionHandler = { conn in _ = stream.continuation.yield(conn);stream.continuation.finish() }
    let port:NWEndpoint.Port = try await withCheckedThrowingContinuation { c in
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                listener.stateUpdateHandler = nil
                if let port = listener.port { c.resume(returning:port) }
                else { c.resume(throwing:Issue("Missing loopback port")) }
            case .failed(let e):
                listener.stateUpdateHandler = nil;c.resume(throwing:e)
            default:break
            }
        }
        listener.start(queue:DispatchQueue(label:"ConnectTest.listener"))
    }
    let task = Task {
        var it = stream.stream.makeAsyncIterator()
        guard let conn = await it.next() else { throw Issue("Loopback did not accept sender") }
        conn.start(queue:DispatchQueue(label:"ConnectTest.peer"))
        return try await emulateReceiver(conn,mode:mode)
    }
    return (listener,.hostPort(host:"127.0.0.1",port:port),task)
}

final class LoopCodeCell:@unchecked Sendable {
    private let lock=NSLock()
    private var code=""
    private var stages=[ConnectStage]()
    func set(_ value:String) { lock.withLock { code=value } }
    func stage(_ value:ConnectStage) { lock.withLock { stages.append(value) } }
    func snapshot() -> (String,[ConnectStage]) { lock.withLock { (code,stages) } }
}

for mode in [LoopCase.senderFirst,.receiverFirst,.earlyEOF,.badProof,.timeout] {
    let (listener,endpoint,peer) = try await startLoop(mode)
    let sender = ConnectSender(testEndpoint:endpoint,tcpTimeout:3,recordTimeout:mode == .timeout ? 0.2 : 3,approvalTimeout:3)
    let facts=LoopCodeCell()
    do {
        try await sender.open(onStage:{ facts.stage($0) },onCode:{ code in
            facts.set(code)
            DispatchQueue.global().asyncAfter(deadline:.now()+0.12) { sender.confirmPairing() }
        })
        precondition(mode == .senderFirst || mode == .receiverFirst)
        precondition(facts.snapshot().1.contains(.authenticated))
        try await sender.submit(Array(repeating:Float(0.5),count:960))
        try await sender.finish()
        let result = try await peer.value
        precondition(facts.snapshot().0==result.code && result.audio.count==1920)
        precondition(result.audio==Data((0..<1920).map { $0%2 == 0 ? 0 : 64 }))
        precondition(facts.snapshot().1.contains(.sending) && facts.snapshot().1.contains(.complete))
    } catch {
        precondition(mode == .earlyEOF || mode == .badProof || mode == .timeout)
        precondition(facts.snapshot().1.contains(.failed) && !facts.snapshot().1.contains(.authenticated))
        sender.stop()
        _ = try? await peer.value
    }
    listener.cancel()
}
print("Real Network.framework loopback: fragmented handshake, both confirmation orders, early EOF, malformed proof, timeout, authenticated PCM and intentional finish passed.")
